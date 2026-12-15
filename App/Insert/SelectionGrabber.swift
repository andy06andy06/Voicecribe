import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// 剪貼簿的完整快照：保存每個項目的每一種格式（文字、圖片、檔案…），之後原封不動放回去。
struct PasteboardSnapshot {
    private let items: [[NSPasteboard.PasteboardType: Data]]

    static func capture(_ pasteboard: NSPasteboard) -> PasteboardSnapshot {
        let items = (pasteboard.pasteboardItems ?? []).map { item in
            var dict: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) { dict[type] = data }
            }
            return dict
        }
        return PasteboardSnapshot(items: items)
    }

    func restore(to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        guard !items.isEmpty else { return }
        let restored: [NSPasteboardItem] = items.map { dict in
            let item = NSPasteboardItem()
            for (type, data) in dict { item.setData(data, forType: type) }
            return item
        }
        pasteboard.writeObjects(restored)
    }
}

/// 抓取前景 App 目前選取的文字（直接問用）。
///
/// 1. 先用輔助使用 API 讀焦點元件的選取文字。
/// 2. 讀不到時模擬一次 ⌘C，最多等 200ms 看剪貼簿有沒有變；有變就讀文字。不管有沒有抓到，都把剪貼簿還原。
@MainActor
enum SelectionGrabber {
    static func grab() async -> String? {
        if let text = accessibilitySelection() {
            return text
        }
        return await copySelection()
    }

    private static func accessibilitySelection() -> String? {
        let system = AXUIElementCreateSystemWide()
        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
              let focusedRef,
              CFGetTypeID(focusedRef) == AXUIElementGetTypeID() else {
            return nil
        }
        let element = focusedRef as! AXUIElement
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &value) == .success,
              let text = value as? String else {
            return nil
        }
        return nonEmpty(text)
    }

    private static func copySelection() async -> String? {
        let pasteboard = NSPasteboard.general
        let snapshot = PasteboardSnapshot.capture(pasteboard)
        let before = pasteboard.changeCount
        simulateCopy()

        var copied: String?
        for _ in 0..<10 {
            try? await Task.sleep(nanoseconds: 20_000_000)
            if pasteboard.changeCount != before {
                copied = pasteboard.string(forType: .string)
                break
            }
        }
        // 剪貼簿有變才需要還原；沒變代表沒有選取，原本的內容還在。
        if pasteboard.changeCount != before {
            snapshot.restore(to: pasteboard)
        }
        return copied.flatMap(nonEmpty)
    }

    private static func nonEmpty(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// 模擬按下 ⌘C。keyCode 8 是 ANSI 鍵盤上 C 的位置。
    private static func simulateCopy() {
        let source = CGEventSource(stateID: .combinedSessionState)
        let keyCode = CGKeyCode(kVK_ANSI_C)
        let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }
}
