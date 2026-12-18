using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Documents;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Effects;
using Voicecribe.Core.Llm;

namespace Voicecribe.App.Controls;

/// <summary>
/// 模型清單的浮出面板（樣式比照 Mac 版）：上方搜尋，中間是模型（目前使用的打勾），下方是分類說明和重新整理。
/// 上下鍵移動、Enter 選取、Esc 關閉；搜尋字不在清單上時可以直接使用這個名稱。
/// </summary>
public sealed class ModelPickerPanel : Border
{
    private const double PanelWidth = 300;
    private const double RowHeight = 28;
    private const double MaxListHeight = 300;
    /// <summary>「使用自己輸入的名稱」那一列的 key，不會和模型名稱撞到。</summary>
    private const string CustomKey = "\0custom";

    private readonly string _current;
    private readonly ModelKind _kind;
    private readonly TextBox _search;
    private readonly TextBlock _clear;
    private readonly ContentControl _content = new() { Focusable = false };
    private readonly TextBlock _footnote;
    private readonly Button _refresh;
    private readonly TextBlock _refreshing;
    private readonly List<(string Key, Border Row, TextBlock Text, TextBlock Mark)> _rows = [];

    private ModelList? _list;
    private string? _error;
    private string? _highlighted;
    private ScrollViewer? _scroller;

    /// <summary>選好一個名稱時觸發。</summary>
    public event Action<string>? Chosen;
    /// <summary>按 Esc 時觸發。</summary>
    public event Action? CloseRequested;
    /// <summary>按重新整理時觸發。</summary>
    public event Action? RefreshRequested;

    public ModelPickerPanel(string current, ModelKind kind)
    {
        _current = current.Trim();
        _kind = kind;

        Width = PanelWidth;
        CornerRadius = new CornerRadius(10);
        BorderThickness = new Thickness(1);
        // 留邊給陰影
        Margin = new Thickness(12, 4, 12, 18);
        SetResourceReference(BackgroundProperty, "PopupBg");
        SetResourceReference(BorderBrushProperty, "PopupBorder");
        SetResourceReference(TextElement.ForegroundProperty, "TextPrimary");
        SetResourceReference(TextElement.FontFamilyProperty, "UiFont");
        TextElement.SetFontSize(this, 13);
        Effect = new DropShadowEffect { BlurRadius = 20, ShadowDepth = 5, Direction = 270, Opacity = 0.22 };

        // 搜尋框
        _search = new TextBox
        {
            Tag = "搜尋或輸入模型名稱",
            BorderThickness = new Thickness(0),
            Background = Brushes.Transparent,
            Padding = new Thickness(2, 6, 2, 6),
            VerticalAlignment = VerticalAlignment.Center,
        };
        AutomationPropertiesHelper.SetName(_search, "搜尋模型");
        _search.TextChanged += (_, _) =>
        {
            _clear!.Visibility = _search.Text.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
            Render(resetHighlight: true);
        };

        var searchIcon = Glyph("\uE721", 12);
        searchIcon.SetResourceReference(TextBlock.ForegroundProperty, "TextSecondary");
        searchIcon.Margin = new Thickness(0, 0, 4, 0);
        _clear = Glyph("\uE894", 10);
        _clear.SetResourceReference(TextBlock.ForegroundProperty, "TextTertiary");
        _clear.Cursor = Cursors.Hand;
        _clear.Margin = new Thickness(4, 0, 0, 0);
        _clear.Visibility = Visibility.Collapsed;
        _clear.MouseLeftButtonUp += (_, e) => { _search.Text = ""; _search.Focus(); e.Handled = true; };

        var searchRow = new DockPanel { LastChildFill = true };
        DockPanel.SetDock(searchIcon, Dock.Left);
        DockPanel.SetDock(_clear, Dock.Right);
        searchRow.Children.Add(searchIcon);
        searchRow.Children.Add(_clear);
        searchRow.Children.Add(_search);
        var searchBox = new Border
        {
            CornerRadius = new CornerRadius(7),
            Padding = new Thickness(8, 0, 8, 0),
            Margin = new Thickness(10),
            Child = searchRow,
        };
        searchBox.SetResourceReference(BackgroundProperty, "HoverBg");

        // 下方說明和重新整理
        _footnote = new TextBlock { FontSize = 11, VerticalAlignment = VerticalAlignment.Center, TextTrimming = TextTrimming.CharacterEllipsis };
        _footnote.SetResourceReference(TextBlock.ForegroundProperty, "TextSecondary");
        _refreshing = new TextBlock { Text = "更新中…", FontSize = 11, Margin = new Thickness(0, 0, 6, 0), VerticalAlignment = VerticalAlignment.Center, Visibility = Visibility.Collapsed };
        _refreshing.SetResourceReference(TextBlock.ForegroundProperty, "TextTertiary");
        _refresh = new Button { Content = "\uE72C", Width = 24, Height = 24, Padding = new Thickness(0), FontSize = 12, ToolTip = "重新取得清單", Focusable = false };
        _refresh.SetResourceReference(StyleProperty, "IconButton");
        AutomationPropertiesHelper.SetName(_refresh, "重新整理清單");
        _refresh.Click += (_, _) => RefreshRequested?.Invoke();
        var footer = new DockPanel { Margin = new Thickness(12, 5, 8, 5) };
        DockPanel.SetDock(_refresh, Dock.Right);
        DockPanel.SetDock(_refreshing, Dock.Right);
        footer.Children.Add(_refresh);
        footer.Children.Add(_refreshing);
        footer.Children.Add(_footnote);

        var layout = new StackPanel();
        layout.Children.Add(searchBox);
        layout.Children.Add(Divider());
        layout.Children.Add(_content);
        layout.Children.Add(Divider());
        layout.Children.Add(footer);
        Child = layout;

        PreviewKeyDown += OnPreviewKeyDown;
        ShowLoading();
    }

    public TextBox SearchBox => _search;

    public void ShowLoading()
    {
        _list = null;
        _error = null;
        _refreshing.Visibility = Visibility.Collapsed;
        Render(resetHighlight: true);
    }

    /// <summary>顯示清單。refreshing 為 true 時表示這是舊的清單，背景還在重新取得。</summary>
    public void ShowList(ModelList list, bool refreshing = false)
    {
        bool first = _list is null;
        _list = list;
        _error = null;
        _refreshing.Visibility = refreshing ? Visibility.Visible : Visibility.Collapsed;
        _refresh.IsEnabled = !refreshing;
        Render(resetHighlight: first);
    }

    public void ShowError(string message)
    {
        _refreshing.Visibility = Visibility.Collapsed;
        _refresh.IsEnabled = true;
        // 有舊清單時照樣顯示舊的，避免一時連不上就整個清空
        if (_list is not null) return;
        _error = message;
        Render(resetHighlight: true);
    }

    private string Query => _search.Text.Trim();

    private IReadOnlyList<string> Results => _list is null ? [] : ModelCatalog.Search(_list.Names, _search.Text);

    /// <summary>搜尋字不是清單上的名稱時，多一列「使用「…」」。</summary>
    private string? CustomName
    {
        get
        {
            var q = Query;
            if (q.Length == 0) return null;
            if (_list is not null && _list.Names.Contains(q)) return null;
            return q;
        }
    }

    private void Render(bool resetHighlight)
    {
        _rows.Clear();
        _scroller = null;

        if (_list is null && _error is null)
        {
            _footnote.Text = "向伺服器查詢中";
            _refresh.IsEnabled = false;
            _content.Content = Centered("正在取得模型清單…", icon: "\uE895", height: 110);
            return;
        }

        if (_list is null)
        {
            _footnote.Text = "仍可在搜尋框輸入名稱直接使用";
            var stack = new StackPanel();
            var retry = new Button { Content = "重試", Padding = new Thickness(14, 4, 14, 4), HorizontalAlignment = HorizontalAlignment.Center, Margin = new Thickness(0, 10, 0, 0) };
            retry.SetResourceReference(StyleProperty, "GhostButton");
            retry.Click += (_, _) => RefreshRequested?.Invoke();
            var message = Centered(_error!, icon: "\uE7BA", height: double.NaN, warning: true);
            ((StackPanel)message.Child).Children.Add(retry);
            stack.Children.Add(message);
            if (CustomName is { } custom)
            {
                var row = MakeRow(CustomKey, $"使用「{custom}」", mark: "\uE751", selected: false);
                row.Margin = new Thickness(6, 0, 6, 6);
                stack.Children.Add(row);
            }
            _content.Content = stack;
            if (resetHighlight || !_rows.Any(r => r.Key == _highlighted)) Highlight(_rows.FirstOrDefault().Key);
            return;
        }

        _footnote.Text = _list.Filtered ? "依 LiteLLM 的分類列出" : "伺服器沒有分類，列出全部模型";
        var names = Results;
        var panel = new StackPanel { Margin = new Thickness(6) };

        string title = _list.Filtered
            ? (_kind == ModelKind.Transcription ? "語音轉文字模型" : "文字模型")
            : "伺服器上的模型";
        var header = new TextBlock
        {
            Text = $"{title}・{_list.Names.Count}",
            FontSize = 11,
            FontWeight = FontWeights.SemiBold,
            Margin = new Thickness(8, 4, 8, 4),
        };
        header.SetResourceReference(TextBlock.ForegroundProperty, "TextSecondary");
        panel.Children.Add(header);

        if (names.Count == 0 && CustomName is null)
        {
            var empty = new TextBlock
            {
                Text = _list.Names.Count == 0 ? "伺服器沒有回傳任何模型。" : "沒有符合的模型。",
                FontSize = 12,
                HorizontalAlignment = HorizontalAlignment.Center,
                Margin = new Thickness(0, 18, 0, 20),
            };
            empty.SetResourceReference(TextBlock.ForegroundProperty, "TextSecondary");
            panel.Children.Add(empty);
        }
        foreach (var name in names)
            panel.Children.Add(MakeRow(name, name, mark: "\uE73E", selected: name == _current));
        if (CustomName is { } customName)
            panel.Children.Add(MakeRow(CustomKey, $"使用「{customName}」", mark: "\uE751", selected: false));

        _scroller = new ScrollViewer
        {
            Content = panel,
            MaxHeight = MaxListHeight,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
            Focusable = false,
        };
        _content.Content = _scroller;

        if (resetHighlight || !_rows.Any(r => r.Key == _highlighted))
        {
            string? start = Query.Length == 0 && names.Contains(_current) ? _current : _rows.FirstOrDefault().Key;
            Highlight(start);
            if (start is not null) Dispatcher.InvokeAsync(() => BringIntoView(start, center: true));
        }
        else
        {
            Highlight(_highlighted);
        }
    }

    private Border MakeRow(string key, string title, string mark, bool selected)
    {
        var markText = Glyph(mark, 11);
        markText.Width = 18;
        markText.Opacity = selected || key == CustomKey ? 1 : 0;
        var text = new TextBlock
        {
            Text = title,
            VerticalAlignment = VerticalAlignment.Center,
            TextTrimming = TextTrimming.CharacterEllipsis,
        };
        var content = new DockPanel();
        DockPanel.SetDock(markText, Dock.Left);
        content.Children.Add(markText);
        content.Children.Add(text);
        var row = new Border
        {
            Height = RowHeight,
            CornerRadius = new CornerRadius(5),
            Padding = new Thickness(8, 0, 8, 0),
            Background = Brushes.Transparent,
            Child = content,
            Cursor = Cursors.Hand,
            ToolTip = title.Length > 34 ? title : null,
        };
        AutomationPropertiesHelper.SetName(row, selected ? title + "（目前使用）" : title);
        row.MouseEnter += (_, _) => Highlight(key);
        row.MouseLeftButtonUp += (_, e) => { Choose(key); e.Handled = true; };
        _rows.Add((key, row, text, markText));
        return row;
    }

    private void Highlight(string? key)
    {
        _highlighted = key;
        foreach (var (rowKey, row, text, mark) in _rows)
        {
            bool on = rowKey == key;
            if (on) row.SetResourceReference(BackgroundProperty, "Accent");
            else row.Background = Brushes.Transparent;
            var foreground = on ? "AccentText" : "TextPrimary";
            text.SetResourceReference(TextBlock.ForegroundProperty, foreground);
            mark.SetResourceReference(TextBlock.ForegroundProperty, foreground);
        }
    }

    private void BringIntoView(string key, bool center = false)
    {
        var row = _rows.FirstOrDefault(r => r.Key == key).Row;
        if (row is null || _scroller is null) return;
        if (center)
        {
            var top = row.TransformToAncestor(_scroller).Transform(new Point(0, 0)).Y + _scroller.VerticalOffset;
            _scroller.ScrollToVerticalOffset(Math.Max(0, top - (_scroller.ViewportHeight - RowHeight) / 2));
        }
        else
        {
            row.BringIntoView();
        }
    }

    private void OnPreviewKeyDown(object sender, KeyEventArgs e)
    {
        switch (e.Key)
        {
            case Key.Down:
            case Key.Up:
                Move(e.Key == Key.Down ? 1 : -1);
                e.Handled = true;
                break;
            case Key.Enter:
                if (_highlighted is not null) Choose(_highlighted);
                else if (CustomName is { } custom) Chosen?.Invoke(custom);
                e.Handled = true;
                break;
            case Key.Escape:
                CloseRequested?.Invoke();
                e.Handled = true;
                break;
        }
    }

    private void Move(int step)
    {
        if (_rows.Count == 0) return;
        int index = _rows.FindIndex(r => r.Key == _highlighted);
        index = index < 0 ? (step > 0 ? 0 : _rows.Count - 1) : Math.Clamp(index + step, 0, _rows.Count - 1);
        Highlight(_rows[index].Key);
        BringIntoView(_rows[index].Key);
    }

    private void Choose(string key)
    {
        if (key == CustomKey)
        {
            if (CustomName is { } custom) Chosen?.Invoke(custom);
        }
        else
        {
            Chosen?.Invoke(key);
        }
    }

    private static Border Centered(string text, string icon, double height, bool warning = false)
    {
        var glyph = Glyph(icon, 18);
        glyph.HorizontalAlignment = HorizontalAlignment.Center;
        if (warning) glyph.Foreground = new SolidColorBrush(Color.FromRgb(0xE8, 0x8A, 0x1A));
        else glyph.SetResourceReference(TextBlock.ForegroundProperty, "TextTertiary");
        var label = new TextBlock
        {
            Text = text,
            FontSize = 12,
            TextWrapping = TextWrapping.Wrap,
            TextAlignment = TextAlignment.Center,
            Margin = new Thickness(0, 8, 0, 0),
        };
        label.SetResourceReference(TextBlock.ForegroundProperty, "TextSecondary");
        var stack = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
        stack.Children.Add(glyph);
        stack.Children.Add(label);
        return new Border { Height = height, Padding = new Thickness(20, 16, 20, 16), Child = stack };
    }

    private static TextBlock Glyph(string glyph, double size)
    {
        var text = new TextBlock { Text = glyph, FontSize = size, VerticalAlignment = VerticalAlignment.Center };
        text.SetResourceReference(TextBlock.FontFamilyProperty, "IconFont");
        return text;
    }

    private static Border Divider()
    {
        var line = new Border { Height = 1 };
        line.SetResourceReference(BackgroundProperty, "Divider");
        return line;
    }

    // 只是為了少寫一點 System.Windows.Automation 的完整名稱
    private static class AutomationPropertiesHelper
    {
        public static void SetName(DependencyObject element, string name) =>
            System.Windows.Automation.AutomationProperties.SetName(element, name);
    }
}

/// <summary>在模型名稱欄位下方打開 <see cref="ModelPickerPanel"/>，並負責取得清單。</summary>
public static class ModelPicker
{
    /// <summary>打開過的清單先記在這裡，下次打開時立刻顯示，同時在背景重新取得。</summary>
    private static readonly Dictionary<string, ModelList> Cache = [];

    public static string CacheKey(string endpoint, string apiKey, ModelKind kind) =>
        $"{kind}\n{endpoint.Trim()}\n{apiKey}";

    /// <summary>
    /// 打開面板。load 負責向伺服器取得清單；chosen 在選好名稱時呼叫。
    /// 回傳的 Popup 關閉時會取消還沒完成的查詢。
    /// </summary>
    public static Popup Open(FrameworkElement target, string current, ModelKind kind, string cacheKey,
        Func<CancellationToken, Task<ModelList>> load, Action<string> chosen)
    {
        var panel = new ModelPickerPanel(current, kind);
        var popup = new Popup
        {
            PlacementTarget = target,
            Placement = PlacementMode.Bottom,
            HorizontalOffset = -12,
            AllowsTransparency = true,
            StaysOpen = false,
            PopupAnimation = PopupAnimation.Fade,
            Child = panel,
        };
        var cts = new CancellationTokenSource();

        async void Reload()
        {
            if (Cache.TryGetValue(cacheKey, out var cached)) panel.ShowList(cached, refreshing: true);
            else panel.ShowLoading();
            try
            {
                var list = await load(cts.Token);
                if (cts.IsCancellationRequested) return;
                Cache[cacheKey] = list;
                panel.ShowList(list);
            }
            catch (OperationCanceledException) when (cts.IsCancellationRequested)
            {
            }
            catch (Exception ex)
            {
                if (cts.IsCancellationRequested) return;
                panel.ShowError(ex is ModelCatalogException ? ex.Message : "取得模型清單失敗：" + ex.Message);
            }
        }

        panel.Chosen += name =>
        {
            popup.IsOpen = false;
            chosen(name);
        };
        panel.CloseRequested += () => popup.IsOpen = false;
        panel.RefreshRequested += Reload;
        popup.Opened += (_, _) => panel.Dispatcher.InvokeAsync(() => Keyboard.Focus(panel.SearchBox));
        popup.Closed += (_, _) => cts.Cancel();
        popup.IsOpen = true;
        Reload();
        return popup;
    }
}
