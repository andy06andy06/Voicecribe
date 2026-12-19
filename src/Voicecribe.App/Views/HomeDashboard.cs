using System.Globalization;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Documents;
using System.Windows.Media;
using System.Windows.Shapes;
using Voicecribe.App.Theme;
using Voicecribe.Core.Context;
using Voicecribe.Core.Stats;

namespace Voicecribe.App.Views;

/// <summary>
/// 首頁的儀表板：主視覺大卡（累計字數＋開始口述的提示）、三張統計卡、活躍度熱力圖與使用情境。
/// 首頁與分享圖片共用；exporting 時不放翻頁按鈕、音波不動，熱力圖的週數依 exportWidth 計算。
/// 顏色全部用 DynamicResource，分享圖片在外層放深色主題的字典就會變成深色。
/// </summary>
public sealed class HomeDashboard : StackPanel
{
    private const double Gap = 16;
    private const double Cell = 13;
    private const double CellGap = 3;
    private const double LabelWidth = 22;
    private const double MonthLabelHeight = 18;
    private const double ActivityPadding = 20;

    private static readonly CultureInfo Zh = CultureInfo.GetCultureInfo("zh-TW");
    private static readonly string[] WeekdayNames = ["日", "一", "二", "三", "四", "五", "六"];

    private readonly AppServices _services;
    private readonly bool _exporting;
    private int _weeks = 26;
    private int _pageOffset; // 0 = 最近幾週，1 = 再往前一頁…

    // 熱力圖卡裡會重畫的部分（每次 Refresh 重建）
    private Canvas _heatmap = new();
    private TextBlock _heatmapRange = new();
    private Button? _prevWeeks;
    private Button? _nextWeeks;

    public HomeDashboard(AppServices services, bool exporting = false, double? exportWidth = null)
    {
        _services = services;
        _exporting = exporting;
        if (exportWidth is { } width)
        {
            double cardWidth = Math.Floor((width - Gap) * 0.6);
            _weeks = FitWeeks(cardWidth - ActivityPadding * 2 - 2);
        }
        Refresh();
    }

    // ---- 版面 ----

    public void Refresh()
    {
        var settings = _services.State.Settings;
        var history = _services.State.History;
        var stats = StatsCalculator.Compute(history.ToList(), settings.TypingWpm);

        Children.Clear();
        Children.Add(BuildHero(stats,
            settings.DictationHotkeys.FirstOrDefault()?.Parts ?? ["—"],
            settings.AskHotkeys.FirstOrDefault()?.Parts ?? ["—"]));

        var statsRow = Columns([1, 1, 1]);
        statsRow.Margin = new Thickness(0, 20, 0, 0);
        Place(statsRow, BuildSpeedCard(stats, settings.TypingWpm), 0);
        Place(statsRow, BuildDurationCard(stats, settings.TypingWpm), 2);
        Place(statsRow, BuildStreakCard(stats), 4);
        Children.Add(statsRow);

        var chartsRow = Columns([3, 2]);
        chartsRow.Margin = new Thickness(0, 20, 0, 0);
        Place(chartsRow, BuildActivityCard(), 0);
        Place(chartsRow, BuildContextCard(StatsCalculator.CategoryBreakdown(history)), 2);
        Children.Add(chartsRow);

        BuildHeatmap();
    }

    /// <summary>等寬（依比例）的幾欄，欄與欄之間留 Gap。子項目放在 0、2、4… 欄。</summary>
    private static Grid Columns(double[] weights)
    {
        var grid = new Grid();
        for (int i = 0; i < weights.Length; i++)
        {
            if (i > 0) grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(Gap) });
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(weights[i], GridUnitType.Star) });
        }
        return grid;
    }

    private static void Place(Grid grid, UIElement child, int column)
    {
        Grid.SetColumn(child, column);
        grid.Children.Add(child);
    }

    private Border Card(UIElement child, double padding = 18)
    {
        // 直接設定的 Padding 優先於 Card 樣式裡的 Padding
        var card = new Border { Child = child, Padding = new Thickness(padding) };
        card.SetResourceReference(StyleProperty, "Card");
        return card;
    }

    // ---- 主視覺大卡 ----

    private UIElement BuildHero(DictationStats stats, IReadOnlyList<string> dictationKeys, IReadOnlyList<string> askKeys)
    {
        // 左：累計字數與節省的時間
        var left = new StackPanel { Margin = new Thickness(30, 28, 30, 28), VerticalAlignment = VerticalAlignment.Center };
        left.Children.Add(Text("到目前為止，你用說的寫了", 13, secondary: true));

        var total = new TextBlock();
        total.Inlines.Add(MakeRun(stats.TotalWords.ToString("N0", Zh), 72, FontWeights.Bold));
        total.Inlines.Add(MakeRun("  字", 20, FontWeights.SemiBold, secondary: true));
        left.Children.Add(new Viewbox
        {
            Child = total,
            Stretch = Stretch.Uniform,
            StretchDirection = StretchDirection.DownOnly,
            HorizontalAlignment = HorizontalAlignment.Left,
            Margin = new Thickness(0, 2, 0, 0),
        });

        var badgeContent = new StackPanel { Orientation = Orientation.Horizontal };
        var timer = Icon("", 15); // Stopwatch
        timer.SetResourceReference(TextBlock.ForegroundProperty, "BadgeText");
        timer.Margin = new Thickness(0, 0, 7, 0);
        var saved = new TextBlock { Text = $"省下 {FormatDuration(stats.TimeSaved)}", FontSize = 16, FontWeight = FontWeights.SemiBold, VerticalAlignment = VerticalAlignment.Center };
        saved.SetResourceReference(TextBlock.ForegroundProperty, "BadgeText");
        badgeContent.Children.Add(timer);
        badgeContent.Children.Add(saved);
        var badge = new Border { CornerRadius = new CornerRadius(9), Padding = new Thickness(12, 6, 12, 6), Child = badgeContent, Margin = new Thickness(0, 0, 10, 6) };
        badge.SetResourceReference(Border.BackgroundProperty, "BadgeBg");
        var note = Text("和用鍵盤打同樣的字相比", 15, secondary: true);
        note.VerticalAlignment = VerticalAlignment.Center;
        note.Margin = new Thickness(0, 0, 0, 6);
        var savedRow = new WrapPanel { Margin = new Thickness(0, 14, 0, -6) };
        savedRow.Children.Add(badge);
        savedRow.Children.Add(note);
        left.Children.Add(savedRow);

        // 右：兩組快捷鍵（口述、直接問）。按鍵一欄、說明一欄，兩列的說明左邊對齊
        var right = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
        var shortcuts = new Grid();
        shortcuts.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        shortcuts.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        var rows = new[]
        {
            AddShortcutRow(shortcuts, dictationKeys, "口述", "按一下開始，再按一下插入"),
            AddShortcutRow(shortcuts, askKeys, "直接問", "問問題，或處理選取的文字"),
        };
        right.Children.Add(shortcuts);
        right.Children.Add(new WaveformBars(animated: !_exporting) { Margin = new Thickness(0, 16, 0, 0) });
        var hint = Text("", 13, secondary: true);
        hint.Inlines.Add(new Run("錄音中按 "));
        hint.Inlines.Add(new Run("Esc") { FontWeight = FontWeights.Bold });
        hint.Inlines.Add(new Run(" 取消。"));
        hint.TextWrapping = TextWrapping.Wrap;
        hint.LineHeight = 20;
        hint.Margin = new Thickness(0, 16, 0, 0);
        right.Children.Add(hint);

        var aside = new Border
        {
            Child = right,
            Padding = new Thickness(30, 28, 30, 28),
            CornerRadius = new CornerRadius(0, 17, 17, 0),
            BorderThickness = new Thickness(1, 0, 0, 0),
        };
        aside.SetResourceReference(Border.BackgroundProperty, "HeroAsideBg");
        aside.SetResourceReference(Border.BorderBrushProperty, "HeroBorder");

        var grid = Columns([1, 1]);
        grid.ColumnDefinitions[1].Width = new GridLength(0);
        Place(grid, left, 0);
        Place(grid, aside, 2);
        // 兩欄平分；視窗窄時，右欄至少保留「功能名稱＋一行說明」的寬度，左欄讓出空間（按鍵照樣可以換行）。
        // 在版面配置過程中（SizeChanged）量，第一次排版就生效
        aside.SizeChanged += (_, _) =>
        {
            double nameWidth = 0, detailWidth = 0;
            foreach (var (name, detail) in rows)
            {
                nameWidth = Math.Max(nameWidth, NaturalWidth(name) + name.Margin.Right);
                detailWidth = Math.Max(detailWidth, NaturalWidth(detail));
            }
            var needed = Math.Ceiling(nameWidth + detailWidth
                + aside.Padding.Left + aside.Padding.Right + aside.BorderThickness.Left + aside.BorderThickness.Right);
            if (needed != grid.ColumnDefinitions[2].MinWidth)
                grid.ColumnDefinitions[2].MinWidth = needed;
        };

        var hero = new Border { CornerRadius = new CornerRadius(18), BorderThickness = new Thickness(1), Child = grid };
        hero.SetResourceReference(Border.BackgroundProperty, "HeroBg");
        hero.SetResourceReference(Border.BorderBrushProperty, "HeroBorder");
        return hero;
    }

    /// <summary>文字不換行時的寬度。</summary>
    private static double NaturalWidth(TextBlock text)
    {
        var copy = new TextBlock
        {
            Text = text.Text,
            FontFamily = text.FontFamily,
            FontSize = text.FontSize,
            FontWeight = text.FontWeight,
            FontStyle = text.FontStyle,
            FontStretch = text.FontStretch,
            TextWrapping = TextWrapping.NoWrap,
        };
        copy.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
        return copy.DesiredSize.Width;
    }

    /// <summary>快捷鍵的一列：左邊是功能名稱，右邊是按鍵，按鍵下面是一句說明。回傳名稱和說明，用來算右欄最小寬度。</summary>
    private static (TextBlock Name, TextBlock Detail) AddShortcutRow(Grid grid, IReadOnlyList<string> keys, string title, string detail)
    {
        int row = grid.RowDefinitions.Count;
        grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        var top = row == 0 ? 0 : 18;

        // 名稱和按鍵的中線對齊（按鍵高 40）
        var name = new TextBlock { Text = title, FontSize = 18, FontWeight = FontWeights.SemiBold, Margin = new Thickness(0, top + 8, 16, 0), VerticalAlignment = VerticalAlignment.Top };
        Grid.SetRow(name, row);
        Grid.SetColumn(name, 0);
        grid.Children.Add(name);

        var body = new StackPanel { Margin = new Thickness(0, top, 0, 0) };
        var caps = new WrapPanel();
        foreach (var key in keys)
            caps.Children.Add(BigKeyCap(key));
        AutomationProperties.SetName(caps, string.Join(" + ", keys));
        body.Children.Add(caps);
        var line = Text(detail, 13, secondary: true);
        // 說明固定一行，不換行
        line.TextWrapping = TextWrapping.NoWrap;
        line.TextTrimming = TextTrimming.CharacterEllipsis;
        line.Margin = new Thickness(0, 6, 0, 0);
        body.Children.Add(line);
        Grid.SetRow(body, row);
        Grid.SetColumn(body, 1);
        grid.Children.Add(body);
        return (name, line);
    }

    /// <summary>主視覺大卡裡的大顆按鍵：底下有一條實心陰影，看起來像實體鍵帽。</summary>
    private static UIElement BigKeyCap(string label)
    {
        var text = new TextBlock { Text = label, FontSize = 17, FontWeight = FontWeights.Bold, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
        var cap = new Border { CornerRadius = new CornerRadius(10), BorderThickness = new Thickness(1), MinWidth = 48, Height = 40, Padding = new Thickness(13, 0, 13, 0), Child = text };
        cap.SetResourceReference(Border.BackgroundProperty, "KeyCapBg");
        cap.SetResourceReference(Border.BorderBrushProperty, "KeyCapBorder");
        var shadow = new Border { CornerRadius = new CornerRadius(10), Margin = new Thickness(0, 3, 0, -3) };
        shadow.SetResourceReference(Border.BackgroundProperty, "KeyCapShadow");
        var grid = new Grid { Margin = new Thickness(0, 0, 6, 3), VerticalAlignment = VerticalAlignment.Center };
        grid.Children.Add(shadow);
        grid.Children.Add(cap);
        return grid;
    }

    // ---- 三張統計卡 ----

    private UIElement BuildSpeedCard(DictationStats stats, double typingWpm)
    {
        double ratio = typingWpm > 0 ? stats.AverageWpm / typingWpm : 0;
        var panel = new StackPanel();
        panel.Children.Add(Text("平均口述速度", 13, secondary: true));
        panel.Children.Add(BigValue([(stats.AverageWpm.ToString("0", Zh), "字／分鐘")]));
        var bars = new StackPanel { Margin = new Thickness(0, 12, 0, 0) };
        bool any = stats.AverageWpm > 0;
        bars.Children.Add(CompareBar("口述", any ? Math.Min(1, ratio) : 0, "HeroAccent"));
        var typing = CompareBar("打字", any ? (ratio >= 1 ? 1 / ratio : 1) : 0, "MutedBar");
        typing.Margin = new Thickness(0, 6, 0, 0);
        bars.Children.Add(typing);
        panel.Children.Add(bars);
        string note = !any ? "開始口述後，這裡會和打字速度比較。"
            : ratio >= 1.05 ? $"約打字的 {ratio.ToString("0.0", Zh)} 倍快"
            : "和打字差不多快";
        panel.Children.Add(Note(note, 8));
        return Card(panel);
    }

    private static Grid CompareBar(string label, double fraction, string brushKey)
    {
        var grid = new Grid();
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(36) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        var text = Text(label, 11, secondary: true);
        text.VerticalAlignment = VerticalAlignment.Center;
        grid.Children.Add(text);
        var track = FractionBar(fraction, brushKey, null, 6);
        Grid.SetColumn(track, 1);
        grid.Children.Add(track);
        return grid;
    }

    /// <summary>依比例填滿的圓角長條；background 為 null 時軌道是透明的。</summary>
    private static Grid FractionBar(double fraction, string brushKey, string? backgroundKey, double height)
    {
        fraction = Math.Clamp(fraction, 0, 1);
        var grid = new Grid { Height = height, VerticalAlignment = VerticalAlignment.Center };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(fraction, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1 - fraction, GridUnitType.Star) });
        if (backgroundKey is not null)
        {
            var back = new Border { CornerRadius = new CornerRadius(height / 2) };
            back.SetResourceReference(Border.BackgroundProperty, backgroundKey);
            Grid.SetColumnSpan(back, 2);
            grid.Children.Add(back);
        }
        if (fraction > 0)
        {
            var fill = new Border { CornerRadius = new CornerRadius(height / 2) };
            fill.SetResourceReference(Border.BackgroundProperty, brushKey);
            grid.Children.Add(fill);
        }
        return grid;
    }

    private UIElement BuildDurationCard(DictationStats stats, double typingWpm)
    {
        var panel = new StackPanel();
        panel.Children.Add(Text("總口述時間", 13, secondary: true));
        panel.Children.Add(BigValue(DurationParts(stats.TotalDuration)));
        string note = stats.TotalWords > 0 && typingWpm > 0
            ? $"說 {FormatDuration(stats.TotalDuration)}，抵得上打字 {FormatDuration(stats.TotalWords / typingWpm * 60)}。"
            : "還沒有口述紀錄。";
        panel.Children.Add(Note(note, 12));
        return Card(panel);
    }

    private UIElement BuildStreakCard(DictationStats stats)
    {
        var panel = new StackPanel();
        panel.Children.Add(Text("連續使用", 13, secondary: true));
        panel.Children.Add(BigValue([(stats.StreakDays.ToString(Zh), "天")]));

        var today = DateOnly.FromDateTime(DateTime.Now);
        var active = _services.State.History.Select(e => DateOnly.FromDateTime(e.Date.LocalDateTime)).ToHashSet();
        var days = new UniformGrid { Columns = 7, Margin = new Thickness(0, 12, 0, 0) };
        int activeCount = 0;
        for (int offset = 6; offset >= 0; offset--)
        {
            var day = today.AddDays(-offset);
            bool on = active.Contains(day);
            if (on) activeCount++;
            var square = new Border { Width = 22, Height = 22, CornerRadius = new CornerRadius(5), HorizontalAlignment = HorizontalAlignment.Center };
            square.SetResourceReference(Border.BackgroundProperty, on ? "HeroAccent" : "EmptyBar");
            var label = Text(WeekdayNames[(int)day.DayOfWeek], 10, secondary: true);
            label.HorizontalAlignment = HorizontalAlignment.Center;
            label.Margin = new Thickness(0, 4, 0, 0);
            var cell = new StackPanel();
            cell.Children.Add(square);
            cell.Children.Add(label);
            days.Children.Add(cell);
        }
        days.ToolTip = $"最近 7 天有口述的天數：{activeCount} 天";
        panel.Children.Add(days);
        panel.Children.Add(Note($"最長連續 {stats.LongestStreak} 天 · 共 {stats.ActiveDays} 個活躍日", 8));
        return Card(panel);
    }

    /// <summary>大數字＋小單位，例如「138 字／分鐘」「3 小時 27 分鐘」。卡片太窄時等比縮小。</summary>
    private static UIElement BigValue(IReadOnlyList<(string Value, string Unit)> parts)
    {
        var block = new TextBlock();
        for (int i = 0; i < parts.Count; i++)
        {
            block.Inlines.Add(MakeRun((i > 0 ? " " : "") + parts[i].Value, 30, FontWeights.Bold));
            block.Inlines.Add(MakeRun(" " + parts[i].Unit, 13, FontWeights.Normal, secondary: true));
        }
        return new Viewbox
        {
            Child = block,
            Stretch = Stretch.Uniform,
            StretchDirection = StretchDirection.DownOnly,
            HorizontalAlignment = HorizontalAlignment.Left,
            Margin = new Thickness(0, 8, 0, 0),
        };
    }

    private static TextBlock Note(string text, double top)
    {
        var note = Text(text, 12, secondary: true);
        note.TextWrapping = TextWrapping.Wrap;
        note.Margin = new Thickness(0, top, 0, 0);
        return note;
    }

    // ---- 活躍度 ----

    private UIElement BuildActivityCard()
    {
        var header = new DockPanel();
        if (!_exporting)
        {
            var buttons = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Top };
            _prevWeeks = IconButton("", "較早", (_, _) => ChangePage(+1));
            _nextWeeks = IconButton("", "較近", (_, _) => ChangePage(-1));
            buttons.Children.Add(_prevWeeks);
            buttons.Children.Add(_nextWeeks);
            DockPanel.SetDock(buttons, Dock.Right);
            header.Children.Add(buttons);
        }
        var titles = new StackPanel();
        titles.Children.Add(Text("活躍度", 15, weight: FontWeights.SemiBold));
        _heatmapRange = Text("每天口述的字數", 12, secondary: true);
        _heatmapRange.Margin = new Thickness(0, 2, 0, 0);
        _heatmapRange.TextTrimming = TextTrimming.CharacterEllipsis;
        titles.Children.Add(_heatmapRange);
        header.Children.Add(titles);

        _heatmap = new Canvas { HorizontalAlignment = HorizontalAlignment.Left, ClipToBounds = false };
        var host = new Border { Margin = new Thickness(0, 16, 0, 0), Background = Brushes.Transparent, Child = _heatmap };
        if (!_exporting)
        {
            host.SizeChanged += (_, e) =>
            {
                int fit = FitWeeks(e.NewSize.Width);
                if (fit != _weeks)
                {
                    _weeks = fit;
                    BuildHeatmap();
                }
            };
        }

        var legend = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(0, 8, 0, 0) };
        legend.Children.Add(Label("少", 11, new Thickness(0, 0, 6, 0)));
        for (int level = 0; level <= 4; level++)
        {
            var rect = new Rectangle { Width = 11, Height = 11, RadiusX = 2, RadiusY = 2, Margin = new Thickness(0, 0, 3, 0) };
            rect.SetResourceReference(Shape.FillProperty, $"Heat{level}");
            legend.Children.Add(rect);
        }
        legend.Children.Add(Label("多", 11, new Thickness(3, 0, 0, 0)));

        var panel = new StackPanel();
        panel.Children.Add(header);
        panel.Children.Add(host);
        panel.Children.Add(legend);
        return Card(panel, ActivityPadding);
    }

    private static int FitWeeks(double width) =>
        Math.Clamp((int)((width - LabelWidth + CellGap) / (Cell + CellGap)), 8, 53);

    private void ChangePage(int delta)
    {
        if (_pageOffset + delta < 0) return;
        _pageOffset += delta;
        BuildHeatmap();
        Motion.Animate(_heatmap, OpacityProperty, 1, Motion.Standard, from: 0);
    }

    private void BuildHeatmap()
    {
        var history = _services.State.History;
        _heatmap.Children.Clear();
        var now = DateTimeOffset.Now.AddDays(-7 * _weeks * _pageOffset);
        var weeks = StatsCalculator.Heatmap(history, _weeks, now);
        if (weeks.Count == 0) return;

        var first = weeks[0].StartDate;
        var last = weeks[^1].Days.Where(d => !d.IsFuture).Select(d => d.Date).DefaultIfEmpty(weeks[^1].StartDate).Max();
        _heatmapRange.Text = $"每天口述的字數 · {first:yyyy/M/d} – {last:yyyy/M/d}";
        if (_nextWeeks is not null) _nextWeeks.IsEnabled = _pageOffset > 0;
        if (_prevWeeks is not null)
        {
            var oldest = history.Count > 0 ? history[^1].Date : DateTimeOffset.Now;
            _prevWeeks.IsEnabled = DateOnly.FromDateTime(oldest.LocalDateTime) < first;
        }

        // 星期標籤（一、三、五）
        foreach (int d in new[] { 1, 3, 5 })
        {
            var label = Label(WeekdayNames[d], 11);
            Canvas.SetLeft(label, 0);
            Canvas.SetTop(label, MonthLabelHeight + d * (Cell + CellGap) - 2);
            _heatmap.Children.Add(label);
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
                _heatmap.Children.Add(label);
            }
            lastMonth = month;

            for (int d = 0; d < week.Days.Count; d++)
            {
                var day = week.Days[d];
                if (day.IsFuture) continue;
                var rect = new Rectangle { Width = Cell, Height = Cell, RadiusX = 3, RadiusY = 3 };
                if (!_exporting)
                {
                    rect.ToolTip = $"{day.Date.ToString("yyyy年M月d日（ddd）", Zh)}\n{(day.Words > 0 ? $"{day.Words:N0} 字" : "沒有口述")}";
                    ToolTipService.SetInitialShowDelay(rect, 100);
                }
                rect.SetResourceReference(Shape.FillProperty, $"Heat{day.Level}");
                Canvas.SetLeft(rect, x);
                Canvas.SetTop(rect, MonthLabelHeight + d * (Cell + CellGap));
                _heatmap.Children.Add(rect);
            }
        }
        _heatmap.Width = LabelWidth + weeks.Count * (Cell + CellGap);
        _heatmap.Height = MonthLabelHeight + 7 * (Cell + CellGap);
    }

    // ---- 使用情境 ----

    private UIElement BuildContextCard(IReadOnlyList<CategoryShare> shares)
    {
        var panel = new StackPanel();
        panel.Children.Add(Text("使用情境", 15, weight: FontWeights.SemiBold));
        var caption = Text("依口述時所在的 App 統計字數", 12, secondary: true);
        caption.Margin = new Thickness(0, 2, 0, 0);
        caption.TextWrapping = TextWrapping.Wrap;
        panel.Children.Add(caption);

        int total = shares.Sum(s => s.Words);
        if (total == 0)
        {
            panel.Children.Add(Note("還沒有資料。開始口述後，這裡會顯示你最常在哪些 App 裡用說的。", 16));
            return Card(panel, 20);
        }

        var body = new Grid { Margin = new Thickness(0, 16, 0, 0) };
        body.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        body.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });

        // 甜甜圈圖：中間是總字數
        const double size = 96, outer = 48, inner = 34.5;
        var donut = new Canvas { Width = size, Height = size };
        double start = 0;
        foreach (var share in shares)
        {
            double sweep = share.Fraction * 360;
            var shape = Segment(size / 2, size / 2, outer, inner, start, sweep);
            shape.SetResourceReference(Shape.FillProperty, ThemeManager.CategoryBrushKey(share.Category));
            if (shares.Count > 1)
            {
                shape.StrokeThickness = 1.5;
                shape.SetResourceReference(Shape.StrokeProperty, "CardBg");
            }
            if (!_exporting)
            {
                shape.ToolTip = $"{share.Category.DisplayName()}：{share.Words:N0} 字（{share.Fraction.ToString("P0", Zh)}）";
                ToolTipService.SetInitialShowDelay(shape, 100);
            }
            donut.Children.Add(shape);
            start += sweep;
        }
        var center = new StackPanel { HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, IsHitTestVisible = false };
        var totalText = new TextBlock { Text = Compact(total), FontSize = 17, FontWeight = FontWeights.Bold, HorizontalAlignment = HorizontalAlignment.Center };
        center.Children.Add(totalText);
        var unit = Text("字", 10, secondary: true);
        unit.HorizontalAlignment = HorizontalAlignment.Center;
        center.Children.Add(unit);
        var donutHost = new Grid { Width = size, Height = size, VerticalAlignment = VerticalAlignment.Center };
        donutHost.Children.Add(donut);
        donutHost.Children.Add(center);
        body.Children.Add(donutHost);

        var legend = new StackPanel { Margin = new Thickness(16, 0, 0, 0), VerticalAlignment = VerticalAlignment.Center };
        foreach (var share in shares.Take(5))
        {
            var row = new StackPanel { Margin = new Thickness(0, 0, 0, 10) };
            var line = new DockPanel();
            var percent = new TextBlock { Text = $"{Math.Round(share.Fraction * 100):0}%", FontSize = 13, FontWeight = FontWeights.SemiBold };
            DockPanel.SetDock(percent, Dock.Right);
            line.Children.Add(percent);
            var dot = new Ellipse { Width = 8, Height = 8, Margin = new Thickness(0, 0, 6, 0), VerticalAlignment = VerticalAlignment.Center };
            dot.SetResourceReference(Shape.FillProperty, ThemeManager.CategoryBrushKey(share.Category));
            line.Children.Add(dot);
            line.Children.Add(new TextBlock { Text = share.Category.DisplayName(), FontSize = 13, TextTrimming = TextTrimming.CharacterEllipsis });
            row.Children.Add(line);
            var bar = FractionBar(share.Fraction, ThemeManager.CategoryBrushKey(share.Category), "EmptyBar", 5);
            bar.Margin = new Thickness(0, 5, 0, 0);
            row.Children.Add(bar);
            legend.Children.Add(row);
        }
        if (shares.Count == 1)
            legend.Children.Add(Note("在更多 App 裡口述，這裡會顯示各類別的比例。", 0));
        Grid.SetColumn(legend, 1);
        body.Children.Add(legend);
        panel.Children.Add(body);
        return Card(panel, 20);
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

    // ---- 小工具 ----

    private static TextBlock Text(string text, double size, bool secondary = false, FontWeight? weight = null)
    {
        var block = new TextBlock { Text = text, FontSize = size, FontWeight = weight ?? FontWeights.Normal };
        if (secondary) block.SetResourceReference(TextBlock.ForegroundProperty, "TextSecondary");
        return block;
    }

    private static Run MakeRun(string text, double size, FontWeight weight, bool secondary = false)
    {
        var run = new Run(text) { FontSize = size, FontWeight = weight };
        if (secondary) run.SetResourceReference(TextElement.ForegroundProperty, "TextSecondary");
        return run;
    }

    private static TextBlock Label(string text, double size, Thickness? margin = null)
    {
        var block = Text(text, size, secondary: true);
        block.Margin = margin ?? new Thickness(0);
        block.VerticalAlignment = VerticalAlignment.Center;
        return block;
    }

    private static TextBlock Icon(string glyph, double size)
    {
        var icon = new TextBlock { Text = glyph, FontSize = size, VerticalAlignment = VerticalAlignment.Center };
        icon.SetResourceReference(TextBlock.FontFamilyProperty, "IconFont");
        return icon;
    }

    private static Button IconButton(string glyph, string tip, RoutedEventHandler click)
    {
        var button = new Button { Content = glyph, ToolTip = tip };
        button.SetResourceReference(StyleProperty, "IconButton");
        button.Click += click;
        return button;
    }

    /// <summary>例如「45 秒」「12 分鐘」「3 小時 27 分鐘」。</summary>
    internal static string FormatDuration(double seconds) =>
        string.Join(" ", DurationParts(seconds).Select(p => $"{p.Value} {p.Unit}"));

    private static IReadOnlyList<(string Value, string Unit)> DurationParts(double seconds)
    {
        int total = (int)Math.Round(seconds);
        if (total < 60) return [(total.ToString(Zh), "秒")];
        int minutes = total / 60;
        if (minutes < 60) return [(minutes.ToString(Zh), "分鐘")];
        return [((minutes / 60).ToString(Zh), "小時"), ((minutes % 60).ToString(Zh), "分鐘")];
    }

    /// <summary>例如「917」「20.8K」「1.2M」。</summary>
    private static string Compact(int value) => value switch
    {
        < 1_000 => value.ToString(Zh),
        < 1_000_000 => (value / 1_000.0).ToString("0.0", CultureInfo.InvariantCulture) + "K",
        _ => (value / 1_000_000.0).ToString("0.0", CultureInfo.InvariantCulture) + "M",
    };
}

/// <summary>
/// 一排會上下伸縮的音波（主視覺大卡用）。系統關掉動畫效果、截圖測試或產生分享圖片時停住不動。
/// 用 ScaleTransform 縮放，不會觸發重新排版。
/// </summary>
public sealed class WaveformBars : StackPanel
{
    private static readonly double[] Heights = [6, 10, 16, 22, 14, 8, 12, 20, 26, 18, 10, 6, 9, 15, 24, 28, 20, 12, 8, 14, 22, 16, 10, 7, 12, 18, 9, 6];
    private readonly ScaleTransform[] _scales = new ScaleTransform[Heights.Length];
    private readonly bool _animated;
    private bool _running;
    /// <summary>上一格的時間；動畫限制在每秒約 24 格，不用跟著螢幕更新率一直重畫。</summary>
    private long _lastFrame;

    public WaveformBars(bool animated)
    {
        _animated = animated;
        Orientation = Orientation.Horizontal;
        Height = 28;
        HorizontalAlignment = HorizontalAlignment.Left;
        IsHitTestVisible = false;
        for (int i = 0; i < Heights.Length; i++)
        {
            _scales[i] = new ScaleTransform(1, 1);
            var bar = new Rectangle
            {
                Width = 4,
                Height = Heights[i],
                RadiusX = 2,
                RadiusY = 2,
                Margin = new Thickness(0, 0, 3, 0),
                VerticalAlignment = VerticalAlignment.Center,
                Opacity = 0.45 + 0.55 * Heights[i] / 28,
                RenderTransformOrigin = new Point(0.5, 0.5),
                RenderTransform = _scales[i],
            };
            bar.SetResourceReference(Shape.FillProperty, "HeroAccent");
            Children.Add(bar);
        }
        Loaded += (_, _) => UpdateRunning();
        Unloaded += (_, _) => Stop();
        IsVisibleChanged += (_, _) => UpdateRunning();
    }

    private void UpdateRunning()
    {
        if (_animated && IsLoaded && IsVisible && Motion.Enabled) Start();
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
        if (!_running) return;
        _running = false;
        CompositionTarget.Rendering -= OnRendering;
        foreach (var scale in _scales) scale.ScaleY = 1;
    }

    /// <summary>每條在 0.3～1 之間來回；速度與起點錯開，看起來像在收音。</summary>
    private void OnRendering(object? sender, EventArgs e)
    {
        long now = Environment.TickCount64;
        if (now - _lastFrame < 40) return;
        _lastFrame = now;
        double time = now / 1000.0;
        for (int i = 0; i < _scales.Length; i++)
        {
            double period = 0.8 + (i % 5) * 0.13;
            double phase = i * 0.09;
            double wave = (Math.Sin((time + phase) / period * 2 * Math.PI) + 1) / 2;
            _scales[i].ScaleY = 0.3 + 0.7 * wave;
        }
    }
}
