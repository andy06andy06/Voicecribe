using System.Diagnostics;
using System.IO;
using System.Net.Http;
using System.Reflection;
using System.Windows.Threading;
using Voicecribe.Core.Update;

namespace Voicecribe.App.Platform;

public enum UpdatePhase
{
    /// <summary>不是用安裝程式安裝的（例如直接執行 dist 裡的 exe），不能自動更新。</summary>
    NotInstalled,
    Idle,
    Checking,
    UpToDate,
    Downloading,
    /// <summary>新版已下載，等沒在口述時安裝。</summary>
    Ready,
    Installing,
    Failed,
}

/// <summary>
/// 自動更新：啟動後 1 分鐘查一次 GitHub 最新版，之後每 24 小時一次；檢查或下載失敗時 1 小時後重試。
/// 有新版就在背景下載安裝程式並核對；下載好後，等沒在口述（也沒顯示直接問的回答）滿 1 分鐘，
/// 以靜默模式執行安裝程式並結束自己，安裝完成後安裝程式會重新開啟 Voicecribe。
/// 只有安裝在 %LOCALAPPDATA%\Programs\Voicecribe 的版本會更新。
/// </summary>
public sealed class AutoUpdater : IDisposable
{
    public const string UpdatedArgument = "--updated";
    private static readonly TimeSpan FirstCheckDelay = TimeSpan.FromMinutes(1);
    private static readonly TimeSpan CheckInterval = TimeSpan.FromHours(24);
    /// <summary>檢查或下載失敗（例如剛好沒網路）時，多久後重試。</summary>
    private static readonly TimeSpan RetryInterval = TimeSpan.FromHours(1);
    /// <summary>多久看一次是不是該檢查了。比 RetryInterval 短，重試才不會晚一整個週期。</summary>
    private static readonly TimeSpan PollInterval = TimeSpan.FromMinutes(10);
    private static readonly TimeSpan IdleBeforeInstall = TimeSpan.FromMinutes(1);

    private readonly AppServices _services;
    private readonly HttpClient _http = new() { Timeout = TimeSpan.FromMinutes(10) };
    private readonly DispatcherTimer _checkTimer;
    private readonly DispatcherTimer _installTimer;
    /// <summary>下次自動檢查的時間（UTC）。</summary>
    private DateTime _nextCheck = DateTime.MinValue;
    private DateTime _idleSince = DateTime.MaxValue;
    private string? _installerPath;
    private CancellationTokenSource? _cts;

    public AutoUpdater(AppServices services)
    {
        _services = services;
        Phase = IsInstalledCopy() ? UpdatePhase.Idle : UpdatePhase.NotInstalled;
        _checkTimer = new DispatcherTimer { Interval = FirstCheckDelay };
        _checkTimer.Tick += (_, _) =>
        {
            _checkTimer.Interval = PollInterval;
            if (DateTime.UtcNow >= _nextCheck) _ = CheckAsync(manual: false);
        };
        _installTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(15) };
        _installTimer.Tick += (_, _) => TryInstallWhenIdle();
    }

    public static Version CurrentVersion =>
        UpdateCheck.Normalize(Assembly.GetExecutingAssembly().GetName().Version ?? new Version(0, 0, 0));

    public UpdatePhase Phase { get; private set; }
    /// <summary>按過「立即更新」但當時正在口述或顯示回答：一空下來就安裝，不再等閒置 1 分鐘。</summary>
    public bool InstallRequested { get; private set; }
    public Version? AvailableVersion { get; private set; }
    public double Progress { get; private set; }
    public string? ErrorMessage { get; private set; }

    /// <summary>狀態改變（在 UI 執行緒）。</summary>
    public event Action? Changed;

    /// <summary>開始定期檢查。</summary>
    public void Start()
    {
        if (Phase == UpdatePhase.NotInstalled) return;
        _checkTimer.Start();
    }

    /// <summary>立刻檢查（設定頁的「檢查更新」）。有新版會照樣下載、等閒置時安裝。</summary>
    public Task CheckNowAsync() => CheckAsync(manual: true);

    /// <summary>新版已下載時立刻安裝（設定頁的「立即更新」）。</summary>
    /// 正在口述或顯示回答時，等結束後馬上安裝。
    public void InstallNow()
    {
        if (Phase != UpdatePhase.Ready) return;
        if (_services.Coordinator.IsBusy)
        {
            InstallRequested = true;
            _installTimer.Interval = TimeSpan.FromSeconds(1);
            _installTimer.Start();
            Changed?.Invoke();
            return;
        }
        Install();
    }

    private async Task CheckAsync(bool manual)
    {
        if (Phase is UpdatePhase.NotInstalled or UpdatePhase.Checking or UpdatePhase.Downloading or UpdatePhase.Installing) return;
        if (Phase == UpdatePhase.Ready) return;
        if (!manual && !_services.State.Settings.AutoUpdate) return;

        _nextCheck = DateTime.UtcNow + CheckInterval;
        _cts?.Cancel();
        var cts = _cts = new CancellationTokenSource();
        Set(UpdatePhase.Checking);
        try
        {
            var info = await UpdateCheck.CheckAsync(_http, CurrentVersion, cts.Token);
            if (info is null)
            {
                Set(UpdatePhase.UpToDate);
                return;
            }
            AvailableVersion = info.Version;
            Log.Info($"有新版 {info.Version}，開始下載 {info.FileName}");
            Progress = 0;
            Set(UpdatePhase.Downloading);
            var progress = new Progress<double>(p =>
            {
                Progress = p;
                Changed?.Invoke();
            });
            _installerPath = await UpdateCheck.DownloadAsync(_http, info, UpdateDirectory, progress, cts.Token);
            Log.Info($"新版 {info.Version} 已下載");
            _idleSince = DateTime.MaxValue;
            Set(UpdatePhase.Ready);
            _installTimer.Start();
        }
        catch (OperationCanceledException) when (cts.IsCancellationRequested)
        {
        }
        catch (Exception ex)
        {
            Log.Error("自動更新失敗", ex);
            _nextCheck = DateTime.UtcNow + RetryInterval;
            ErrorMessage = ex is UpdateException ? ex.Message : "檢查更新失敗：" + ex.Message;
            Set(UpdatePhase.Failed);
        }
    }

    private void TryInstallWhenIdle()
    {
        if (Phase != UpdatePhase.Ready) return;
        if (InstallRequested)
        {
            if (!_services.Coordinator.IsBusy) Install();
            return;
        }
        if (!_services.State.Settings.AutoUpdate) return;
        if (_services.Coordinator.IsBusy)
        {
            _idleSince = DateTime.MaxValue;
            return;
        }
        var now = DateTime.UtcNow;
        if (_idleSince == DateTime.MaxValue)
        {
            _idleSince = now;
            return;
        }
        if (now - _idleSince >= IdleBeforeInstall) Install();
    }

    private void Install()
    {
        if (_installerPath is null || !File.Exists(_installerPath))
        {
            ErrorMessage = "找不到下載的安裝程式。";
            Set(UpdatePhase.Failed);
            return;
        }
        _installTimer.Stop();
        InstallRequested = false;
        Set(UpdatePhase.Installing);
        try
        {
            var log = Path.Combine(UpdateDirectory, "install.log");
            Log.Info($"安裝新版 {AvailableVersion}");
            Process.Start(new ProcessStartInfo
            {
                FileName = _installerPath,
                Arguments = $"/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /RELAUNCH=1 /LOG=\"{log}\"",
                UseShellExecute = false,
                WorkingDirectory = UpdateDirectory,
            });
            // 安裝程式會先關掉 Voicecribe；這裡自己先正常結束，設定和紀錄才會存好
            _services.Quit();
        }
        catch (Exception ex)
        {
            Log.Error("無法執行安裝程式", ex);
            ErrorMessage = "無法執行安裝程式：" + ex.Message;
            Set(UpdatePhase.Failed);
        }
    }

    private void Set(UpdatePhase phase)
    {
        Phase = phase;
        if (phase != UpdatePhase.Failed) ErrorMessage = null;
        Changed?.Invoke();
    }

    /// <summary>給設定頁顯示的狀態。</summary>
    public string StatusText => Phase switch
    {
        UpdatePhase.NotInstalled => "只有用安裝程式安裝的版本可以自動更新。",
        UpdatePhase.Checking => "正在檢查更新…",
        UpdatePhase.UpToDate => "已經是最新版本。",
        UpdatePhase.Downloading => $"正在下載 {AvailableVersion?.ToString(3)}…{(Progress > 0 ? $" {Progress:P0}" : "")}",
        UpdatePhase.Ready => InstallRequested
            ? $"新版 {AvailableVersion?.ToString(3)} 已下載，口述或回答結束後就會安裝並重新開啟。"
            : $"新版 {AvailableVersion?.ToString(3)} 已下載，沒在口述時會自動安裝並重新開啟。",
        UpdatePhase.Installing => $"正在安裝 {AvailableVersion?.ToString(3)}…",
        UpdatePhase.Failed => ErrorMessage ?? "檢查更新失敗。",
        _ => "有新版本時自動下載，沒在口述時安裝並重新開啟。",
    };

    /// <summary>測試用：直接設定顯示的狀態。</summary>
    internal void SetForTesting(UpdatePhase phase, Version? version)
    {
        AvailableVersion = version;
        Set(phase);
    }

    private static string UpdateDirectory => Path.Combine(Path.GetTempPath(), "Voicecribe-update");

    /// <summary>是不是安裝程式裝的那一份（%LOCALAPPDATA%\Programs\Voicecribe\Voicecribe.exe）。</summary>
    public static bool IsInstalledCopy()
    {
        try
        {
            var exe = Environment.ProcessPath;
            if (string.IsNullOrEmpty(exe)) return false;
            var dir = Path.GetFullPath(Path.GetDirectoryName(exe)!).TrimEnd(Path.DirectorySeparatorChar);
            var installed = Path.GetFullPath(Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Programs", "Voicecribe"))
                .TrimEnd(Path.DirectorySeparatorChar);
            return string.Equals(dir, installed, StringComparison.OrdinalIgnoreCase);
        }
        catch
        {
            return false;
        }
    }

    /// <summary>刪掉上次更新留下的安裝程式。</summary>
    public static void CleanUpOldInstallers()
    {
        try
        {
            if (!Directory.Exists(UpdateDirectory)) return;
            foreach (var file in Directory.GetFiles(UpdateDirectory, "*.exe*"))
            {
                try { File.Delete(file); } catch { }
            }
        }
        catch
        {
        }
    }

    public void Dispose()
    {
        _checkTimer.Stop();
        _installTimer.Stop();
        _cts?.Cancel();
        _http.Dispose();
    }
}
