using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Effects;
using System.Windows.Shapes;
using Voicecribe.App.Theme;
using static Voicecribe.App.Native.NativeMethods;

namespace Voicecribe.App.Platform;

/// <summary>
/// 系統匣圖示按右鍵時出現的圓角卡片：狀態與快捷鍵、最後的轉錄、開始口述的大按鈕、開啟與結束。
/// 顏色跟著 App 的外觀設定；點到卡片外面或按 Esc 就收起來。
/// </summary>
public sealed class TrayFlyout : Window
{
    /// <summary>卡片外圍留給陰影的透明邊。</summary>
    private const double ShadowMargin = 14;
    private const double CardWidth = 300;

    private readonly AppServices _services;
    private readonly Ellipse _statusDot = new() { Width = 8, Height = 8, VerticalAlignment = VerticalAlignment.Center };
    private readonly TextBlock _statusText = new() { FontSize = 12.5, VerticalAlignment = VerticalAlignment.Center, TextTrimming = TextTrimming.CharacterEllipsis };
    private readonly TextBlock _lastText = new() { FontSize = 13, TextWrapping = TextWrapping.Wrap, TextTrimming = TextTrimming.CharacterEllipsis, MaxHeight = 38 };
    private readonly Button _copyButton;
    private readonly Button _dictateButton;
    private DateTime _hiddenAt = DateTime.MinValue;
    private bool _closing;

    public TrayFlyout(AppServices services)
    {
        _services = services;
        Title = "Voicecribe";
        WindowStyle = WindowStyle.None;
        AllowsTransparency = true;
        Background = Brushes.Transparent;
        ResizeMode = ResizeMode.NoResize;
        ShowInTaskbar = false;
        Topmost = true;
        ShowActivated = true;
        SizeToContent = SizeToContent.WidthAndHeight;
        SetResourceReference(StyleProperty, "AppWindow");
        // AppWindow 樣式會設背景色；這個視窗要透明才能有圓角和陰影
        Background = Brushes.Transparent;

        _copyButton = new Button
        {
            Content = "複製",
            Padding = new Thickness(10, 4, 10, 4),
            FontSize = 12,
            VerticalAlignment = VerticalAlignment.Center,
            ToolTip = "複製最後的轉錄",
        };
        _copyButton.SetResourceReference(StyleProperty, "GhostButton");
        _copyButton.SetResourceReference(ForegroundProperty, "Accent");
        _copyButton.Click += (_, _) => Run(services.Coordinator.CopyLastTranscript);

        _dictateButton = new Button
        {
            Content = "開始口述",
            Height = 42,
            FontSize = 14,
            HorizontalAlignment = HorizontalAlignment.Stretch,
            Margin = new Thickness(0, 16, 0, 0),
        };
        _dictateButton.SetResourceReference(StyleProperty, "PrimaryButton");
        _dictateButton.Click += (_, _) => Run(services.Coordinator.Toggle);

        Content = BuildLayout();

        Deactivated += (_, _) => HideFlyout();
        PreviewKeyDown += (_, e) =>
        {
            if (e.Key == Key.Escape) HideFlyout();
        };
        services.Coordinator.StateChanged += _ => { if (IsVisible) Refresh(); };
        services.State.HistoryChanged += () => { if (IsVisible) Refresh(); };
        services.State.SettingsChanged += (_, _) => { if (IsVisible) Refresh(); };
    }

    /// <summary>顯示在滑鼠旁邊；已經開著（或剛因為點了圖示而收起）時就不再打開。</summary>
    public void Toggle()
    {
        if (IsVisible)
        {
            HideFlyout();
            return;
        }
        // 卡片開著時再點一次圖示：卡片先因為失去焦點收起來，這裡就不要馬上又打開
        if ((DateTime.UtcNow - _hiddenAt).TotalMilliseconds < 300) return;
        ShowAtCursor();
    }

    public void ShowAtCursor()
    {
        Refresh();
        GetCursorPos(out var cursor);
        var area = System.Windows.Forms.Screen.FromPoint(new System.Drawing.Point(cursor.X, cursor.Y)).WorkingArea;

        // 先放在畫面外顯示，量到實際大小（實體像素）後再移到滑鼠旁邊
        Left = -32000;
        Top = -32000;
        Show();
        UpdateLayout();
        var hwnd = new WindowInteropHelper(this).Handle;
        if (hwnd != IntPtr.Zero && GetWindowRect(hwnd, out var rect))
        {
            int width = rect.Right - rect.Left;
            int height = rect.Bottom - rect.Top;
            double scale = Math.Max(1, GetDpiForWindow(hwnd)) / 96.0;
            int shadow = (int)Math.Round(ShadowMargin * scale);
            // 卡片的右下角對齊滑鼠；工作列在上方或側邊時，夾在工作區內
            int x = cursor.X - width + shadow;
            int y = cursor.Y - height + shadow;
            x = Math.Clamp(x, area.Left - shadow, Math.Max(area.Left - shadow, area.Right - width + shadow));
            y = Math.Clamp(y, area.Top - shadow, Math.Max(area.Top - shadow, area.Bottom - height + shadow));
            SetWindowPos(hwnd, HWND_TOPMOST, x, y, 0, 0, SWP_NOSIZE);
            SetForegroundWindow(hwnd);
        }
        Activate();
        if (Motion.Enabled)
        {
            var card = (FrameworkElement)((Grid)Content).Children[0];
            card.Opacity = 0;
            card.RenderTransform = new TranslateTransform(0, 6);
            card.BeginAnimation(OpacityProperty, new System.Windows.Media.Animation.DoubleAnimation(1, TimeSpan.FromMilliseconds(140)));
            card.RenderTransform.BeginAnimation(TranslateTransform.YProperty,
                new System.Windows.Media.Animation.DoubleAnimation(0, TimeSpan.FromMilliseconds(180))
                {
                    EasingFunction = new System.Windows.Media.Animation.CubicEase { EasingMode = System.Windows.Media.Animation.EasingMode.EaseOut },
                });
        }
    }

    public void HideFlyout()
    {
        if (!IsVisible) return;
        _hiddenAt = DateTime.UtcNow;
        Hide();
    }

    /// <summary>App 結束時真的關掉視窗（平常只隱藏）。</summary>
    public void CloseForExit()
    {
        _closing = true;
        Close();
    }

    protected override void OnClosing(System.ComponentModel.CancelEventArgs e)
    {
        if (!_closing && !Dispatcher.HasShutdownStarted)
        {
            // Alt+F4 之類：只收起來
            e.Cancel = true;
            HideFlyout();
        }
        base.OnClosing(e);
    }

    /// <summary>先收起卡片再執行，讓焦點回到原本的視窗（口述的文字才會插進那裡）。</summary>
    private void Run(Action action)
    {
        HideFlyout();
        Dispatcher.BeginInvoke(action, System.Windows.Threading.DispatcherPriority.Background);
    }

    /// <summary>依目前的狀態更新文字（測試截圖也會用）。</summary>
    internal void Refresh()
    {
        var state = _services.Coordinator.State;
        var hotkey = _services.State.Settings.DictationHotkeys.FirstOrDefault()?.DisplayName ?? "—";
        (_statusText.Text, var dotKey) = state switch
        {
            DictationState.Recording => ("口述中…", "Danger"),
            DictationState.Processing => ("轉文字中…", "Series4"),
            _ => ($"待命中 · 快捷鍵 {hotkey}", "ModelTwo"),
        };
        _statusDot.SetResourceReference(Shape.FillProperty, dotKey);

        _dictateButton.Content = state == DictationState.Recording ? "結束口述" : "開始口述";
        _dictateButton.IsEnabled = state != DictationState.Processing;

        var last = _services.Coordinator.LastTranscript;
        if (string.IsNullOrWhiteSpace(last))
        {
            _lastText.Text = "還沒有任何轉錄。";
            _lastText.SetResourceReference(TextBlock.ForegroundProperty, "TextTertiary");
            _copyButton.IsEnabled = false;
        }
        else
        {
            _lastText.Text = string.Join(" ", last.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries));
            _lastText.SetResourceReference(TextBlock.ForegroundProperty, "TextPrimary");
            _copyButton.IsEnabled = true;
        }
    }

    private Grid BuildLayout()
    {
        var panel = new StackPanel();

        // 標題列：名稱＋設定齒輪
        var header = new DockPanel { LastChildFill = true };
        var settings = new Button { Content = "", ToolTip = "設定", Margin = new Thickness(0, -4, -6, 0) };
        settings.SetResourceReference(StyleProperty, "IconButton");
        settings.Click += (_, _) => Run(() => _services.ShowSettings(null));
        DockPanel.SetDock(settings, Dock.Right);
        header.Children.Add(settings);
        var title = new TextBlock { Text = "Voicecribe", FontSize = 17, FontWeight = FontWeights.SemiBold, VerticalAlignment = VerticalAlignment.Center };
        title.SetResourceReference(TextBlock.ForegroundProperty, "TextPrimary");
        header.Children.Add(title);
        panel.Children.Add(header);

        // 狀態
        var status = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 6, 0, 0) };
        _statusDot.Margin = new Thickness(0, 1, 8, 0);
        status.Children.Add(_statusDot);
        _statusText.SetResourceReference(TextBlock.ForegroundProperty, "TextSecondary");
        status.Children.Add(_statusText);
        panel.Children.Add(status);

        // 最後的轉錄
        var lastBox = new Border { CornerRadius = new CornerRadius(12), Padding = new Thickness(14, 12, 10, 12), Margin = new Thickness(0, 16, 0, 0) };
        lastBox.SetResourceReference(Border.BackgroundProperty, "CardBg");
        lastBox.SetResourceReference(Border.BorderBrushProperty, "CardBorder");
        lastBox.BorderThickness = new Thickness(1);
        var lastGrid = new Grid();
        lastGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        lastGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var lastStack = new StackPanel();
        var lastLabel = new TextBlock { Text = "最後的轉錄", FontSize = 11.5, Margin = new Thickness(0, 0, 0, 4) };
        lastLabel.SetResourceReference(TextBlock.ForegroundProperty, "TextTertiary");
        lastStack.Children.Add(lastLabel);
        lastStack.Children.Add(_lastText);
        lastGrid.Children.Add(lastStack);
        Grid.SetColumn(_copyButton, 1);
        _copyButton.Margin = new Thickness(8, 0, 0, 0);
        lastGrid.Children.Add(_copyButton);
        lastBox.Child = lastGrid;
        panel.Children.Add(lastBox);

        panel.Children.Add(_dictateButton);

        // 下方的文字連結
        var links = new StackPanel { HorizontalAlignment = HorizontalAlignment.Center, Margin = new Thickness(0, 14, 0, 0) };
        links.Children.Add(Link("開啟 Voicecribe", () => _services.ShowMain()));
        var quit = Link("結束 Voicecribe", () => _services.Quit());
        quit.Margin = new Thickness(0, 10, 0, 0);
        links.Children.Add(quit);
        panel.Children.Add(links);

        var card = new Border
        {
            Width = CardWidth,
            CornerRadius = new CornerRadius(18),
            BorderThickness = new Thickness(1),
            Padding = new Thickness(20, 18, 20, 18),
            Child = panel,
            Effect = new DropShadowEffect { BlurRadius = 18, ShadowDepth = 3, Direction = 270, Opacity = 0.28, Color = Colors.Black },
        };
        card.SetResourceReference(Border.BackgroundProperty, "PopupBg");
        card.SetResourceReference(Border.BorderBrushProperty, "PopupBorder");

        var root = new Grid { Margin = new Thickness(ShadowMargin) };
        root.Children.Add(card);
        return root;
    }

    private Button Link(string text, Action action)
    {
        var button = new Button { Content = text, HorizontalAlignment = HorizontalAlignment.Center };
        button.SetResourceReference(StyleProperty, "LinkButton");
        button.Click += (_, _) => Run(action);
        return button;
    }

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool SetForegroundWindow(IntPtr hWnd);
}
