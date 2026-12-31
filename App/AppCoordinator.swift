import AppKit
import AVFoundation
import Combine
import VoicecribeCore

/// 聽寫流程的狀態機：idle →（按一下快捷鍵）recording →（再按一下或點 ✓）processing → 插入文字 → idle。
/// 錄音或處理中按 Esc 或點 ✕ 會取消，並提供「撤銷」把剛才的錄音拿回來轉寫。
///
/// 直接問共用同一套錄音與轉寫：按直接問快捷鍵時先抓選取文字，錄完轉寫成問題，送給文字模型，
/// 回答逐字顯示在浮動卡片上（不插入任何地方）。直接問取消時不提供撤銷。
@MainActor
final class AppCoordinator {
    let state: AppState
    let permissions: PermissionsModel

    private let hotkey = HotkeyMonitor()
    private let recorder = AudioRecorder()
    private let overlay = OverlayController()
    private let inserter = TextInserter()
    private let muter = SystemAudioMuter()
    /// 口述期間偵測主執行緒有沒有卡住，卡住時寫進記錄檔。
    private let watchdog = MainThreadWatchdog()

    /// 被取消或處理失敗的那段錄音，按「撤銷」或「重試」時拿來重新處理。
    private struct PendingUndo {
        var audio: AudioPayload
        var target: FrontmostApp
        var mode: Mode = .dictation
        /// 直接問附上的選取內容。
        var selection: String?
    }

    private var targetApp = FrontmostApp.none
    private var currentAudio: AudioPayload?
    private var pendingUndo: PendingUndo?
    private var maxDurationTask: Task<Void, Never>?
    private var muteTask: Task<Void, Never>?
    private var processingTask: Task<Void, Never>?
    private var hotkeyRetryTimer: Timer?
    private var cancellables = Set<AnyCancellable>()

    /// 這次錄音是口述還是直接問。
    private enum Mode { case dictation, ask }
    private var mode: Mode = .dictation
    /// 直接問：按下快捷鍵時抓到的選取文字。
    private var askSelection: String?
    /// 正在抓選取文字（開始錄音之前），這段時間忽略快捷鍵。
    private var grabbingSelection = false
    /// 直接問的轉寫加回答串流。
    private var askTask: Task<Void, Never>?
    /// 回答卡片顯示中。
    private var answerVisible = false

    /// 短於這個秒數的錄音視為誤觸，直接丟掉。
    private let minimumDuration: TimeInterval = 0.4
    /// 潤飾等這麼久還沒回應，就改插入原文。
    nonisolated static let polishTimeout: TimeInterval = 15

    init(state: AppState, permissions: PermissionsModel) {
        self.state = state
        self.permissions = permissions

        hotkey.combos = state.settings.dictationHotkeys
        hotkey.askCombos = state.settings.askHotkeys
        hotkey.onTrigger = { [weak self] in self?.toggle() }
        hotkey.onAskTrigger = { [weak self] in self?.toggleAsk() }
        hotkey.onEscape = { [weak self] in self?.escape() }

        recorder.onLevel = { [weak self] level in self?.overlay.push(level: level) }
        recorder.onInterrupted = { [weak self] audio, _ in self?.recordingInterrupted(audio) }
        recorder.onStartFailed = { [weak self] error in self?.recordingFailedToStart(error) }
        // 口述途中結束 App 時也要把系統聲音還原，否則整台電腦會一直是靜音
        NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)
            .sink { [weak self] _ in self?.unmute() }
            .store(in: &cancellables)

        overlay.model.onCancel = { [weak self] in self?.cancel() }
        overlay.model.onConfirm = { [weak self] in self?.stopAndProcess() }
        overlay.model.onUndo = { [weak self] in self?.undoCancel() }
        overlay.model.onCopy = { [weak self] text in
            self?.inserter.copy(text)
            self?.overlay.showToast(.info("已複製到剪貼簿"), duration: 1.5)
        }
        overlay.model.onClose = { [weak self] in self?.overlay.hide() }
        overlay.model.onDetachSelection = { [weak self] in self?.detachSelection() }
        overlay.model.onCopyAnswer = { [weak self] in self?.copyAnswer() }
        overlay.model.onCloseAnswer = { [weak self] in self?.closeAnswer() }

        state.$settings
            .map(\.dictationHotkeys)
            .removeDuplicates()
            .sink { [weak self] combos in self?.hotkey.combos = combos }
            .store(in: &cancellables)
        state.$settings
            .map(\.askHotkeys)
            .removeDuplicates()
            .sink { [weak self] combos in self?.hotkey.askCombos = combos }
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

    /// 正在口述、直接問，或回答卡片還開著。自動更新會等這段時間過去才安裝。
    var isBusy: Bool { state.phase != .idle || answerVisible || grabbingSelection }

    /// 在設定裡錄製新的快捷鍵時暫停全域監聽，避免觸發聽寫。
    func setHotkeysPaused(_ paused: Bool) {
        hotkey.isPaused = paused
    }

    // MARK: - 流程

    func toggle() {
        guard !grabbingSelection else { return }
        switch state.phase {
        case .idle:
            // 直接問的回答還在串流時忽略；回答已經完整時，關掉卡片再開始口述。
            if answerVisible {
                guard !overlay.model.askStreaming else { return }
                closeAnswer()
            }
            startRecording(mode: .dictation)
        case .recording:
            guard mode == .dictation else { return } // 直接問錄音中，口述快捷鍵不作用
            stopAndProcess()
        case .processing:
            break // 處理中忽略
        }
    }

    /// 直接問快捷鍵：開始錄音（先抓選取文字）、結束錄音，或關閉回答卡片。
    func toggleAsk() {
        guard !grabbingSelection else { return }
        if answerVisible {
            closeAnswer()
            return
        }
        switch state.phase {
        case .idle:
            grabbingSelection = true
            let target = FrontmostApp.current()
            if let pid = target.pid {
                FocusInspector.enableAccessibility(forPID: pid)
            }
            Task { [weak self] in
                let selection = await SelectionGrabber.grab()
                guard let self else { return }
                self.grabbingSelection = false
                guard self.state.phase == .idle else { return }
                self.askSelection = selection
                self.startRecording(mode: .ask)
            }
        case .recording:
            guard mode == .ask else { return } // 口述錄音中，直接問快捷鍵不作用
            stopAndProcess()
        case .processing:
            break
        }
    }

    /// Esc：回答卡片顯示時關閉卡片，其他時候取消錄音或處理。
    private func escape() {
        if answerVisible {
            closeAnswer()
        } else {
            cancel()
        }
    }

    /// 取消錄音或處理。口述時顯示「轉錄已取消 ［撤銷］」；直接問不提供撤銷。
    func cancel() {
        if mode == .ask {
            cancelAsk()
            return
        }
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
        mode = undo.mode
        askSelection = undo.selection
        if undo.mode == .ask {
            processAsk(undo.audio)
        } else {
            process(undo.audio)
        }
    }

    /// 顯示錯誤，並留著錄音讓使用者按按鈕重新處理。
    private func offerRetry(_ message: String, button: String = "重試", undo: PendingUndo) {
        state.lastError = message
        pendingUndo = undo
        overlay.showToast(.retry(message, button: button), duration: 8)
    }

    /// 麥克風打不開（例如找不到麥克風）：回到 idle，顯示原因。
    private func recordingFailedToStart(_ error: Error) {
        guard state.phase == .recording else { return }
        maxDurationTask?.cancel()
        maxDurationTask = nil
        finishSession()
        mode = .dictation
        askSelection = nil
        overlay.showToast(.error(error.localizedDescription), duration: 4)
    }

    /// 錄音途中麥克風斷線：已經錄到的部分留著，讓使用者決定要不要轉錄。
    private func recordingInterrupted(_ audio: AudioPayload) {
        guard state.phase == .recording else { return }
        maxDurationTask?.cancel()
        maxDurationTask = nil
        finishSession()
        let message = "錄音中斷了（麥克風可能被拔除）。"
        if audio.duration >= minimumDuration {
            let selection = mode == .ask ? askSelection : nil
            offerRetry(message, button: "轉錄已錄到的部分", undo: PendingUndo(audio: audio, target: targetApp, mode: mode, selection: selection))
        } else {
            overlay.showToast(.error(message), duration: 4)
        }
    }

    private func startRecording(mode: Mode) {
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
        if mode == .dictation { askSelection = nil }

        // 馬上回來：麥克風在背景打開，打不開時呼叫 recordingFailedToStart
        recorder.start(deviceUID: state.settings.microphoneDeviceUID)

        self.mode = mode
        state.phase = .recording
        watchdog.start()
        hotkey.escapeEnabled = true
        playSound("Tink")
        if state.settings.muteWhileDictating { muteAfterStartSound() }
        overlay.model.askSelection = mode == .ask ? askSelection : nil
        overlay.show(mode == .ask ? .asking : .listening)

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
        // 每一步花的時間寫進記錄檔，找「結束錄音時卡一下」用
        var timer = StageTimer()
        maxDurationTask?.cancel()
        maxDurationTask = nil
        let audio = recorder.stop()
        timer.mark("停止錄音")
        playSound("Pop")
        timer.mark("音效")
        unmute()
        timer.mark("取消靜音")

        guard let audio, audio.duration >= minimumDuration else {
            finishSession()
            overlay.hide()
            timer.mark("收起膠囊")
            AppLog.info(timer.summary("結束錄音計時"))
            return
        }
        if mode == .ask {
            processAsk(audio)
        } else {
            process(audio)
        }
        timer.mark("切換成處理中")
        AppLog.info(timer.summary("結束錄音計時", details: [String(format: "錄音 %.1f 秒", audio.duration)]))
    }

    /// 轉寫 →（簡轉繁）→（潤飾）→ 插入。
    private func process(_ audio: AudioPayload) {
        let settings = state.settings
        let target = targetApp
        currentAudio = audio
        state.phase = .processing
        hotkey.escapeEnabled = true
        overlay.model.thinkingStage = .transcribing
        overlay.show(.thinking)

        // 字典詞彙只在潤飾時送給文字模型
        let dictionary = settings.llmSendDictionary ? state.dictionary : []
        let keptTerms = state.dictionary.map(\.term)
        let request = TranscriptionRequest(audio: audio, language: settings.language)
        let stt = Self.makeSTT(settings)

        processingTask = Task { [weak self] in
            // 各階段花的時間，最後寫進記錄檔
            var timer = StageTimer()
            do {
                var text = try await stt.transcribe(request).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !Task.isCancelled else { return }
                timer.mark("轉文字")
                var conversionError: String?
                if settings.shouldConvertToTraditional, !text.isEmpty {
                    let result = await Self.toTraditional(text, keeping: keptTerms)
                    guard !Task.isCancelled else { return }
                    text = result.text
                    conversionError = result.error
                    timer.mark("簡轉繁")
                }
                var polishError: String?
                if !text.isEmpty {
                    self?.overlay.model.thinkingStage = .polishing
                    let polished = try await Self.polish(text, settings: settings, dictionary: dictionary)
                    guard !Task.isCancelled else { return }
                    polishError = polished.error
                    if polished.error == nil {
                        text = polished.text
                        // 模型可能回簡體字，整理後的文字再依設定轉一次。
                        if settings.shouldConvertToTraditional {
                            let result = await Self.toTraditional(text, keeping: keptTerms)
                            guard !Task.isCancelled else { return }
                            text = result.text
                            conversionError = conversionError ?? result.error
                        }
                    }
                    timer.mark(polishError == nil ? "潤飾" : "潤飾（失敗，改用原文）")
                }
                self?.finish(
                    text: text,
                    audio: audio,
                    target: target,
                    settings: settings,
                    timer: timer,
                    conversionError: conversionError,
                    polishError: polishError
                )
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                Self.logTimings(timer, title: "口述計時", audio: audio, note: "轉文字失敗：\(error.localizedDescription)")
                self?.finishSession()
                self?.offerRetry(error.localizedDescription, undo: PendingUndo(audio: audio, target: target))
            }
        }
    }

    /// 把各階段花的時間寫進記錄檔，例如「口述計時：錄音 3.2 秒、音訊 100 KB｜轉文字 820 ms｜…｜總共 2100 ms」。
    nonisolated private static func logTimings(_ timer: StageTimer, title: String, audio: AudioPayload, note: String? = nil) {
        var line = timer.summary(title, details: StageTimer.recordingDetails(duration: audio.duration, bytes: audio.wavData.count))
        if let note { line += "｜" + note }
        AppLog.info(line)
    }

    private func finish(
        text: String,
        audio: AudioPayload,
        target: FrontmostApp,
        settings: AppSettings,
        timer: StageTimer,
        conversionError: String? = nil,
        polishError: String? = nil
    ) {
        var timer = timer
        finishSession()
        if let polishError {
            state.lastError = polishError
        }

        guard !text.isEmpty else {
            Self.logTimings(timer, title: "口述計時", audio: audio, note: "沒有偵測到語音")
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
        let focus = FocusInspector.inspectFocusedElement()
        timer.mark("檢查輸入框")
        if focus == .notEditable {
            Self.logTimings(timer, title: "口述計時", audio: audio, note: "沒有輸入框，改成複製")
            overlay.showToast(.copyFallback(text), duration: 10)
            return
        }

        inserter.insert(text, restoreClipboard: settings.restoreClipboard) { [timer] in
            var timer = timer
            timer.mark("貼上")
            Self.logTimings(timer, title: "口述計時", audio: audio)
        }
        if let conversionError {
            // 文字已經照原文插入，這裡只是讓使用者知道沒有轉成繁體。
            state.lastError = conversionError
            overlay.showToast(.error("沒有轉成繁體：\(conversionError)"), duration: 5)
        } else if polishError != nil {
            // 文字已經照轉寫原文插入，讓使用者知道沒有潤飾到。
            overlay.showToast(.info("潤飾失敗，已插入原文"), duration: 3)
        } else {
            overlay.hide(animated: true)
        }
    }

    /// 簡轉繁在背景執行，`terms`（字典詞彙）照原樣保留。失敗時照樣使用原本的文字（不要讓使用者的內容消失），並回傳錯誤訊息讓畫面提示。
    nonisolated private static func toTraditional(_ text: String, keeping terms: [String]) async -> (text: String, error: String?) {
        await Task.detached(priority: .userInitiated) { () -> (text: String, error: String?) in
            do {
                let converted = try ChineseConverter.simplifiedToTaiwan().convert(text, keeping: terms)
                return (text: converted, error: nil)
            } catch {
                AppLog.error("簡轉繁失敗，改用原本的文字：\(error.localizedDescription)")
                return (text: text, error: error.localizedDescription)
            }
        }.value
    }

    /// 口述後潤飾：把轉寫文字交給文字模型整理。
    /// 失敗、逾時或回應是空的時候回傳原文和錯誤訊息（不要讓使用者說的話消失）；使用者取消時丟出 `CancellationError`。
    nonisolated static func polish(
        _ text: String,
        settings: AppSettings,
        dictionary: [DictionaryTerm]
    ) async throws -> (text: String, error: String?) {
        guard !text.isEmpty else { return (text, nil) }
        let llm = makeLLM(settings)
        let request = ChatRequest(
            systemPrompt: PolishPrompt.system(base: settings.effectivePolishSystemPrompt, terms: dictionary),
            userMessage: PolishPrompt.userMessage(text)
        )
        let timeout = polishTimeout
        do {
            let response = try await withThrowingTaskGroup(of: String.self) { group in
                group.addTask { try await llm.complete(request) }
                group.addTask {
                    try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                    throw LLMError.timedOut(seconds: Int(timeout))
                }
                defer { group.cancelAll() }
                guard let first = try await group.next() else { throw LLMError.emptyResponse }
                return first
            }
            guard let cleaned = PolishPrompt.clean(response) else {
                AppLog.error("潤飾的回應是空的，改用原文")
                return (text, LLMError.emptyResponse.localizedDescription)
            }
            return (cleaned, nil)
        } catch {
            if Task.isCancelled { throw CancellationError() }
            AppLog.error("潤飾失敗，改用原文：\(error.localizedDescription)")
            return (text, error.localizedDescription)
        }
    }

    // MARK: - 直接問

    /// 轉寫 →（簡轉繁）→ 問題送給文字模型 → 回答逐字顯示在卡片上。
    private func processAsk(_ audio: AudioPayload) {
        let settings = state.settings
        let target = targetApp
        currentAudio = audio
        state.phase = .processing
        hotkey.escapeEnabled = true
        overlay.model.thinkingStage = .transcribing
        overlay.show(.thinking)

        let request = TranscriptionRequest(audio: audio, language: settings.language)
        let stt = Self.makeSTT(settings)
        let llm = Self.makeLLM(settings)
        let keptTerms = state.dictionary.map(\.term)

        let task = Task { [weak self] in
            var question = ""
            // 各階段花的時間，最後寫進記錄檔
            var timer = StageTimer()
            do {
                question = try await stt.transcribe(request).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !Task.isCancelled else { return }
                timer.mark("轉文字")
                if settings.shouldConvertToTraditional, !question.isEmpty {
                    question = await Self.toTraditional(question, keeping: keptTerms).text
                    guard !Task.isCancelled else { return }
                    timer.mark("簡轉繁")
                }
                guard let self else { return }
                guard !question.isEmpty else {
                    self.finishSession()
                    self.overlay.showToast(.error("沒有偵測到語音"), duration: 3)
                    return
                }
                let selection = self.askSelection
                self.showAnswerCard(question: question, selection: selection)

                let chat = ChatRequest(
                    systemPrompt: settings.effectiveAskSystemPrompt,
                    userMessage: AskPrompt.userMessage(question: question, selection: selection)
                )
                var raw = ""
                for try await piece in llm.stream(chat) {
                    guard !Task.isCancelled else { return }
                    if raw.isEmpty { timer.mark("等回答的第一個字") }
                    raw += piece
                    let partial = ReasoningText.strip(raw)
                    guard !partial.isEmpty else { continue } // 模型還在思考，卡片維持等待的樣子
                    // 每次都把整段累積的文字轉一次：分段轉換可能在詞的中間斷開。
                    let shown = settings.shouldConvertToTraditional ? await Self.toTraditional(partial, keeping: keptTerms).text : partial
                    guard !Task.isCancelled else { return }
                    self.updateAnswer(shown)
                }
                guard !Task.isCancelled else { return }
                let cleaned = ReasoningText.strip(raw).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cleaned.isEmpty else { throw LLMError.emptyResponse }
                let answer = settings.shouldConvertToTraditional ? await Self.toTraditional(cleaned, keeping: keptTerms).text : cleaned
                guard !Task.isCancelled else { return }
                timer.mark("其餘的回答")
                Self.logTimings(timer, title: "直接問計時", audio: audio)
                self.completeAnswer(answer, question: question, audio: audio, target: target)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, let self else { return }
                Self.logTimings(timer, title: "直接問計時", audio: audio, note: "失敗：\(error.localizedDescription)")
                self.failAsk(error, audio: audio, target: target)
            }
        }
        askTask = task
        processingTask = task
    }

    /// 轉寫完成：回到 idle（可以再錄音），顯示回答卡片，等回答串流進來。
    private func showAnswerCard(question: String, selection: String?) {
        finishSession()
        answerVisible = true
        hotkey.escapeEnabled = true
        let model = overlay.model
        model.askQuestion = question
        model.askSelection = selection
        model.askAnswer = ""
        model.askError = nil
        model.askStreaming = true
        overlay.show(.answer)
    }

    private func updateAnswer(_ text: String) {
        guard answerVisible else { return }
        overlay.model.askAnswer = text
        overlay.relayout()
    }

    private func completeAnswer(_ answer: String, question: String, audio: AudioPayload, target: FrontmostApp) {
        askTask = nil
        guard answerVisible else { return }
        overlay.model.askAnswer = answer
        overlay.model.askStreaming = false
        overlay.relayout()
        state.addHistory(HistoryEntry(
            text: question,
            duration: audio.duration,
            appName: target.name,
            appBundleID: target.bundleID,
            kind: .ask,
            answer: answer
        ))
    }

    private func failAsk(_ error: Error, audio: AudioPayload, target: FrontmostApp) {
        askTask = nil
        let message = error.localizedDescription
        guard answerVisible else {
            // 轉寫就失敗了：還沒有卡片，用一般的錯誤提示，錄音留著可以重試。
            finishSession()
            offerRetry(message, undo: PendingUndo(audio: audio, target: target, mode: .ask, selection: askSelection))
            return
        }
        state.lastError = message
        overlay.model.askStreaming = false
        overlay.model.askError = message
        overlay.relayout()
    }

    /// 直接問在錄音或轉寫中被取消：不保留錄音，不提供撤銷。
    private func cancelAsk() {
        switch state.phase {
        case .idle:
            return
        case .recording:
            _ = recorder.stop()
        case .processing:
            break
        }
        askTask?.cancel()
        askTask = nil
        processingTask?.cancel()
        maxDurationTask?.cancel()
        finishSession()
        mode = .dictation
        askSelection = nil
        playSound("Pop")
        overlay.hide()
    }

    /// 關閉回答卡片；回答還在串流時停止請求。
    private func closeAnswer() {
        askTask?.cancel()
        askTask = nil
        answerVisible = false
        askSelection = nil
        mode = .dictation
        overlay.model.askStreaming = false
        if state.phase == .idle { hotkey.escapeEnabled = false }
        overlay.hide()
    }

    /// 錄音中按「已附上選取內容」的 ✕：這次不附上選取內容。
    private func detachSelection() {
        askSelection = nil
        overlay.model.askSelection = nil
        overlay.relayout()
    }

    /// 複製回答；出錯時複製問題，讓使用者可以拿去別的地方問。
    private func copyAnswer() {
        let model = overlay.model
        let text = model.askError == nil ? model.askAnswer : model.askQuestion
        guard !text.isEmpty else { return }
        inserter.copy(text)
    }

    /// 回到 idle，清掉這次聽寫的暫存狀態。
    private func finishSession() {
        watchdog.stop()
        processingTask = nil
        currentAudio = nil
        hotkey.escapeEnabled = false
        unmute()
        state.phase = .idle
    }

    /// 等開始音效播完再靜音，不然會連音效一起消掉。
    private func muteAfterStartSound() {
        muteTask?.cancel()
        guard state.settings.interactionSounds else {
            muter.mute()
            return
        }
        muteTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard !Task.isCancelled, let self, self.state.phase == .recording else { return }
            self.muter.mute()
        }
    }

    private func unmute() {
        muteTask?.cancel()
        muteTask = nil
        muter.restore()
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

    nonisolated static func makeLLM(_ settings: AppSettings) -> LLMProvider {
        let model = settings.llmModel.trimmingCharacters(in: .whitespacesAndNewlines)
        return ChatCompletionsProvider(
            endpoint: settings.llmEndpoint,
            model: model.isEmpty ? AppSettings.defaultLLMModel : model,
            apiKey: settings.llmAPIKey
        )
    }

    static func makeSTT(_ settings: AppSettings) -> STTProvider {
        let model = settings.sttModel.trimmingCharacters(in: .whitespacesAndNewlines)
        return TranscribeHTTPProvider(
            endpoint: settings.sttEndpoint,
            model: model.isEmpty ? AppSettings.defaultSTTModel : model,
            apiKey: settings.sttAPIKey
        )
    }
}
