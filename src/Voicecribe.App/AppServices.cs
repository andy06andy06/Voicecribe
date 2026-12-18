using System.Windows;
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

    public void ShowMain() => Main.BringToFront();

    /// <summary>啟動時開主視窗：先播開場動畫。</summary>
    public void ShowMainAtLaunch()
    {
        Main.PlayLaunchAnimation();
        Main.BringToFront();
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
