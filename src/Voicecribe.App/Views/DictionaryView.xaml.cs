using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using Voicecribe.Core.Models;

namespace Voicecribe.App.Views;

public partial class DictionaryView : UserControl
{
    private readonly AppServices _services;

    public DictionaryView(AppServices services)
    {
        _services = services;
        InitializeComponent();
        _services.State.DictionaryChanged += Refresh;
        _services.State.SettingsChanged += (_, _) => Refresh();
        Refresh();
    }

    private void Refresh()
    {
        var settings = _services.State.Settings;
        Description.Text = "加入人名、專有名詞或術語。" + (settings.SttSendDictionaryPrompt
            ? "口述時會把這些詞當作提示送給語音轉文字服務。"
            : "目前沒有送給語音轉文字服務；可以在「設定 → 服務」開啟「送出字典詞彙」。");

        var query = SearchBox.Text.Trim();
        var terms = _services.State.Dictionary
            .Where(t => query.Length == 0 || t.Term.Contains(query, StringComparison.CurrentCultureIgnoreCase))
            .OrderBy(t => t.Term, StringComparer.CurrentCultureIgnoreCase)
            .ToList();
        Terms.Items.Clear();
        foreach (var term in terms) Terms.Items.Add(Card(term));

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
        var text = new TextBlock { Text = term.Term, FontSize = 14, TextTrimming = TextTrimming.CharacterEllipsis, VerticalAlignment = VerticalAlignment.Center, ToolTip = term.Term };
        text.SetResourceReference(TextBlock.ForegroundProperty, "TextPrimary");

        var edit = IconButton("", "編輯");
        edit.Click += (_, _) => Edit(term);
        var delete = IconButton("", "刪除");
        delete.Click += (_, _) =>
        {
            if (Dialogs.Confirm(Window.GetWindow(this), "刪除詞彙", $"要刪除「{term.Term}」嗎？", "刪除"))
                _services.State.DeleteTerm(term.Id);
        };
        var actions = new StackPanel { Orientation = Orientation.Horizontal, Visibility = Visibility.Hidden };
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
            CornerRadius = new CornerRadius(10),
            BorderThickness = new Thickness(1),
            Child = row,
            Cursor = Cursors.Hand,
        };
        card.SetResourceReference(Border.BackgroundProperty, "CardBg");
        card.SetResourceReference(Border.BorderBrushProperty, "CardBorder");
        card.MouseEnter += (_, _) => actions.Visibility = Visibility.Visible;
        card.MouseLeave += (_, _) => actions.Visibility = Visibility.Hidden;
        card.MouseLeftButtonUp += (_, e) =>
        {
            if (e.OriginalSource is DependencyObject source && FindParent<Button>(source) is null) Edit(term);
        };
        return card;
    }

    private Button IconButton(string glyph, string tip)
    {
        var button = new Button { Content = glyph, ToolTip = tip, Padding = new Thickness(6) };
        button.SetResourceReference(StyleProperty, "IconButton");
        return button;
    }

    private void OnAddClick(object sender, RoutedEventArgs e)
    {
        Dialogs.Prompt(Window.GetWindow(this), "新增詞彙", "例如人名、公司名稱、產品名稱或專業術語。", "", "輸入詞彙", "新增",
            text => _services.State.AddTerm(text) ? null : ErrorFor(text));
    }

    private void Edit(DictionaryTerm term)
    {
        Dialogs.Prompt(Window.GetWindow(this), "編輯詞彙", "", term.Term, "輸入詞彙", "儲存",
            text => text == term.Term || _services.State.UpdateTerm(term.Id, text) ? null : ErrorFor(text));
    }

    private static string ErrorFor(string text) =>
        string.IsNullOrWhiteSpace(text) ? "請輸入詞彙。" : "字典裡已經有這個詞了。";

    private void OnSearchChanged(object sender, TextChangedEventArgs e) => Refresh();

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
