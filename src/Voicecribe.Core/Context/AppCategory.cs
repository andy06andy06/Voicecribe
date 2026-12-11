namespace Voicecribe.Core.Context;

/// <summary>前景 App 的類別，用在首頁的「使用情境」圓餅圖。</summary>
public enum AppCategory
{
    Email,
    Chat,
    Document,
    Presentation,
    Development,
    AiAssistant,
    Browser,
    Other,
}

public static class AppCategories
{
    public static string DisplayName(this AppCategory category) => category switch
    {
        AppCategory.Email => "電子郵件",
        AppCategory.Chat => "聊天",
        AppCategory.Document => "文件與筆記",
        AppCategory.Presentation => "簡報",
        AppCategory.Development => "開發工具",
        AppCategory.AiAssistant => "AI 助理",
        AppCategory.Browser => "瀏覽器",
        _ => "其他",
    };

    /// <summary>行程名稱（不分大小寫，含 .exe）對應的類別。</summary>
    private static readonly Dictionary<string, AppCategory> ProcessNames = Build(new()
    {
        [AppCategory.Email] = ["outlook.exe", "olk.exe", "thunderbird.exe", "hxoutlook.exe", "mailspring.exe", "spark.exe"],
        [AppCategory.Chat] = ["slack.exe", "discord.exe", "line.exe", "telegram.exe", "whatsapp.exe", "ms-teams.exe", "teams.exe",
                              "zoom.exe", "wechat.exe", "weixin.exe", "signal.exe", "messenger.exe", "skype.exe"],
        [AppCategory.Document] = ["winword.exe", "excel.exe", "onenote.exe", "notepad.exe", "notion.exe", "obsidian.exe",
                                  "wordpad.exe", "notepad++.exe", "evernote.exe", "logseq.exe", "soffice.bin", "wps.exe"],
        [AppCategory.Presentation] = ["powerpnt.exe", "wpp.exe"],
        [AppCategory.Development] = ["code.exe", "code - insiders.exe", "devenv.exe", "cursor.exe", "windsurf.exe", "zed.exe",
                                     "windowsterminal.exe", "wt.exe", "cmd.exe", "powershell.exe", "pwsh.exe", "conhost.exe",
                                     "sublime_text.exe", "rider64.exe", "idea64.exe", "pycharm64.exe", "webstorm64.exe",
                                     "goland64.exe", "clion64.exe", "datagrip64.exe", "phpstorm64.exe", "rubymine64.exe"],
        [AppCategory.AiAssistant] = ["chatgpt.exe", "claude.exe", "perplexity.exe", "copilot.exe"],
        [AppCategory.Browser] = ["chrome.exe", "msedge.exe", "firefox.exe", "brave.exe", "opera.exe", "vivaldi.exe", "arc.exe", "iexplore.exe"],
    });

    private static Dictionary<string, AppCategory> Build(Dictionary<AppCategory, string[]> groups)
    {
        var map = new Dictionary<string, AppCategory>(StringComparer.OrdinalIgnoreCase);
        foreach (var (category, names) in groups)
            foreach (var name in names) map[name] = category;
        return map;
    }

    /// <param name="processName">行程名稱，有沒有 .exe 都可以。</param>
    public static AppCategory ForProcess(string? processName)
    {
        if (string.IsNullOrWhiteSpace(processName)) return AppCategory.Other;
        var name = processName.Trim();
        if (!name.EndsWith(".exe", StringComparison.OrdinalIgnoreCase) && !name.Contains('.'))
            name += ".exe";
        return ProcessNames.TryGetValue(name, out var category) ? category : AppCategory.Other;
    }
}
