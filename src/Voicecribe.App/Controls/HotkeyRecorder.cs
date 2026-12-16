using System.Windows;
using System.Windows.Controls;
using Voicecribe.App.Hotkeys;
using Voicecribe.App.Theme;
using Voicecribe.Core.Hotkeys;
using Voicecribe.Core.Models;

namespace Voicecribe.App.Controls;

/// <summary>
/// 顯示與錄製口述快捷鍵（可以有多組）。每組一個框（按鍵膠囊＋✕），框的右邊是「再加一個」。
/// 在框上按右鍵可以還原成預設（口述：Right Alt；直接問：Right Ctrl + Right Alt）。
/// 口述和直接問各用一個；兩邊不能設成同一組。
/// 按一下框：錄到的按鍵取代這一組；按「再加一個」：錄到的按鍵新增一組。
/// 錄製時暫時接管全域鍵盤 hook；按 Esc 或再按一下同一個框取消。
/// </summary>
public sealed class HotkeyRecorder : StackPanel
{
    private const int VK_ESCAPE = 0x1B;
    /// <summary>錄製目標：新增一組。</summary>
    private const int AddTarget = -1;
    /// <summary>快捷鍵框的寬度。</summary>
    public const double BoxWidth = 180;
    /// <summary>快捷鍵框的高度。</summary>
    private const double BoxHeight = 36;

    private readonly KeyboardHook _hook;
    private readonly AppState _state;
    private readonly StackPanel _rows = new();
    private readonly Button _addButton;
    private readonly TextBlock _message;
    private readonly HashSet<ModifierKey> _held = [];
    private readonly HashSet<ModifierKey> _peak = [];
    /// <summary>上次畫出來的快捷鍵，用來找出新加入的那一組做出現動畫。</summary>
    private List<HotkeyCombo>? _shown;
    /// <summary>null = 沒在錄製；AddTarget = 新增；其他 = 取代第幾組。</summary>
    private int? _target;
    /// <summary>錄製中那個框裡的提示文字。</summary>
    private TextBlock? _prompt;

    /// <summary>true：直接問的快捷鍵；false：口述的快捷鍵。</summary>
    private readonly bool _ask;

    public HotkeyRecorder(KeyboardHook hook, AppState state, bool ask = false)
    {
        _hook = hook;
        _state = state;
        _ask = ask;

        _addButton = new Button
        {
            Content = "再加一個",
            Height = BoxHeight,
            Padding = new Thickness(14, 0, 14, 0),
            Margin = new Thickness(8, 0, 0, 0),
            VerticalAlignment = VerticalAlignment.Center,
        };
        _addButton.Click += (_, _) => ToggleRecording(AddTarget);

        var reset = new MenuItem { Header = "還原成 " + DefaultCombo.DisplayName };
        reset.Click += (_, _) =>
        {
            StopRecording();
            _state.UpdateSettings(s => With(s, [DefaultCombo]));
            ShowMessage(null);
        };
        _rows.ContextMenu = new ContextMenu { Items = { reset } };
        _rows.Width = BoxWidth;
        _rows.VerticalAlignment = VerticalAlignment.Center;

        _message = new TextBlock
        {
            FontSize = 12,
            Margin = new Thickness(0, 6, 0, 0),
            MaxWidth = 260,
            TextWrapping = TextWrapping.Wrap,
            TextAlignment = TextAlignment.Right,
            HorizontalAlignment = HorizontalAlignment.Right,
            Visibility = Visibility.Collapsed,
        };

        // 快捷鍵框在左、「再加一個」在右，同一行並垂直置中
        var line = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right };
        line.Children.Add(_rows);
        line.Children.Add(_addButton);
        Children.Add(line);
        Children.Add(_message);

        // 只在畫面上時監聽：設定視窗每開一次就建一個新的，關掉後要取消，不然舊的會一直跟著重建
        Loaded += (_, _) =>
        {
            _state.SettingsChanged -= OnSettingsChanged;
            _state.SettingsChanged += OnSettingsChanged;
            Rebuild();
        };
        Unloaded += (_, _) =>
        {
            _state.SettingsChanged -= OnSettingsChanged;
            StopRecording();
        };
        Rebuild();
    }

    private void OnSettingsChanged(AppSettings old, AppSettings updated)
    {
        if (!Hotkeys(old).SequenceEqual(Hotkeys(updated))) Rebuild();
    }

    private HotkeyCombo DefaultCombo => _ask ? HotkeyCombo.DefaultAsk : HotkeyCombo.RightAlt;

    /// <summary>這個框管理的快捷鍵清單。</summary>
    private List<HotkeyCombo> Hotkeys(AppSettings s) => _ask ? s.AskHotkeys : s.DictationHotkeys;

    /// <summary>另一個功能用掉的快捷鍵（不能重複）。</summary>
    private List<HotkeyCombo> Reserved(AppSettings s) => _ask ? s.DictationHotkeys : s.AskHotkeys;

    private string ReservedLabel => _ask ? "口述" : "直接問";

    private AppSettings With(AppSettings s, List<HotkeyCombo> list) =>
        _ask ? s with { AskHotkeys = list } : s with { DictationHotkeys = list };

    public void StopRecording()
    {
        if (_target is null) return;
        _target = null;
        _hook.CaptureHandler = null;
        _hook.ResetMatcher();
        Rebuild();
    }

    /// <summary>按同一個目標一次開始、再一次取消；錄製中按別的目標就改錄那一個。</summary>
    private void ToggleRecording(int target)
    {
        if (_target == target)
        {
            StopRecording();
            ShowMessage(null);
        }
        else
        {
            StartRecording(target);
        }
    }

    /// <summary>開始錄製（設定視窗用來停掉另一個快捷鍵框的錄製）。</summary>
    public event Action? RecordingStarted;

    private void StartRecording(int target)
    {
        RecordingStarted?.Invoke();
        _held.Clear();
        _peak.Clear();
        _target = target;
        _hook.CaptureHandler = OnKey;
        Rebuild();
        ShowMessage("可以單按一個修飾鍵（例如 Right Alt、Right Ctrl），或用修飾鍵加一個按鍵（例如 Ctrl + Alt + D）。按 Esc 取消。", isError: false);
    }

    private void OnKey(int vk, bool down)
    {
        if (_target is null) return;
        var modifier = ModifierKeys.FromVirtualKey(vk);
        if (modifier is { } m)
        {
            if (down)
            {
                if (_held.Count == 0) _peak.Clear();
                _held.Add(m);
                _peak.Add(m);
                UpdatePrompt();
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

    private void UpdatePrompt()
    {
        if (_prompt is null) return;
        _prompt.Text = _peak.Count == 0 ? "請按下快捷鍵…" : new HotkeyCombo(_peak).DisplayName + " …";
    }

    private void Finish(HotkeyCombo combo)
    {
        var target = _target;
        StopRecording();
        if (!combo.IsAcceptable)
        {
            ShowMessage($"「{combo.DisplayName}」不能當快捷鍵：一般按鍵需要搭配 Ctrl、Alt、Shift 或 Win（F1–F24 可以單獨使用）。", isError: true);
            return;
        }
        if (Reserved(_state.Settings).Contains(combo))
        {
            ShowMessage($"「{combo.DisplayName}」已經用在{ReservedLabel}了。", isError: true);
            return;
        }
        var current = Hotkeys(_state.Settings);
        var replacing = target is int i && i >= 0 && i < current.Count ? i : (int?)null;
        if (current.Where((_, index) => index != replacing).Contains(combo))
        {
            ShowMessage($"已經有「{combo.DisplayName}」了。", isError: true);
            return;
        }
        if (replacing is int r)
        {
            _state.UpdateSettings(s =>
            {
                var list = Hotkeys(s).ToList();
                if (r < list.Count) list[r] = combo;
                else list.Add(combo);
                return With(s, list);
            });
            ShowMessage($"已改成「{combo.DisplayName}」。", isError: false);
        }
        else
        {
            _state.UpdateSettings(s => With(s, [.. Hotkeys(s), combo]));
            ShowMessage($"已加入「{combo.DisplayName}」。", isError: false);
        }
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
        _prompt = null;
        var hotkeys = Hotkeys(_state.Settings);
        var previous = _shown;
        _shown = [.. hotkeys];
        for (var index = 0; index < hotkeys.Count; index++)
        {
            var hotkey = hotkeys[index];
            var box = BuildBox(index, hotkey, canDelete: hotkeys.Count > 1 && _target is null);
            if (_rows.Children.Count > 0) box.Margin = new Thickness(0, 8, 0, 0);
            _rows.Children.Add(box);
            if (previous is not null && !previous.Contains(hotkey)) Motion.Pop(box);
        }
        if (_target == AddTarget)
        {
            var box = BuildBox(AddTarget, null, canDelete: false);
            if (_rows.Children.Count > 0) box.Margin = new Thickness(0, 8, 0, 0);
            _rows.Children.Add(box);
            Motion.Pop(box);
        }
        _addButton.Content = _target == AddTarget ? "取消" : "再加一個";
    }

    /// <summary>一組快捷鍵的框：按鍵膠囊在左，✕ 在右；整個框可以按，按下去開始錄製。</summary>
    private Border BuildBox(int index, HotkeyCombo? hotkey, bool canDelete)
    {
        var recording = _target == index;
        var grid = new Grid();
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        if (recording || hotkey is null)
        {
            _prompt = new TextBlock { Text = "請按下快捷鍵…", FontSize = 13, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(6, 0, 0, 0), TextTrimming = TextTrimming.CharacterEllipsis };
            _prompt.SetResourceReference(TextBlock.ForegroundProperty, "TextSecondary");
            grid.Children.Add(_prompt);
            UpdatePrompt();
        }
        else
        {
            var keys = new WrapPanel { VerticalAlignment = VerticalAlignment.Center };
            foreach (var part in hotkey.Parts)
            {
                var text = new TextBlock { Text = part, FontSize = 12.5, FontWeight = FontWeights.SemiBold };
                text.SetResourceReference(TextBlock.ForegroundProperty, "TextPrimary");
                var pill = new Border { CornerRadius = new CornerRadius(6), Padding = new Thickness(7, 3, 7, 3), Margin = new Thickness(0, 1, 4, 1), BorderThickness = new Thickness(1), Child = text };
                pill.SetResourceReference(Border.BackgroundProperty, "SidebarBg");
                pill.SetResourceReference(Border.BorderBrushProperty, "CardBorder");
                keys.Children.Add(pill);
            }
            grid.Children.Add(keys);
        }

        var box = new Border
        {
            CornerRadius = new CornerRadius(8),
            BorderThickness = new Thickness(recording ? 1.5 : 1),
            Padding = new Thickness(4, 3, 4, 3),
            MinHeight = BoxHeight,
            Cursor = System.Windows.Input.Cursors.Hand,
            Child = grid,
            ToolTip = recording ? "按 Esc 或再按一下取消" : "按一下重新錄製這組快捷鍵；按右鍵可還原預設",
        };
        box.SetResourceReference(Border.BorderBrushProperty, recording ? "Accent" : "InputBorder");
        box.SetResourceReference(Border.BackgroundProperty, recording ? "HoverBg" : "InputBg");

        if (canDelete && hotkey is not null && !recording)
        {
            var remove = new Button { Content = "", ToolTip = "移除這組快捷鍵", FontSize = 10, VerticalAlignment = VerticalAlignment.Center };
            remove.SetResourceReference(StyleProperty, "IconButton");
            Grid.SetColumn(remove, 1);
            var target = hotkey;
            remove.Click += (_, e) =>
            {
                e.Handled = true;
                remove.IsEnabled = false;
                Motion.CollapseAway(box, () =>
                    _state.UpdateSettings(s => With(s, Hotkeys(s).Where(h => !h.Equals(target)).ToList())));
            };
            grid.Children.Add(remove);
        }

        if (!recording)
        {
            box.MouseEnter += (_, _) => box.SetResourceReference(Border.BackgroundProperty, "HoverBg");
            box.MouseLeave += (_, _) => box.SetResourceReference(Border.BackgroundProperty, "InputBg");
        }
        box.MouseLeftButtonUp += (_, e) =>
        {
            // 按 ✕ 時不要同時開始錄製
            if (e.OriginalSource is DependencyObject source && FindAncestor<Button>(source) is not null) return;
            e.Handled = true;
            ToggleRecording(index);
        };
        return box;
    }

    private static T? FindAncestor<T>(DependencyObject? node) where T : DependencyObject
    {
        while (node is not null)
        {
            if (node is T match) return match;
            node = node is System.Windows.Media.Visual or System.Windows.Media.Media3D.Visual3D
                ? System.Windows.Media.VisualTreeHelper.GetParent(node)
                : LogicalTreeHelper.GetParent(node);
        }
        return null;
    }
}
