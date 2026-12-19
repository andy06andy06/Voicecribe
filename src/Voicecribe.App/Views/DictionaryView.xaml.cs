using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using Voicecribe.App.Theme;
using Voicecribe.Core.Models;

namespace Voicecribe.App.Views;

public partial class DictionaryView : UserControl
{
    private readonly AppServices _services;
    /// <summary>剛新增的詞彙：重畫時讓它的卡片淡入。</summary>
    private string? _justAdded;
    /// <summary>每張詞彙卡片的最小寬度；欄數依寬度調整。</summary>
    private const double MinCardWidth = 200;

    public DictionaryView(AppServices services)
    {
        _services = services;
        InitializeComponent();
        _services.State.DictionaryChanged += Refresh;
        _services.State.SettingsChanged += (old, updated) =>
        {
            if (old.LlmSendDictionary != updated.LlmSendDictionary) UpdateDescription();
        };
        Terms.SizeChanged += (_, e) => UpdateColumns(e.NewSize.Width);
        Refresh();
    }

    /// <summary>每張卡片至少 MinCardWidth 寬，放得下幾欄就排幾欄（1 到 4 欄）。</summary>
    private void UpdateColumns(double width)
    {
        if (width <= 0) return;
        int columns = Math.Clamp((int)(width / MinCardWidth), 1, 4);
        if (Terms.Tag is not int current || current != columns) Terms.Tag = columns;
    }

    private void UpdateDescription()
    {
        Description.Text = "加入人名、專有名詞或術語。" + (_services.State.Settings.LlmSendDictionary
            ? "潤飾時會把這些詞送給文字模型，請它照這些寫法。"
            : "目前沒有送給文字模型；可以在「設定 → 服務 › ② 文字模型 › 進階設定」開啟「送出字典詞彙」。");
    }

    private void Refresh()
    {
        UpdateDescription();

        var query = SearchBox.Text.Trim();
        var terms = _services.State.Dictionary
            .Where(t => query.Length == 0
                || t.Term.Contains(query, StringComparison.CurrentCultureIgnoreCase)
                || (t.Note?.Contains(query, StringComparison.CurrentCultureIgnoreCase) ?? false))
            .OrderBy(t => t.Term, StringComparer.CurrentCultureIgnoreCase)
            .ToList();
        Terms.Items.Clear();
        foreach (var term in terms)
        {
            var card = Card(term);
            Terms.Items.Add(card);
            if (_justAdded is not null && string.Equals(term.Term, _justAdded, StringComparison.CurrentCultureIgnoreCase))
                Motion.Pop(card);
        }
        _justAdded = null;

        if (_services.State.Dictionary.Count == 0)
        {
            EmptyText.Text = "字典是空的。\n按「新增詞彙」加入常用的名字或術語。";
            EmptyText.Visibility = Visibility.Visible;
        }
        else if (terms.Count == 0)
        {
            EmptyText.Text = "找不到符合的詞彙。";
            EmptyText.Visibility = Visibility.Visible;
        }
        else
        {
            EmptyText.Visibility = Visibility.Collapsed;
        }
    }

    private Border Card(DictionaryTerm term)
    {
        var word = new TextBlock { Text = term.Term, FontSize = 14, TextTrimming = TextTrimming.CharacterEllipsis, ToolTip = term.Term };
        word.SetResourceReference(TextBlock.ForegroundProperty, "TextPrimary");
        var text = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
        text.Children.Add(word);
        // 有填語意時多一行小字
        if (DictionaryTerm.CleanNote(term.Note) is { } meaning)
        {
            var note = new TextBlock { Text = meaning, FontSize = 12, Margin = new Thickness(0, 2, 0, 0), TextTrimming = TextTrimming.CharacterEllipsis, ToolTip = meaning };
            note.SetResourceReference(TextBlock.ForegroundProperty, "TextSecondary");
            text.Children.Add(note);
        }

        var edit = IconButton("", "編輯");
        edit.Click += (_, _) => Edit(term);
        var delete = IconButton("", "刪除");
        delete.Click += (_, _) =>
        {
            if (Dialogs.Confirm(Window.GetWindow(this), "刪除詞彙", $"要刪除「{term.Term}」嗎？", "刪除"))
                DeleteWithAnimation(term);
        };
        // 一直保留按鈕的位置，只切換透明度，滑鼠移上去時文字才不會被擠開
        var actions = new StackPanel { Orientation = Orientation.Horizontal, Opacity = 0, IsHitTestVisible = false };
        actions.Children.Add(edit);
        actions.Children.Add(delete);

        var row = new DockPanel();
        DockPanel.SetDock(actions, Dock.Right);
        row.Children.Add(actions);
        row.Children.Add(text);

        var card = new Border
        {
            Margin = new Thickness(6),
            Padding = new Thickness(14, 8, 8, 8),
            MinHeight = 48,
            CornerRadius = new CornerRadius(8),
            BorderThickness = new Thickness(1),
            Child = row,
            Cursor = Cursors.Hand,
            Tag = term,
        };
        card.SetResourceReference(Border.BackgroundProperty, "CardBg");
        card.SetResourceReference(Border.BorderBrushProperty, "CardBorder");
        card.MouseEnter += (_, _) =>
        {
            actions.IsHitTestVisible = true;
            Motion.Animate(actions, OpacityProperty, 1, Motion.Hover);
        };
        card.MouseLeave += (_, _) =>
        {
            actions.IsHitTestVisible = false;
            Motion.Animate(actions, OpacityProperty, 0, Motion.Hover);
        };
        card.MouseLeftButtonUp += (_, e) =>
        {
            if (e.OriginalSource is DependencyObject source && FindParent<Button>(source) is null) Edit(term);
        };
        return card;
    }

    /// <summary>卡片先淡出縮小，再真正刪除。</summary>
    private void DeleteWithAnimation(DictionaryTerm term)
    {
        var card = Terms.Items.OfType<Border>().FirstOrDefault(c => ReferenceEquals(c.Tag, term));
        if (card is null)
        {
            _services.State.DeleteTerm(term.Id);
            return;
        }
        card.IsHitTestVisible = false;
        Motion.PopAway(card, () => _services.State.DeleteTerm(term.Id));
    }

    private Button IconButton(string glyph, string tip)
    {
        var button = new Button { Content = glyph, ToolTip = tip, Padding = new Thickness(6) };
        button.SetResourceReference(StyleProperty, "IconButton");
        return button;
    }

    private void OnAddClick(object sender, RoutedEventArgs e)
    {
        Dialogs.TermEditor(Window.GetWindow(this), "新增詞彙", "", "", "新增",
            (text, note) =>
            {
                _justAdded = text;
                if (_services.State.AddTerm(text, note)) return null;
                _justAdded = null;
                return ErrorFor(text);
            });
    }

    private void Edit(DictionaryTerm term)
    {
        Dialogs.TermEditor(Window.GetWindow(this), "編輯詞彙", term.Term, term.Note ?? "", "儲存",
            (text, note) =>
                (text == term.Term && DictionaryTerm.CleanNote(note) == DictionaryTerm.CleanNote(term.Note))
                || _services.State.UpdateTerm(term.Id, text, note) ? null : ErrorFor(text));
    }

    private static string ErrorFor(string text) =>
        string.IsNullOrWhiteSpace(text) ? "請輸入詞彙。" : "字典裡已經有這個詞了。";

    private void OnSearchChanged(object sender, TextChangedEventArgs e) => Refresh();

    private void OnSearchKeyDown(object sender, KeyEventArgs e)
    {
        if (e.Key == Key.Escape && SearchBox.Text.Length > 0)
        {
            SearchBox.Clear();
            e.Handled = true;
        }
    }

    private static T? FindParent<T>(DependencyObject? element) where T : DependencyObject
    {
        while (element is not null)
        {
            if (element is T match) return match;
            element = element is System.Windows.Media.Visual or System.Windows.Media.Media3D.Visual3D
                ? System.Windows.Media.VisualTreeHelper.GetParent(element)
                : LogicalTreeHelper.GetParent(element);
        }
        return null;
    }
}
