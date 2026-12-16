using System.Windows;
using System.Windows.Automation;
using Voicecribe.App.Context;
using static Voicecribe.App.Native.NativeMethods;

namespace Voicecribe.App.Insert;

/// <summary>
/// 直接問：取得目前選取的文字。
/// 先用 UI Automation 的 TextPattern 讀選取範圍（不動剪貼簿）；讀不到時模擬 Ctrl+C，讀完把剪貼簿還原。
/// 終端機裡 Ctrl+C 會中斷正在執行的程式，所以終端機只用 UI Automation。必須在 UI（STA）執行緒呼叫。
/// </summary>
public static class SelectionGrabber
{
    private const ushort VK_CONTROL = 0x11;
    private const ushort VK_C = 0x43;
    private static readonly TimeSpan AutomationTimeout = TimeSpan.FromMilliseconds(300);

    /// <summary>Ctrl+C 會送出中斷訊號的程式（終端機、命令列）。</summary>
    private static readonly HashSet<string> Terminals = new(StringComparer.OrdinalIgnoreCase)
    {
        "WindowsTerminal.exe", "wt.exe", "OpenConsole.exe", "conhost.exe", "cmd.exe", "powershell.exe", "pwsh.exe",
        "mintty.exe", "alacritty.exe", "wezterm-gui.exe", "Hyper.exe", "Tabby.exe", "ConEmu64.exe", "ConEmu.exe",
        "kitty.exe", "putty.exe", "MobaXterm.exe", "Termius.exe", "WarpTerminal.exe", "warp.exe",
    };

    /// <returns>選取的文字；沒有選取或拿不到時回傳 null。</returns>
    public static async Task<string?> GrabAsync()
    {
        var app = ForegroundApp.Capture();
        // 以系統管理員身分執行的視窗收不到我們送的按鍵，UI Automation 也常常讀不到
        if (ForegroundApp.InputBlockedByElevation(app)) return null;

        var viaAutomation = await ReadWithAutomationAsync();
        if (!string.IsNullOrWhiteSpace(viaAutomation)) return viaAutomation;

        if (app.ProcessName is { } name && Terminals.Contains(name)) return null;
        return await ReadWithCopyAsync();
    }

    private static async Task<string?> ReadWithAutomationAsync()
    {
        var task = Task.Run(() =>
        {
            try
            {
                var element = AutomationElement.FocusedElement;
                if (element is null || !element.TryGetCurrentPattern(TextPattern.Pattern, out var pattern)) return null;
                var ranges = ((TextPattern)pattern).GetSelection();
                var text = string.Join("\n", ranges.Select(r => r.GetText(AskSelectionLimit)));
                return text.Length == 0 ? null : text;
            }
            catch
            {
                return null;
            }
        });
        var finished = await Task.WhenAny(task, Task.Delay(AutomationTimeout));
        return finished == task ? task.Result : null;
    }

    /// <summary>多讀一點，送出時再由 AskPrompt 截斷並標示。</summary>
    private const int AskSelectionLimit = Core.Llm.AskPrompt.MaxSelectionLength + 1;

    private static async Task<string?> ReadWithCopyAsync()
    {
        var saved = TextInserter.Snapshot();
        uint before = GetClipboardSequenceNumber();

        // 快捷鍵的修飾鍵還按著的話，Ctrl+C 會變成別的組合
        await TextInserter.WaitForModifiersReleasedAsync(TimeSpan.FromSeconds(1));
        INPUT[] inputs =
        [
            KeyInput(VK_CONTROL, up: false),
            KeyInput(VK_C, up: false),
            KeyInput(VK_C, up: true),
            KeyInput(VK_CONTROL, up: true),
        ];
        if (SendInput((uint)inputs.Length, inputs, INPUT.Size) != inputs.Length) return null;

        // 等剪貼簿變化：最多約 250 ms。沒有變化代表沒有選取任何東西
        for (int i = 0; i < 12 && GetClipboardSequenceNumber() == before; i++)
            await Task.Delay(20);
        if (GetClipboardSequenceNumber() == before) return null;

        string? text = null;
        for (int attempt = 0; attempt < 5 && text is null; attempt++)
        {
            try
            {
                text = Clipboard.ContainsText() ? Clipboard.GetText() : "";
            }
            catch
            {
                await Task.Delay(30);
            }
        }

        if (saved is not null) await TextInserter.RestoreAsync(saved);
        else
        {
            try { Clipboard.Clear(); } catch { }
        }
        return string.IsNullOrWhiteSpace(text) ? null : text;
    }
}
