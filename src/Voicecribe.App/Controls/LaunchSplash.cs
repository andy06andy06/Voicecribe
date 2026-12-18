using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Shapes;

namespace Voicecribe.App.Controls;

/// <summary>
/// 開啟 App 時蓋在主視窗上的開場動畫（不到 1 秒）：App 圖示的主體（音波＋文字線，不含深色底）淡入，
/// 左邊四條音波從左到右依序伸縮一輪，接著整層淡出露出首頁。
/// 平常是隱藏的；系統關閉動畫效果時不播。
/// </summary>
public sealed class LaunchSplash : Grid
{
    /// <summary>主體的寬度；高度依畫布的比例。</summary>
    private const double IconWidth = 150;
    private const double GlyphWidth = 292;
    private const double CanvasHeight = 300;
    private const double Padding = (CanvasHeight - 210) / 2;
    private const double OriginX = 110;
    private const double OriginY = 150;
    /// <summary>四條音波：圖示座標的 x、y、高度（寬 21、圓角 10.5）。</summary>
    private static readonly (double X, double Y, double H)[] Bars =
        [(117, 226, 60), (153, 185, 141), (190, 155, 200), (227, 201, 110)];
    private static readonly Color BarTop = Color.FromRgb(0x8F, 0x9D, 0xFF);
    private static readonly Color BarBottom = Color.FromRgb(0x4C, 0x5C, 0xF5);

    private readonly Viewbox _icon;
    private readonly ScaleTransform _iconScale = new(1, 1);
    private readonly List<ScaleTransform> _barScales = [];

    public LaunchSplash()
    {
        Visibility = Visibility.Collapsed;
        SetResourceReference(BackgroundProperty, "FocusBg");

        // 座標和 AppGlyph 相同（512 × 512 的圖示中，主體在 (110, 150) 起、292 × 210 的範圍），
        // 上下各多留 Padding 給拉長的音波。
        var canvas = new Canvas { Width = GlyphWidth, Height = CanvasHeight };

        // 四條音波：漸層對齊整個主體的高度，而不是每一條自己的高度
        foreach (var (x, y, h) in Bars)
        {
            double top = y - OriginY + Padding;
            var brush = new LinearGradientBrush(BarTop, BarBottom, 90)
            {
                MappingMode = BrushMappingMode.Absolute,
                StartPoint = new Point(0, Padding - top),
                EndPoint = new Point(0, Padding + 210 - top),
            };
            brush.Freeze();
            var bar = Rounded(x - OriginX, top, 21, h, brush);
            var scale = new ScaleTransform(1, 1);
            bar.RenderTransformOrigin = new Point(0.5, 0.5);
            bar.RenderTransform = scale;
            _barScales.Add(scale);
            canvas.Children.Add(bar);
        }

        // 三條文字線：顏色跟著主題（淺色時是深灰）
        foreach (var (y, w, key) in new[] { (196.0, 116.0, "GlyphLine1"), (245, 96, "GlyphLine2"), (294, 65, "GlyphLine3") })
        {
            var line = Rounded(280 - OriginX, y - OriginY + Padding, w, 21, null);
            line.SetResourceReference(Shape.FillProperty, key);
            canvas.Children.Add(line);
        }

        _icon = new Viewbox
        {
            Width = IconWidth,
            Height = IconWidth * CanvasHeight / GlyphWidth,
            Stretch = Stretch.Uniform,
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center,
            RenderTransformOrigin = new Point(0.5, 0.5),
            RenderTransform = _iconScale,
            Child = canvas,
        };
        Children.Add(_icon);
    }

    /// <summary>先蓋住內容（圖示還沒出現），等視窗畫出來之後再呼叫 Play。</summary>
    public void Prepare()
    {
        if (!SystemParameters.ClientAreaAnimation) return;
        Visibility = Visibility.Visible;
        Opacity = 1;
        _icon.Opacity = 0;
    }

    /// <summary>播放動畫，結束後隱藏自己。</summary>
    public void Play()
    {
        if (Visibility != Visibility.Visible) return;

        Animate(_icon, OpacityProperty, 0, (0, 0), (0.12, 1));
        var grow = Keys(0, (0, 0.9), (0.15, 1), (0.70, 1), (0.95, 1.06));
        _iconScale.BeginAnimation(ScaleTransform.ScaleXProperty, grow);
        _iconScale.BeginAnimation(ScaleTransform.ScaleYProperty, grow.Clone());

        // 四條音波從左到右依序：拉長、縮短、回原狀
        for (int i = 0; i < _barScales.Count; i++)
        {
            var wave = Keys(0.10 + i * 0.07, (0, 1), (0.10, 1.35), (0.21, 0.62), (0.32, 1));
            wave.FillBehavior = FillBehavior.Stop;
            _barScales[i].BeginAnimation(ScaleTransform.ScaleYProperty, wave);
        }

        var fade = Keys(0, (0, 1), (0.70, 1), (0.95, 0));
        fade.Completed += (_, _) => Finish();
        BeginAnimation(OpacityProperty, fade);
    }

    private void Finish()
    {
        Visibility = Visibility.Collapsed;
        BeginAnimation(OpacityProperty, null);
        _icon.BeginAnimation(OpacityProperty, null);
        _iconScale.BeginAnimation(ScaleTransform.ScaleXProperty, null);
        _iconScale.BeginAnimation(ScaleTransform.ScaleYProperty, null);
        Opacity = 1;
        _icon.Opacity = 1;
    }

    /// <summary>測試用：顯示靜止的開場畫面（音波拉長的那一刻）。</summary>
    internal void ShowForTesting()
    {
        Visibility = Visibility.Visible;
        Opacity = 1;
        _icon.Opacity = 1;
        _barScales[1].ScaleY = 1.35;
        _barScales[2].ScaleY = 0.8;
    }

    internal void HideForTesting()
    {
        foreach (var scale in _barScales) scale.ScaleY = 1;
        Visibility = Visibility.Collapsed;
    }

    private static void Animate(UIElement target, DependencyProperty property, double begin, params (double T, double V)[] frames) =>
        target.BeginAnimation(property, Keys(begin, frames));

    private static DoubleAnimationUsingKeyFrames Keys(double begin, params (double T, double V)[] frames)
    {
        var animation = new DoubleAnimationUsingKeyFrames { BeginTime = TimeSpan.FromSeconds(begin) };
        var ease = new SineEase { EasingMode = EasingMode.EaseInOut };
        foreach (var (t, v) in frames)
            animation.KeyFrames.Add(new EasingDoubleKeyFrame(v, KeyTime.FromTimeSpan(TimeSpan.FromSeconds(t)), ease));
        return animation;
    }

    private static Rectangle Rounded(double x, double y, double width, double height, Brush? fill)
    {
        var rect = new Rectangle { Width = width, Height = height, RadiusX = 10.5, RadiusY = 10.5 };
        if (fill is not null) rect.Fill = fill;
        Canvas.SetLeft(rect, x);
        Canvas.SetTop(rect, y);
        return rect;
    }
}
