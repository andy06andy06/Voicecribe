using System.Windows;
using System.Windows.Threading;
using Voicecribe.Core.Update;
using Voicecribe.App.Hotkeys;
using Voicecribe.App.Overlay;
using Voicecribe.App.Platform;
using Voicecribe.App.Views;

namespace Voicecribe.App;

/// <summary>App 共用的物件與視窗管理。</summary>
public sealed class AppServices
{
    private MainWindow? _main;
    private SettingsWindow? _settings;
    private OnboardingWindow? _onboarding;

    public AppServices(AppState state, KeyboardHook hook, OverlayWindow overlay, AppCoordinator coordinator)
    {
        State = state;
        Hook = hook;
        Overlay = overlay;
        Coordinator = coordinator;
    }

    public AppState State { get; }
    public KeyboardHook Hook { get; }
    public OverlayWindow Overlay { get; }
    public AppCoordinator Coordinator { get; }
    public TrayIcon? Tray { get; set; }
    public AutoUpdater? Updater { get; set; }

    /// <summary>結束 App（由 App 設定）。</summary>
    public Action Quit { get; set; } = () => Application.Current.Shutdown();

    public MainWindow Main
    {
        get
        {
            if (_main is null)
            {
                _main = new MainWindow(this);
                _main.HiddenToTray += () => Tray?.ShowStillRunningHint();
            }
            return _main;
        }
    }

    /// <summary>顯示主視窗；原本是隱藏的會先播開場動畫。</summary>
    public void ShowMain()
    {
        Main.BringToFront();
        ShowWhatsNewIfPending();
    }

    /// <summary>這次更新後還沒給使用者看的「更新內容」；下次打開主視窗時顯示，顯示後才記下目前的版本。</summary>
    public IReadOnlyList<WhatsNew.Release> PendingWhatsNew { get; set; } = [];

    /// <summary>主視窗打開後顯示「更新內容」。等開場動畫播完（約 1 秒）再跳出來。</summary>
    private void ShowWhatsNewIfPending()
    {
        if (PendingWhatsNew.Count == 0 || !State.Settings.OnboardingCompleted) return;
        var releases = PendingWhatsNew;
        PendingWhatsNew = [];
        State.UpdateSettings(s => s with { LastSeenVersion = AutoUpdater.CurrentVersion.ToString(3) });
        var timer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1.2) };
        timer.Tick += (_, _) =>
        {
            timer.Stop();
            Dialogs.ShowWhatsNew(_main, releases);
        };
        timer.Start();
    }

    public void ShowSettings(Window? owner, string tab = "general")
    {
        if (_settings is null)
        {
            _settings = new SettingsWindow(this);
            _settings.Closed += (_, _) => _settings = null;
            if (owner is { IsVisible: true }) _settings.Owner = owner;
            else _settings.WindowStartupLocation = WindowStartupLocation.CenterScreen;
            _settings.ShowTab(tab);
            _settings.Show();
        }
        else
        {
            _settings.ShowTab(tab);
        }
        if (_settings.WindowState == WindowState.Minimized) _settings.WindowState = WindowState.Normal;
        _settings.Activate();
    }

    public void ShowOnboarding()
    {
        if (_onboarding is null)
        {
            _onboarding = new OnboardingWindow(this);
            _onboarding.Closed += (_, _) =>
            {
                _onboarding = null;
                if (!(_main?.IsVisible ?? false)) ShowMain();
            };
            _onboarding.Show();
        }
        _onboarding.Activate();
    }

    public void CloseAllWindows()
    {
        _settings?.Close();
        _onboarding?.Close();
        if (_main is not null)
        {
            _main.AllowClose = true;
            _main.Close();
        }
        Overlay.Close();
    }
}
