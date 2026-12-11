using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Threading;
using Voicecribe.App.Theme;
using static Voicecribe.App.Native.NativeMethods;

namespace Voicecribe.App.Overlay;

public enum ToastKind
{
    Info,
    Cancelled,
    Copy,
    Error,
}

/// <summary>
/// 螢幕底部、不搶焦點的浮動膠囊與提示卡片。
/// 動畫：出現時從略小、略低的位置淡入放大，消失時反過來；
/// 膠囊與卡片之間交叉淡入淡出；口述中變成 Thinking 時膠囊寬度平順地縮短。
/// </summary>
public partial class OverlayWindow : Window
{
    private const int BarCount = 13;
    private const double BarWidth = 4;
    private const double BarGap = 4;
    private const double MinBarHeight = 4;
    private const double MaxBarHeight = 26;
    private const double SilenceLevel = 0.04;
    private static readonly double[] BarShape = [0.45, 0.55, 0.7, 0.8, 0.9, 0.95, 1, 0.95, 0.9, 0.8, 0.7, 0.55, 0.45];

    private readonly Border[] _bars = new Border[BarCount];
    private readonly double[] _history = new double[BarCount];
    private readonly double[] _shown = new double[BarCount];
    private readonly DispatcherTimer _waveTimer;
    private readonly DispatcherTimer _toastTimer;
    private Storyboard? _thinking;
    private float _latestLevel;
    private double _smoothedLevel;
    private Action? _toastAction;
    private Rect? _targetWorkArea;
    /// <summary>正在播放消失動畫（播完才真的隱藏視窗）。</summary>
    private bool _hiding;
    private int _transition; // 每次切換加一，讓舊動畫的收尾不會蓋掉新的狀態
    /// <summary>目前要顯示的元件（膠囊或卡片）；交叉淡入淡出時舊的那個還看得到，但不算。</summary>
    private FrameworkElement? _current;

    public OverlayWindow()
    {
        InitializeComponent();

        for (int i = 0; i < BarCount; i++)
        {
            _bars[i] = new Border
            {
                Width = BarWidth,
                Height = MinBarHeight,
                CornerRadius = new CornerRadius(BarWidth / 2),
                Background = Brushes.White,
                Margin = new Thickness(i == 0 ? 0 : BarGap, 0, 0, 0),
                VerticalAlignment = VerticalAlignment.Center,
            };
            Bars.Children.Add(_bars[i]);
        }

        _waveTimer = new DispatcherTimer(DispatcherPriority.Render) { Interval = TimeSpan.FromMilliseconds(33) };
        _waveTimer.Tick += (_, _) => UpdateBars();
        _toastTimer = new DispatcherTimer();
        _toastTimer.Tick += (_, _) => HideOverlay();

        SourceInitialized += (_, _) => MakeNonActivating();
        SizeChanged += (_, _) => Reposition();
    }

    /// <summary>按下 ✕。</summary>
    public event Action? CancelRequested;

    /// <summary>按下 ✓。</summary>
    public event Action? DoneRequested;

    public bool IsShowingToast => IsVisible && !_hiding && _current == Toast;

    // ---- 狀態 ----

    public void ShowListening()
    {
        StopToast();
        StopThinking();
        Array.Clear(_history);
        Array.Clear(_shown);
        _latestLevel = 0;
        _smoothedLevel = 0;
        UpdateBars();
        Motion.Set(Bars, OpacityProperty, 1);
        Bars.Visibility = Visibility.Visible;
        ThinkingText.Visibility = Visibility.Collapsed;
        Motion.Set(DoneButton, OpacityProperty, 1);
        DoneButton.Visibility = Visibility.Visible;
        ClearPillWidth();
        _waveTimer.Start();
        Present(Pill, Toast);
    }

    /// <summary>從任何執行緒呼叫都可以。</summary>
    public void SetLevel(float level) => _latestLevel = level;

    public void ShowThinking()
    {
        StopToast();
        _waveTimer.Stop();
        bool morph = IsVisible && !_hiding && Pill.Visibility == Visibility.Visible && Bars.Visibility == Visibility.Visible;
        if (morph)
        {
            // 口述中 → Thinking：波形淡出、文字淡入，✓ 淡出，膠囊寬度縮短
            double from = Pill.ActualWidth;
            Bars.Visibility = Visibility.Collapsed;
            ThinkingText.Visibility = Visibility.Visible;
            DoneButton.Visibility = Visibility.Collapsed;
            Pill.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
            double to = Pill.DesiredSize.Width;
            Motion.Animate(ThinkingText, OpacityProperty, 1, Motion.Standard, from: 0);
            AnimatePillWidth(from, to);
        }
        else
        {
            Bars.Visibility = Visibility.Collapsed;
            ThinkingText.Visibility = Visibility.Visible;
            Motion.Set(ThinkingText, OpacityProperty, 1);
            DoneButton.Visibility = Visibility.Collapsed;
            ClearPillWidth();
            Present(Pill, Toast);
        }

        var animation = new DoubleAnimation(-1, 1, TimeSpan.FromSeconds(1.4)) { RepeatBehavior = RepeatBehavior.Forever };
        Storyboard.SetTarget(animation, ThinkingText);
        Storyboard.SetTargetProperty(animation, new PropertyPath("Foreground.RelativeTransform.X"));
        _thinking = new Storyboard();
        _thinking.Children.Add(animation);
        _thinking.Begin();
    }

    public void ShowToast(ToastKind kind, string message, string? actionText = null, Action? action = null, TimeSpan? duration = null)
    {
        _waveTimer.Stop();
        StopThinking();
        bool replacing = IsVisible && !_hiding && Toast.Visibility == Visibility.Visible && Pill.Visibility != Visibility.Visible;

        ToastIcon.Text = kind switch
        {
            ToastKind.Cancelled => "", // Undo
            ToastKind.Copy => "",      // Copy
            ToastKind.Error => "",     // Error
            _ => "",                   // Info
        };
        ToastIcon.Foreground = kind == ToastKind.Error ? (Brush)FindResource("HudDanger") : (Brush)FindResource("HudSecondary");
        ToastText.Text = message;
        _toastAction = action;
        ToastAction.Content = actionText;
        ToastAction.Visibility = actionText is null ? Visibility.Collapsed : Visibility.Visible;

        _toastTimer.Stop();
        _toastTimer.Interval = duration ?? kind switch
        {
            ToastKind.Cancelled => TimeSpan.FromSeconds(4),
            ToastKind.Copy => TimeSpan.FromSeconds(10),
            ToastKind.Error => TimeSpan.FromSeconds(6),
            _ => TimeSpan.FromSeconds(3),
        };
        _toastTimer.Start();
        StartCountdown(kind == ToastKind.Cancelled ? _toastTimer.Interval : null);

        if (replacing)
        {
            // 換成另一張卡片：內容重新淡入
            Motion.Animate(ToastContent, OpacityProperty, 1, Motion.Quick, from: 0);
            Reposition();
        }
        else
        {
            Present(Toast, Pill);
        }
    }

    /// <summary>縮小淡出，播完才隱藏視窗。</summary>
    public void HideOverlay()
    {
        StopToast();
        if (!IsVisible || _hiding)
        {
            if (!IsVisible) FinishHide();
            return;
        }
        _hiding = true;
        int token = ++_transition;
        Motion.Animate(Root, OpacityProperty, 0, Motion.Exit, Motion.EaseIn, completed: () =>
        {
            if (token == _transition) FinishHide();
        });
        if (Motion.Enabled)
        {
            Motion.Animate(RootScale, ScaleTransform.ScaleXProperty, 0.94, Motion.Exit, Motion.EaseIn);
            Motion.Animate(RootScale, ScaleTransform.ScaleYProperty, 0.94, Motion.Exit, Motion.EaseIn);
            Motion.Animate(RootShift, TranslateTransform.YProperty, 4, Motion.Exit, Motion.EaseIn);
        }
    }

    private void FinishHide()
    {
        _hiding = false;
        _current = null;
        _waveTimer.Stop();
        StopThinking();
        StopCountdown();
        Pill.Visibility = Visibility.Collapsed;
        Toast.Visibility = Visibility.Collapsed;
        ClearPillWidth();
        Hide();
    }

    // ---- 動畫 ----

    /// <summary>
    /// 顯示 incoming。視窗沒顯示（或正在消失）時整個淡入放大；
    /// 已經顯示另一個元件時，兩個疊在一起交叉淡入淡出，舊的淡出後才收起來（視窗大小跟著縮回）。
    /// </summary>
    private void Present(FrameworkElement incoming, FrameworkElement outgoing)
    {
        int token = ++_transition;
        _current = incoming;
        bool appearing = !IsVisible || _hiding;
        _hiding = false;

        if (appearing)
        {
            outgoing.Visibility = Visibility.Collapsed;
            Motion.Set(outgoing, OpacityProperty, 1);
            incoming.Visibility = Visibility.Visible;
            Motion.Set(incoming, OpacityProperty, 1);
            if (!IsVisible) ShowOnCursorScreen();
            else Reposition();

            double startScale = Motion.Enabled ? 0.94 : 1;
            Motion.Animate(Root, OpacityProperty, 1, Motion.Standard, from: IsVisible && Root.Opacity < 1 ? Root.Opacity : 0);
            Motion.Animate(RootScale, ScaleTransform.ScaleXProperty, 1, Motion.Standard, Motion.Settle, from: Math.Min(RootScale.ScaleX, startScale));
            Motion.Animate(RootScale, ScaleTransform.ScaleYProperty, 1, Motion.Standard, Motion.Settle, from: Math.Min(RootScale.ScaleY, startScale));
            Motion.Animate(RootShift, TranslateTransform.YProperty, 0, Motion.Standard, from: Motion.Enabled ? 4 : 0);
            return;
        }

        incoming.Visibility = Visibility.Visible;
        if (incoming == outgoing) return;
        Motion.Animate(incoming, OpacityProperty, 1, Motion.Standard, from: 0);
        if (outgoing.Visibility == Visibility.Visible)
        {
            Motion.Animate(outgoing, OpacityProperty, 0, Motion.Quick, completed: () =>
            {
                if (token != _transition) return;
                outgoing.Visibility = Visibility.Collapsed;
                Motion.Set(outgoing, OpacityProperty, 1);
            });
        }
    }

    /// <summary>膠囊寬度從 from 平順地變成 to，結束後恢復自動寬度。</summary>
    private void AnimatePillWidth(double from, double to)
    {
        if (!Motion.Enabled || from <= 0 || Math.Abs(from - to) < 0.5)
        {
            ClearPillWidth();
            return;
        }
        int token = _transition;
        var animation = new DoubleAnimation(from, to, Motion.Standard) { EasingFunction = Motion.EaseOut };
        animation.Completed += (_, _) =>
        {
            if (token == _transition) ClearPillWidth();
        };
        Pill.BeginAnimation(WidthProperty, animation);
    }

    private void ClearPillWidth()
    {
        Pill.BeginAnimation(WidthProperty, null);
        Pill.Width = double.NaN;
    }

    private void StartCountdown(TimeSpan? duration)
    {
        if (duration is not { } length)
        {
            StopCountdown();
            return;
        }
        Countdown.Visibility = Visibility.Visible;
        CountdownScale.BeginAnimation(ScaleTransform.ScaleXProperty,
            new DoubleAnimation(1, 0, new Duration(length)));
    }

    private void StopCountdown()
    {
        CountdownScale.BeginAnimation(ScaleTransform.ScaleXProperty, null);
        CountdownScale.ScaleX = 1;
        Countdown.Visibility = Visibility.Collapsed;
    }

    private void StopToast()
    {
        _toastTimer.Stop();
        _toastAction = null;
    }

    private void StopThinking()
    {
        _thinking?.Stop();
        _thinking = null;
    }

    // ---- 波形 ----

    private void UpdateBars()
    {
        double level = Math.Clamp(_latestLevel, 0, 1);
        // 上升快、下降慢，看起來比較自然
        _smoothedLevel = level > _smoothedLevel ? level : _smoothedLevel * 0.82 + level * 0.18;
        Array.Copy(_history, 1, _history, 0, BarCount - 1);
        _history[BarCount - 1] = _smoothedLevel;

        for (int i = 0; i < BarCount; i++)
        {
            double value = _history[i];
            double target = value < SilenceLevel
                ? MinBarHeight
                : MinBarHeight + (MaxBarHeight - MinBarHeight) * Math.Min(1, value * 1.3) * BarShape[i];
            // 每一格往目標高度靠近一段，高度變化比較平順，不會一格一格跳
            _shown[i] = _shown[i] <= 0 ? target : _shown[i] + (target - _shown[i]) * 0.6;
            _bars[i].Height = _shown[i];
        }
    }

    // ---- 按鈕 ----

    private void OnCancelClick(object sender, RoutedEventArgs e) => CancelRequested?.Invoke();

    private void OnDoneClick(object sender, RoutedEventArgs e) => DoneRequested?.Invoke();

    private void OnToastActionClick(object sender, RoutedEventArgs e)
    {
        var action = _toastAction;
        HideOverlay();
        action?.Invoke();
    }

    private void OnToastCloseClick(object sender, RoutedEventArgs e) => HideOverlay();

    // ---- 視窗 ----

    private void MakeNonActivating()
    {
        var hwnd = new WindowInteropHelper(this).Handle;
        long style = GetWindowLongPtr(hwnd, GWL_EXSTYLE).ToInt64();
        style |= WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW | WS_EX_TOPMOST;
        SetWindowLongPtr(hwnd, GWL_EXSTYLE, new IntPtr(style));
        HwndSource.FromHwnd(hwnd)?.AddHook(WndProc);
    }

    private static IntPtr WndProc(IntPtr hwnd, int msg, IntPtr wParam, IntPtr lParam, ref bool handled)
    {
        if (msg == WM_MOUSEACTIVATE)
        {
            handled = true;
            return new IntPtr(MA_NOACTIVATE);
        }
        return IntPtr.Zero;
    }

    private void ShowOnCursorScreen()
    {
        GetCursorPos(out var cursor);
        var screen = System.Windows.Forms.Screen.FromPoint(new System.Drawing.Point(cursor.X, cursor.Y));
        var area = screen.WorkingArea;
        _targetWorkArea = new Rect(area.Left, area.Top, area.Width, area.Height);
        if (!IsVisible) Show();
        Reposition();
    }

    /// <summary>放在目標螢幕工作區的底部中央（實體像素）。</summary>
    private void Reposition()
    {
        if (_targetWorkArea is not { } area || !IsVisible) return;
        var hwnd = new WindowInteropHelper(this).Handle;
        if (hwnd == IntPtr.Zero || !GetWindowRect(hwnd, out var rect)) return;
        double scale = Math.Max(1, GetDpiForWindow(hwnd)) / 96.0;
        int x = (int)(area.Left + (area.Width - rect.Width) / 2);
        int y = (int)(area.Bottom - rect.Height - 24 * scale);
        SetWindowPos(hwnd, HWND_TOPMOST, x, y, 0, 0, SWP_NOSIZE | SWP_NOACTIVATE);
    }
}
