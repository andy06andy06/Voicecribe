using System.Windows;
using System.Windows.Threading;
using Voicecribe.App.Theme;

namespace Voicecribe.App.Controls;

/// <summary>
/// 首頁裝飾動畫（音波、小雪、小燈串）共用的時鐘：每秒 24 格。
/// 只在元件看得到、所在的視窗是前景視窗而且沒有最小化、系統開著「動畫效果」時才走；
/// 切到別的 App 或最小化時停在目前這一格，回來時從停下的地方接著動。
/// 用 DispatcherTimer 而不是 CompositionTarget.Rendering：後者會讓 WPF 每次螢幕更新（60～144 次／秒）都重畫整個視窗。
/// </summary>
public sealed class DecorTicker
{
    private static readonly TimeSpan FrameInterval = TimeSpan.FromSeconds(1.0 / 24);
    /// <summary>一格最多前進的時間：電腦睡眠或卡住後回來，動畫不會一下子跳很遠。</summary>
    private const long MaxStepMilliseconds = 250;

    private readonly FrameworkElement _owner;
    private readonly Action<double?> _render;
    private readonly DispatcherTimer _timer;
    private Window? _window;
    private long _lastTick;
    private double _elapsed;

    /// <param name="owner">動畫所在的元件。</param>
    /// <param name="render">畫出某個時間（秒）的樣子；null 是靜止的樣子（系統關掉動畫效果時）。</param>
    public DecorTicker(FrameworkElement owner, Action<double?> render)
    {
        _owner = owner;
        _render = render;
        _timer = new DispatcherTimer(DispatcherPriority.Render) { Interval = FrameInterval };
        _timer.Tick += (_, _) => Tick();
        owner.Loaded += (_, _) => Attach();
        owner.Unloaded += (_, _) => Detach();
        owner.IsVisibleChanged += (_, _) => Update();
    }

    /// <summary>目前要畫的時間：累計走過的秒數（停住時保留）；系統關掉動畫效果時是 null。</summary>
    public double? Time => Motion.Enabled ? _elapsed : null;

    /// <summary>時鐘現在有沒有在走（測試用）。</summary>
    internal bool IsRunning => _timer.IsEnabled;

    private void Attach()
    {
        var window = Window.GetWindow(_owner);
        if (!ReferenceEquals(window, _window))
        {
            Unhook();
            _window = window;
            if (window is not null)
            {
                window.Activated += OnWindowChanged;
                window.Deactivated += OnWindowChanged;
                window.StateChanged += OnWindowChanged;
            }
        }
        Update();
    }

    private void Detach()
    {
        Unhook();
        _window = null;
        Update();
    }

    private void Unhook()
    {
        if (_window is null) return;
        _window.Activated -= OnWindowChanged;
        _window.Deactivated -= OnWindowChanged;
        _window.StateChanged -= OnWindowChanged;
    }

    private void OnWindowChanged(object? sender, EventArgs e) => Update();

    private void Update()
    {
        bool run = _owner.IsLoaded && _owner.IsVisible && Motion.Enabled
            && _window is { IsActive: true } window && window.WindowState != WindowState.Minimized;
        if (run)
        {
            if (_timer.IsEnabled) return;
            _lastTick = Environment.TickCount64;
            _timer.Start();
        }
        else
        {
            _timer.Stop();
            _render(Time);
        }
    }

    private void Tick()
    {
        long now = Environment.TickCount64;
        _elapsed += Math.Min(now - _lastTick, MaxStepMilliseconds) / 1000.0;
        _lastTick = now;
        _render(_elapsed);
    }
}
