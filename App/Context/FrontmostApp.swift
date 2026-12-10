import AppKit

/// 開始聽寫時的前景 App，記錄在歷史紀錄裡，也用來統計使用情境。
struct FrontmostApp: Equatable {
    var name: String?
    var bundleID: String?
    var pid: pid_t?

    static let none = FrontmostApp(name: nil, bundleID: nil, pid: nil)

    @MainActor
    static func current() -> FrontmostApp {
        guard let app = NSWorkspace.shared.frontmostApplication else { return .none }
        // 如果前景是我們自己（例如在主視窗裡測試），就不記錄 App 名稱，但仍保留 pid 供焦點偵測。
        if app.bundleIdentifier == Bundle.main.bundleIdentifier {
            return FrontmostApp(name: nil, bundleID: nil, pid: app.processIdentifier)
        }
        return FrontmostApp(name: app.localizedName, bundleID: app.bundleIdentifier, pid: app.processIdentifier)
    }
}
