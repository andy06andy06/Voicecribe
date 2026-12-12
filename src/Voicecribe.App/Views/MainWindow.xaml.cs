using System.ComponentModel;
using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using Voicecribe.App.Native;
using Voicecribe.App.Platform;
using Voicecribe.App.Theme;

namespace Voicecribe.App.Views;

public partial class MainWindow : Window
{
    private readonly AppServices _services;
    private readonly Dictionary<string, UserControl> _pages = [];
    /// <summary>主視窗上次的位置與大小。</summary>
    private readonly string _boundsPath;

    public MainWindow(AppServices services)
    {
        _services = services;
        InitializeComponent();
        ThemeManager.Attach(this);
        SourceInitialized += (_, _) => HideCaptionText();
        Loaded += (_, _) => ApplyMinWidth();
        _boundsPath = Path.Combine(_services.State.DataDirectory, "window.json");
        WindowPlacement.Restore(this, _boundsPath, restorePosition: true);
        _ = new SelectionIndicator(NavGroup, NavHighlight, [NavHome, NavHistory, NavDictionary]);

        _services.State.SettingsChanged += (_, _) => UpdateHints();
        _services.Coordinator.StateChanged += _ => UpdateHints();
        UpdateHints();
        ShowPage("home");
    }

    /// <summary>側欄寬度（和 XAML 的第一欄一致）。</summary>
    private const double SidebarWidth = 200;

    /// <summary>
    /// 最小寬度剛好讓首頁維持最寬的版面（統計卡 4 欄、活躍度與使用情境並排），縮到最窄版面也不變。
    /// 視窗外框的寬度依系統而不同，所以用實際量到的外框寬度來算。
    /// </summary>
    private void ApplyMinWidth()
    {
        if (Content is not FrameworkElement content || content.ActualWidth <= 0) return;
        var frame = Math.Max(0, ActualWidth - content.ActualWidth);
        var needed = SidebarWidth + HomeView.PageHorizontalMargin * 2 + HomeView.ScrollBarWidth
                     + HomeView.StackChartsBelow + frame;
        MinWidth = Math.Ceiling(needed);
        if (Width < MinWidth) Width = MinWidth;
    }

    /// <summary>
    /// 標題列不畫「Voicecribe」文字與左上角的小圖示（右側按鈕照舊）。
    /// Title 與 Icon 仍保留，工作列、Alt+Tab 與工作管理員照常顯示名稱和圖示。
    /// </summary>
    private void HideCaptionText()
    {
        var hwnd = new WindowInteropHelper(this).Handle;
        if (hwnd == IntPtr.Zero) return;
        var options = new NativeMethods.WTA_OPTIONS
        {
            dwFlags = NativeMethods.WTNCA_NODRAWCAPTION | NativeMethods.WTNCA_NODRAWICON,
            dwMask = NativeMethods.WTNCA_NODRAWCAPTION | NativeMethods.WTNCA_NODRAWICON,
        };
        try
        {
            NativeMethods.SetWindowThemeAttribute(hwnd, NativeMethods.WTA_NONCLIENT, ref options,
                (uint)System.Runtime.InteropServices.Marshal.SizeOf<NativeMethods.WTA_OPTIONS>());
        }
        catch
        {
            // 失敗只是照常顯示標題，不影響使用。
        }
    }

    /// <summary>關閉視窗時只是隱藏，App 繼續在系統匣執行。</summary>
    public bool AllowClose { get; set; }

    public event Action? HiddenToTray;

    public void ShowPage(string key)
    {
        if (!_pages.TryGetValue(key, out var page))
        {
            page = key switch
            {
                "history" => new HistoryView(_services),
                "dictionary" => new DictionaryView(_services),
                _ => new HomeView(_services),
            };
            _pages[key] = page;
        }
        PageHost.Content = page;
        var nav = key switch
        {
            "history" => NavHistory,
            "dictionary" => NavDictionary,
            _ => NavHome,
        };
        if (nav.IsChecked != true) nav.IsChecked = true;
    }

    public void BringToFront()
    {
        if (!IsVisible) Show();
        if (WindowState == WindowState.Minimized) WindowState = WindowState.Normal;
        Activate();
        Topmost = true;
        Topmost = false;
        Focus();
    }

    protected override void OnClosing(CancelEventArgs e)
    {
        if (IsVisible) WindowPlacement.Save(this, _boundsPath);
        if (!AllowClose)
        {
            e.Cancel = true;
            Hide();
            HiddenToTray?.Invoke();
        }
        base.OnClosing(e);
    }

    private void OnNavChecked(object sender, RoutedEventArgs e)
    {
        if (sender is RadioButton { Tag: string key } && PageHost is not null)
            ShowPage(key);
    }

    private void OnSettingsClick(object sender, RoutedEventArgs e) => _services.ShowSettings(this);

    private void UpdateHints()
    {
        var settings = _services.State.Settings;
        HotkeyHint.Text = string.Join("\n", settings.DictationHotkeys.Select(h => h.DisplayName));
        StatusHint.Text = _services.Coordinator.State switch
        {
            DictationState.Recording => "● 口述中…",
            DictationState.Processing => "轉文字中…",
            _ => settings.SttUseMock ? "目前使用 Mock 測試" : "按一下開始，再按一下結束",
        };
    }
}
