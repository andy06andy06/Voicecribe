using static Voicecribe.App.Native.NativeMethods;

namespace Voicecribe.App.Hotkeys;

/// <summary>把 virtual-key 轉成顯示用的名稱。</summary>
public static class KeyNames
{
    private static readonly HashSet<int> ExtendedKeys =
        [0x21, 0x22, 0x23, 0x24, 0x25, 0x26, 0x27, 0x28, 0x2D, 0x2E, 0x6F, 0x90, 0x2C];

    public static string For(int vk)
    {
        if (vk is >= 0x41 and <= 0x5A || vk is >= 0x30 and <= 0x39) return ((char)vk).ToString();
        if (vk is >= 0x70 and <= 0x87) return $"F{vk - 0x6F}";
        string? special = vk switch
        {
            0x08 => "Backspace",
            0x09 => "Tab",
            0x0D => "Enter",
            0x13 => "Pause",
            0x14 => "Caps Lock",
            0x1B => "Esc",
            0x20 => "Space",
            0x21 => "Page Up",
            0x22 => "Page Down",
            0x23 => "End",
            0x24 => "Home",
            0x25 => "←",
            0x26 => "↑",
            0x27 => "→",
            0x28 => "↓",
            0x2C => "Print Screen",
            0x2D => "Insert",
            0x2E => "Delete",
            0x5D => "Menu",
            0x91 => "Scroll Lock",
            >= 0x60 and <= 0x69 => $"Num {vk - 0x60}",
            _ => null,
        };
        if (special is not null) return special;

        try
        {
            uint scan = MapVirtualKey((uint)vk, 0);
            if (scan != 0)
            {
                int lParam = (int)(scan << 16);
                if (ExtendedKeys.Contains(vk)) lParam |= 1 << 24;
                var buffer = new char[64];
                int length = GetKeyNameText(lParam, buffer, buffer.Length);
                if (length > 0) return new string(buffer, 0, length);
            }
        }
        catch
        {
        }
        return $"Key 0x{vk:X2}";
    }
}
