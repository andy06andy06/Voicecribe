using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Threading;
using Voicecribe.App.Insert;
using Voicecribe.App.Theme;
using static Voicecribe.App.Native.NativeMethods;

namespace Voicecribe.App.Overlay;

/// <summary>處理中膠囊上的文字：目前在哪一步。</summary>
public enum ThinkingStage
{
    Transcribing,
    Polishing,
}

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
    /// <summary>回答卡片的寬度：螢幕工作區寬度的 45%，介於 520 與 900 之間。</summary>
    public const double MinAnswerWidth = 520;
    public const double MaxAnswerWidth = 900;
    private const double AnswerWidthRatio = 0.45;

    // 波形和 Mac 版相同：13 條、寬 52、高 18；中間的條比較高，左右對稱遞減；沒有聲音時是一排淡淡的點。
    private const int BarCount = 13;
    private const double BarWidth = 2;
    private const double BarGap = 2;
    private const double MinBarHeight = 4;
    private const double MaxBarHeight = 18;
    private const double DotSize = 2;
    private const double SilenceLevel = 0.06;
    private static readonly double[] BarShape = Enumerable.Range(0, BarCount)
        .Select(i => 0.35 + 0.65 * Math.Sin((double)i / (BarCount - 1) * Math.PI)).ToArray();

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
        // 視窗固定成放得下所有元件的大小（高度見 XAML 的 MinHeight，內容更高時才長高）：
        // 透明視窗一改變大小，舊畫面會先出現在新位置，看起來就是跳一下。透明的部分滑鼠點得穿。
        Width = MaxAnswerWidth + Root.Margin.Left + Root.Margin.Right;
        DataObject.AddCopyingHandler(AnswerText, OnAnswerCopying);

        for (int i = 0; i < BarCount; i++)
        {
            _bars[i] = new Border
            {
                Width = BarWidth,
                Height = DotSize,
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

    /// <summary>直接問：按下「已附上選取內容」的 ✕。</summary>
    public event Action? DetachSelectionRequested;

    /// <summary>回答卡片：按下「複製」。</summary>
    public event Action? AnswerCopyRequested;

    /// <summary>回答卡片：按下 ✕ 或「關閉」。</summary>
    public event Action? AnswerCloseRequested;

    /// <summary>回答卡片被其他卡片或膠囊換掉了（不是按「關閉」）。</summary>
    public event Action? AnswerReplaced;

    public bool IsShowingToast => IsVisible && !_hiding && _current == Toast;

    public bool IsShowingAnswer => IsVisible && !_hiding && _current == AnswerCard;

    /// <summary>膠囊、提示卡片、回答卡片疊在同一格，一次只顯示一個。</summary>
    private FrameworkElement[] Surfaces => [Pill, Toast, AnswerCard];

    // ---- 狀態 ----

    /// <summary>口述中。asking 時顯示「問答」標籤；selection 不是 null 時顯示「已附上選取內容」。</summary>
    public void ShowListening(bool asking = false, string? selection = null)
    {
        AskBadge.Visibility = asking ? Visibility.Visible : Visibility.Collapsed;
        SelectionChip.Visibility = asking && selection is not null ? Visibility.Visible : Visibility.Collapsed;
        SelectionChip.ToolTip = selection is null ? null : Preview(selection, 3);
        ShowListeningCore();
    }

    /// <summary>直接問：不附上選取內容（標籤淡出）。</summary>
    public void HideSelectionChip()
    {
        if (SelectionChip.Visibility != Visibility.Visible) return;
        Motion.Animate(SelectionChip, OpacityProperty, 0, Motion.Quick, completed: () =>
        {
            SelectionChip.Visibility = Visibility.Collapsed;
            Motion.Set(SelectionChip, OpacityProperty, 1);
        });
    }

    private void ShowListeningCore()
    {
        StopToast();
        StopThinking();
        Array.Clear(_history);
        Array.Clear(_shown);
        _latestLevel = 0;
        _smoothedLevel = 0;
        UpdateBars();
        Motion.Set(Bars, OpacityProperty, 1);
        WaveArea.Visibility = Visibility.Visible;
        ThinkingText.Visibility = Visibility.Collapsed;
        ShimmerLayer.Visibility = Visibility.Collapsed;
        CancelButton.Visibility = Visibility.Visible;
        Motion.Set(DoneButton, OpacityProperty, 1);
        DoneButton.Visibility = Visibility.Visible;
        ClearPillWidth();
        _waveTimer.Start();
        Present(Pill);
    }

    /// <summary>從任何執行緒呼叫都可以。</summary>
    public void SetLevel(float level) => _latestLevel = level;

    public void ShowThinking(ThinkingStage stage = ThinkingStage.Transcribing)
    {
        StopToast();
        ThinkingLabel.Text = LabelFor(stage);
        ThinkingLabel.Opacity = 1;
        _waveTimer.Stop();
        bool morph = IsVisible && !_hiding && Pill.Visibility == Visibility.Visible && WaveArea.Visibility == Visibility.Visible;
        // Thinking 和 Mac 版一樣只有文字（Esc 照樣可以取消），一道亮帶由左往右掃過膠囊
        double from = PillBody.ActualWidth;
        SelectionChip.Visibility = Visibility.Collapsed;
        AskBadge.Visibility = Visibility.Collapsed;
        WaveArea.Visibility = Visibility.Collapsed;
        CancelButton.Visibility = Visibility.Collapsed;
        DoneButton.Visibility = Visibility.Collapsed;
        ThinkingText.Visibility = Visibility.Visible;
        ShimmerLayer.Visibility = Visibility.Visible;
        if (morph)
        {
            // 口述中 → Thinking：按鈕和波形換成文字，膠囊寬度縮短
            PillBody.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
            double to = PillBody.DesiredSize.Width;
            Motion.Animate(ThinkingText, OpacityProperty, 1, Motion.Standard, from: 0);
            AnimatePillWidth(from, to);
        }
        else
        {
            Motion.Set(ThinkingText, OpacityProperty, 1);
            ClearPillWidth();
            Present(Pill);
        }

        _thinking = new Storyboard();
        // 亮帶掃過每秒 30 格就很順；不限制的話 WPF 會跟著螢幕更新率（60～144 次／秒）重畫
        Timeline.SetDesiredFrameRate(_thinking, 30);
        if (Motion.Enabled)
        {
            var sweep = new DoubleAnimation(-1, 1, TimeSpan.FromSeconds(1.4)) { RepeatBehavior = RepeatBehavior.Forever };
            Storyboard.SetTarget(sweep, ShimmerLayer);
            Storyboard.SetTargetProperty(sweep, new PropertyPath("Background.RelativeTransform.X"));
            _thinking.Children.Add(sweep);
        }
        else
        {
            // 減少動態效果：亮帶停在中間，整層緩慢明暗呼吸
            ShimmerShift.X = 0;
            var breathe = new DoubleAnimation(0.3, 0.7, TimeSpan.FromSeconds(0.7)) { AutoReverse = true, RepeatBehavior = RepeatBehavior.Forever };
            Storyboard.SetTarget(breathe, ShimmerLayer);
            Storyboard.SetTargetProperty(breathe, new PropertyPath(OpacityProperty));
            _thinking.Children.Add(breathe);
        }
        _thinking.Begin();
    }

    /// <summary>處理中換到下一步（例如轉文字 → 整理）：膠囊寬度不變，文字淡入。</summary>
    public void SetThinkingStage(ThinkingStage stage)
    {
        var label = LabelFor(stage);
        if (ThinkingLabel.Text == label) return;
        ThinkingLabel.Text = label;
        if (Motion.Enabled && ThinkingText.Visibility == Visibility.Visible)
            Motion.Animate(ThinkingLabel, OpacityProperty, 1, Motion.Standard, from: 0);
    }

    private static string LabelFor(ThinkingStage stage) => stage switch
    {
        ThinkingStage.Polishing => "整理中",
        _ => "轉文字中",
    };

    public void ShowToast(ToastKind kind, string message, string? actionText = null, Action? action = null, TimeSpan? duration = null)
    {
        _waveTimer.Stop();
        StopThinking();
        bool replacing = IsVisible && !_hiding && _current == Toast;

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
            Present(Toast);
        }
    }

    // ---- 直接問的回答卡片 ----

    private string _answer = "";
    private bool _streaming;
    private bool _activatable;

    /// <summary>顯示回答卡片：問題，回答區先顯示「思考中…」。</summary>
    public void ShowAnswer(string question)
    {
        _waveTimer.Stop();
        StopThinking();
        StopToast();
        AnswerQuestion.Text = question;
        AnswerQuestion.ToolTip = question;
        _answer = "";
        _streaming = true;
        AnswerParagraph.Inlines.Clear();
        AnswerText.Visibility = Visibility.Collapsed;
        AnswerStatus.Text = "思考中…";
        AnswerStatus.Foreground = (Brush)FindResource("HudSecondary");
        AnswerStatus.Visibility = Visibility.Visible;
        AnswerCopyButton.Content = "複製";
        AnswerCopyButton.IsEnabled = false;
        UpdateAnswerSize();
        Present(AnswerCard);
    }

    /// <summary>更新回答（目前為止的全文）。streaming 時在最後顯示游標。</summary>
    public void UpdateAnswer(string text, bool streaming)
    {
        _answer = text;
        _streaming = streaming;
        bool atBottom = AnswerText.Visibility != Visibility.Visible
            || AnswerText.VerticalOffset >= AnswerText.ExtentHeight - AnswerText.ViewportHeight - 4;
        AnswerStatus.Visibility = Visibility.Collapsed;
        AnswerText.Visibility = Visibility.Visible;
        AnswerFormatter.Render(AnswerParagraph.Inlines, text, streaming);
        AnswerCopyButton.IsEnabled = !streaming && text.Length > 0;
        // 使用者沒有往上捲的話，跟著新的內容捲到最下面
        if (atBottom && streaming)
            Dispatcher.BeginInvoke(() => AnswerText.ScrollToEnd(), DispatcherPriority.Loaded);
    }

    /// <summary>回答失敗：顯示錯誤，「複製」改成複製問題。</summary>
    public void ShowAnswerError(string message)
    {
        _streaming = false;
        AnswerStatus.Text = message;
        AnswerStatus.Foreground = (Brush)FindResource("HudDanger");
        AnswerStatus.Visibility = Visibility.Visible;
        AnswerText.Visibility = string.IsNullOrEmpty(_answer) ? Visibility.Collapsed : Visibility.Visible;
        if (!string.IsNullOrEmpty(_answer)) AnswerFormatter.Render(AnswerParagraph.Inlines, _answer, false);
        AnswerCopyButton.Content = "複製問題";
        AnswerCopyButton.IsEnabled = true;
    }

    /// <summary>「複製」按下後短暫顯示「已複製」。</summary>
    public async void ShowAnswerCopied()
    {
        var original = AnswerCopyButton.Content;
        AnswerCopyButton.Content = "已複製";
        await Task.Delay(1500);
        if (Equals(AnswerCopyButton.Content, "已複製")) AnswerCopyButton.Content = original;
    }

    /// <summary>
    /// 卡片寬度依螢幕工作區寬度（45%，介於 520 與 900 之間）；
    /// 回答區最多佔螢幕工作區高度的四分之一（扣掉問題列與按鈕），超過就捲動。
    /// </summary>
    private void UpdateAnswerSize()
    {
        GetCursorPos(out var cursor);
        var area = System.Windows.Forms.Screen.FromPoint(new System.Drawing.Point(cursor.X, cursor.Y)).WorkingArea;
        var dpi = VisualTreeHelper.GetDpi(this);
        double scaleX = dpi.DpiScaleX > 0 ? dpi.DpiScaleX : 1;
        double scaleY = dpi.DpiScaleY > 0 ? dpi.DpiScaleY : 1;
        AnswerCard.Width = AnswerWidthFor(area.Width / scaleX);
        AnswerText.MaxHeight = Math.Max(120, area.Height / scaleY / 4 - 100);
    }

    /// <summary>工作區寬度（DIP）對應的卡片寬度。</summary>
    internal static double AnswerWidthFor(double workAreaWidth) =>
        Math.Clamp(Math.Round(workAreaWidth * AnswerWidthRatio), MinAnswerWidth, MaxAnswerWidth);

    /// <summary>目前回答區選取的文字（純文字）。</summary>
    internal string SelectedAnswerText => AnswerText.Selection.IsEmpty ? "" : AnswerText.Selection.Text.Trim();

    /// <summary>測試用：選取回答的第 start 個字開始的 length 個字。</summary>
    internal void SelectAnswerForTesting(int start, int length)
    {
        var from = AnswerText.Document.ContentStart.GetPositionAtOffset(start + 2) ?? AnswerText.Document.ContentStart;
        var to = from.GetPositionAtOffset(length) ?? AnswerText.Document.ContentEnd;
        AnswerText.Selection.Select(from, to);
    }

    /// <summary>前幾行（給提示與收合時顯示）。</summary>
    private static string Preview(string text, int lines)
    {
        var parts = text.Replace("\r\n", "\n").Trim().Split('\n');
        var shown = string.Join("\n", parts.Take(lines));
        return parts.Length > lines ? shown + "…" : shown;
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
        AnswerCard.Visibility = Visibility.Collapsed;
        ClearPillWidth();
        RestoreNonActivating();
        Hide();
    }

    // ---- 動畫 ----

    /// <summary>
    /// 顯示 incoming。視窗沒顯示（或正在消失）時整個淡入放大；
    /// 已經顯示另一個元件時，兩個疊在一起交叉淡入淡出，舊的淡出後才收起來（視窗大小跟著縮回）。
    /// </summary>
    private void Present(FrameworkElement incoming)
    {
        int token = ++_transition;
        var previous = _current;
        _current = incoming;
        bool appearing = !IsVisible || _hiding;
        _hiding = false;
        if (!appearing && previous == AnswerCard && incoming != AnswerCard) AnswerReplaced?.Invoke();

        if (appearing)
        {
            foreach (var other in Surfaces)
            {
                if (other == incoming) continue;
                other.Visibility = Visibility.Collapsed;
                Motion.Set(other, OpacityProperty, 1);
            }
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
        if (incoming == previous) return;
        Motion.Animate(incoming, OpacityProperty, 1, Motion.Standard, from: 0);
        foreach (var outgoing in Surfaces)
        {
            if (outgoing == incoming || outgoing.Visibility != Visibility.Visible) continue;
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
        PillBody.BeginAnimation(WidthProperty, animation);
    }

    private void ClearPillWidth()
    {
        PillBody.BeginAnimation(WidthProperty, null);
        PillBody.Width = double.NaN;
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
        Motion.Set(ShimmerLayer, OpacityProperty, 1);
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
            bool silent = value < SilenceLevel;
            double target = silent
                ? DotSize
                : Math.Max(MinBarHeight, MaxBarHeight * Math.Min(1, value * BarShape[i] * 1.3));
            // 每一格往目標高度靠近一段，高度變化比較平順，不會一格一格跳
            _shown[i] = _shown[i] <= 0 ? target : _shown[i] + (target - _shown[i]) * 0.6;
            _bars[i].Height = _shown[i];
            _bars[i].Opacity = silent ? 0.55 : 1;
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

    private void OnDetachSelectionClick(object sender, RoutedEventArgs e) => DetachSelectionRequested?.Invoke();

    private void OnAnswerCopyClick(object sender, RoutedEventArgs e) => AnswerCopyRequested?.Invoke();

    private void OnAnswerCloseClick(object sender, RoutedEventArgs e) => AnswerCloseRequested?.Invoke();

    // ---- 選取回答 ----

    /// <summary>
    /// 卡片平常不搶焦點。按在回答區時才讓視窗取得焦點，
    /// 這樣才能用滑鼠選取、Ctrl+C、Ctrl+A。卡片收起來時恢復成不搶焦點。
    /// </summary>
    private void OnAnswerTextMouseDown(object sender, MouseButtonEventArgs e) => AllowActivation();

    private void AllowActivation()
    {
        if (_activatable) return;
        _activatable = true;
        SetNoActivate(false);
        if (!IsActive) Activate();
    }

    private void RestoreNonActivating()
    {
        if (!_activatable) return;
        _activatable = false;
        SetNoActivate(true);
    }

    private void SetNoActivate(bool on)
    {
        var hwnd = new WindowInteropHelper(this).Handle;
        if (hwnd == IntPtr.Zero) return;
        long style = GetWindowLongPtr(hwnd, GWL_EXSTYLE).ToInt64();
        style = on ? style | WS_EX_NOACTIVATE : style & ~(long)WS_EX_NOACTIVATE;
        SetWindowLongPtr(hwnd, GWL_EXSTYLE, new IntPtr(style));
    }

    /// <summary>複製一律只放純文字（RichTextBox 預設會帶 RTF，貼到 Word 會是白字）。</summary>
    private void OnAnswerCopying(object sender, DataObjectCopyingEventArgs e)
    {
        e.CancelCommand();
        if (e.IsDragDrop) return;
        CopySelectedAnswer();
    }

    private async void CopySelectedAnswer()
    {
        var text = SelectedAnswerText;
        if (text.Length == 0) return;
        if (await TextInserter.CopyAsync(text)) ShowAnswerCopied();
    }

    private void OnAnswerMenuOpening(object sender, ContextMenuEventArgs e)
    {
        AllowActivation();
        AnswerMenuCopy.IsEnabled = !AnswerText.Selection.IsEmpty;
    }

    private void OnAnswerMenuCopy(object sender, RoutedEventArgs e) => CopySelectedAnswer();

    private void OnAnswerMenuSelectAll(object sender, RoutedEventArgs e)
    {
        AnswerText.Focus();
        AnswerText.SelectAll();
    }

    // ---- 視窗 ----

    private void MakeNonActivating()
    {
        var hwnd = new WindowInteropHelper(this).Handle;
        long style = GetWindowLongPtr(hwnd, GWL_EXSTYLE).ToInt64();
        style |= WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW | WS_EX_TOPMOST;
        SetWindowLongPtr(hwnd, GWL_EXSTYLE, new IntPtr(style));
        HwndSource.FromHwnd(hwnd)?.AddHook(WndProc);
    }

    private IntPtr WndProc(IntPtr hwnd, int msg, IntPtr wParam, IntPtr lParam, ref bool handled)
    {
        if (msg == WM_WINDOWPOSCHANGING)
        {
            KeepAnchored(hwnd, lParam);
            return IntPtr.Zero;
        }
        if (msg == WM_MOUSEACTIVATE)
        {
            handled = true;
            // 按在回答區（選取文字）時才讓卡片取得焦點，其他地方一律不搶焦點
            bool onAnswer = _current == AnswerCard && AnswerText.IsVisible && AnswerText.IsMouseOver;
            if (onAnswer && !_activatable)
            {
                _activatable = true;
                SetNoActivate(false);
            }
            return new IntPtr(_activatable ? MA_ACTIVATE : MA_NOACTIVATE);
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

    /// <summary>
    /// 視窗每次要改變大小或位置時（回答逐字變長、換卡片、顯示、換到不同 DPI 的螢幕），
    /// 在同一次變動裡就把位置算成「新大小的底部中央」。
    /// 原本是大小先變（往下長）、SizeChanged 之後才移回去，中間會先閃到別的位置，看起來像亂跳。
    /// </summary>
    private void KeepAnchored(IntPtr hwnd, IntPtr lParam)
    {
        if (_targetWorkArea is not { } area) return;
        var pos = Marshal.PtrToStructure<WINDOWPOS>(lParam);
        int width = pos.cx, height = pos.cy;
        if ((pos.flags & SWP_NOSIZE) != 0)
        {
            if (!GetWindowRect(hwnd, out var rect)) return;
            width = rect.Width;
            height = rect.Height;
        }
        if (width <= 0 || height <= 0) return;
        double scale = Math.Max(1, GetDpiForWindow(hwnd)) / 96.0;
        pos.x = (int)(area.Left + (area.Width - width) / 2);
        pos.y = (int)(area.Bottom - height - 24 * scale);
        pos.flags &= ~SWP_NOMOVE;
        Marshal.StructureToPtr(pos, lParam, false);
    }

    /// <summary>放在目標螢幕工作區的底部中央（實體像素）。</summary>
    private void Reposition()
    {
        if (_targetWorkArea is not { } area || !IsVisible) return;
        var hwnd = new WindowInteropHelper(this).Handle;
        if (hwnd == IntPtr.Zero) return;
        // 移到縮放比例不同的螢幕時，大小會跟著變，用新的比例再放一次
        for (int pass = 0; pass < 2; pass++)
        {
            uint dpi = GetDpiForWindow(hwnd);
            double scale = Math.Max(1, dpi) / 96.0;
            // 用排版後的大小，不用 GetWindowRect：SizeChanged 時視窗還是舊的大小，算出來的位置會慢一步
            int x = (int)(area.Left + (area.Width - ActualWidth * scale) / 2);
            int y = (int)(area.Bottom - (ActualHeight + 24) * scale);
            SetWindowPos(hwnd, HWND_TOPMOST, x, y, 0, 0, SWP_NOSIZE | SWP_NOACTIVATE);
            if (GetDpiForWindow(hwnd) == dpi) break;
        }
    }
}
