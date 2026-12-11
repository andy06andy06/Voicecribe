using System.Windows;
using System.Windows.Controls;
using Voicecribe.App.Hotkeys;
using Voicecribe.App.Theme;
using Voicecribe.Core.Hotkeys;

namespace Voicecribe.App.Controls;

/// <summary>顯示與錄製口述快捷鍵（可以有多組）。錄製時暫時接管全域鍵盤 hook。</summary>
public sealed class HotkeyRecorder : StackPanel
{
    private const int VK_ESCAPE = 0x1B;

    private readonly KeyboardHook _hook;
    private readonly AppState _state;
    private readonly StackPanel _rows = new();
    private readonly Button _addButton;
    private readonly TextBlock _message;
    private readonly HashSet<ModifierKey> _held = [];
    private readonly HashSet<ModifierKey> _peak = [];
    /// <summary>上次畫出來的快捷鍵，用來找出新加入的那一組做出現動畫。</summary>
    private List<HotkeyCombo>? _shown;
    private bool _recording;

    public HotkeyRecorder(KeyboardHook hook, AppState state)
    {
        _hook = hook;
        _state = state;

        _addButton = new Button { Content = "＋ 新增快捷鍵", HorizontalAlignment = HorizontalAlignment.Left, Margin = new Thickness(0, 8, 0, 0) };
        _addButton.Click += (_, _) =>
        {
            if (_recording) StopRecording();
            else StartRecording();
        };
        var reset = new Button { Content = "還原預設（Right Alt）", Margin = new Thickness(12, 8, 0, 0) };
        reset.SetResourceReference(StyleProperty, "LinkButton");
        reset.VerticalAlignment = VerticalAlignment.Center;
        reset.Click += (_, _) =>
        {
            StopRecording();
            _state.UpdateSettings(s => s with { DictationHotkeys = [HotkeyCombo.RightAlt] });
            ShowMessage(null);
        };

        _message = new TextBlock { FontSize = 12, Margin = new Thickness(0, 6, 0, 0), TextWrapping = TextWrapping.Wrap, Visibility = Visibility.Collapsed };

        Children.Add(_rows);
        Children.Add(new StackPanel { Orientation = Orientation.Horizontal, Children = { _addButton, reset } });
        Children.Add(_message);

        _state.SettingsChanged += (_, _) => Rebuild();
        Unloaded += (_, _) => StopRecording();
        Rebuild();
    }

    public void StopRecording()
    {
        if (!_recording) return;
        _recording = false;
        _hook.CaptureHandler = null;
        _hook.ResetMatcher();
        _addButton.Content = "＋ 新增快捷鍵";
    }

    private void StartRecording()
    {
        _held.Clear();
        _peak.Clear();
        _recording = true;
        _hook.CaptureHandler = OnKey;
        _addButton.Content = "請按下快捷鍵…（Esc 取消）";
        ShowMessage("可以單按一個修飾鍵（例如 Right Alt、Right Ctrl），或用修飾鍵加一個按鍵（例如 Ctrl + Alt + D）。", isError: false);
    }

    private void OnKey(int vk, bool down)
    {
        if (!_recording) return;
        var modifier = ModifierKeys.FromVirtualKey(vk);
        if (modifier is { } m)
        {
            if (down)
            {
                if (_held.Count == 0) _peak.Clear();
                _held.Add(m);
                _peak.Add(m);
            }
            else
            {
                _held.Remove(m);
                if (_held.Count == 0 && _peak.Count > 0)
                    Finish(new HotkeyCombo(_peak));
            }
            return;
        }

        if (!down) return;
        if (vk == VK_ESCAPE && _held.Count == 0)
        {
            StopRecording();
            ShowMessage(null);
            return;
        }
        Finish(new HotkeyCombo(_held, vk, KeyNames.For(vk)));
    }

    private void Finish(HotkeyCombo combo)
    {
        StopRecording();
        if (!combo.IsAcceptable)
        {
            ShowMessage($"「{combo.DisplayName}」不能當快捷鍵：一般按鍵需要搭配 Ctrl、Alt、Shift 或 Win（F1–F24 可以單獨使用）。", isError: true);
            return;
        }
        var current = _state.Settings.DictationHotkeys;
        if (current.Contains(combo))
        {
            ShowMessage($"已經有「{combo.DisplayName}」了。", isError: true);
            return;
        }
        _state.UpdateSettings(s => s with { DictationHotkeys = [.. s.DictationHotkeys, combo] });
        ShowMessage($"已加入「{combo.DisplayName}」。", isError: false);
    }

    private void ShowMessage(string? text, bool isError = false)
    {
        _message.Text = text ?? "";
        _message.Visibility = text is null ? Visibility.Collapsed : Visibility.Visible;
        _message.SetResourceReference(TextBlock.ForegroundProperty, isError ? "Danger" : "TextSecondary");
        if (text is not null && IsLoaded) Motion.Reveal(_message, offsetY: 4);
    }

    private void Rebuild()
    {
        _rows.Children.Clear();
        var hotkeys = _state.Settings.DictationHotkeys;
        var previous = _shown;
        _shown = [.. hotkeys];
        foreach (var hotkey in hotkeys)
        {
            var row = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 3, 0, 3) };
            foreach (var part in hotkey.Parts)
            {
                var text = new TextBlock { Text = part, FontSize = 13, FontWeight = FontWeights.SemiBold };
                text.SetResourceReference(TextBlock.ForegroundProperty, "TextPrimary");
                var pill = new Border { CornerRadius = new CornerRadius(6), Padding = new Thickness(10, 4, 10, 4), Margin = new Thickness(0, 0, 6, 0), BorderThickness = new Thickness(1), Child = text };
                pill.SetResourceReference(Border.BackgroundProperty, "SidebarBg");
                pill.SetResourceReference(Border.BorderBrushProperty, "CardBorder");
                row.Children.Add(pill);
            }
            var remove = new Button { Content = "", ToolTip = "移除", FontSize = 10, IsEnabled = hotkeys.Count > 1 };
            remove.SetResourceReference(StyleProperty, "IconButton");
            var target = hotkey;
            remove.Click += (_, _) =>
            {
                remove.IsEnabled = false;
                Motion.CollapseAway(row, () =>
                    _state.UpdateSettings(s => s with { DictationHotkeys = s.DictationHotkeys.Where(h => !h.Equals(target)).ToList() }));
            };
            row.Children.Add(remove);
            _rows.Children.Add(row);
            if (previous is not null && !previous.Contains(hotkey)) Motion.Pop(row);
        }
    }
}
