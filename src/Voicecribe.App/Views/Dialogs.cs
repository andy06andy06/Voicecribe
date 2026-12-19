using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using Voicecribe.App.Theme;
using Voicecribe.Core.Update;

namespace Voicecribe.App.Views;

/// <summary>跟著主題的簡單對話框。</summary>
public static class Dialogs
{
    public static bool Confirm(Window? owner, string title, string message, string confirmText, bool danger = true)
    {
        var dialog = Create(owner, title);
        var panel = (StackPanel)dialog.Content;
        panel.Children.Add(Message(message));
        bool result = false;
        panel.Children.Add(Buttons(dialog, confirmText, danger, () =>
        {
            result = true;
            return true;
        }));
        dialog.ShowDialog();
        return result;
    }

    /// <param name="validate">回傳錯誤訊息；null 表示可以。</param>
    public static string? Prompt(Window? owner, string title, string message, string initialText, string placeholder,
        string confirmText, Func<string, string?> validate)
    {
        var dialog = Create(owner, title);
        var panel = (StackPanel)dialog.Content;
        if (!string.IsNullOrEmpty(message)) panel.Children.Add(Message(message));
        var input = new TextBox { Text = initialText, Tag = placeholder, Margin = new Thickness(0, 4, 0, 0) };
        var error = new TextBlock { FontSize = 12, Margin = new Thickness(0, 6, 0, 0), Visibility = Visibility.Collapsed, TextWrapping = TextWrapping.Wrap };
        error.SetResourceReference(TextBlock.ForegroundProperty, "Danger");
        panel.Children.Add(input);
        panel.Children.Add(error);
        string? result = null;
        panel.Children.Add(Buttons(dialog, confirmText, false, () =>
        {
            var text = input.Text.Trim();
            var problem = validate(text);
            if (problem is not null)
            {
                error.Text = problem;
                error.Visibility = Visibility.Visible;
                input.Focus();
                return false;
            }
            result = text;
            return true;
        }));
        dialog.Loaded += (_, _) =>
        {
            input.Focus();
            input.SelectAll();
        };
        dialog.ShowDialog();
        return result;
    }

    /// <summary>
    /// 新增或編輯字典詞彙：詞彙和選填的語意。兩格都可以按 Enter 儲存。
    /// validate 收到（詞彙, 語意），回傳錯誤訊息；null 表示可以。按「取消」時回傳 false。
    /// </summary>
    public static bool TermEditor(Window? owner, string title, string initialTerm, string initialNote,
        string confirmText, Func<string, string, string?> validate)
    {
        var dialog = Create(owner, title);
        var panel = (StackPanel)dialog.Content;

        var grid = new Grid();
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        var term = new TextBox { Text = initialTerm, Tag = "例如：Voicecribe、王小明、Kubernetes" };
        var note = new TextBox { Text = initialNote, Tag = "例如：一對一開會（選填）", Margin = new Thickness(0, 10, 0, 0) };
        AddLabeled(grid, 0, "詞彙", term);
        AddLabeled(grid, 1, "語意", note);
        panel.Children.Add(grid);

        var hint = Message("自創詞或團隊內部用語建議填語意，文字模型比較能把聽錯的地方改回來。人名、公司名通常不用填。");
        hint.FontSize = 12;
        hint.Margin = new Thickness(0, 10, 0, 0);
        panel.Children.Add(hint);

        var error = new TextBlock { FontSize = 12, Margin = new Thickness(0, 6, 0, 0), Visibility = Visibility.Collapsed, TextWrapping = TextWrapping.Wrap };
        error.SetResourceReference(TextBlock.ForegroundProperty, "Danger");
        panel.Children.Add(error);

        bool saved = false;
        panel.Children.Add(Buttons(dialog, confirmText, false, () =>
        {
            var problem = validate(term.Text.Trim(), note.Text.Trim());
            if (problem is not null)
            {
                error.Text = problem;
                error.Visibility = Visibility.Visible;
                term.Focus();
                return false;
            }
            saved = true;
            return true;
        }));
        dialog.Loaded += (_, _) =>
        {
            term.Focus();
            term.SelectAll();
        };
        dialog.ShowDialog();
        return saved;
    }

    private static void AddLabeled(Grid grid, int row, string label, TextBox box)
    {
        var text = new TextBlock { Text = label, FontSize = 13, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, row == 0 ? 0 : 10, 12, 0) };
        text.SetResourceReference(TextBlock.ForegroundProperty, "TextSecondary");
        Grid.SetRow(text, row);
        Grid.SetRow(box, row);
        Grid.SetColumn(box, 1);
        grid.Children.Add(text);
        grid.Children.Add(box);
    }

    /// <summary>
    /// 「更新內容」：列出上次打開之後每一版的新功能（新的在上面），每條是短標題加一句說明。
    /// 內容太長時捲動；按「知道了」、Enter 或 Esc 關閉。
    /// </summary>
    public static void ShowWhatsNew(Window? owner, IReadOnlyList<WhatsNew.Release> releases)
    {
        if (releases.Count == 0) return;
        var dialog = Create(owner, "Voicecribe 更新了什麼");
        dialog.Width = 440;
        var panel = (StackPanel)dialog.Content;
        var newest = releases[0].Version.ToString(3);
        panel.Children.Add(Message(releases.Count == 1 ? $"版本 {newest}" : $"{releases[^1].Version.ToString(3)} 到 {newest}"));

        var list = new StackPanel { Margin = new Thickness(0, 4, 0, 0) };
        foreach (var release in releases)
        {
            var section = new StackPanel { Margin = new Thickness(0, list.Children.Count == 0 ? 0 : 16, 0, 0) };
            // 只有一版時上面已經寫了版本號，不再重複
            if (releases.Count > 1)
            {
                var version = new TextBlock { Text = release.Version.ToString(3), FontSize = 12, FontWeight = FontWeights.SemiBold, Margin = new Thickness(0, 0, 0, 6) };
                version.SetResourceReference(TextBlock.ForegroundProperty, "TextSecondary");
                section.Children.Add(version);
            }
            foreach (var item in release.Items)
                section.Children.Add(WhatsNewItem(item));
            list.Children.Add(section);
        }
        panel.Children.Add(new ScrollViewer
        {
            Content = list,
            MaxHeight = 400,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
        });

        var ok = new Button { Content = "知道了", IsDefault = true, IsCancel = true, MinWidth = 80 };
        ok.SetResourceReference(FrameworkElement.StyleProperty, "PrimaryButton");
        ok.Click += (_, _) => dialog.Close();
        panel.Children.Add(new StackPanel
        {
            Orientation = Orientation.Horizontal,
            HorizontalAlignment = HorizontalAlignment.Right,
            Margin = new Thickness(0, 18, 0, 0),
            Children = { ok },
        });
        dialog.Loaded += (_, _) => ok.Focus();
        dialog.ShowDialog();
    }

    private static UIElement WhatsNewItem(WhatsNew.Item item)
    {
        var grid = new Grid { Margin = new Thickness(0, 0, 0, 10) };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(20) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        var mark = new TextBlock { Text = "✦", FontSize = 11, Margin = new Thickness(0, 3, 0, 0) };
        mark.SetResourceReference(TextBlock.ForegroundProperty, "Accent");
        grid.Children.Add(mark);
        var text = new StackPanel();
        var title = new TextBlock { Text = item.Title, FontSize = 14, FontWeight = FontWeights.SemiBold, TextWrapping = TextWrapping.Wrap };
        title.SetResourceReference(TextBlock.ForegroundProperty, "TextPrimary");
        var detail = new TextBlock { Text = item.Detail, FontSize = 13, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 2, 0, 0) };
        detail.SetResourceReference(TextBlock.ForegroundProperty, "TextSecondary");
        text.Children.Add(title);
        text.Children.Add(detail);
        Grid.SetColumn(text, 1);
        grid.Children.Add(text);
        return grid;
    }

    private static Window Create(Window? owner, string title)
    {
        var dialog = new Window
        {
            Title = title,
            Width = 420,
            SizeToContent = SizeToContent.Height,
            ResizeMode = ResizeMode.NoResize,
            ShowInTaskbar = false,
            WindowStartupLocation = owner is { IsVisible: true } ? WindowStartupLocation.CenterOwner : WindowStartupLocation.CenterScreen,
            Owner = owner is { IsVisible: true } ? owner : null,
        };
        dialog.SetResourceReference(FrameworkElement.StyleProperty, "AppWindow");
        ThemeManager.Attach(dialog);
        var panel = new StackPanel { Margin = new Thickness(24, 20, 24, 20) };
        var heading = new TextBlock { Text = title, Margin = new Thickness(0, 0, 0, 10) };
        heading.SetResourceReference(FrameworkElement.StyleProperty, "SectionTitle");
        panel.Children.Add(heading);
        dialog.Content = panel;
        dialog.PreviewKeyDown += (_, e) =>
        {
            if (e.Key == Key.Escape) dialog.Close();
        };
        return dialog;
    }

    private static TextBlock Message(string message)
    {
        var text = new TextBlock { Text = message, TextWrapping = TextWrapping.Wrap, FontSize = 13, Margin = new Thickness(0, 0, 0, 8) };
        text.SetResourceReference(TextBlock.ForegroundProperty, "TextSecondary");
        return text;
    }

    private static StackPanel Buttons(Window dialog, string confirmText, bool danger, Func<bool> onConfirm)
    {
        var cancel = new Button { Content = "取消", IsCancel = true, Margin = new Thickness(0, 0, 8, 0), MinWidth = 80 };
        cancel.Click += (_, _) => dialog.Close();
        var confirm = new Button { Content = confirmText, IsDefault = true, MinWidth = 80 };
        confirm.SetResourceReference(FrameworkElement.StyleProperty, danger ? "DangerButton" : "PrimaryButton");
        confirm.Click += (_, _) =>
        {
            if (onConfirm()) dialog.Close();
        };
        return new StackPanel
        {
            Orientation = Orientation.Horizontal,
            HorizontalAlignment = HorizontalAlignment.Right,
            Margin = new Thickness(0, 16, 0, 0),
            Children = { cancel, confirm },
        };
    }
}
