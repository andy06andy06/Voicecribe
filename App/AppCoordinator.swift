import AppKit
import AVFoundation
import Combine
import VoicecribeCore

/// 聽寫流程的狀態機：idle →（按一下觸發鍵）recording →（再按一下）processing → 插入文字 → idle。
/// 錄音或處理中按 Esc 會取消。
@MainActor
final class AppCoordinator {
    let state: AppState
    let permissions: PermissionsModel

    private let hotkey = HotkeyMonitor()
    private let recorder = AudioRecorder()
    private let overlay = OverlayController()
    private let inserter = TextInserter()

    private var targetApp = FrontmostApp(name: nil, bundleID: nil)
    private var maxDurationTask: Task<Void, Never>?
    private var processingTask: Task<Void, Never>?
    private var hotkeyRetryTimer: Timer?
    private var cancellables = Set<AnyCancellable>()

    /// 短於這個秒數的錄音視為誤觸，直接丟掉。
    private let minimumDuration: TimeInterval = 0.4

    init(state: AppState, permissions: PermissionsModel) {
        self.state = state
        self.permissions = permissions

        hotkey.hotkey = state.settings.hotkey
        hotkey.onTrigger = { [weak self] in self?.toggle() }
        hotkey.onEscape = { [weak self] in self?.cancel() }

        recorder.onLevel = { [weak self] level in self?.overlay.push(level: level) }

        state.$settings
            .map(\.hotkey)
            .removeDuplicates()
            .sink { [weak self] key in self?.hotkey.hotkey = key }
            .store(in: &cancellables)
    }

    /// 啟動全域快捷鍵監聽。還沒有「輔助使用」權限時，每 2 秒重試一次，直到使用者授權。
    func start() {
        if hotkey.start() { return }
        guard hotkeyRetryTimer == nil else { return }
        hotkeyRetryTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.hotkey.start() {
                    self.hotkeyRetryTimer?.invalidate()
                    self.hotkeyRetryTimer = nil
                }
            }
        }
    }

    var isHotkeyActive: Bool { hotkey.isRunning }

    // MARK: - 流程

    func toggle() {
        switch state.phase {
        case .idle: startRecording()
        case .recording: stopAndProcess()
        case .processing: break // 處理中忽略
        }
    }

    func cancel() {
        switch state.phase {
        case .idle:
            return
        case .recording:
            _ = recorder.stop()
        case .processing:
            processingTask?.cancel()
            processingTask = nil
        }
        maxDurationTask?.cancel()
        hotkey.escapeEnabled = false
        state.phase = .idle
        overlay.flash("已取消", isError: false, duration: 1.0)
    }

    private func startRecording() {
        guard permissions.microphone == .authorized || AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            permissions.refresh()
            if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                permissions.requestMicrophone()
            }
            overlay.flash("需要麥克風權限", isError: true)
            return
        }

        targetApp = FrontmostApp.current()
        do {
            try recorder.start(deviceUID: state.settings.microphoneDeviceUID)
        } catch {
            overlay.flash(error.localizedDescription, isError: true)
            return
        }

        state.phase = .recording
        hotkey.escapeEnabled = true
        overlay.show(.listening)
        NSSound(named: "Tink")?.play()

        let limit = state.settings.maxRecordingSeconds
        maxDurationTask?.cancel()
        maxDurationTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(5, limit) * 1_000_000_000))
            guard !Task.isCancelled, let self, self.state.phase == .recording else { return }
            self.stopAndProcess()
        }
    }

    private func stopAndProcess() {
        maxDurationTask?.cancel()
        maxDurationTask = nil
        guard let audio = recorder.stop(), audio.duration >= minimumDuration else {
            state.phase = .idle
            hotkey.escapeEnabled = false
            overlay.hide()
            return
        }

        state.phase = .processing
        overlay.show(.processing)

        let settings = state.settings
        let target = targetApp
        let request = TranscriptionRequest(audio: audio, language: settings.language, hints: state.dictionaryTerms)
        let pipeline = DictationPipeline(stt: Self.makeSTT(settings))
        let polishOptions: PolishOptions? = settings.polishEnabled
            ? PolishOptions(
                provider: Self.makePolisher(settings),
                context: PolishContext(
                    appName: target.name,
                    bundleID: target.bundleID,
                    dictionary: state.dictionaryTerms,
                    language: settings.language,
                    preferTraditionalChinese: settings.preferTraditionalChinese
                ),
                timeout: settings.llmTimeoutSeconds
            )
            : nil

        processingTask = Task { [weak self] in
            do {
                let result = try await pipeline.run(request: request, polish: polishOptions)
                guard !Task.isCancelled else { return }
                self?.finish(result: result, audio: audio, target: target, settings: settings)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self?.fail(error)
            }
        }
    }

    private func finish(result: PipelineResult, audio: AudioPayload, target: FrontmostApp, settings: AppSettings) {
        processingTask = nil
        hotkey.escapeEnabled = false
        state.phase = .idle

        guard !result.finalText.isEmpty else {
            overlay.flash("沒有偵測到語音", isError: true)
            return
        }

        inserter.insert(result.finalText, restoreClipboard: settings.restoreClipboard)
        state.addHistory(HistoryEntry(
            rawText: result.rawText,
            finalText: result.finalText,
            duration: audio.duration,
            appName: target.name,
            appBundleID: target.bundleID,
            polished: result.polished
        ))

        if result.polishError != nil {
            overlay.flash("潤飾失敗，已插入原始轉寫", isError: true)
        } else {
            overlay.hide()
        }
    }

    private func fail(_ error: Error) {
        processingTask = nil
        hotkey.escapeEnabled = false
        state.phase = .idle
        state.lastError = error.localizedDescription
        overlay.flash(error.localizedDescription, isError: true, duration: 4)
    }

    /// 把最近一次的結果再插入一次（選單列使用）。
    func reinsertLast() {
        guard let last = state.history.first else { return }
        inserter.insert(last.finalText, restoreClipboard: state.settings.restoreClipboard)
    }

    func copy(_ text: String) {
        inserter.copy(text)
    }

    // MARK: - Providers

    static func makeSTT(_ settings: AppSettings) -> STTProvider {
        settings.sttUseMock
            ? MockSTTProvider()
            : TranscribeHTTPProvider(endpoint: settings.sttEndpoint)
    }

    static func makePolisher(_ settings: AppSettings) -> PolishProvider {
        OpenAICompatiblePolisher(
            baseURL: settings.llmBaseURL,
            model: settings.llmModel,
            apiKey: settings.llmAPIKey,
            timeout: settings.llmTimeoutSeconds
        )
    }
}
