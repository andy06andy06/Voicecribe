using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Threading;
using static Voicecribe.App.Native.NativeMethods;

namespace Voicecribe.App.Overlay;

public enum ToastKind
{
    Info,
    Cancelled,
    Copy,
    Error,
}

/// <summary>螢幕底部、不搶焦點的浮動膠囊與提示卡片。</summary>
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
    private readonly DispatcherTimer _waveTimer;
    private readonly DispatcherTimer _toastTimer;
    private Storyboard? _thinking;
    private float _latestLevel;
    private double _smoothedLevel;
    private Action? _toastAction;
    private Rect? _targetWorkArea;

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

    public bool IsShowingToast => IsVisible && Toast.Visibility == Visibility.Visible;

    // ---- 狀態 ----

    public void ShowListening()
    {
        StopToast();
        StopThinking();
        Array.Clear(_history);
        _latestLevel = 0;
        _smoothedLevel = 0;
        UpdateBars();
        Bars.Visibility = Visibility.Visible;
        ThinkingText.Visibility = Visibility.Collapsed;
        DoneButton.Visibility = Visibility.Visible;
        Pill.Visibility = Visibility.Visible;
        Toast.Visibility = Visibility.Collapsed;
        _waveTimer.Start();
        ShowOnCursorScreen();
    }

    /// <summary>從任何執行緒呼叫都可以。</summary>
    public void SetLevel(float level) => _latestLevel = level;

    public void ShowThinking()
    {
        StopToast();
        _waveTimer.Stop();
        Bars.Visibility = Visibility.Collapsed;
        ThinkingText.Visibility = Visibility.Visible;
        DoneButton.Visibility = Visibility.Collapsed;
        Pill.Visibility = Visibility.Visible;
        Toast.Visibility = Visibility.Collapsed;

        var animation = new DoubleAnimation(-1, 1, TimeSpan.FromSeconds(1.4)) { RepeatBehavior = RepeatBehavior.Forever };
        Storyboard.SetTarget(animation, ThinkingText);
        Storyboard.SetTargetProperty(animation, new PropertyPath("Foreground.RelativeTransform.X"));
        _thinking = new Storyboard();
        _thinking.Children.Add(animation);
        _thinking.Begin();
        if (!IsVisible) ShowOnCursorScreen();
    }

    public void ShowToast(ToastKind kind, string message, string? actionText = null, Action? action = null, TimeSpan? duration = null)
    {
        _waveTimer.Stop();
        StopThinking();
        Pill.Visibility = Visibility.Collapsed;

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
        Toast.Visibility = Visibility.Visible;

        _toastTimer.Stop();
        _toastTimer.Interval = duration ?? kind switch
        {
            ToastKind.Cancelled => TimeSpan.FromSeconds(4),
            ToastKind.Copy => TimeSpan.FromSeconds(10),
            ToastKind.Error => TimeSpan.FromSeconds(6),
            _ => TimeSpan.FromSeconds(3),
        };
        _toastTimer.Start();
        if (!IsVisible) ShowOnCursorScreen();
        else Reposition();
    }

    public void HideOverlay()
    {
        _waveTimer.Stop();
        StopThinking();
        StopToast();
        Pill.Visibility = Visibility.Collapsed;
        Toast.Visibility = Visibility.Collapsed;
        Hide();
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
            _bars[i].Height = value < SilenceLevel
                ? MinBarHeight
                : MinBarHeight + (MaxBarHeight - MinBarHeight) * Math.Min(1, value * 1.3) * BarShape[i];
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
