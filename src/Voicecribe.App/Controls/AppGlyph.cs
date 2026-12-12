using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Shapes;

namespace Voicecribe.App.Controls;

/// <summary>
/// App 圖示的主體（藍色音波＋三條灰線），不含深色底。用向量畫，任何大小都清楚。
/// 寬高比約 292:210；三條線的顏色跟著主題（GlyphLine1–3），淺色主題時是深灰。
/// </summary>
public sealed class AppGlyph : Viewbox
{
    private const double GlyphWidth = 292;
    private const double GlyphHeight = 210;
    private const double OriginX = 110;
    private const double OriginY = 150;
    private const double Radius = 10.5;

    private static readonly Color BarTop = Color.FromRgb(0x8F, 0x9D, 0xFF);
    private static readonly Color BarBottom = Color.FromRgb(0x4C, 0x5C, 0xF5);

    public AppGlyph()
    {
        Stretch = Stretch.Uniform;
        IsHitTestVisible = false;
        var canvas = new Canvas { Width = GlyphWidth, Height = GlyphHeight };

        // 四條音波：漸層對齊整個圖示的高度，而不是每一條自己的高度
        foreach (var (x, y, h) in new[] { (117.0, 226.0, 60.0), (153, 185, 141), (190, 155, 200), (227, 201, 110) })
        {
            double top = y - OriginY;
            var brush = new LinearGradientBrush(BarTop, BarBottom, 90)
            {
                MappingMode = BrushMappingMode.Absolute,
                StartPoint = new Point(0, -top),
                EndPoint = new Point(0, GlyphHeight - top),
            };
            brush.Freeze();
            canvas.Children.Add(Bar(x, y, 21, h, brush));
        }

        // 三條文字線
        var lines = new (double X, double Y, double W, string Key)[]
        {
            (280, 196, 116, "GlyphLine1"),
            (280, 245, 96, "GlyphLine2"),
            (280, 294, 65, "GlyphLine3"),
        };
        foreach (var line in lines)
        {
            var rect = Bar(line.X, line.Y, line.W, 21, null);
            rect.SetResourceReference(Shape.FillProperty, line.Key);
            canvas.Children.Add(rect);
        }

        Child = canvas;
    }

    private static Rectangle Bar(double x, double y, double width, double height, Brush? fill)
    {
        var rect = new Rectangle { Width = width, Height = height, RadiusX = Radius, RadiusY = Radius };
        if (fill is not null) rect.Fill = fill;
        Canvas.SetLeft(rect, x - OriginX);
        Canvas.SetTop(rect, y - OriginY);
        return rect;
    }
}
