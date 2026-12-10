import Carbon.HIToolbox
import CoreGraphics
import Foundation
import VoicecribeCore

/// 用 CGEventTap 監聽全域按鍵。
///
/// - 「單獨按一下」觸發鍵（按下再放開，中間沒有按其他鍵）會呼叫 `onTrigger`。
///   Fn+F1、Fn+方向鍵這類組合鍵不會觸發。
/// - `escapeEnabled` 為 true 時，按 Esc 會呼叫 `onEscape`，並把這個 Esc 吃掉，不傳給前景 App。
///
/// 需要「輔助使用」權限。tap 掛在主執行緒的 run loop 上，所以回呼都在主執行緒執行。
final class HotkeyMonitor {
    var hotkey: HotkeyChoice = .fn {
        didSet { resetPressState() }
    }
    var escapeEnabled = false
    var onTrigger: () -> Void = {}
    var onEscape: () -> Void = {}

    /// 按住超過這個秒數就不算「按一下」（避免長按 Fn 叫出其他系統功能時誤觸）。
    var maxTapDuration: TimeInterval = 1.0

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    private var isKeyDown = false
    private var otherKeyUsed = false
    private var keyDownTime = Date.distantPast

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
            (1 << CGEventType.keyDown.rawValue)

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
        resetPressState()
    }

    private func resetPressState() {
        isKeyDown = false
        otherKeyUsed = false
    }

    /// 回傳 true 代表要吃掉這個事件。
    private func handle(type: CGEventType, event: CGEvent) -> Bool {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            // 系統覺得我們太慢或使用者輸入時停用了 tap，重新啟用。
            if let tap = eventTap { CGEvent.tapEnable(tap: tap, enable: true) }
            resetPressState()
            return false

        case .keyDown:
            if isKeyDown { otherKeyUsed = true }
            let keyCode = Int(event.getIntegerValueField(.keyboardEventKeycode))
            if escapeEnabled && keyCode == kVK_Escape {
                onEscape()
                return true
            }
            return false

        case .flagsChanged:
            let keyCode = Int(event.getIntegerValueField(.keyboardEventKeycode))
            let target = Self.keyInfo(for: hotkey)
            guard keyCode == target.keyCode else {
                // 觸發鍵按住時又按了其他修飾鍵（例如 Fn+Shift），就不算單獨按一下。
                if isKeyDown { otherKeyUsed = true }
                return false
            }
            let pressed = event.flags.contains(target.flag)
            if pressed && !isKeyDown {
                isKeyDown = true
                otherKeyUsed = false
                keyDownTime = Date()
            } else if !pressed && isKeyDown {
                isKeyDown = false
                let held = Date().timeIntervalSince(keyDownTime)
                if !otherKeyUsed && held <= maxTapDuration {
                    onTrigger()
                }
            }
            return false

        default:
            return false
        }
    }

    static func keyInfo(for hotkey: HotkeyChoice) -> (keyCode: Int, flag: CGEventFlags) {
        switch hotkey {
        case .fn: return (kVK_Function, .maskSecondaryFn)
        case .rightOption: return (kVK_RightOption, .maskAlternate)
        case .rightCommand: return (kVK_RightCommand, .maskCommand)
        }
    }
}
