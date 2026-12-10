import Carbon.HIToolbox
import CoreGraphics
import Foundation
import VoicecribeCore

/// 用 CGEventTap 監聽全域按鍵，交給 `HotkeyMatcher` 判斷是否觸發聽寫。
///
/// - 觸發時呼叫 `onTrigger`；組合含一般鍵時（例如 ⌃⌥D），那個按鍵會被吃掉，不會傳給前景 App。
/// - `escapeEnabled` 為 true 時，按 Esc 會呼叫 `onEscape`，並把這個 Esc 吃掉。
/// - `isPaused` 為 true 時（例如正在設定裡錄製新的快捷鍵），不做任何判斷。
///
/// 需要「輔助使用」權限。tap 掛在主執行緒的 run loop 上，所以回呼都在主執行緒執行。
final class HotkeyMonitor {
    var combos: [HotkeyCombo] {
        get { matcher.combos }
        set {
            matcher.combos = newValue
            matcher.reset()
        }
    }
    var escapeEnabled = false
    var isPaused = false {
        didSet { matcher.reset() }
    }
    var onTrigger: () -> Void = {}
    var onEscape: () -> Void = {}

    private var matcher = HotkeyMatcher(combos: [.fn])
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
        matcher.reset()
    }

    /// 回傳 true 代表要吃掉這個事件。
    private func handle(type: CGEventType, event: CGEvent) -> Bool {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            // 系統覺得我們太慢或使用者輸入時停用了 tap，重新啟用。
            if let tap = eventTap { CGEvent.tapEnable(tap: tap, enable: true) }
            matcher.reset()
            return false
        default:
            break
        }

        guard !isPaused else { return false }

        switch type {
        case .flagsChanged:
            let held = ModifierKey.held(fromFlags: event.flags.rawValue)
            return apply(matcher.handleFlagsChanged(held: held, time: ProcessInfo.processInfo.systemUptime))

        case .keyDown:
            let keyCode = Int(event.getIntegerValueField(.keyboardEventKeycode))
            if escapeEnabled && keyCode == kVK_Escape {
                onEscape()
                return true
            }
            let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
            return apply(matcher.handleKeyDown(keyCode: keyCode, isRepeat: isRepeat))

        case .keyUp:
            let keyCode = Int(event.getIntegerValueField(.keyboardEventKeycode))
            return apply(matcher.handleKeyUp(keyCode: keyCode))

        default:
            return false
        }
    }

    private func apply(_ action: HotkeyMatcher.Action) -> Bool {
        switch action {
        case .none:
            return false
        case .trigger:
            onTrigger()
            return false
        case .triggerAndConsume:
            onTrigger()
            return true
        case .consume:
            return true
        }
    }
}
