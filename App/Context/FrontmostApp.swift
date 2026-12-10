import AppKit

/// 開始聽寫時的前景 App，用來決定潤飾語氣並記錄在歷史紀錄裡。
struct FrontmostApp: Equatable {
    var name: String?
    var bundleID: String?

    @MainActor
    static func current() -> FrontmostApp {
        let app = NSWorkspace.shared.frontmostApplication
        // 如果前景是我們自己（例如在主視窗裡測試），就不當作目標 App。
        if app?.bundleIdentifier == Bundle.main.bundleIdentifier {
            return FrontmostApp(name: nil, bundleID: nil)
        }
        return FrontmostApp(name: app?.localizedName, bundleID: app?.bundleIdentifier)
    }
}
