import Carbon.HIToolbox
import CoreGraphics
import Foundation
import VoicecribeCore

/// 用 CGEventTap 監聽全域按鍵，交給 `HotkeyMatcher` 判斷是否觸發聽寫。
///
/// - 口述快捷鍵觸發時呼叫 `onTrigger`，直接問快捷鍵觸發時呼叫 `onAskTrigger`；兩組各有一個 matcher，每個事件都交給兩個 matcher。
/// - 組合含一般鍵時（例如 ⌃⌥D），那個按鍵會被吃掉，不會傳給前景 App。
/// - `escapeEnabled` 為 true 時，按 Esc 會呼叫 `onEscape`，並把這個 Esc 吃掉。
/// - `isPaused` 為 true 時（例如正在設定裡錄製新的快捷鍵），不做任何判斷。
///
/// 需要「輔助使用」權限。tap 掛在自己的執行緒（`Voicecribe.HotkeyTap`）的 run loop 上：全系統的每個按鍵都會先經過這裡，
/// 放在主執行緒的話，主執行緒一忙（畫面重畫、處理錄音）就會拖慢所有 App 的打字，太慢時系統還會暫停 tap，漏掉快捷鍵。
/// 判斷用的狀態都由 `lock` 保護；三個回呼一律排到主執行緒執行。屬性與 `start`／`stop` 在主執行緒呼叫。
final class HotkeyMonitor {
    var combos: [HotkeyCombo] {
        get { locked { matcher.combos } }
        set {
            locked {
                matcher.combos = newValue
                matcher.reset(held: held)
            }
        }
    }
    var askCombos: [HotkeyCombo] {
        get { locked { askMatcher.combos } }
        set {
            locked {
                askMatcher.combos = newValue
                askMatcher.reset(held: held)
            }
        }
    }
    var escapeEnabled: Bool {
        get { locked { escapeOn } }
        set { locked { escapeOn = newValue } }
    }
    var isPaused: Bool {
        get { locked { paused } }
        set {
            locked {
                paused = newValue
                resetMatchers()
            }
        }
    }
    /// 以下三個回呼都在主執行緒執行。
    var onTrigger: () -> Void = {}
    var onAskTrigger: () -> Void = {}
    var onEscape: () -> Void = {}

    // MARK: 只在持有 lock 時讀寫（主執行緒和 tap 執行緒都會用到）

    private let lock = NSLock()
    private var matcher = HotkeyMatcher(combos: [.fn])
    private var askMatcher = HotkeyMatcher(combos: AppSettings.defaultAskHotkeys)
    /// 現在按住的修飾鍵。暫停時也會更新，恢復後才知道哪些鍵還沒放開。
    private var held: Set<ModifierKey> = []
    /// 上次修飾鍵改變時，系統累計的滑鼠按下次數。
    private var mouseDowns: UInt32 = 0
    private var escapeOn = false
    private var paused = false
    /// tap 被系統停用時，tap 執行緒要用它重新啟用。
    private var port: CFMachPort?

    // MARK: 只在主執行緒讀寫

    private var tapThread: TapThread?

    var isRunning: Bool { tapThread != nil }

    deinit {
        stop()
    }

    /// 建立 event tap，掛到專用執行緒上。沒有「輔助使用」權限時會回傳 false。
    @discardableResult
    func start() -> Bool {
        if tapThread != nil { return true }

        let mask: CGEventMask =
            (1 << CGEventType.flagsChanged.rawValue) |
            (1 << CGEventType.keyDown.rawValue) |
            (1 << CGEventType.keyUp.rawValue)

        // 在 tap 執行緒上執行
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let monitor = Unmanaged<HotkeyMonitor>.fromOpaque(refcon).takeUnretainedValue()
            if monitor.handle(type: type, event: event) {
                return nil // 吃掉這個事件
            }
            return Unmanaged.passUnretained(event)
        }

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            return false
        }

        locked { port = tap }
        tapThread = TapThread(port: tap)
        return true
    }

    /// 停用 tap，等 tap 執行緒結束（之後不會再有回呼在跑）。
    func stop() {
        tapThread?.stop()
        tapThread = nil
        locked {
            port = nil
            held = []
            resetMatchers()
        }
    }

    // MARK: - tap 執行緒

    /// 一個按鍵事件的判斷結果：要不要吃掉，以及要呼叫哪些回呼。
    private struct Outcome {
        var consume = false
        var dictation = false
        var ask = false
        var escape = false
    }

    /// 回傳 true 代表要吃掉這個事件。在 tap 執行緒上執行。
    private func handle(type: CGEventType, event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            // 系統覺得我們太慢或使用者輸入時停用了 tap，重新啟用。
            // 停用期間的按鍵沒有收到，修飾鍵當作都放開了。
            let tap: CFMachPort? = locked {
                held = []
                resetMatchers()
                return port
            }
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            Self.log(type == .tapDisabledByTimeout ? "系統暫停了快捷鍵監聽（回應太慢），已重新啟用" : "系統暫停了快捷鍵監聽（使用者輸入），已重新啟用")
            return false
        }

        let started = StageTimer.now()
        let outcome = locked { evaluate(type: type, event: event) }
        let spent = StageTimer.now() - started
        if spent > 0.02 {
            Self.log(String(format: "快捷鍵判斷花了 %.0f ms", spent * 1000))
        }
        if outcome.escape || outcome.dictation || outcome.ask {
            let dispatched = StageTimer.now()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                let waited = StageTimer.now() - dispatched
                if waited > 0.05 {
                    AppLog.info(String(format: "快捷鍵排到主執行緒等了 %.0f ms", waited * 1000))
                }
                if outcome.escape { self.onEscape() }
                if outcome.dictation { self.onTrigger() }
                if outcome.ask { self.onAskTrigger() }
            }
        }
        return outcome.consume
    }

    /// 持有 lock 時呼叫。
    private func evaluate(type: CGEventType, event: CGEvent) -> Outcome {
        if type == .flagsChanged {
            held = ModifierKey.held(fromFlags: event.flags.rawValue)
        }
        guard !paused else { return Outcome() }

        switch type {
        case .flagsChanged:
            let time = ProcessInfo.processInfo.systemUptime
            // 按住修飾鍵時點過滑鼠（例如 ⌘ + 點連結），不算單按一下
            let clicks = Self.mouseDownCount()
            if clicks != mouseDowns {
                mouseDowns = clicks
                matcher.noteOtherInput()
                askMatcher.noteOtherInput()
            }
            return Self.combine(
                matcher.handleFlagsChanged(held: held, time: time),
                askMatcher.handleFlagsChanged(held: held, time: time))

        case .keyDown:
            let keyCode = Int(event.getIntegerValueField(.keyboardEventKeycode))
            if escapeOn && keyCode == kVK_Escape {
                return Outcome(consume: true, escape: true)
            }
            let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
            return Self.combine(
                matcher.handleKeyDown(keyCode: keyCode, isRepeat: isRepeat),
                askMatcher.handleKeyDown(keyCode: keyCode, isRepeat: isRepeat))

        case .keyUp:
            let keyCode = Int(event.getIntegerValueField(.keyboardEventKeycode))
            return Self.combine(matcher.handleKeyUp(keyCode: keyCode), askMatcher.handleKeyUp(keyCode: keyCode))

        default:
            return Outcome()
        }
    }

    /// 兩個 matcher 的結果：各自決定要不要觸發；任一個要吃掉事件就吃掉。
    private static func combine(_ dictation: HotkeyMatcher.Action, _ ask: HotkeyMatcher.Action) -> Outcome {
        let d = parts(dictation)
        let a = parts(ask)
        return Outcome(consume: d.consume || a.consume, dictation: d.trigger, ask: a.trigger)
    }

    private static func parts(_ action: HotkeyMatcher.Action) -> (trigger: Bool, consume: Bool) {
        switch action {
        case .none: return (false, false)
        case .trigger: return (true, false)
        case .triggerAndConsume: return (true, true)
        case .consume: return (false, true)
        }
    }

    // MARK: - 共用

    /// 持有 lock 時呼叫。
    private func resetMatchers() {
        matcher.reset(held: held)
        askMatcher.reset(held: held)
    }

    /// 從 tap 執行緒寫記錄檔：交給背景去寫，不拖慢按鍵。
    private static func log(_ message: String) {
        DispatchQueue.global(qos: .utility).async { AppLog.info(message) }
    }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    /// 系統累計的滑鼠按下次數（不用監聽滑鼠事件，也不會拖慢點擊）。
    private static func mouseDownCount() -> UInt32 {
        [CGEventType.leftMouseDown, .rightMouseDown, .otherMouseDown].reduce(0) {
            $0 &+ CGEventSource.counterForEventType(.combinedSessionState, eventType: $1)
        }
    }
}

/// 專用的執行緒：把 tap 掛在它自己的 run loop 上，一直跑到 `stop()`。
private final class TapThread {
    private let port: CFMachPort
    private let source: CFRunLoopSource
    private var runLoop: CFRunLoop?
    private let ready = DispatchSemaphore(value: 0)
    private let finished = DispatchSemaphore(value: 0)

    init(port: CFMachPort) {
        self.port = port
        source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        let thread = Thread { [self] in
            let loop: CFRunLoop = CFRunLoopGetCurrent()
            CFRunLoopAddSource(loop, source, .commonModes)
            runLoop = loop
            CGEvent.tapEnable(tap: port, enable: true)
            ready.signal()
            CFRunLoopRun()
            CFRunLoopRemoveSource(loop, source, .commonModes)
            finished.signal()
        }
        thread.name = "Voicecribe.HotkeyTap"
        // 每個按鍵都要等這裡判斷完才送給前景 App，給最高的優先順序
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
    }

    /// 停用 tap 並結束執行緒；最多等 1 秒讓正在跑的回呼做完。
    func stop() {
        CGEvent.tapEnable(tap: port, enable: false)
        if let runLoop { CFRunLoopStop(runLoop) }
        _ = finished.wait(timeout: .now() + 1)
        CFMachPortInvalidate(port)
    }
}
