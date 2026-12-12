using System.Globalization;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Shapes;
using Voicecribe.App.Theme;
using Voicecribe.Core.Context;
using Voicecribe.Core.Stats;

namespace Voicecribe.App.Views;

public partial class HomeView : UserControl
{
    private int _weeks = 26; // 依卡片寬度調整
    private const double Cell = 13;
    private const double CellGap = 3;
    private const double LabelWidth = 22;
    private const double MonthLabelHeight = 18;

    private static readonly CultureInfo Zh = CultureInfo.GetCultureInfo("zh-TW");
    private readonly AppServices _services;
    private int _pageOffset; // 0 = 最近幾週，1 = 再往前一頁…
    /// <summary>頁面寬度低於這個值時，統計卡改成兩欄。</summary>
    private const double TwoColumnStatsBelow = 640;
    /// <summary>頁面寬度低於這個值時，活躍度和使用情境改成上下排列。主視窗的最小寬度依這個值計算。</summary>
    public const double StackChartsBelow = 760;
    /// <summary>頁面左右留白（和 XAML 的 Page Margin 一致）。</summary>
    public const double PageHorizontalMargin = 28;
    /// <summary>頁面捲軸的寬度（Styles.xaml 的 ScrollBar Width）。</summary>
    public const double ScrollBarWidth = 8;
    private const double CardGap = 12;
    private bool? _compactStats;
    private bool? _stackedCharts;
    /// <summary>上次顯示的統計數字；數字變了才做動畫。</summary>
    private readonly Dictionary<string, string> _shownValues = [];

    public HomeView(AppServices services)
    {
        _services = services;
        InitializeComponent();
        _services.State.HistoryChanged += Refresh;
        _services.State.SettingsChanged += (_, _) => Refresh();
        HeatmapHost.SizeChanged += (_, e) =>
        {
            int fit = Math.Clamp((int)((e.NewSize.Width - LabelWidth + CellGap) / (Cell + CellGap)), 8, 53);
            if (fit != _weeks)
            {
                _weeks = fit;
                BuildHeatmap();
            }
        };
        Page.SizeChanged += (_, e) => ApplyLayout(e.NewSize.Width);
        IsVisibleChanged += (_, _) =>
        {
            if (IsVisible) Refresh();
        };
        Refresh();
    }

    // ---- 響應式版面 ----

    /// <summary>依頁面寬度切換統計卡欄數，以及圖表卡是左右並排還是上下排列。</summary>
    private void ApplyLayout(double width)
    {
        if (width <= 0) return;

        bool compactStats = width < TwoColumnStatsBelow;
        if (compactStats != _compactStats)
        {
            _compactStats = compactStats;
            StatCards.Columns = compactStats ? 2 : 4;
            // 兩欄時有第二排，卡片下方留間距；外框的負邊距把最後一排多出來的間距抵掉
            StatCards.Margin = new Thickness(-6, 0, -6, compactStats ? -CardGap : 0);
            foreach (var card in StatCards.Children.OfType<FrameworkElement>())
                card.Margin = StatCardMargin();
        }

        bool stacked = width < StackChartsBelow;
        if (stacked != _stackedCharts)
        {
            _stackedCharts = stacked;
            if (stacked)
            {
                ChartsMainColumn.Width = new GridLength(1, GridUnitType.Star);
                ChartsGapColumn.Width = new GridLength(0);
                ChartsSideColumn.Width = new GridLength(0);
                Grid.SetRow(ContextCard, 1);
                Grid.SetColumn(ContextCard, 0);
                ContextCard.Margin = new Thickness(0, CardGap, 0, 0);
            }
            else
            {
                ChartsMainColumn.Width = new GridLength(3, GridUnitType.Star);
                ChartsGapColumn.Width = new GridLength(CardGap);
                ChartsSideColumn.Width = new GridLength(2, GridUnitType.Star);
                Grid.SetRow(ContextCard, 0);
                Grid.SetColumn(ContextCard, 2);
                ContextCard.Margin = new Thickness(0);
            }
        }
    }

    private Thickness StatCardMargin() => new(6, 0, 6, _compactStats == true ? CardGap : 0);

    private void Refresh()
    {
        var settings = _services.State.Settings;
        var history = _services.State.History;
        Subtitle.Text = $"按一下 {settings.PrimaryHotkeyName} 開始口述，說完再按一下，文字就會出現在游標的位置。";

        var stats = StatsCalculator.Compute(history.ToList(), settings.TypingWpm);
        BuildStatCards(stats, settings.TypingWpm);
        BuildHeatmap();
        BuildDonut(StatsCalculator.CategoryBreakdown(history));
        BuildShortcuts();
    }

    // ---- 統計卡 ----

    private void BuildStatCards(DictationStats stats, double typingWpm)
    {
        StatCards.Children.Clear();
        AddStatCard("總口述字數", stats.TotalWords.ToString("N0", Zh), "字", $"共 {stats.TotalDictations:N0} 次口述");
        AddStatCard("平均速度", stats.AverageWpm > 0 ? stats.AverageWpm.ToString("0", Zh) : "—", "字／分鐘", $"打字約 {typingWpm:0} 字／分鐘");
        var (saved, unit) = FormatDuration(stats.TimeSaved);
        AddStatCard("節省時間", saved, unit, "和打字相比");
        AddStatCard("連續使用", stats.StreakDays.ToString(Zh), "天", $"最長 {stats.LongestStreak} 天，共 {stats.ActiveDays} 天");
    }

    private void AddStatCard(string title, string value, string unit, string detail)
    {
        var valueLine = new TextBlock { Margin = new Thickness(0, 8, 0, 0) };
        valueLine.Inlines.Add(new System.Windows.Documents.Run(value) { FontSize = 28, FontWeight = FontWeights.SemiBold });
        valueLine.Inlines.Add(new System.Windows.Documents.Run(" " + unit) { FontSize = 13 });
        var card = new Border
        {
            Margin = StatCardMargin(),
            Child = new StackPanel
            {
                Children =
                {
                    new TextBlock { Text = title, Style = (Style)FindResource("Secondary"), TextWrapping = TextWrapping.NoWrap, TextTrimming = TextTrimming.CharacterEllipsis },
                    // 卡片太窄時把數字等比縮小，不讓它被切掉
                    new Viewbox { Child = valueLine, Stretch = Stretch.Uniform, StretchDirection = StretchDirection.DownOnly, HorizontalAlignment = HorizontalAlignment.Left },
                    new TextBlock { Text = detail, Style = (Style)FindResource("Caption"), Margin = new Thickness(0, 4, 0, 0), TextTrimming = TextTrimming.CharacterEllipsis },
                },
            },
        };
        card.SetResourceReference(StyleProperty, "Card");
        StatCards.Children.Add(card);

        // 數字變了：新的數字從下方滑入
        if (_shownValues.TryGetValue(title, out var old) && old != value)
            Motion.Reveal(valueLine, offsetY: 8);
        _shownValues[title] = value;
    }

    internal static (string Value, string Unit) FormatDuration(double seconds)
    {
        if (seconds < 60) return (Math.Round(seconds).ToString("0"), "秒");
        if (seconds < 3600) return ((seconds / 60).ToString("0"), "分鐘");
        return ((seconds / 3600).ToString("0.0"), "小時");
    }

    // ---- 熱力圖 ----

    private void BuildHeatmap()
    {
        Heatmap.Children.Clear();
        var now = DateTimeOffset.Now.AddDays(-7 * _weeks * _pageOffset);
        var weeks = StatsCalculator.Heatmap(_services.State.History, _weeks, now);
        if (weeks.Count == 0) return;

        var first = weeks[0].StartDate;
        var last = weeks[^1].Days.Where(d => !d.IsFuture).Select(d => d.Date).DefaultIfEmpty(weeks[^1].StartDate).Max();
        HeatmapRange.Text = $"{first:yyyy/M/d} – {last:yyyy/M/d}";
        NextWeeks.IsEnabled = _pageOffset > 0;
        var oldest = _services.State.History.Count > 0 ? _services.State.History[^1].Date : DateTimeOffset.Now;
        PrevWeeks.IsEnabled = DateOnly.FromDateTime(oldest.LocalDateTime) < first;

        // 星期標籤（一、三、五）
        string[] weekdays = ["日", "一", "二", "三", "四", "五", "六"];
        foreach (int d in new[] { 1, 3, 5 })
        {
            var label = Label(weekdays[d], 11);
            Canvas.SetLeft(label, 0);
            Canvas.SetTop(label, MonthLabelHeight + d * (Cell + CellGap) - 2);
            Heatmap.Children.Add(label);
        }

        int lastMonth = -1;
        for (int w = 0; w < weeks.Count; w++)
        {
            double x = LabelWidth + w * (Cell + CellGap);
            var week = weeks[w];
            int month = week.StartDate.Month;
            if (month != lastMonth && week.StartDate.Day <= 7 && w < weeks.Count - 1)
            {
                var label = Label($"{month}月", 11);
                Canvas.SetLeft(label, x);
                Canvas.SetTop(label, 0);
                Heatmap.Children.Add(label);
            }
            lastMonth = month;

            for (int d = 0; d < week.Days.Count; d++)
            {
                var day = week.Days[d];
                if (day.IsFuture) continue;
                var rect = new Rectangle
                {
                    Width = Cell,
                    Height = Cell,
                    RadiusX = 3,
                    RadiusY = 3,
                    ToolTip = $"{day.Date.ToString("yyyy年M月d日（ddd）", Zh)}\n{(day.Words > 0 ? $"{day.Words:N0} 字" : "沒有口述")}",
                };
                ToolTipService.SetInitialShowDelay(rect, 100);
                rect.SetResourceReference(Shape.FillProperty, $"Heat{day.Level}");
                Canvas.SetLeft(rect, x);
                Canvas.SetTop(rect, MonthLabelHeight + d * (Cell + CellGap));
                Heatmap.Children.Add(rect);
            }
        }
        Heatmap.Width = LabelWidth + weeks.Count * (Cell + CellGap);
        Heatmap.Height = MonthLabelHeight + 7 * (Cell + CellGap);

        HeatmapLegend.Children.Clear();
        HeatmapLegend.Children.Add(Label("少", 11, new Thickness(0, 0, 6, 0)));
        for (int level = 0; level <= 4; level++)
        {
            var rect = new Rectangle { Width = 11, Height = 11, RadiusX = 2, RadiusY = 2, Margin = new Thickness(0, 0, 3, 0) };
            rect.SetResourceReference(Shape.FillProperty, $"Heat{level}");
            HeatmapLegend.Children.Add(rect);
        }
        HeatmapLegend.Children.Add(Label("多", 11, new Thickness(3, 0, 0, 0)));
    }

    private TextBlock Label(string text, double size, Thickness? margin = null)
    {
        var block = new TextBlock { Text = text, FontSize = size, Margin = margin ?? new Thickness(0), VerticalAlignment = VerticalAlignment.Center };
        block.SetResourceReference(TextBlock.ForegroundProperty, "TextSecondary");
        return block;
    }

    private void OnPrevWeeks(object sender, RoutedEventArgs e)
    {
        _pageOffset++;
        BuildHeatmap();
        Motion.Animate(Heatmap, OpacityProperty, 1, Motion.Standard, from: 0);
    }

    private void OnNextWeeks(object sender, RoutedEventArgs e)
    {
        if (_pageOffset == 0) return;
        _pageOffset--;
        BuildHeatmap();
        Motion.Animate(Heatmap, OpacityProperty, 1, Motion.Standard, from: 0);
    }

    // ---- 使用情境甜甜圈圖 ----

    private void BuildDonut(IReadOnlyList<CategoryShare> shares)
    {
        Donut.Children.Clear();
        DonutLegend.Children.Clear();
        int total = shares.Sum(s => s.Words);
        DonutTotal.Text = total.ToString("N0", Zh);
        DonutEmpty.Visibility = total == 0 ? Visibility.Visible : Visibility.Collapsed;

        const double outer = 64, inner = 44, cx = 66, cy = 66;
        if (total == 0)
        {
            var ring = new Ellipse { Width = (outer + inner), Height = (outer + inner), StrokeThickness = outer - inner };
            ring.SetResourceReference(Shape.StrokeProperty, "Heat0");
            Canvas.SetLeft(ring, cx - (outer + inner) / 2);
            Canvas.SetTop(ring, cy - (outer + inner) / 2);
            Donut.Children.Add(ring);
            return;
        }

        double start = 0;
        foreach (var share in shares)
        {
            double sweep = share.Fraction * 360;
            string tip = $"{share.Category.DisplayName()}：{share.Words:N0} 字（{share.Fraction:P0}）";
            var shape = Segment(cx, cy, outer, inner, start, sweep);
            shape.ToolTip = tip;
            ToolTipService.SetInitialShowDelay(shape, 100);
            shape.SetResourceReference(Shape.FillProperty, ThemeManager.CategoryBrushKey(share.Category));
            if (shares.Count > 1)
            {
                // 區塊之間留 2px 的間隙
                shape.StrokeThickness = 2;
                shape.SetResourceReference(Shape.StrokeProperty, "ChartGap");
            }
            Donut.Children.Add(shape);
            start += sweep;

            var dot = new Ellipse { Width = 9, Height = 9, Margin = new Thickness(0, 0, 8, 0), VerticalAlignment = VerticalAlignment.Center };
            dot.SetResourceReference(Shape.FillProperty, ThemeManager.CategoryBrushKey(share.Category));
            var name = new TextBlock { Text = share.Category.DisplayName(), FontSize = 13, VerticalAlignment = VerticalAlignment.Center };
            name.SetResourceReference(TextBlock.ForegroundProperty, "TextPrimary");
            var percent = Label(share.Fraction.ToString("P0", Zh), 13);
            var row = new DockPanel { Margin = new Thickness(0, 3, 0, 3), ToolTip = tip };
            DockPanel.SetDock(percent, Dock.Right);
            row.Children.Add(percent);
            row.Children.Add(dot);
            row.Children.Add(name);
            DonutLegend.Children.Add(row);
        }
    }

    private static Shape Segment(double cx, double cy, double outer, double inner, double startDegrees, double sweepDegrees)
    {
        if (sweepDegrees >= 359.99)
        {
            var geometry = new CombinedGeometry(GeometryCombineMode.Exclude,
                new EllipseGeometry(new Point(cx, cy), outer, outer),
                new EllipseGeometry(new Point(cx, cy), inner, inner));
            return new Path { Data = geometry };
        }

        Point P(double radius, double degrees)
        {
            double rad = (degrees - 90) * Math.PI / 180;
            return new Point(cx + radius * Math.Cos(rad), cy + radius * Math.Sin(rad));
        }

        double end = startDegrees + sweepDegrees;
        bool large = sweepDegrees > 180;
        var figure = new PathFigure { StartPoint = P(outer, startDegrees), IsClosed = true };
        figure.Segments.Add(new ArcSegment(P(outer, end), new Size(outer, outer), 0, large, SweepDirection.Clockwise, true));
        figure.Segments.Add(new LineSegment(P(inner, end), true));
        figure.Segments.Add(new ArcSegment(P(inner, startDegrees), new Size(inner, inner), 0, large, SweepDirection.Counterclockwise, true));
        return new Path { Data = new PathGeometry([figure]) };
    }

    // ---- 快捷鍵 ----

    private void BuildShortcuts()
    {
        Shortcuts.Children.Clear();
        foreach (var hotkey in _services.State.Settings.DictationHotkeys)
            Shortcuts.Children.Add(ShortcutRow("開始／結束口述", hotkey.Parts));
        Shortcuts.Children.Add(ShortcutRow("取消口述", ["Esc"]));
    }

    private UIElement ShortcutRow(string title, IReadOnlyList<string> keys)
    {
        var row = new DockPanel { Margin = new Thickness(0, 4, 0, 4) };
        var keysPanel = new StackPanel { Orientation = Orientation.Horizontal };
        foreach (var key in keys)
        {
            var text = new TextBlock { Text = key, FontSize = 12, FontWeight = FontWeights.SemiBold };
            text.SetResourceReference(TextBlock.ForegroundProperty, "TextPrimary");
            var pill = new Border { CornerRadius = new CornerRadius(6), Padding = new Thickness(8, 3, 8, 3), Margin = new Thickness(0, 0, 6, 0), BorderThickness = new Thickness(1), Child = text };
            pill.SetResourceReference(Border.BackgroundProperty, "SidebarBg");
            pill.SetResourceReference(Border.BorderBrushProperty, "CardBorder");
            keysPanel.Children.Add(pill);
        }
        var label = Label(title, 13);
        label.Width = 130;
        row.Children.Add(label);
        row.Children.Add(keysPanel);
        return row;
    }

    private void OnChangeHotkeys(object sender, RoutedEventArgs e) => _services.ShowSettings(Window.GetWindow(this));
}
