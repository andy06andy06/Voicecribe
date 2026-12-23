using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Effects;
using System.Windows.Shapes;
using Voicecribe.App.Theme;
using Voicecribe.Core.Seasons;

namespace Voicecribe.App.Controls;

/// <summary>
/// 節日裝飾要不要出現，以及共用的顏色。聖誕期間（12/20–12/26）自動出現，沒有開關。
/// 分享圖片和口述膠囊不加裝飾。
/// </summary>
public static class Festive
{
    /// <summary>截圖測試用：固定開或關，不看今天的日期。</summary>
    public static bool? Override { get; set; }

    /// <summary>今天是不是聖誕期間（使用者電腦的當地日期）。</summary>
    public static bool Christmas => Override ?? Holidays.IsChristmasSeason(DateTime.Now);

    /// <summary>開場動畫四條音波（由左到右）的顏色：紅、金、綠、紅。深色外觀用亮一點的同色系。</summary>
    public static Color[] SplashBars(bool dark) => dark
        ? [Hex(0xD9695E), Hex(0xE8B85A), Hex(0x5DB487), Hex(0xD9695E)]
        : [Hex(0xC94A3F), Hex(0xD4A24C), Hex(0x2E7D5B), Hex(0xC94A3F)];

    /// <summary>開場動畫聖誕帽的紅色。</summary>
    public static Color HatRed(bool dark) => dark ? Hex(0xD9695E) : Hex(0xC94A3F);

    internal static Color Hex(uint rgb, byte alpha = 0xFF) =>
        Color.FromArgb(alpha, (byte)(rgb >> 16), (byte)(rgb >> 8), (byte)rgb);

    internal static SolidColorBrush Brush(Color color)
    {
        var brush = new SolidColorBrush(color);
        brush.Freeze();
        return brush;
    }
}

/// <summary>
/// 首頁主視覺大卡上的聖誕裝飾：淺色外觀是慢慢飄下的小雪，深色外觀是上緣一排會輕輕明暗的小燈。
/// 蓋在卡片內容上面，不接收滑鼠；切到卡片的圓角裡面。切換外觀時跟著換。
/// </summary>
public sealed class HeroHolidayDecoration : Grid
{
    private readonly SnowLayer _snow = new();
    private readonly LightString _lights = new();

    public HeroHolidayDecoration(double cornerRadius)
    {
        IsHitTestVisible = false;
        Focusable = false;
        Children.Add(_snow);
        Children.Add(_lights);
        SizeChanged += (_, _) =>
            Clip = new RectangleGeometry(new Rect(RenderSize), cornerRadius, cornerRadius);
        Loaded += (_, _) =>
        {
            ThemeManager.Changed -= ApplyTheme;
            ThemeManager.Changed += ApplyTheme;
            ApplyTheme();
        };
        Unloaded += (_, _) => ThemeManager.Changed -= ApplyTheme;
        ApplyTheme();
    }

    private void ApplyTheme()
    {
        bool dark = ThemeManager.IsDark;
        _snow.Visibility = dark ? Visibility.Collapsed : Visibility.Visible;
        _lights.Visibility = dark ? Visibility.Visible : Visibility.Collapsed;
    }
}

/// <summary>
/// 每秒約 24 格的小動畫：只在看得到、而且系統開著「動畫效果」時才跑；
/// 停下來時畫成靜止的樣子（截圖測試也是靜止的）。
/// </summary>
public abstract class TickingCanvas : Canvas
{
    private bool _running;
    private long _lastFrame;

    protected TickingCanvas()
    {
        IsHitTestVisible = false;
        Focusable = false;
        Loaded += (_, _) => UpdateRunning();
        Unloaded += (_, _) => Stop();
        IsVisibleChanged += (_, _) => UpdateRunning();
        SizeChanged += (_, _) =>
        {
            PlaceItems();
            Render(_running ? Environment.TickCount64 / 1000.0 : null);
        };
    }

    /// <summary>依目前的大小擺放各個元素。</summary>
    protected abstract void PlaceItems();

    /// <summary>畫出時間 time（秒）的樣子；null 是靜止的樣子。</summary>
    protected abstract void Render(double? time);

    private void UpdateRunning()
    {
        if (IsLoaded && IsVisible && Motion.Enabled) Start();
        else Stop();
    }

    private void Start()
    {
        if (_running) return;
        _running = true;
        CompositionTarget.Rendering += OnRendering;
    }

    private void Stop()
    {
        if (_running)
        {
            _running = false;
            CompositionTarget.Rendering -= OnRendering;
        }
        Render(null);
    }

    private void OnRendering(object? sender, EventArgs e)
    {
        long now = Environment.TickCount64;
        if (now - _lastFrame < 40) return;
        _lastFrame = now;
        Render(now / 1000.0);
    }
}

/// <summary>
/// 淺色外觀的小雪：14 片雪花和小圓點散在卡片上，每片花 7～10 秒往右下飄一小段，頭尾淡入淡出。
/// </summary>
public sealed class SnowLayer : TickingCanvas
{
    /// <summary>每片的位置（卡片寬高的比例）與大小；大小 0 是直徑 5 的小圓點。</summary>
    private static readonly (double X, double Y, double Size)[] Spots =
    [
        (0.04, 0.18, 12), (0.12, 0.62, 0), (0.21, 0.30, 10), (0.30, 0.74, 0), (0.38, 0.12, 14), (0.44, 0.52, 0),
        (0.09, 0.40, 0), (0.26, 0.08, 0), (0.53, 0.22, 9), (0.60, 0.66, 0), (0.72, 0.14, 11), (0.83, 0.58, 0),
        (0.92, 0.26, 12), (0.66, 0.40, 0),
    ];

    /// <summary>六角雪花（24 × 24 的座標，線寬 2）。</summary>
    private static readonly Geometry FlakeShape = CreateFlakeShape();

    private readonly FrameworkElement[] _flakes = new FrameworkElement[Spots.Length];
    private readonly TranslateTransform[] _shifts = new TranslateTransform[Spots.Length];
    private readonly double[] _baseOpacity = new double[Spots.Length];

    public SnowLayer()
    {
        var snow = Festive.Brush(Festive.Hex(0xA6B9DC));
        for (int i = 0; i < Spots.Length; i++)
        {
            double size = Spots[i].Size;
            FrameworkElement flake = size > 0
                ? new Viewbox
                {
                    Width = size,
                    Height = size,
                    Child = new Path
                    {
                        Data = FlakeShape,
                        Width = 24,
                        Height = 24,
                        Stroke = snow,
                        StrokeThickness = 2,
                        StrokeStartLineCap = PenLineCap.Round,
                        StrokeEndLineCap = PenLineCap.Round,
                        StrokeLineJoin = PenLineJoin.Round,
                    },
                }
                : new Ellipse { Width = 5, Height = 5, Fill = snow };
            _baseOpacity[i] = size > 0 ? 1 : 0.8;
            _shifts[i] = new TranslateTransform();
            flake.RenderTransform = _shifts[i];
            flake.Opacity = _baseOpacity[i];
            _flakes[i] = flake;
            Children.Add(flake);
        }
    }

    protected override void PlaceItems()
    {
        for (int i = 0; i < Spots.Length; i++)
        {
            SetLeft(_flakes[i], Spots[i].X * ActualWidth);
            SetTop(_flakes[i], Spots[i].Y * ActualHeight);
        }
    }

    protected override void Render(double? time)
    {
        for (int i = 0; i < Spots.Length; i++)
        {
            if (time is not { } t)
            {
                _shifts[i].X = 0;
                _shifts[i].Y = 0;
                _flakes[i].Opacity = _baseOpacity[i];
                continue;
            }
            // 每片的速度和起點錯開：往右 10、往下 56，頭尾 15% 淡入淡出
            double duration = 7 + i % 4;
            double start = i * 1.3 % 8;
            double p = (t + start) % duration / duration;
            _shifts[i].X = 10 * p;
            _shifts[i].Y = -28 + 56 * p;
            double fade = p < 0.15 ? p / 0.15 : p > 0.85 ? (1 - p) / 0.15 : 1;
            _flakes[i].Opacity = _baseOpacity[i] * fade;
        }
    }

    private static Geometry CreateFlakeShape()
    {
        var geometry = Geometry.Parse("M12 2v20M3.3 7l17.4 10M3.3 17L20.7 7M9 4l3 2 3-2M9 20l3-2 3 2");
        geometry.Freeze();
        return geometry;
    }
}

/// <summary>
/// 深色外觀的小燈串：卡片上緣一條彎彎的電線，掛著 11 顆金、紅、綠輪流的小燈，每顆約 3 秒輕輕暗下再亮回來。
/// </summary>
public sealed class LightString : TickingCanvas
{
    private const int Count = 11;
    /// <summary>電線在設計稿裡是 880 寬、每 80 一個彎，燈掛在每個彎的最低點。</summary>
    private const double DesignWidth = 880;
    private const double Span = 80;

    private static readonly (uint Bulb, byte GlowAlpha)[] BulbColors = [(0xE8B85A, 0x8C), (0xD9695E, 0x80), (0x5DB487, 0x80)];

    private readonly Path _wire = new() { Stroke = Festive.Brush(Festive.Hex(0x4A4E57)), StrokeThickness = 1.5 };
    private readonly Canvas[] _sockets = new Canvas[Count];
    private readonly Border[] _bulbs = new Border[Count];

    public LightString()
    {
        Children.Add(_wire);
        var socketBrush = Festive.Brush(Festive.Hex(0x5A5E68));
        for (int i = 0; i < Count; i++)
        {
            var (color, glowAlpha) = BulbColors[i % BulbColors.Length];
            var bulb = new Border
            {
                Width = 7,
                Height = 10,
                CornerRadius = new CornerRadius(3.5, 3.5, 3.5, 3.5),
                Background = Festive.Brush(Festive.Hex(color)),
                Effect = new DropShadowEffect
                {
                    Color = Festive.Hex(color),
                    BlurRadius = 9,
                    ShadowDepth = 0,
                    Opacity = glowAlpha / 255.0,
                },
            };
            var socket = new Rectangle { Width = 4, Height = 3, RadiusX = 1, RadiusY = 1, Fill = socketBrush };
            var holder = new Canvas { Width = 8, Height = 13 };
            SetLeft(socket, 2);
            SetTop(socket, 0);
            SetLeft(bulb, 0.5);
            SetTop(bulb, 3);
            holder.Children.Add(socket);
            holder.Children.Add(bulb);
            _sockets[i] = holder;
            _bulbs[i] = bulb;
            Children.Add(holder);
        }
    }

    protected override void PlaceItems()
    {
        double scale = ActualWidth / DesignWidth;
        var wire = new StreamGeometry();
        using (var context = wire.Open())
        {
            context.BeginFigure(new Point(0, 3), false, false);
            for (int i = 0; i < Count; i++)
            {
                context.QuadraticBezierTo(
                    new Point((i * Span + Span / 2) * scale, 17),
                    new Point((i + 1) * Span * scale, 3), true, true);
            }
        }
        wire.Freeze();
        _wire.Data = wire;

        for (int i = 0; i < Count; i++)
        {
            SetLeft(_sockets[i], (i * Span + Span / 2) * scale - 4);
            SetTop(_sockets[i], 8);
        }
    }

    protected override void Render(double? time)
    {
        for (int i = 0; i < Count; i++)
        {
            if (time is not { } t)
            {
                _bulbs[i].Opacity = 1;
                continue;
            }
            // 1 → 0.45 → 1，每顆的起點錯開
            double p = (t + i * 0.9) % 3.2 / 3.2;
            _bulbs[i].Opacity = 0.45 + 0.55 * (1 + Math.Cos(2 * Math.PI * p)) / 2;
        }
    }
}
