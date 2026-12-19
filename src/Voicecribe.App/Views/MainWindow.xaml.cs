using System.ComponentModel;
using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Threading;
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
        // 預設大小改過（1060×720 → 1200×780）時換一個檔名，舊版存的大小作廢一次，
        // 更新後第一次開啟用新的預設，之後照常記住使用者拉過的大小與位置。
        _boundsPath = Path.Combine(_services.State.DataDirectory, "window-v2.json");
        TryDeleteOldBounds(Path.Combine(_services.State.DataDirectory, "window.json"));
        FitDefaultSizeToScreen();
        WindowPlacement.Restore(this, _boundsPath, restorePosition: true);
        _ = new SelectionIndicator(NavGroup, NavHighlight, [NavHome, NavHistory, NavDictionary]);

        ShowPage("home");
        HookUpdater();
        IsVisibleChanged += (_, _) => HookUpdater();
    }

    private AutoUpdater? _hookedUpdater;

    /// <summary>更新器可能在主視窗之後才建立，所以顯示視窗時再接一次。</summary>
    private void HookUpdater()
    {
        if (_services.Updater is not { } updater || ReferenceEquals(updater, _hookedUpdater)) return;
        if (_hookedUpdater is not null) _hookedUpdater.Changed -= RefreshUpdateCard;
        _hookedUpdater = updater;
        updater.Changed += RefreshUpdateCard;
        RefreshUpdateCard();
    }

    /// <summary>新版下載好（或正在安裝）時顯示右下角的「立即更新」卡片。</summary>
    private void RefreshUpdateCard()
    {
        if (!Dispatcher.CheckAccess())
        {
            Dispatcher.BeginInvoke(RefreshUpdateCard);
            return;
        }
        var updater = _hookedUpdater;
        bool show = updater is { Phase: UpdatePhase.Ready or UpdatePhase.Installing }
                    && _services.State.Settings.OnboardingCompleted;
        UpdateCard.Visibility = show ? Visibility.Visible : Visibility.Collapsed;
        if (!show || updater is null) return;

        UpdateCardTitle.Text = $"新版 {updater.AvailableVersion?.ToString(3)} 已下載";
        if (updater.Phase == UpdatePhase.Installing)
        {
            UpdateCardDetail.Text = "正在安裝，完成後會自動重新開啟。";
            UpdateCardButton.Content = "正在安裝…";
            UpdateCardButton.IsEnabled = false;
        }
        else if (updater.InstallRequested)
        {
            UpdateCardDetail.Text = "口述或回答結束後就會安裝並重新開啟。";
            UpdateCardButton.Content = "立即更新";
            UpdateCardButton.IsEnabled = false;
        }
        else
        {
            UpdateCardDetail.Text = "可以安裝並重新開啟了。";
            UpdateCardButton.Content = "立即更新";
            UpdateCardButton.IsEnabled = true;
        }
    }

    private void OnUpdateCardClick(object sender, RoutedEventArgs e) => _hookedUpdater?.InstallNow();

    /// <summary>螢幕較小（例如 1366×768 的筆電）時，預設大小縮到工作區內，不要超出螢幕。</summary>
    private void FitDefaultSizeToScreen()
    {
        var area = SystemParameters.WorkArea;
        if (area.Width <= 0 || area.Height <= 0) return;
        Width = Math.Max(MinWidth, Math.Min(Width, area.Width - 40));
        Height = Math.Max(MinHeight, Math.Min(Height, area.Height - 40));
    }

    private static void TryDeleteOldBounds(string path)
    {
        try
        {
            if (File.Exists(path)) File.Delete(path);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
        }
    }

    /// <summary>側欄寬度（和 XAML 的第一欄一致）。</summary>
    private const double SidebarWidth = 200;

    /// <summary>
    /// 最小寬度剛好放得下首頁的版面（主視覺卡左右兩半、三張統計卡、活躍度與使用情境並排）。
    /// 視窗外框的寬度依系統而不同，所以用實際量到的外框寬度來算。
    /// </summary>
    private void ApplyMinWidth()
    {
        if (Content is not FrameworkElement content || content.ActualWidth <= 0) return;
        var frame = Math.Max(0, ActualWidth - content.ActualWidth);
        var needed = SidebarWidth + HomeView.PageHorizontalMargin * 2 + HomeView.ScrollBarWidth
                     + HomeView.MinContentWidth + frame;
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

    /// <summary>
    /// 顯示主視窗並移到最前面。視窗原本是隱藏的（啟動、從系統匣打開）時先播開場動畫；
    /// 已經開著或只是縮到最小時不播。
    /// </summary>
    public void BringToFront()
    {
        if (!IsVisible)
        {
            Splash.Prepare();
            if (IsLoaded)
            {
                // 視窗之前顯示過：等這次畫出來再開始
                Show();
                Dispatcher.BeginInvoke(DispatcherPriority.ContextIdle, new Action(Splash.Play));
            }
            else
            {
                // 第一次顯示：等內容第一次畫出來再開始
                EventHandler? handler = null;
                handler = (_, _) =>
                {
                    ContentRendered -= handler;
                    Splash.Play();
                };
                ContentRendered += handler;
                Show();
            }
        }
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
}
