using System.ComponentModel;
using System.IO;
using System.Windows;
using System.Windows.Controls;
using Voicecribe.App.Theme;
using Voicecribe.Core.Models;
using Voicecribe.Core.Store;

namespace Voicecribe.App.Views;

public partial class MainWindow : Window
{
    private readonly AppServices _services;
    private readonly Dictionary<string, UserControl> _pages = [];
    /// <summary>主視窗上次的位置與大小。</summary>
    private readonly JsonFileStore<WindowBounds> _boundsStore;

    public MainWindow(AppServices services)
    {
        _services = services;
        InitializeComponent();
        ThemeManager.Attach(this);
        _boundsStore = new(Path.Combine(_services.State.DataDirectory, "window.json"));
        RestoreSavedBounds();
        _ = new SelectionIndicator(NavGroup, NavHighlight, [NavHome, NavHistory, NavDictionary]);

        _services.State.SettingsChanged += (_, _) => UpdateHints();
        _services.Coordinator.StateChanged += _ => UpdateHints();
        UpdateHints();
        ShowPage("home");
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

    // ---- 記住視窗位置與大小 ----

    /// <summary>還原上次的位置與大小；存檔不存在、壞掉或位置已經不在螢幕上時，維持預設（螢幕中央）。</summary>
    private void RestoreSavedBounds()
    {
        try
        {
            var saved = _boundsStore.Load(() => null!);
            var fitted = saved?.FitTo(SystemParameters.VirtualScreenLeft, SystemParameters.VirtualScreenTop,
                SystemParameters.VirtualScreenWidth, SystemParameters.VirtualScreenHeight, MinWidth, MinHeight);
            if (fitted is null) return;
            WindowStartupLocation = WindowStartupLocation.Manual;
            Left = fitted.Left;
            Top = fitted.Top;
            Width = fitted.Width;
            Height = fitted.Height;
            if (fitted.Maximized) WindowState = WindowState.Maximized;
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
        }
    }

    private void SaveBounds()
    {
        // 最大化或最小化時，Left／Top／Width／Height 不是一般狀態的大小，改用 RestoreBounds
        var rect = WindowState == WindowState.Normal ? new Rect(Left, Top, Width, Height) : RestoreBounds;
        if (rect.IsEmpty || double.IsNaN(rect.Width) || rect.Width <= 0 || rect.Height <= 0) return;
        try
        {
            _boundsStore.Save(new WindowBounds(rect.Left, rect.Top, rect.Width, rect.Height,
                WindowState == WindowState.Maximized));
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
        }
    }

    protected override void OnClosing(CancelEventArgs e)
    {
        if (IsVisible) SaveBounds();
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
