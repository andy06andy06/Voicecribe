using System.Text.Json.Serialization;
using Voicecribe.Core.Hotkeys;

namespace Voicecribe.Core.Models;

/// <summary>一筆聽寫紀錄。只存文字，不存錄音。</summary>
public sealed record HistoryEntry
{
    public Guid Id { get; init; } = Guid.NewGuid();
    public DateTimeOffset Date { get; init; } = DateTimeOffset.Now;
    /// <summary>語音轉文字伺服器回傳、實際插入的文字。</summary>
    public string Text { get; init; } = "";
    /// <summary>錄音長度（秒）。</summary>
    public double Duration { get; init; }
    /// <summary>開始聽寫時前景 App 的顯示名稱（例如「Slack」）。</summary>
    public string? AppName { get; init; }
    /// <summary>前景 App 的行程名稱（例如「slack.exe」），用來判斷使用情境。</summary>
    public string? AppId { get; init; }
}

/// <summary>個人字典裡的一個詞彙（專有名詞、人名、術語）。</summary>
public sealed record DictionaryTerm
{
    public Guid Id { get; init; } = Guid.NewGuid();
    public string Term { get; init; } = "";
    public string? Note { get; init; }
    public DateTimeOffset CreatedAt { get; init; } = DateTimeOffset.Now;
}

/// <summary>JSON 以 camelCase 字串儲存（見 JsonDefaults）。</summary>
public enum TranscriptionLanguage
{
    Auto,
    ZhTw,
    En,
}

public enum AppearanceMode
{
    System,
    Light,
    Dark,
}

public enum HistoryRetention
{
    Forever,
    OneYear,
    ThirtyDays,
    SevenDays,
}

public static class EnumText
{
    public static string DisplayName(this TranscriptionLanguage value) => value switch
    {
        TranscriptionLanguage.Auto => "自動偵測",
        TranscriptionLanguage.ZhTw => "繁體中文",
        TranscriptionLanguage.En => "English",
        _ => value.ToString(),
    };

    public static string DisplayName(this AppearanceMode value) => value switch
    {
        AppearanceMode.System => "系統",
        AppearanceMode.Light => "淺色",
        AppearanceMode.Dark => "深色",
        _ => value.ToString(),
    };

    public static string DisplayName(this HistoryRetention value) => value switch
    {
        HistoryRetention.Forever => "永遠",
        HistoryRetention.OneYear => "1 年",
        HistoryRetention.ThirtyDays => "30 天",
        HistoryRetention.SevenDays => "7 天",
        _ => value.ToString(),
    };

    /// <summary>保留的最長時間；null 代表永久保留。</summary>
    public static TimeSpan? MaxAge(this HistoryRetention value) => value switch
    {
        HistoryRetention.OneYear => TimeSpan.FromDays(365),
        HistoryRetention.ThirtyDays => TimeSpan.FromDays(30),
        HistoryRetention.SevenDays => TimeSpan.FromDays(7),
        _ => null,
    };
}

/// <summary>
/// App 的所有設定。屬性都有預設值，舊的或缺欄位的設定檔照樣讀得進來。
/// 讀檔後請呼叫 <see cref="Normalized"/>，把不合法的值修正回預設。
/// </summary>
public sealed record AppSettings
{
    // 語音轉文字（Cohere Transcribe，vLLM OpenAI 相容 API）
    public bool SttUseMock { get; init; } = true;
    public string SttEndpoint { get; init; } = "http://localhost:8000";
    public string SttModel { get; init; } = "CohereLabs/cohere-transcribe-03-2026";
    public string SttApiKey { get; init; } = "";
    /// <summary>是否把字典詞彙當作 prompt 傳給語音模型（模型不一定支援）。</summary>
    public bool SttSendDictionaryPrompt { get; init; }
    public TranscriptionLanguage Language { get; init; } = TranscriptionLanguage.Auto;
    /// <summary>把轉錄結果的簡體中文轉成繁體中文（台灣字形）。語言設為 English 時不轉換。</summary>
    public bool ConvertToTraditional { get; init; } = true;

    // 快捷鍵與音訊
    public List<HotkeyCombo> DictationHotkeys { get; init; } = [HotkeyCombo.RightAlt];
    /// <summary>麥克風的 WASAPI 裝置 ID；null 代表系統預設。</summary>
    public string? MicrophoneDeviceId { get; init; }
    public double MaxRecordingSeconds { get; init; } = 300;
    public bool InteractionSounds { get; init; } = true;
    public bool MuteWhileDictating { get; init; }

    // 一般
    public AppearanceMode Appearance { get; init; } = AppearanceMode.System;
    public bool RestoreClipboard { get; init; } = true;
    public bool LaunchAtLogin { get; init; }
    public bool OnboardingCompleted { get; init; }
    public HistoryRetention HistoryRetention { get; init; } = HistoryRetention.Forever;
    /// <summary>用來計算「節省時間」的打字速度（每分鐘字數）。</summary>
    public double TypingWpm { get; init; } = 40;

    /// <summary>主要快捷鍵的顯示文字（例如「Right Alt」）。</summary>
    /// <summary>這次轉錄是否要做簡轉繁。</summary>
    [JsonIgnore]
    public bool ShouldConvertToTraditional => ConvertToTraditional && Language != TranscriptionLanguage.En;

    [JsonIgnore]
    public string PrimaryHotkeyName => DictationHotkeys.FirstOrDefault()?.DisplayName ?? "未設定";

    /// <summary>修正讀檔後可能不合法的值。</summary>
    public AppSettings Normalized()
    {
        var hotkeys = (DictationHotkeys ?? [])
            .Where(h => h is not null && h.IsAcceptable)
            .Distinct()
            .ToList();
        if (hotkeys.Count == 0) hotkeys = [HotkeyCombo.RightAlt];

        return this with
        {
            SttEndpoint = SttEndpoint ?? "",
            SttModel = SttModel ?? "",
            SttApiKey = SttApiKey ?? "",
            DictationHotkeys = hotkeys,
            MaxRecordingSeconds = Math.Clamp(double.IsFinite(MaxRecordingSeconds) ? MaxRecordingSeconds : 300, 30, 900),
            TypingWpm = Math.Clamp(double.IsFinite(TypingWpm) ? TypingWpm : 40, 10, 150),
        };
    }

    // record 的預設 Equals 對 List 只比參考，這裡改成比內容，方便偵測設定有沒有變。
    public bool Equals(AppSettings? other)
    {
        if (other is null) return false;
        if (ReferenceEquals(this, other)) return true;
        return SttUseMock == other.SttUseMock
            && SttEndpoint == other.SttEndpoint
            && SttModel == other.SttModel
            && SttApiKey == other.SttApiKey
            && SttSendDictionaryPrompt == other.SttSendDictionaryPrompt
            && Language == other.Language
            && ConvertToTraditional == other.ConvertToTraditional
            && DictationHotkeys.SequenceEqual(other.DictationHotkeys)
            && MicrophoneDeviceId == other.MicrophoneDeviceId
            && MaxRecordingSeconds.Equals(other.MaxRecordingSeconds)
            && InteractionSounds == other.InteractionSounds
            && MuteWhileDictating == other.MuteWhileDictating
            && Appearance == other.Appearance
            && RestoreClipboard == other.RestoreClipboard
            && LaunchAtLogin == other.LaunchAtLogin
            && OnboardingCompleted == other.OnboardingCompleted
            && HistoryRetention == other.HistoryRetention
            && TypingWpm.Equals(other.TypingWpm);
    }

    public override int GetHashCode() => HashCode.Combine(SttEndpoint, SttModel, Language, DictationHotkeys.Count, Appearance, HistoryRetention);
}
