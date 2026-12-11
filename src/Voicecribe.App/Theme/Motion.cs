using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using System.Windows.Media.Animation;

namespace Voicecribe.App.Theme;

/// <summary>
/// 共用的動畫：時間短（0.15–0.3 秒）、幅度小，接近系統原生的感覺。
/// Windows 設定裡關掉「動畫效果」時，只保留淡入淡出，不做位移與縮放。
/// </summary>
public static class Motion
{
    public static readonly Duration Hover = new(TimeSpan.FromMilliseconds(150));
    public static readonly Duration Quick = new(TimeSpan.FromMilliseconds(220));
    public static readonly Duration Standard = new(TimeSpan.FromMilliseconds(300));
    public static readonly Duration Exit = new(TimeSpan.FromMilliseconds(200));

    /// <summary>
    /// 跳過所有動畫，直接套用結果。截圖測試用：CI 的工作階段不一定有畫面更新，動畫可能停在第一格。
    /// </summary>
    public static bool Instant { get; set; }

    /// <summary>系統的「動畫效果」是否開啟（位移與縮放只在開啟時才做）。</summary>
    public static bool Enabled => !Instant && SystemParameters.ClientAreaAnimation;

    public static IEasingFunction EaseOut => new CubicEase { EasingMode = EasingMode.EaseOut };
    public static IEasingFunction EaseIn => new CubicEase { EasingMode = EasingMode.EaseIn };

    /// <summary>稍微回彈一點點，用在出現的動畫。</summary>
    public static IEasingFunction Settle => new BackEase { EasingMode = EasingMode.EaseOut, Amplitude = 0.25 };

    /// <summary>把屬性動畫到目標值；結束後放開動畫、把值固定在目標值。</summary>
    public static void Animate(Animatable target, DependencyProperty property, double to, Duration duration,
        IEasingFunction? easing = null, double? from = null, Action? completed = null)
    {
        if (Instant)
        {
            target.BeginAnimation(property, null);
            target.SetValue(property, to);
            completed?.Invoke();
            return;
        }
        var animation = new DoubleAnimation(to, duration) { EasingFunction = easing ?? EaseOut };
        if (from is { } start) animation.From = start;
        animation.Completed += (_, _) =>
        {
            target.BeginAnimation(property, null);
            target.SetValue(property, to);
            completed?.Invoke();
        };
        target.BeginAnimation(property, animation);
    }

    /// <inheritdoc cref="Animate(Animatable, DependencyProperty, double, Duration, IEasingFunction?, double?, Action?)"/>
    public static void Animate(UIElement target, DependencyProperty property, double to, Duration duration,
        IEasingFunction? easing = null, double? from = null, Action? completed = null)
    {
        if (Instant)
        {
            target.BeginAnimation(property, null);
            target.SetValue(property, to);
            completed?.Invoke();
            return;
        }
        var animation = new DoubleAnimation(to, duration) { EasingFunction = easing ?? EaseOut };
        if (from is { } start) animation.From = start;
        animation.Completed += (_, _) =>
        {
            target.BeginAnimation(property, null);
            target.SetValue(property, to);
            completed?.Invoke();
        };
        target.BeginAnimation(property, animation);
    }

    /// <summary>停止屬性上的動畫，直接設成某個值。</summary>
    public static void Set(UIElement target, DependencyProperty property, double value)
    {
        target.BeginAnimation(property, null);
        target.SetValue(property, value);
    }

    /// <summary>從稍微下方淡入（展開的說明、錯誤訊息、測試結果）。</summary>
    public static void Reveal(UIElement element, double offsetY = 6)
    {
        Animate(element, UIElement.OpacityProperty, 1, Standard, from: 0);
        if (!Enabled) return;
        var shift = Translate(element);
        Animate(shift, TranslateTransform.YProperty, 0, Standard, from: offsetY);
    }

    /// <summary>從稍微縮小淡入（新增的卡片、勾勾）。</summary>
    public static void Pop(UIElement element, double fromScale = 0.96)
    {
        Animate(element, UIElement.OpacityProperty, 1, Standard, from: 0);
        if (!Enabled) return;
        var scale = Scale(element);
        Animate(scale, ScaleTransform.ScaleXProperty, 1, Standard, Settle, fromScale);
        Animate(scale, ScaleTransform.ScaleYProperty, 1, Standard, Settle, fromScale);
    }

    /// <summary>淡出並把高度收起來，再呼叫 completed（刪除一列時）。</summary>
    public static void CollapseAway(FrameworkElement element, Action completed)
    {
        if (!Enabled)
        {
            Animate(element, UIElement.OpacityProperty, 0, Quick, completed: completed);
            return;
        }
        var squash = new ScaleTransform(1, 1);
        element.LayoutTransform = squash;
        Animate(element, UIElement.OpacityProperty, 0, Quick);
        Animate(squash, ScaleTransform.ScaleYProperty, 0, Standard, completed: completed);
    }

    /// <summary>淡出並稍微縮小，再呼叫 completed（刪除卡片時）。</summary>
    public static void PopAway(UIElement element, Action completed)
    {
        Animate(element, UIElement.OpacityProperty, 0, Quick, EaseIn, completed: completed);
        if (!Enabled) return;
        var scale = Scale(element);
        Animate(scale, ScaleTransform.ScaleXProperty, 0.96, Quick, EaseIn);
        Animate(scale, ScaleTransform.ScaleYProperty, 0.96, Quick, EaseIn);
    }

    /// <summary>元件已經有 TranslateTransform 就沿用，沒有就加一個。</summary>
    public static TranslateTransform Translate(UIElement element)
    {
        if (element.RenderTransform is TranslateTransform existing && !existing.IsFrozen) return existing;
        var shift = new TranslateTransform();
        element.RenderTransform = shift;
        return shift;
    }

    /// <summary>元件已經有 ScaleTransform 就沿用，沒有就加一個（以中心縮放）。</summary>
    public static ScaleTransform Scale(UIElement element)
    {
        element.RenderTransformOrigin = new Point(0.5, 0.5);
        if (element.RenderTransform is ScaleTransform existing && !existing.IsFrozen) return existing;
        var scale = new ScaleTransform(1, 1);
        element.RenderTransform = scale;
        return scale;
    }
}

/// <summary>
/// 側欄的選取背景：一塊圓角色塊放在選項後面，換選項時滑到新的位置。
/// 只有這塊背景有動畫，頁面內容本身不做動畫。
/// </summary>
public sealed class SelectionIndicator
{
    private readonly FrameworkElement _host;
    private readonly Border _indicator;
    private readonly TranslateTransform _shift = new();
    private ToggleButton? _current;
    private bool _placed;

    public SelectionIndicator(FrameworkElement host, Border indicator, IEnumerable<ToggleButton> items)
    {
        _host = host;
        _indicator = indicator;
        _indicator.RenderTransform = _shift;
        _indicator.VerticalAlignment = VerticalAlignment.Top;
        _indicator.IsHitTestVisible = false;
        _indicator.Opacity = 0;

        foreach (var item in items)
        {
            if (item.IsChecked == true) _current = item;
            var target = item;
            item.Checked += (_, _) => MoveTo(target, animated: true);
        }
        _host.Loaded += (_, _) => Refresh();
        _host.SizeChanged += (_, _) => Refresh();
        // 視窗還沒顯示（例如截圖測試只做排版）時，第一次排版完成就放好
        _host.LayoutUpdated += (_, _) =>
        {
            if (!_placed) Refresh();
        };
    }

    private void Refresh()
    {
        if (_current is not null) MoveTo(_current, animated: false);
    }

    private void MoveTo(ToggleButton item, bool animated)
    {
        _current = item;
        // 還沒排版：等 SizeChanged／LayoutUpdated 時再放
        if (item.ActualHeight <= 0 || !_host.IsAncestorOf(item)) return;

        double top = item.TranslatePoint(new Point(0, 0), _host).Y;
        _indicator.Height = item.ActualHeight;
        _indicator.Opacity = 1;

        if (animated && _placed && Motion.Enabled)
        {
            Motion.Animate(_shift, TranslateTransform.YProperty, top, Motion.Quick);
        }
        else
        {
            _shift.BeginAnimation(TranslateTransform.YProperty, null);
            _shift.Y = top;
        }
        _placed = true;
    }
}
