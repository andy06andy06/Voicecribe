import Foundation

/// 前景 App 的類別，用在首頁的「使用情境」圓餅圖。
public enum AppCategory: String, Codable, CaseIterable, Sendable {
    case email
    case chat
    case document
    case presentation
    case development
    case aiAssistant
    case browser
    case other

    public var displayName: String {
        switch self {
        case .email: return "電子郵件"
        case .chat: return "聊天"
        case .document: return "文件與筆記"
        case .presentation: return "簡報"
        case .development: return "開發工具"
        case .aiAssistant: return "AI 助理"
        case .browser: return "瀏覽器"
        case .other: return "其他"
        }
    }

    static let bundleIDs: [AppCategory: Set<String>] = [
        .email: [
            "com.apple.mail",
            "com.microsoft.Outlook",
            "com.readdle.smartemail-Mac",
            "com.superhuman.electron",
            "com.google.Chrome.app.Gmail",
            "it.bloop.airmail2"
        ],
        .chat: [
            "com.tinyspeck.slackmacgap",
            "com.hnc.Discord",
            "jp.naver.line.mac",
            "com.apple.MobileSMS",
            "ru.keepcoder.Telegram",
            "net.whatsapp.WhatsApp",
            "com.facebook.archon",
            "com.tencent.xinWeChat",
            "com.microsoft.teams2",
            "us.zoom.xos"
        ],
        .document: [
            "com.microsoft.Word",
            "com.microsoft.Excel",
            "com.apple.iWork.Pages",
            "com.apple.iWork.Numbers",
            "com.apple.Notes",
            "com.apple.TextEdit",
            "notion.id",
            "md.obsidian",
            "net.shinyfrog.bear",
            "com.microsoft.onenote.mac",
            "com.lukilabs.lukiapp"
        ],
        .presentation: [
            "com.apple.iWork.Keynote",
            "com.microsoft.Powerpoint"
        ],
        .development: [
            "com.microsoft.VSCode",
            "com.apple.dt.Xcode",
            "com.todesktop.230313mzl4w4u92",
            "dev.zed.Zed",
            "com.googlecode.iterm2",
            "com.apple.Terminal",
            "dev.warp.Warp-Stable",
            "com.mitchellh.ghostty",
            "com.exafunction.windsurf"
        ],
        .aiAssistant: [
            "com.openai.chat",
            "com.anthropic.claudefordesktop",
            "ai.perplexity.mac"
        ],
        .browser: [
            "com.apple.Safari",
            "com.google.Chrome",
            "company.thebrowser.Browser",
            "org.mozilla.firefox",
            "com.microsoft.edgemac",
            "com.brave.Browser",
            "com.operasoftware.Opera",
            "com.vivaldi.Vivaldi"
        ]
    ]

    public static func category(forBundleID bundleID: String?) -> AppCategory {
        guard let id = bundleID else { return .other }
        for (category, ids) in bundleIDs where ids.contains(id) {
            return category
        }
        if id.hasPrefix("com.jetbrains.") { return .development }
        return .other
    }
}
