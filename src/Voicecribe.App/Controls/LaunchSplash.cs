using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Media.Effects;
using System.Windows.Shapes;

namespace Voicecribe.App.Controls;

/// <summary>
/// 開啟 App 時蓋在主視窗上的開場動畫（不到 1 秒）：App 圖示淡入，左邊四條音波從左到右依序伸縮一輪，
/// 接著整層淡出露出首頁。圖示照 Design/AppIcon.svg 用向量畫（1024 × 1024 的座標）。
/// 平常是隱藏的；系統關閉動畫效果時不播。
/// </summary>
public sealed class LaunchSplash : Grid
{
    private const double IconSize = 112;
    /// <summary>四條音波：SVG 裡的 x、y、高度（寬 44、圓角 22，中心都在 y = 512）。</summary>
    private static readonly (double X, double Y, double H)[] Bars =
        [(232, 452, 120), (306, 372, 280), (380, 312, 400), (454, 402, 220)];

    private readonly Viewbox _icon;
    private readonly ScaleTransform _iconScale = new(1, 1);
    private readonly List<ScaleTransform> _barScales = [];

    public LaunchSplash()
    {
        Visibility = Visibility.Collapsed;
        SetResourceReference(BackgroundProperty, "FocusBg");

        var canvas = new Canvas { Width = 1024, Height = 1024 };

        var background = new LinearGradientBrush(Color.FromRgb(0x3A, 0x3A, 0x3E), Color.FromRgb(0x16, 0x16, 0x18), 90);
        canvas.Children.Add(Rounded(100, 100, 824, 824, 185, background,
            new DropShadowEffect { Color = Colors.Black, Direction = 270, ShadowDepth = 12, BlurRadius = 28, Opacity = 0.35 }));

        var sheen = new LinearGradientBrush
        {
            StartPoint = new Point(0, 0),
            EndPoint = new Point(0, 1),
            GradientStops =
            {
                new GradientStop(Color.FromArgb(0x12, 0xFF, 0xFF, 0xFF), 0),
                new GradientStop(Color.FromArgb(0x00, 0xFF, 0xFF, 0xFF), 0.7),
            },
        };
        canvas.Children.Add(Rounded(100, 100, 824, 824, 185, sheen));
        var outline = Rounded(101.5, 101.5, 821, 821, 183.5, null);
        outline.Stroke = new SolidColorBrush(Color.FromArgb(0x1F, 0xFF, 0xFF, 0xFF));
        outline.StrokeThickness = 3;
        canvas.Children.Add(outline);

        foreach (var (x, y, h) in Bars)
        {
            var bar = Rounded(x, y, 44, h, 22,
                new LinearGradientBrush(Color.FromRgb(0x8A, 0x95, 0xFF), Color.FromRgb(0x4A, 0x5B, 0xF0), 90));
            var scale = new ScaleTransform(1, 1);
            bar.RenderTransformOrigin = new Point(0.5, 0.5);
            bar.RenderTransform = scale;
            _barScales.Add(scale);
            canvas.Children.Add(bar);
        }

        foreach (var (y, w, opacity) in new[] { (392.0, 232.0, 0.95), (490, 190, 0.75), (588, 130, 0.55) })
        {
            var line = Rounded(560, y, w, 44, 22, Brushes.White);
            line.Opacity = opacity;
            canvas.Children.Add(line);
        }

        _icon = new Viewbox
        {
            Width = IconSize,
            Height = IconSize,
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

    private static Rectangle Rounded(double x, double y, double width, double height, double radius, Brush? fill, Effect? effect = null)
    {
        var rect = new Rectangle { Width = width, Height = height, RadiusX = radius, RadiusY = radius, Effect = effect };
        if (fill is not null) rect.Fill = fill;
        Canvas.SetLeft(rect, x);
        Canvas.SetTop(rect, y);
        return rect;
    }
}
