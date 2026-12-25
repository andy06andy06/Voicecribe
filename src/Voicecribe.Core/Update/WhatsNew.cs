namespace Voicecribe.Core.Update;

/// <summary>
/// 更新後第一次打開 App 時顯示的「更新內容」。每一條是短標題加一句說明，只寫使用者用得到的改變。
/// 發佈新版時，在 <see cref="Releases"/> 最前面加上這一版（只放 Windows 版有的內容）。
/// </summary>
public static class WhatsNew
{
    public sealed record Item(string Title, string Detail);

    public sealed record Release(Version Version, IReadOnlyList<Item> Items);

    /// <summary>新的在前面。</summary>
    public static readonly IReadOnlyList<Release> Releases =
    [
        new(new Version(1, 1, 3),
        [
            new("失敗也不怕", "直接問轉文字失敗或麥克風斷線時保留錄音，可以重試。"),
            new("快捷鍵更可靠", "鎖定電腦或 UAC 視窗之後，快捷鍵照樣能用。"),
            new("更省電", "首頁動畫每秒少畫很多次，視窗在背景時會停住。"),
        ]),
        new(new Version(1, 1, 2),
        [
            new("聖誕小裝飾", "12/20 到 12/26，首頁和開場動畫換上節日的樣子。"),
            new("看得到進度", "處理時膠囊會顯示「轉文字中」或「整理中」。"),
            new("開得更快", "改成預先編譯，啟動更快；開始功能表也找得到。"),
        ]),
        new(new Version(1, 1, 1),
        [
            new("回到原本外觀", "口述膠囊和更新卡片改回原本的底色。"),
        ]),
        new(new Version(1, 1, 0),
        [
            new("膠囊和 Mac 一致", "口述時的膠囊改成和 Mac 版相同的設計。"),
        ]),
        new(new Version(1, 0, 10),
        [
            new("更新由你決定", "新版下載好後，在主視窗右下角按「立即更新」才安裝。"),
            new("上手更快", "第一次打開只要允許麥克風，就能直接前往服務設定。"),
        ]),
        new(new Version(1, 0, 9),
        [
            new("更新內容", "更新後第一次打開，會列出這段期間的新功能。"),
        ]),
        new(new Version(1, 0, 8),
        [
            new("立即更新更可靠", "口述中按下「立即更新」，會在結束後馬上安裝。"),
        ]),
        new(new Version(1, 0, 7),
        [
            new("錯字直接改", "潤飾時同音錯字直接改正，不另外加註。"),
            new("名字不再被轉錯", "字典裡的詞不會被簡轉繁改掉，例如「范」不會變「範」。"),
            new("首頁更簡潔", "主卡片只留功能名稱和快捷鍵。"),
        ]),
        new(new Version(1, 0, 6),
        [
            new("字典語意", "詞彙可以補上意思，自創詞和團隊用語更容易改對。"),
            new("字典更聰明", "只有發音相近、上下文說得通時，才換成字典裡的詞。"),
            new("回答視窗不再跳動", "「直接問」的回答變長時，視窗位置和大小不變。"),
        ]),
        new(new Version(1, 0, 5),
        [
            new("兩組快捷鍵", "首頁同時顯示「口述」和「直接問」的快捷鍵。"),
            new("更寬的主視窗", "預設大小和 Mac 版一致，介面不再擁擠。"),
            new("更新失敗自動重試", "沒網路等原因失敗時，1 小時後再試。"),
        ]),
        new(new Version(1, 0, 4),
        [
            new("從清單選模型", "設定裡可以直接從伺服器的模型清單挑選、搜尋。"),
        ]),
        new(new Version(1, 0, 3),
        [
            new("開場動畫", "打開主視窗時播放一小段音波動畫。"),
        ]),
        new(new Version(1, 0, 1),
        [
            new("自動更新", "有新版時自動下載，沒在口述時安裝並重新開啟。"),
        ]),
    ];

    /// <summary>
    /// 從 <paramref name="lastSeen"/> 更新到 <paramref name="current"/> 時要顯示的版本（新的在前）。
    /// 還沒記錄過版本時：新安裝的使用者不顯示，用過舊版的使用者只顯示目前這一版。版本沒變或降版時不顯示。
    /// </summary>
    public static IReadOnlyList<Release> ReleasesFor(string? lastSeen, Version current, bool isExistingUser)
    {
        current = UpdateCheck.Normalize(current);
        if (lastSeen is null)
            return isExistingUser ? Releases.Where(r => r.Version == current).ToList() : [];
        if (!UpdateCheck.TryParseVersion(lastSeen, out var previous) || previous >= current) return [];
        return Releases.Where(r => r.Version > previous && r.Version <= current).ToList();
    }
}
