using System.Globalization;
using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Voicecribe.App.Controls;
using Voicecribe.App.Theme;

namespace Voicecribe.App.Views;

/// <summary>
/// 分享用的圖片：Logo 與標題列，下面是和首頁相同的儀表板（沒有按鈕，音波不動）。
/// 一律用深色主題與置中的聚焦式背景，寬 1200，以 2 倍解析度輸出。
/// </summary>
public static class ShareImage
{
    public const double Width = 1200;
    private const double HorizontalPadding = 48;
    private const double VerticalPadding = 40;
    private const double Scale = 2;

    public static BitmapSource Render(AppServices services)
    {
        var root = new Border
        {
            Width = Width,
            Padding = new Thickness(HorizontalPadding, VerticalPadding, HorizontalPadding, VerticalPadding),
            UseLayoutRounding = true,
        };
        // 根元素放深色字典：裡面所有 DynamicResource 都先從這裡找，不管 App 目前是哪個主題
        root.Resources.MergedDictionaries.Add(ThemeManager.CreateColors(dark: true));
        root.SetResourceReference(Border.BackgroundProperty, "FocusBgCentered");
        root.SetResourceReference(TextElement.ForegroundProperty, "TextPrimary");
        root.SetResourceReference(TextElement.FontFamilyProperty, "UiFont");
        TextElement.SetFontSize(root, 14);

        var content = new StackPanel();
        content.Children.Add(Header());
        content.Children.Add(new HomeDashboard(services, exporting: true, exportWidth: Width - HorizontalPadding * 2)
        {
            Margin = new Thickness(0, 20, 0, 0),
        });
        root.Child = content;

        root.Measure(new Size(Width, double.PositiveInfinity));
        root.Arrange(new Rect(new Point(0, 0), root.DesiredSize));
        root.UpdateLayout();

        var size = root.RenderSize;
        var bitmap = new RenderTargetBitmap(
            (int)Math.Ceiling(size.Width * Scale),
            (int)Math.Ceiling(size.Height * Scale),
            96 * Scale, 96 * Scale, PixelFormats.Pbgra32);
        bitmap.Render(root);
        bitmap.Freeze();
        return bitmap;
    }

    private static UIElement Header()
    {
        var header = new DockPanel();
        var month = new TextBlock
        {
            Text = "我的口述成果 · " + DateTime.Now.ToString("yyyy 年 M 月", CultureInfo.GetCultureInfo("zh-TW")),
            FontSize = 14,
            VerticalAlignment = VerticalAlignment.Center,
        };
        month.SetResourceReference(TextBlock.ForegroundProperty, "TextSecondary");
        DockPanel.SetDock(month, Dock.Right);
        header.Children.Add(month);

        var logo = new StackPanel { Orientation = Orientation.Horizontal };
        logo.Children.Add(new AppGlyph { Width = 44, Height = 32 });
        logo.Children.Add(new TextBlock
        {
            Text = "Voicecribe",
            FontSize = 22,
            FontWeight = FontWeights.Bold,
            Margin = new Thickness(12, 0, 0, 0),
            VerticalAlignment = VerticalAlignment.Center,
        });
        header.Children.Add(logo);
        return header;
    }

    public static string FileName(DateTime date) => $"Voicecribe-成果-{date:yyyyMMdd}.png";

    public static void SavePng(BitmapSource image, string path)
    {
        var encoder = new PngBitmapEncoder();
        encoder.Frames.Add(BitmapFrame.Create(image));
        using var stream = File.Create(path);
        encoder.Save(stream);
    }
}
