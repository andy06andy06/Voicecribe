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
/// 需要「輔助使用」權限。tap 掛在主執行緒的 run loop 上，所以回呼都在主執行緒執行。
final class HotkeyMonitor {
    var combos: [HotkeyCombo] {
        get { matcher.combos }
        set {
            matcher.combos = newValue
            matcher.reset(held: held)
        }
    }
    var askCombos: [HotkeyCombo] {
        get { askMatcher.combos }
        set {
            askMatcher.combos = newValue
            askMatcher.reset(held: held)
        }
    }
    var escapeEnabled = false
    var isPaused = false {
        didSet { resetMatchers() }
    }
    var onTrigger: () -> Void = {}
    var onAskTrigger: () -> Void = {}
    var onEscape: () -> Void = {}

    private var matcher = HotkeyMatcher(combos: [.fn])
    private var askMatcher = HotkeyMatcher(combos: AppSettings.defaultAskHotkeys)
    /// 現在按住的修飾鍵。暫停時也會更新，恢復後才知道哪些鍵還沒放開。
    private var held: Set<ModifierKey> = []
    /// 上次修飾鍵改變時，系統累計的滑鼠按下次數。
    private var mouseDowns: UInt32 = 0
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    var isRunning: Bool { eventTap != nil }

    deinit {
        stop()
    }

    /// 建立 event tap。沒有「輔助使用」權限時會回傳 false。
    @discardableResult
    func start() -> Bool {
        if eventTap != nil { return true }

        let mask: CGEventMask =
            (1 << CGEventType.flagsChanged.rawValue) |
            (1 << CGEventType.keyDown.rawValue) |
            (1 << CGEventType.keyUp.rawValue)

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

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        eventTap = tap
        runLoopSource = source
        return true
    }

    func stop() {
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        eventTap = nil
        runLoopSource = nil
        held = []
        resetMatchers()
    }

    private func resetMatchers() {
        matcher.reset(held: held)
        askMatcher.reset(held: held)
    }

    /// 系統累計的滑鼠按下次數（不用監聽滑鼠事件，也不會拖慢點擊）。
    private static func mouseDownCount() -> UInt32 {
        [CGEventType.leftMouseDown, .rightMouseDown, .otherMouseDown].reduce(0) {
            $0 &+ CGEventSource.counterForEventType(.combinedSessionState, eventType: $1)
        }
    }

    /// 回傳 true 代表要吃掉這個事件。
    private func handle(type: CGEventType, event: CGEvent) -> Bool {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            // 系統覺得我們太慢或使用者輸入時停用了 tap，重新啟用。
            // 停用期間的按鍵沒有收到，修飾鍵當作都放開了。
            if let tap = eventTap { CGEvent.tapEnable(tap: tap, enable: true) }
            held = []
            resetMatchers()
            return false
        case .flagsChanged:
            held = ModifierKey.held(fromFlags: event.flags.rawValue)
        default:
            break
        }

        guard !isPaused else { return false }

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
            let dictation = matcher.handleFlagsChanged(held: held, time: time)
            let ask = askMatcher.handleFlagsChanged(held: held, time: time)
            return apply(dictation, ask)

        case .keyDown:
            let keyCode = Int(event.getIntegerValueField(.keyboardEventKeycode))
            if escapeEnabled && keyCode == kVK_Escape {
                onEscape()
                return true
            }
            let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
            let dictation = matcher.handleKeyDown(keyCode: keyCode, isRepeat: isRepeat)
            let ask = askMatcher.handleKeyDown(keyCode: keyCode, isRepeat: isRepeat)
            return apply(dictation, ask)

        case .keyUp:
            let keyCode = Int(event.getIntegerValueField(.keyboardEventKeycode))
            return apply(matcher.handleKeyUp(keyCode: keyCode), askMatcher.handleKeyUp(keyCode: keyCode))

        default:
            return false
        }
    }

    /// 依兩個 matcher 的結果呼叫各自的回呼；任一個要吃掉事件就吃掉。
    private func apply(_ dictation: HotkeyMatcher.Action, _ ask: HotkeyMatcher.Action) -> Bool {
        let consumeDictation = apply(dictation, trigger: onTrigger)
        let consumeAsk = apply(ask, trigger: onAskTrigger)
        return consumeDictation || consumeAsk
    }

    private func apply(_ action: HotkeyMatcher.Action, trigger: () -> Void) -> Bool {
        switch action {
        case .none:
            return false
        case .trigger:
            trigger()
            return false
        case .triggerAndConsume:
            trigger()
            return true
        case .consume:
            return true
        }
    }
}
