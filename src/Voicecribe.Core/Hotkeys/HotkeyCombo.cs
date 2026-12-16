using System.Text.Json.Serialization;

namespace Voicecribe.Core.Hotkeys;

/// <summary>可以當快捷鍵的修飾鍵，左右分開。</summary>
public enum ModifierKey
{
    LeftCtrl,
    RightCtrl,
    LeftAlt,
    RightAlt,
    LeftShift,
    RightShift,
    LeftWin,
    RightWin,
}

public static class ModifierKeys
{
    /// <summary>Windows 的虛擬按鍵碼（低階鍵盤 hook 回報的左右分開的值）。</summary>
    public static int VirtualKey(this ModifierKey key) => key switch
    {
        ModifierKey.LeftShift => 0xA0,
        ModifierKey.RightShift => 0xA1,
        ModifierKey.LeftCtrl => 0xA2,
        ModifierKey.RightCtrl => 0xA3,
        ModifierKey.LeftAlt => 0xA4,
        ModifierKey.RightAlt => 0xA5,
        ModifierKey.LeftWin => 0x5B,
        ModifierKey.RightWin => 0x5C,
        _ => 0,
    };

    public static string DisplayName(this ModifierKey key) => key switch
    {
        ModifierKey.LeftCtrl => "Left Ctrl",
        ModifierKey.RightCtrl => "Right Ctrl",
        ModifierKey.LeftAlt => "Left Alt",
        ModifierKey.RightAlt => "Right Alt",
        ModifierKey.LeftShift => "Left Shift",
        ModifierKey.RightShift => "Right Shift",
        ModifierKey.LeftWin => "Left Win",
        ModifierKey.RightWin => "Right Win",
        _ => key.ToString(),
    };

    /// <summary>Alt 或 Win：單獨放開時 Windows 會打開選單列或開始功能表。</summary>
    public static bool ActivatesMenuOnRelease(this ModifierKey key) =>
        key is ModifierKey.LeftAlt or ModifierKey.RightAlt or ModifierKey.LeftWin or ModifierKey.RightWin;

    /// <summary>由虛擬按鍵碼找出修飾鍵。也接受不分左右的 VK_SHIFT/VK_CONTROL/VK_MENU（當作左邊）。</summary>
    public static ModifierKey? FromVirtualKey(int vk) => vk switch
    {
        0xA0 or 0x10 => ModifierKey.LeftShift,
        0xA1 => ModifierKey.RightShift,
        0xA2 or 0x11 => ModifierKey.LeftCtrl,
        0xA3 => ModifierKey.RightCtrl,
        0xA4 or 0x12 => ModifierKey.LeftAlt,
        0xA5 => ModifierKey.RightAlt,
        0x5B => ModifierKey.LeftWin,
        0x5C => ModifierKey.RightWin,
        _ => null,
    };

    internal static int SortOrder(this ModifierKey key) => key switch
    {
        ModifierKey.LeftCtrl => 0,
        ModifierKey.RightCtrl => 1,
        ModifierKey.LeftWin => 2,
        ModifierKey.RightWin => 3,
        ModifierKey.LeftAlt => 4,
        ModifierKey.RightAlt => 5,
        ModifierKey.LeftShift => 6,
        ModifierKey.RightShift => 7,
        _ => 99,
    };
}

/// <summary>
/// 一組快捷鍵：只有修飾鍵（例如 Right Alt、Ctrl + Win），或修飾鍵加一個一般鍵（例如 Ctrl + Alt + D、F13）。
/// </summary>
public sealed class HotkeyCombo : IEquatable<HotkeyCombo>
{
    private readonly ModifierKey[] _modifiers = [];

    /// <summary>修飾鍵（依固定順序排好、不重複）。</summary>
    public IReadOnlyList<ModifierKey> Modifiers
    {
        get => _modifiers;
        init => _modifiers = (value ?? []).Distinct().OrderBy(m => m.SortOrder()).ToArray();
    }

    /// <summary>一般鍵的虛擬按鍵碼；null 代表只有修飾鍵。</summary>
    public int? KeyCode { get; init; }

    /// <summary>一般鍵的顯示文字（例如「D」「Space」「F13」）。</summary>
    public string? KeyLabel { get; init; }

    public HotkeyCombo() { }

    public HotkeyCombo(IEnumerable<ModifierKey> modifiers, int? keyCode = null, string? keyLabel = null)
    {
        Modifiers = modifiers.ToArray();
        KeyCode = keyCode;
        KeyLabel = keyLabel;
    }

    public static HotkeyCombo RightAlt => new([ModifierKey.RightAlt]);

    /// <summary>直接問的預設快捷鍵：Right Ctrl + Right Alt。</summary>
    public static HotkeyCombo DefaultAsk => new([ModifierKey.RightCtrl, ModifierKey.RightAlt]);

    [JsonIgnore]
    public bool IsModifierOnly => KeyCode is null;

    /// <summary>顯示用的按鍵清單，例如 ["Ctrl", "Win"]。</summary>
    [JsonIgnore]
    public IReadOnlyList<string> Parts
    {
        get
        {
            var parts = Modifiers.Select(m => m.DisplayName()).ToList();
            if (KeyCode is int code) parts.Add(string.IsNullOrWhiteSpace(KeyLabel) ? $"Key {code}" : KeyLabel!);
            return parts;
        }
    }

    [JsonIgnore]
    public string DisplayName => string.Join(" + ", Parts);

    /// <summary>F1–F24 的虛擬按鍵碼；只有這些鍵可以不搭配修飾鍵單獨當快捷鍵。</summary>
    public static bool IsFunctionKey(int vk) => vk is >= 0x70 and <= 0x87;

    /// <summary>
    /// 是否適合當快捷鍵：不能是空的，也不能是沒有修飾鍵的一般字母或數字（會讓那個鍵無法打字）。
    /// Esc 保留給取消，不能單獨使用。
    /// </summary>
    [JsonIgnore]
    public bool IsAcceptable
    {
        get
        {
            if (KeyCode is int code)
            {
                if (code is <= 0 or > 0xFE) return false;
                if (ModifierKeys.FromVirtualKey(code) is not null) return false;
                return Modifiers.Count > 0 || IsFunctionKey(code);
            }
            return Modifiers.Count > 0;
        }
    }

    public bool Equals(HotkeyCombo? other) =>
        other is not null && KeyCode == other.KeyCode && Modifiers.SequenceEqual(other.Modifiers);

    public override bool Equals(object? obj) => Equals(obj as HotkeyCombo);

    public override int GetHashCode()
    {
        var hash = new HashCode();
        foreach (var m in Modifiers) hash.Add(m);
        hash.Add(KeyCode);
        return hash.ToHashCode();
    }

    public override string ToString() => DisplayName;
}
