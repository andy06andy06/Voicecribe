using System.IO;
using System.Threading;
using System.Windows;
using System.Windows.Threading;
using Voicecribe.App.Hotkeys;
using Voicecribe.App.Overlay;
using Voicecribe.App.Platform;
using Voicecribe.App.Theme;
using Voicecribe.Core.Models;
using Voicecribe.Core.Update;

namespace Voicecribe.App;

public partial class App : Application
{
    private const string MutexName = @"Local\Voicecribe.SingleInstance";
    private const string ShowEventName = @"Local\Voicecribe.Show";

    private Mutex? _mutex;
    private EventWaitHandle? _showEvent;
    private AppServices? _services;
    private TrayIcon? _tray;
    private DispatcherTimer? _pruneTimer;
    private AutoUpdater? _updater;

    protected override void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);

        int smokeIndex = Array.IndexOf(e.Args, "--smoke-test");
        if (smokeIndex >= 0)
        {
            string output = smokeIndex + 1 < e.Args.Length ? e.Args[smokeIndex + 1] : Path.Combine(Path.GetTempPath(), "voicecribe-smoke");
            Shutdown(SmokeTest.Run(output));
            return;
        }

        // 同時只能執行一個；第二次執行時叫出已在執行的視窗
        _mutex = new Mutex(true, MutexName, out bool isFirst);
        if (!isFirst)
        {
            try
            {
                using var signal = EventWaitHandle.OpenExisting(ShowEventName);
                signal.Set();
            }
            catch
            {
            }
            Shutdown();
            return;
        }

        DispatcherUnhandledException += (_, args) =>
        {
            Log.Error("未處理的例外", args.Exception);
            args.Handled = true;
            try
            {
                _services?.Overlay.ShowToast(ToastKind.Error, "發生錯誤：" + args.Exception.Message);
            }
            catch
            {
            }
        };
        AppDomain.CurrentDomain.UnhandledException += (_, args) => Log.Error("未處理的例外（背景）", args.ExceptionObject as Exception);
        TaskScheduler.UnobservedTaskException += (_, args) =>
        {
            Log.Error("未觀察的 Task 例外", args.Exception);
            args.SetObserved();
        };

        AppState state;
        try
        {
            state = new AppState();
        }
        catch (Exception ex)
        {
            Log.Error("無法讀取資料", ex);
            MessageBox.Show("無法讀取 Voicecribe 的資料夾：\n" + ex.Message, "Voicecribe", MessageBoxButton.OK, MessageBoxImage.Error);
            Shutdown(1);
            return;
        }

        ThemeManager.Initialize(state.Settings.Appearance);
        if (state.Settings.LaunchAtLogin || LaunchAtLogin.IsEnabled())
            LaunchAtLogin.Apply(state.Settings.LaunchAtLogin);

        var overlay = new OverlayWindow();
        var hook = new KeyboardHook(state.Settings.DictationHotkeys, state.Settings.AskHotkeys);
        var coordinator = new AppCoordinator(state, hook, overlay);
        _services = new AppServices(state, hook, overlay, coordinator) { Quit = Quit };
        // 在背景先載入簡轉繁資料，第一次口述時就不用等。
        Voicecribe.Core.Text.ChineseConverter.Preload();
        _tray = new TrayIcon(_services);
        _services.Tray = _tray;
        AutoUpdater.CleanUpOldInstallers();
        _updater = new AutoUpdater(_services);
        _services.Updater = _updater;
        _updater.Start();
        // 更新內容：比對上次打開時的版本；沒有要顯示的就直接記下目前的版本
        var current = AutoUpdater.CurrentVersion;
        _services.PendingWhatsNew = WhatsNew.ReleasesFor(state.Settings.LastSeenVersion, current, state.Settings.OnboardingCompleted);
        if (_services.PendingWhatsNew.Count == 0 && state.Settings.LastSeenVersion != current.ToString(3))
            state.UpdateSettings(s => s with { LastSeenVersion = current.ToString(3) });
        bool updated = e.Args.Contains(AutoUpdater.UpdatedArgument, StringComparer.OrdinalIgnoreCase);
        if (updated)
        {
            var version = current.ToString(3);
            Log.Info($"已更新到 {version}");
            // 有更新內容時會打開主視窗顯示，不再另外跳系統匣通知
            if (_services.PendingWhatsNew.Count == 0)
                _tray.ShowBalloon("Voicecribe 已更新", $"目前版本是 {version}。");
        }

        try
        {
            hook.Install();
        }
        catch (Exception ex)
        {
            Log.Error("無法安裝鍵盤 hook", ex);
            MessageBox.Show("無法監聽口述快捷鍵：\n" + ex.Message, "Voicecribe", MessageBoxButton.OK, MessageBoxImage.Warning);
        }

        state.SettingsChanged += OnSettingsChanged;

        _showEvent = new EventWaitHandle(false, EventResetMode.AutoReset, ShowEventName);
        var showThread = new Thread(() =>
        {
            while (_showEvent.WaitOne())
                Dispatcher.BeginInvoke(() => _services?.ShowMain());
        })
        { IsBackground = true, Name = "Voicecribe.ShowListener" };
        showThread.Start();

        // 依保留期限清掉舊紀錄
        _pruneTimer = new DispatcherTimer { Interval = TimeSpan.FromHours(1) };
        _pruneTimer.Tick += (_, _) => state.PruneHistory();
        _pruneTimer.Start();

        bool background = e.Args.Contains(LaunchAtLogin.BackgroundArgument, StringComparer.OrdinalIgnoreCase);
        if (!state.Settings.OnboardingCompleted) _services.ShowOnboarding();
        else if (!background || (updated && _services.PendingWhatsNew.Count > 0)) _services.ShowMain();
        Log.Info("啟動");
    }

    private void OnSettingsChanged(AppSettings old, AppSettings updated)
    {
        if (_services is null) return;
        if (!old.DictationHotkeys.SequenceEqual(updated.DictationHotkeys))
            _services.Hook.UpdateCombos(updated.DictationHotkeys);
        if (!old.AskHotkeys.SequenceEqual(updated.AskHotkeys))
            _services.Hook.UpdateAskCombos(updated.AskHotkeys);
        if (old.Appearance != updated.Appearance)
            ThemeManager.Apply(updated.Appearance);
        if (old.LaunchAtLogin != updated.LaunchAtLogin)
            LaunchAtLogin.Apply(updated.LaunchAtLogin);
    }

    private void Quit()
    {
        _services?.CloseAllWindows();
        Shutdown();
    }

    protected override void OnExit(ExitEventArgs e)
    {
        _pruneTimer?.Stop();
        _updater?.Dispose();
        _services?.Hook.Dispose();
        _services?.Coordinator.Dispose();
        _tray?.Dispose();
        _services?.State.Flush();
        if (_mutex is not null)
        {
            try { _mutex.ReleaseMutex(); } catch { }
            _mutex.Dispose();
        }
        base.OnExit(e);
    }
}
