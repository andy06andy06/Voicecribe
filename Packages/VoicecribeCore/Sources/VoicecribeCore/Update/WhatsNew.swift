import Foundation

/// 更新後第一次打開 App 時顯示的「更新內容」。每一條是短標題加一句說明，只寫使用者用得到的改變。
/// 發佈新版時，在 `releases` 最前面加上這一版（只放 macOS 版有的內容）。
public enum WhatsNew {
    public struct Item: Equatable, Sendable {
        public let title: String
        public let detail: String

        public init(_ title: String, _ detail: String) {
            self.title = title
            self.detail = detail
        }
    }

    public struct Release: Equatable, Sendable, Identifiable {
        public let version: AppVersion
        public let items: [Item]
        public var id: String { version.description }

        public init(_ version: AppVersion, _ items: [Item]) {
            self.version = version
            self.items = items
        }
    }

    /// 新的在前面。
    public static let releases: [Release] = [
        Release(AppVersion(1, 1, 4), [
            Item("藍牙耳機更順", "用 AirPods 錄音時，結束錄音不再卡一下。"),
        ]),
        Release(AppVersion(1, 1, 3), [
            Item("失敗也不怕", "轉文字失敗或麥克風斷線時保留錄音，可以重試。"),
            Item("打字更順", "快捷鍵改在獨立執行緒判斷，App 忙時也不拖慢打字。"),
            Item("更省電", "主視窗在背景時，首頁的動畫會停住。"),
        ]),
        Release(AppVersion(1, 1, 2), [
            Item("聖誕小裝飾", "12/20 到 12/26，首頁和開場動畫換上節日的樣子。"),
            Item("看得到進度", "處理時膠囊會顯示「轉文字中」或「整理中」。"),
            Item("⌘, 打開設定", "選單列也補齊了 Mac App 的標準項目。"),
        ]),
        Release(AppVersion(1, 1, 1), [
            Item("回到原本外觀", "口述膠囊和更新卡片改回原本的設計。"),
        ]),
        Release(AppVersion(1, 0, 10), [
            Item("更新由你決定", "新版下載好後，在主視窗右下角按「立即更新」才安裝。"),
            Item("上手更快", "第一次打開只要允許權限，就能直接前往服務設定。"),
        ]),
        Release(AppVersion(1, 0, 9), [
            Item("更新內容", "更新後第一次打開，會列出這段期間的新功能。"),
            Item("更新不打擾", "權限都還在時，更新後不再跳出提示。"),
        ]),
        Release(AppVersion(1, 0, 8), [
            Item("立即更新更可靠", "按下就安裝並重新開啟；口述中按下會在結束後安裝。"),
        ]),
        Release(AppVersion(1, 0, 7), [
            Item("更新免重新授權", "之後的更新不用再允許麥克風和「輔助使用」。"),
            Item("錯字直接改", "潤飾時同音錯字直接改正，不另外加註。"),
            Item("名字不再被轉錯", "字典裡的詞不會被簡轉繁改掉，例如「范」不會變「範」。"),
            Item("首頁更簡潔", "主卡片只留功能名稱和快捷鍵。"),
        ]),
        Release(AppVersion(1, 0, 6), [
            Item("字典語意", "詞彙可以補上意思，自創詞和團隊用語更容易改對。"),
            Item("字典更聰明", "只有發音相近、上下文說得通時，才換成字典裡的詞。"),
        ]),
        Release(AppVersion(1, 0, 5), [
            Item("兩組快捷鍵", "首頁同時顯示「口述」和「直接問」的快捷鍵。"),
            Item("更新失敗自動重試", "沒網路等原因失敗時，1 小時後再試。"),
        ]),
        Release(AppVersion(1, 0, 4), [
            Item("從清單選模型", "設定裡可以直接從伺服器的模型清單挑選、搜尋。"),
        ]),
        Release(AppVersion(1, 0, 3), [
            Item("開場動畫", "打開主視窗時播放一小段音波動畫。"),
        ]),
        Release(AppVersion(1, 0, 2), [
            Item("自動更新", "有新版時自動下載，沒在口述時安裝並重新開啟。"),
        ]),
    ]

    /// 從 `lastSeen` 更新到 `current` 時要顯示的版本（新的在前）。
    /// - 還沒記錄過版本（`lastSeen` 是 nil）：新安裝的使用者不顯示；用過舊版的使用者只顯示目前這一版。
    /// - 版本沒變或降版：不顯示。
    public static func releases(lastSeen: String?, current: AppVersion, isExistingUser: Bool) -> [Release] {
        guard let lastSeen else {
            guard isExistingUser else { return [] }
            return releases.filter { $0.version == current }
        }
        guard let previous = AppVersion(lastSeen), previous < current else { return [] }
        return releases.filter { $0.version > previous && $0.version <= current }
    }
}
