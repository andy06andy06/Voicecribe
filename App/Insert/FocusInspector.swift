import AppKit
import ApplicationServices

/// 判斷目前的鍵盤焦點是不是可以輸入文字的欄位。
///
/// 為了避免誤判（有些 App 不提供完整的輔助使用資訊），只有在「確定」焦點是清單、按鈕這類
/// 不能輸入的元件時才回傳 `.notEditable`；拿不到資訊時回傳 `.unknown`，照常貼上。
enum FocusInspector {
    enum Result: Equatable {
        case editable
        case notEditable
        case unknown
    }

    private static let editableRoles: Set<String> = [
        kAXTextFieldRole as String,
        kAXTextAreaRole as String,
        kAXComboBoxRole as String,
        "AXSearchField"
    ]

    /// 確定不能輸入文字的角色。
    private static let nonEditableRoles: Set<String> = [
        kAXTableRole as String,
        kAXOutlineRole as String,
        kAXListRole as String,
        kAXRowRole as String,
        kAXCellRole as String,
        kAXButtonRole as String,
        kAXCheckBoxRole as String,
        kAXRadioButtonRole as String,
        kAXImageRole as String,
        kAXStaticTextRole as String,
        kAXPopUpButtonRole as String,
        kAXMenuButtonRole as String,
        kAXSliderRole as String,
        kAXTabGroupRole as String,
        kAXScrollAreaRole as String,
        kAXBrowserRole as String,
        "AXLink",
        "AXWebArea"
    ]

    /// 讓 Electron／Chromium App 開放完整的輔助使用資訊（第一次設定後需要一點時間才生效，
    /// 所以在開始錄音時就先呼叫）。
    static func enableAccessibility(forPID pid: pid_t) {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
    }

    static func inspectFocusedElement() -> Result {
        let system = AXUIElementCreateSystemWide()
        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
              let focusedRef,
              CFGetTypeID(focusedRef) == AXUIElementGetTypeID() else {
            return .unknown
        }
        let element = focusedRef as! AXUIElement

        let role = stringAttribute(element, kAXRoleAttribute as String) ?? ""
        if editableRoles.contains(role) { return .editable }
        if isSettable(element, kAXValueAttribute as String) && role != (kAXSliderRole as String) { return .editable }
        if isSettable(element, kAXSelectedTextRangeAttribute as String) { return .editable }

        // 網頁裡的 contenteditable（例如 Gmail、Notion 網頁版）
        var ancestor: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, "AXEditableAncestor" as CFString, &ancestor) == .success, ancestor != nil {
            return .editable
        }

        return nonEditableRoles.contains(role) ? .notEditable : .unknown
    }

    private static func stringAttribute(_ element: AXUIElement, _ name: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value as? String
    }

    private static func isSettable(_ element: AXUIElement, _ name: String) -> Bool {
        var settable: DarwinBoolean = false
        guard AXUIElementIsAttributeSettable(element, name as CFString, &settable) == .success else { return false }
        return settable.boolValue
    }
}
