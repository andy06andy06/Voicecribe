import AppKit
import AVFoundation
import Combine
import VoicecribeCore

/// 聽寫流程的狀態機：idle →（按一下快捷鍵）recording →（再按一下或點 ✓）processing → 插入文字 → idle。
/// 錄音或處理中按 Esc 或點 ✕ 會取消，並提供「撤銷」把剛才的錄音拿回來轉寫。
@MainActor
final class AppCoordinator {
    let state: AppState
    let permissions: PermissionsModel

    private let hotkey = HotkeyMonitor()
    private let recorder = AudioRecorder()
    private let overlay = OverlayController()
    private let inserter = TextInserter()
    private let muter = SystemAudioMuter()

    /// 被取消的那段錄音，按「撤銷」時拿來重新處理。
    private struct PendingUndo {
        var audio: AudioPayload
        var target: FrontmostApp
    }

    private var targetApp = FrontmostApp.none
    private var currentAudio: AudioPayload?
    private var pendingUndo: PendingUndo?
    private var maxDurationTask: Task<Void, Never>?
    private var processingTask: Task<Void, Never>?
    private var hotkeyRetryTimer: Timer?
    private var cancellables = Set<AnyCancellable>()

    /// 短於這個秒數的錄音視為誤觸，直接丟掉。
    private let minimumDuration: TimeInterval = 0.4

    init(state: AppState, permissions: PermissionsModel) {
        self.state = state
        self.permissions = permissions

        hotkey.combos = state.settings.dictationHotkeys
        hotkey.onTrigger = { [weak self] in self?.toggle() }
        hotkey.onEscape = { [weak self] in self?.cancel() }

        recorder.onLevel = { [weak self] level in self?.overlay.push(level: level) }

        overlay.model.onCancel = { [weak self] in self?.cancel() }
        overlay.model.onConfirm = { [weak self] in self?.stopAndProcess() }
        overlay.model.onUndo = { [weak self] in self?.undoCancel() }
        overlay.model.onCopy = { [weak self] text in
            self?.inserter.copy(text)
            self?.overlay.showToast(.info("已複製到剪貼簿"), duration: 1.5)
        }
        overlay.model.onClose = { [weak self] in self?.overlay.hide() }

        state.$settings
            .map(\.dictationHotkeys)
            .removeDuplicates()
            .sink { [weak self] combos in self?.hotkey.combos = combos }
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

    /// 在設定裡錄製新的快捷鍵時暫停全域監聽，避免觸發聽寫。
    func setHotkeysPaused(_ paused: Bool) {
        hotkey.isPaused = paused
    }

    // MARK: - 流程

    func toggle() {
        switch state.phase {
        case .idle: startRecording()
        case .recording: stopAndProcess()
        case .processing: break // 處理中忽略
        }
    }

    /// 取消錄音或處理，並顯示「轉錄已取消 ［撤銷］」。
    func cancel() {
        let audio: AudioPayload?
        switch state.phase {
        case .idle:
            return
        case .recording:
            audio = recorder.stop()
        case .processing:
            processingTask?.cancel()
            processingTask = nil
            audio = currentAudio
        }
        maxDurationTask?.cancel()
        finishSession()
        playSound("Pop")

        if let audio, audio.duration >= minimumDuration {
            pendingUndo = PendingUndo(audio: audio, target: targetApp)
            overlay.showToast(.cancelled, duration: 4)
        } else {
            pendingUndo = nil
            overlay.hide()
        }
    }

    private func undoCancel() {
        guard let undo = pendingUndo, state.phase == .idle else { return }
        pendingUndo = nil
        targetApp = undo.target
        process(undo.audio)
    }

    private func startRecording() {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            permissions.refresh()
            if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                permissions.requestMicrophone()
            }
            overlay.showToast(.error("需要麥克風權限"), duration: 3)
            return
        }

        targetApp = FrontmostApp.current()
        if let pid = targetApp.pid {
            FocusInspector.enableAccessibility(forPID: pid)
        }
        pendingUndo = nil

        do {
            try recorder.start(deviceUID: state.settings.microphoneDeviceUID)
        } catch {
            overlay.showToast(.error(error.localizedDescription), duration: 4)
            return
        }

        state.phase = .recording
        hotkey.escapeEnabled = true
        playSound("Tink")
        if state.settings.muteWhileDictating { muter.mute() }
        overlay.show(.listening)

        let limit = state.settings.maxRecordingSeconds
        maxDurationTask?.cancel()
        maxDurationTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(5, limit) * 1_000_000_000))
            guard !Task.isCancelled, let self, self.state.phase == .recording else { return }
            self.stopAndProcess()
        }
    }

    func stopAndProcess() {
        guard state.phase == .recording else { return }
        maxDurationTask?.cancel()
        maxDurationTask = nil
        let audio = recorder.stop()
        playSound("Pop")
        muter.restore()

        guard let audio, audio.duration >= minimumDuration else {
            finishSession()
            overlay.hide()
            return
        }
        process(audio)
    }

    /// 轉寫 → 插入。
    private func process(_ audio: AudioPayload) {
        let settings = state.settings
        let target = targetApp
        currentAudio = audio
        state.phase = .processing
        hotkey.escapeEnabled = true
        overlay.show(.thinking)

        let request = TranscriptionRequest(audio: audio, language: settings.language, hints: state.dictionaryTerms)
        let stt = Self.makeSTT(settings)

        processingTask = Task { [weak self] in
            do {
                var text = try await stt.transcribe(request).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !Task.isCancelled else { return }
                var conversionError: String?
                if settings.shouldConvertToTraditional, !text.isEmpty {
                    let result = await Self.toTraditional(text)
                    guard !Task.isCancelled else { return }
                    text = result.text
                    conversionError = result.error
                }
                self?.finish(text: text, audio: audio, target: target, settings: settings, conversionError: conversionError)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self?.fail(error)
            }
        }
    }

    private func finish(
        text: String,
        audio: AudioPayload,
        target: FrontmostApp,
        settings: AppSettings,
        conversionError: String? = nil
    ) {
        finishSession()

        guard !text.isEmpty else {
            overlay.showToast(.error("沒有偵測到語音"), duration: 3)
            return
        }

        state.addHistory(HistoryEntry(
            text: text,
            duration: audio.duration,
            appName: target.name,
            appBundleID: target.bundleID
        ))

        // 焦點不在可輸入的欄位時不貼上，改成讓使用者複製。
        if FocusInspector.inspectFocusedElement() == .notEditable {
            overlay.showToast(.copyFallback(text), duration: 10)
            return
        }

        inserter.insert(text, restoreClipboard: settings.restoreClipboard)
        if let conversionError {
            // 文字已經照原文插入，這裡只是讓使用者知道沒有轉成繁體。
            state.lastError = conversionError
            overlay.showToast(.error("沒有轉成繁體：\(conversionError)"), duration: 5)
        } else {
            overlay.hide(animated: true)
        }
    }

    /// 簡轉繁在背景執行。失敗時照樣使用原本的文字（不要讓使用者的內容消失），並回傳錯誤訊息讓畫面提示。
    nonisolated private static func toTraditional(_ text: String) async -> (text: String, error: String?) {
        await Task.detached(priority: .userInitiated) { () -> (text: String, error: String?) in
            do {
                let converted = try ChineseConverter.simplifiedToTaiwan().convert(text)
                return (text: converted, error: nil)
            } catch {
                NSLog("Voicecribe: 簡轉繁失敗，改用原本的文字：%@", error.localizedDescription)
                return (text: text, error: error.localizedDescription)
            }
        }.value
    }

    private func fail(_ error: Error) {
        finishSession()
        state.lastError = error.localizedDescription
        overlay.showToast(.error(error.localizedDescription), duration: 4)
    }

    /// 回到 idle，清掉這次聽寫的暫存狀態。
    private func finishSession() {
        processingTask = nil
        currentAudio = nil
        hotkey.escapeEnabled = false
        muter.restore()
        state.phase = .idle
    }

    private func playSound(_ name: String) {
        guard state.settings.interactionSounds else { return }
        NSSound(named: NSSound.Name(name))?.play()
    }

    /// 把最近一次的結果再插入一次（選單列使用）。
    func reinsertLast() {
        guard let last = state.history.first else { return }
        inserter.insert(last.text, restoreClipboard: state.settings.restoreClipboard)
    }

    func copy(_ text: String) {
        inserter.copy(text)
    }

    // MARK: - Providers

    static func makeSTT(_ settings: AppSettings) -> STTProvider {
        if settings.sttUseMock {
            return MockSTTProvider()
        }
        return TranscribeHTTPProvider(
            endpoint: settings.sttEndpoint,
            model: settings.sttModel,
            apiKey: settings.sttAPIKey,
            sendPrompt: settings.sttSendDictionaryPrompt
        )
    }
}
