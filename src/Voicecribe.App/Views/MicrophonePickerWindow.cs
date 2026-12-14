using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Shapes;
using System.Windows.Threading;
using Voicecribe.App.Audio;
using Voicecribe.App.Theme;

namespace Voicecribe.App.Views;

/// <summary>
/// 麥克風選單：「自動偵測」加上實體麥克風。選中的那一個旁邊即時顯示音量。
/// 選了就立刻存檔，關掉視窗即可。
/// </summary>
public sealed class MicrophonePickerWindow : Window
{
    private const int BarCount = 6;

    private readonly AppState _state;
    private readonly MicLevelMonitor _monitor;
    private readonly DispatcherTimer _refresh;
    private readonly StackPanel _options = new();
    private readonly TextBlock _note = new();
    private readonly List<Rectangle> _bars = [];
    private List<AudioDeviceInfo> _devices = [];
    private string? _defaultName;
    private string _listKey = "";

    public MicrophonePickerWindow(AppState state, Window? owner)
    {
        _state = state;
        Title = "麥克風";
        Width = 480;
        SizeToContent = SizeToContent.Height;
        ResizeMode = ResizeMode.NoResize;
        ShowInTaskbar = false;
        if (owner is { IsVisible: true })
        {
            Owner = owner;
            WindowStartupLocation = WindowStartupLocation.CenterOwner;
        }
        else
        {
            WindowStartupLocation = WindowStartupLocation.CenterScreen;
        }
        SetResourceReference(StyleProperty, "AppWindow");
        ThemeManager.Attach(this);

        Content = BuildLayout();

        _monitor = new MicLevelMonitor(Dispatcher);
        _monitor.LevelChanged += ShowLevel;
        _refresh = new DispatcherTimer { Interval = TimeSpan.FromSeconds(2) };
        _refresh.Tick += (_, _) => Reload(force: false);

        PreviewKeyDown += (_, e) =>
        {
            if (e.Key == Key.Escape) Close();
        };
        Loaded += (_, _) => _refresh.Start();
        Closed += (_, _) =>
        {
            _refresh.Stop();
            _monitor.Dispose();
        };

        Reload(force: true);
    }

    private FrameworkElement BuildLayout()
    {
        var root = new StackPanel { Margin = new Thickness(24, 18, 24, 22) };

        var header = new DockPanel { Margin = new Thickness(0, 0, 0, 6) };
        var close = new Button { Content = "", IsCancel = true, ToolTip = "關閉" };
        close.SetResourceReference(StyleProperty, "IconButton");
        AutomationProperties.SetName(close, "關閉");
        close.Click += (_, _) => Close();
        DockPanel.SetDock(close, Dock.Right);
        header.Children.Add(close);
        var title = new TextBlock { Text = "麥克風", FontSize = 18, VerticalAlignment = VerticalAlignment.Center };
        title.SetResourceReference(StyleProperty, "SectionTitle");
        title.FontSize = 18;
        header.Children.Add(title);
        root.Children.Add(header);

        var description = new TextBlock
        {
            Text = "選擇能收到你聲音的麥克風。如果音量條沒有跳動，請換一個試試。",
            TextWrapping = TextWrapping.Wrap,
            FontSize = 13,
            Margin = new Thickness(0, 0, 0, 16),
        };
        description.SetResourceReference(TextBlock.ForegroundProperty, "TextSecondary");
        root.Children.Add(description);

        root.Children.Add(_options);

        _note.TextWrapping = TextWrapping.Wrap;
        _note.FontSize = 12.5;
        _note.Margin = new Thickness(0, 10, 0, 0);
        _note.Visibility = Visibility.Collapsed;
        _note.SetResourceReference(TextBlock.ForegroundProperty, "Danger");
        root.Children.Add(_note);
        return root;
    }

    /// <summary>重新讀取裝置。清單或預設裝置有變化（或 force）時重畫，並視需要重新開始量音量。</summary>
    private void Reload(bool force)
    {
        _devices = AudioDevices.Microphones().ToList();
        _defaultName = AudioDevices.DefaultMicrophoneName();
        var selected = _state.Settings.MicrophoneDeviceId;
        var key = string.Join("|", _devices.Select(d => d.Id + "=" + d.Name)) + "#" + _defaultName + "#" + selected;
        if (!force && key == _listKey) return;
        _listKey = key;
        Rebuild();
        StartMonitor();
    }

    private void Rebuild()
    {
        var selected = _state.Settings.MicrophoneDeviceId;
        bool selectedMissing = selected is not null && _devices.All(d => d.Id != selected);
        bool auto = selected is null || selectedMissing;

        _options.Children.Clear();
        _bars.Clear();

        _options.Children.Add(Option(
            title: _defaultName is null ? "自動偵測" : $"自動偵測（{_defaultName}）",
            detail: "使用系統預設麥克風",
            isSelected: auto,
            onSelect: () => Select(null)));

        foreach (var device in _devices.Where(d => d.IsPhysical || d.Id == selected))
        {
            var id = device.Id;
            _options.Children.Add(Option(
                title: device.Name,
                detail: null,
                isSelected: !auto && id == selected,
                onSelect: () => Select(id)));
        }

        if (_devices.Count == 0)
        {
            _note.Text = "找不到麥克風。請確認麥克風已連接。";
            _note.Visibility = Visibility.Visible;
        }
        else if (MicrophonePermission.IsBlocked())
        {
            _note.Text = "Windows 的麥克風隱私設定擋住了桌面應用程式，音量條不會動。請到「設定 → 隱私權 → 麥克風」開啟。";
            _note.Visibility = Visibility.Visible;
        }
        else if (selectedMissing)
        {
            _note.Text = "選的麥克風沒有接上，暫時使用系統預設。";
            _note.Visibility = Visibility.Visible;
        }
        else
        {
            _note.Visibility = Visibility.Collapsed;
        }
    }

    private void Select(string? deviceId)
    {
        if (_state.Settings.MicrophoneDeviceId == deviceId) return;
        _state.UpdateSettings(s => s with { MicrophoneDeviceId = deviceId });
        Reload(force: true);
    }

    private void StartMonitor()
    {
        var selected = _state.Settings.MicrophoneDeviceId;
        bool selectedMissing = selected is not null && _devices.All(d => d.Id != selected);
        var target = selectedMissing ? null : selected;
        ShowLevel(0);
        if (_devices.Count == 0 || MicrophonePermission.IsBlocked())
        {
            _monitor.Stop();
            return;
        }
        _monitor.Start(target);
    }

    private void ShowLevel(float level)
    {
        for (int i = 0; i < _bars.Count; i++)
        {
            bool lit = level > (i + 0.5f) / BarCount;
            _bars[i].SetResourceReference(Shape.FillProperty, lit ? "Accent" : "ToggleOff");
        }
    }

    private Border Option(string title, string? detail, bool isSelected, Action onSelect)
    {
        var dock = new DockPanel { LastChildFill = true };

        if (isSelected)
        {
            var bars = new StackPanel
            {
                Orientation = Orientation.Horizontal,
                VerticalAlignment = VerticalAlignment.Center,
                Margin = new Thickness(16, 0, 0, 0),
            };
            AutomationProperties.SetName(bars, "即時音量");
            for (int i = 0; i < BarCount; i++)
            {
                var bar = new Rectangle { Width = 4, Height = 18, RadiusX = 2, RadiusY = 2, Margin = new Thickness(i == 0 ? 0 : 3, 0, 0, 0) };
                bar.SetResourceReference(Shape.FillProperty, "ToggleOff");
                _bars.Add(bar);
                bars.Children.Add(bar);
            }
            DockPanel.SetDock(bars, Dock.Right);
            dock.Children.Add(bars);
        }

        var texts = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
        var titleText = new TextBlock
        {
            Text = title,
            FontSize = 14,
            FontWeight = isSelected ? FontWeights.SemiBold : FontWeights.Normal,
            TextTrimming = TextTrimming.CharacterEllipsis,
        };
        titleText.SetResourceReference(TextBlock.ForegroundProperty, "TextPrimary");
        texts.Children.Add(titleText);
        if (detail is not null)
        {
            var detailText = new TextBlock { Text = detail, FontSize = 12, Margin = new Thickness(0, 2, 0, 0) };
            detailText.SetResourceReference(TextBlock.ForegroundProperty, "TextSecondary");
            texts.Children.Add(detailText);
        }
        dock.Children.Add(texts);

        var card = new Border
        {
            CornerRadius = new CornerRadius(10),
            BorderThickness = new Thickness(isSelected ? 1.5 : 1),
            Padding = new Thickness(isSelected ? 15.5 : 16, isSelected ? 11.5 : 12, isSelected ? 15.5 : 16, isSelected ? 11.5 : 12),
            Margin = new Thickness(0, 0, 0, 8),
            MinHeight = 52,
            Cursor = Cursors.Hand,
            Focusable = true,
            FocusVisualStyle = null,
            Child = dock,
        };
        card.SetResourceReference(Border.BackgroundProperty, "CardBg");
        card.SetResourceReference(Border.BorderBrushProperty, isSelected ? "TextPrimary" : "CardBorder");
        AutomationProperties.SetName(card, title);

        card.MouseEnter += (_, _) =>
        {
            if (!isSelected) card.SetResourceReference(Border.BackgroundProperty, "SelectedBg");
        };
        card.MouseLeave += (_, _) => card.SetResourceReference(Border.BackgroundProperty, "CardBg");
        card.MouseLeftButtonUp += (_, _) => onSelect();
        card.KeyDown += (_, e) =>
        {
            if (e.Key is Key.Enter or Key.Space)
            {
                onSelect();
                e.Handled = true;
            }
        };
        return card;
    }
}
