using System.Windows.Automation;

namespace Voicecribe.App.Insert;

public enum FocusKind
{
    /// <summary>焦點在文字輸入欄位。</summary>
    Editable,
    /// <summary>焦點確定不在文字輸入欄位（清單、按鈕、桌面等）。</summary>
    NotEditable,
    /// <summary>拿不到資訊，照樣貼上。</summary>
    Unknown,
}

/// <summary>用 UI Automation 判斷目前焦點是不是文字輸入欄位。</summary>
public static class FocusInspector
{
    public static readonly TimeSpan Timeout = TimeSpan.FromMilliseconds(300);

    private static readonly HashSet<int> NotEditableTypes =
    [
        ControlType.Button.Id,
        ControlType.CheckBox.Id,
        ControlType.RadioButton.Id,
        ControlType.List.Id,
        ControlType.ListItem.Id,
        ControlType.Tree.Id,
        ControlType.TreeItem.Id,
        ControlType.Menu.Id,
        ControlType.MenuBar.Id,
        ControlType.MenuItem.Id,
        ControlType.Tab.Id,
        ControlType.TabItem.Id,
        ControlType.DataGrid.Id,
        ControlType.DataItem.Id,
        ControlType.Table.Id,
        ControlType.Header.Id,
        ControlType.HeaderItem.Id,
        ControlType.Hyperlink.Id,
        ControlType.Image.Id,
        ControlType.ScrollBar.Id,
        ControlType.Slider.Id,
        ControlType.ProgressBar.Id,
        ControlType.ToolBar.Id,
        ControlType.TitleBar.Id,
        ControlType.SplitButton.Id,
    ];

    public static async Task<FocusKind> InspectAsync()
    {
        var task = Task.Run(Inspect);
        var finished = await Task.WhenAny(task, Task.Delay(Timeout)).ConfigureAwait(false);
        return finished == task ? task.Result : FocusKind.Unknown;
    }

    private static FocusKind Inspect()
    {
        try
        {
            var element = AutomationElement.FocusedElement;
            if (element is null) return FocusKind.Unknown;
            return Classify(element);
        }
        catch
        {
            return FocusKind.Unknown;
        }
    }

    private static FocusKind Classify(AutomationElement element)
    {
        var current = element.Current;
        int type = current.ControlType?.Id ?? 0;

        if (type == ControlType.Edit.Id)
        {
            if (element.TryGetCurrentPattern(ValuePattern.Pattern, out var pattern)
                && pattern is ValuePattern value
                && value.Current.IsReadOnly)
                return FocusKind.NotEditable;
            return FocusKind.Editable;
        }

        if (type == ControlType.Document.Id)
        {
            // Word、瀏覽器的可編輯區域等。瀏覽器沒有焦點在輸入框時也是 Document，判斷不了就照樣貼上
            return FocusKind.Unknown;
        }

        if (element.TryGetCurrentPattern(ValuePattern.Pattern, out var valuePattern)
            && valuePattern is ValuePattern vp
            && !vp.Current.IsReadOnly
            && type != ControlType.ComboBox.Id)
            return FocusKind.Editable;

        if (NotEditableTypes.Contains(type)) return FocusKind.NotEditable;

        return FocusKind.Unknown;
    }
}
