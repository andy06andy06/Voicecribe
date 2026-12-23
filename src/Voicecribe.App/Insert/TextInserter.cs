using System.IO;
using System.Runtime.InteropServices;
using System.Windows;
using Voicecribe.App.Native;
using static Voicecribe.App.Native.NativeMethods;

namespace Voicecribe.App.Insert;

/// <summary>透過剪貼簿 + Ctrl+V 插入文字，之後還原原本的剪貼簿。必須在 UI（STA）執行緒呼叫。</summary>
public static class TextInserter
{
    private const ushort VK_CONTROL = 0x11;
    private const ushort VK_V = 0x56;
    private static readonly int[] ModifierKeys = [0x10, 0x11, 0x12, 0x5B, 0x5C];

    /// <summary>貼上後等多久再還原剪貼簿（有些 App 讀剪貼簿比較慢）。</summary>
    public static readonly TimeSpan RestoreDelay = TimeSpan.FromMilliseconds(600);

    /// <param name="onPaste">送出 Ctrl+V 之後呼叫（計時用）。</param>
    /// <returns>是否成功送出 Ctrl+V。</returns>
    public static async Task<bool> InsertAsync(string text, bool restoreClipboard, Action? onPaste = null)
    {
        var saved = restoreClipboard ? Snapshot() : null;

        if (!await SetTextAsync(text, excludeFromHistory: true)) return false;
        uint ourSequence = GetClipboardSequenceNumber();

        await WaitForModifiersReleasedAsync(TimeSpan.FromSeconds(1.5));
        bool sent = SendPaste();
        onPaste?.Invoke();

        if (saved is not null)
        {
            await Task.Delay(RestoreDelay);
            // 這段時間如果有其他程式寫入剪貼簿，就不要蓋掉
            if (GetClipboardSequenceNumber() == ourSequence)
                await RestoreAsync(saved);
        }
        return sent;
    }

    /// <summary>把文字放到剪貼簿（會留在剪貼簿歷程裡，給「複製最後的轉錄」用）。</summary>
    public static Task<bool> CopyAsync(string text) => SetTextAsync(text, excludeFromHistory: false);

    private static async Task<bool> SetTextAsync(string text, bool excludeFromHistory)
    {
        var data = new DataObject();
        data.SetData(DataFormats.UnicodeText, text);
        if (excludeFromHistory)
        {
            // 讓 Windows 剪貼簿歷程（Win+V）與雲端剪貼簿不要記錄這次暫時放進去的文字
            data.SetData("ExcludeClipboardContentFromMonitorProcessing", new MemoryStream(new byte[4]));
            data.SetData("CanIncludeInClipboardHistory", new MemoryStream(BitConverter.GetBytes(0)));
            data.SetData("CanUploadToCloudClipboard", new MemoryStream(BitConverter.GetBytes(0)));
        }
        return await RetryAsync(() => Clipboard.SetDataObject(data, copy: true));
    }

    /// <summary>複製目前剪貼簿的內容（拿得到的格式）。</summary>
    internal static DataObject? Snapshot()
    {
        try
        {
            var current = Clipboard.GetDataObject();
            if (current is null) return null;
            var copy = new DataObject();
            bool any = false;
            foreach (var format in current.GetFormats(autoConvert: false))
            {
                try
                {
                    var value = current.GetData(format, autoConvert: false);
                    if (value is null) continue;
                    copy.SetData(format, value);
                    any = true;
                }
                catch
                {
                    // 有些格式（延遲產生、COM 物件）拿不到，略過
                }
            }
            return any ? copy : null;
        }
        catch
        {
            return null;
        }
    }

    internal static Task<bool> RestoreAsync(DataObject saved) =>
        RetryAsync(() => Clipboard.SetDataObject(saved, copy: true));

    private static async Task<bool> RetryAsync(Action action)
    {
        for (int attempt = 0; attempt < 10; attempt++)
        {
            try
            {
                action();
                return true;
            }
            catch (Exception ex) when (ex is COMException or ExternalException)
            {
                // 其他程式正開著剪貼簿
                await Task.Delay(40);
            }
        }
        return false;
    }

    internal static async Task WaitForModifiersReleasedAsync(TimeSpan timeout)
    {
        var deadline = DateTime.UtcNow + timeout;
        while (DateTime.UtcNow < deadline)
        {
            if (!ModifierKeys.Any(vk => (GetAsyncKeyState(vk) & 0x8000) != 0)) return;
            await Task.Delay(20);
        }
    }

    private static bool SendPaste()
    {
        INPUT[] inputs =
        [
            KeyInput(VK_CONTROL, up: false),
            KeyInput(VK_V, up: false),
            KeyInput(VK_V, up: true),
            KeyInput(VK_CONTROL, up: true),
        ];
        return SendInput((uint)inputs.Length, inputs, INPUT.Size) == inputs.Length;
    }
}
