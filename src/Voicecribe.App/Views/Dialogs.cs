using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using Voicecribe.App.Theme;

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
