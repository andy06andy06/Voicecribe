using System.ComponentModel;
using System.Globalization;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using Voicecribe.App.Insert;
using Voicecribe.App.Theme;
using Voicecribe.Core.Models;
using Voicecribe.Core.Stats;
using Voicecribe.Core.Store;

namespace Voicecribe.App.Views;

public sealed record HistoryHeader(string Title);

public sealed class HistoryRow(HistoryEntry entry) : INotifyPropertyChanged
{
    /// <summary>回答收合時最多顯示兩行。</summary>
    private const double CollapsedAnswerHeight = 40;
    private bool _expanded;

    public HistoryEntry Entry { get; } = entry;
    public string Time => Entry.Date.LocalDateTime.ToString("HH:mm", CultureInfo.InvariantCulture);
    public string Text => Entry.Text;
    public bool IsAsk => Entry.Kind == HistoryKind.Ask;
    public string Answer => Entry.Answer ?? "";
    public Visibility AskVisibility => IsAsk ? Visibility.Visible : Visibility.Collapsed;
    /// <summary>回答可能超過兩行時才顯示「展開回答」。</summary>
    public Visibility ExpandVisibility => IsAsk && (Answer.Length > 60 || Answer.Contains('\n')) ? Visibility.Visible : Visibility.Collapsed;

    public bool Expanded
    {
        get => _expanded;
        set
        {
            if (_expanded == value) return;
            _expanded = value;
            PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(nameof(AnswerMaxHeight)));
            PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(nameof(ExpandLabel)));
        }
    }

    public double AnswerMaxHeight => _expanded ? double.PositiveInfinity : CollapsedAnswerHeight;
    public string ExpandLabel => _expanded ? "收合" : "展開回答";

    public string Detail
    {
        get
        {
            var parts = new List<string>();
            if (IsAsk) parts.Add("直接問");
            parts.Add($"{WordCounter.Count(Entry.Text)} 字");
            if (Entry.Duration > 0) parts.Add($"{Entry.Duration:0.#} 秒");
            return string.Join(" · ", parts);
        }
    }

    public event PropertyChangedEventHandler? PropertyChanged;
}

public partial class HistoryView : UserControl
{
    private static readonly CultureInfo Zh = CultureInfo.GetCultureInfo("zh-TW");
    private static readonly HistoryRetention[] Retentions =
        [HistoryRetention.Forever, HistoryRetention.OneYear, HistoryRetention.ThirtyDays, HistoryRetention.SevenDays];

    private readonly AppServices _services;
    private bool _updatingRetention;
    /// <summary>只顯示某一種紀錄；null 是全部。</summary>
    private HistoryKind? _kindFilter;

    public HistoryView(AppServices services)
    {
        _services = services;
        InitializeComponent();

        RetentionBox.ItemsSource = Retentions.Select(r => r.DisplayName()).ToList();
        SyncRetention();
        _services.State.HistoryChanged += Refresh;
        _services.State.SettingsChanged += (old, updated) =>
        {
            if (old.HistoryRetention != updated.HistoryRetention) SyncRetention();
        };
        Refresh();
    }

    private void SyncRetention()
    {
        _updatingRetention = true;
        RetentionBox.SelectedIndex = Array.IndexOf(Retentions, _services.State.Settings.HistoryRetention);
        _updatingRetention = false;
    }

    private void Refresh()
    {
        var all = _services.State.History;
        var entries = HistoryLog.Search(HistoryLog.Filter(all, _kindFilter), SearchBox.Text);
        var items = new List<object>(entries.Count + 32);
        var today = DateTime.Today;
        DateTime? currentDay = null;
        foreach (var entry in entries)
        {
            var day = entry.Date.LocalDateTime.Date;
            if (day != currentDay)
            {
                currentDay = day;
                string title = day == today ? "今天"
                    : day == today.AddDays(-1) ? "昨天"
                    : day.Year == today.Year ? day.ToString("M月d日 dddd", Zh)
                    : day.ToString("yyyy年M月d日 dddd", Zh);
                items.Add(new HistoryHeader(title));
            }
            items.Add(new HistoryRow(entry));
        }
        List.ItemsSource = items;
        ClearButton.IsEnabled = all.Count > 0;

        if (all.Count == 0)
        {
            EmptyText.Text = $"還沒有任何紀錄。\n按一下 {_services.State.Settings.PrimaryHotkeyName} 開始口述。";
            EmptyText.Visibility = Visibility.Visible;
        }
        else if (entries.Count == 0 && SearchBox.Text.Trim().Length == 0 && _kindFilter == HistoryKind.Ask)
        {
            EmptyText.Text = $"還沒有問答紀錄。\n選取文字後按 {_services.State.Settings.PrimaryAskHotkeyName}，說出你的問題。";
            EmptyText.Visibility = Visibility.Visible;
        }
        else if (entries.Count == 0 && SearchBox.Text.Trim().Length == 0 && _kindFilter == HistoryKind.Dictation)
        {
            EmptyText.Text = "還沒有口述紀錄。";
            EmptyText.Visibility = Visibility.Visible;
        }
        else if (entries.Count == 0)
        {
            EmptyText.Text = "找不到符合的紀錄。";
            EmptyText.Visibility = Visibility.Visible;
        }
        else
        {
            EmptyText.Visibility = Visibility.Collapsed;
        }
    }

    private void OnSearchChanged(object sender, TextChangedEventArgs e) => Refresh();

    private void OnKindChecked(object sender, RoutedEventArgs e)
    {
        if (List is null) return; // InitializeComponent 途中
        _kindFilter = sender == KindDictation ? HistoryKind.Dictation : sender == KindAsk ? HistoryKind.Ask : null;
        Refresh();
    }

    /// <summary>切換篩選（測試截圖用）。</summary>
    internal void ShowKind(HistoryKind? kind) =>
        (kind switch { HistoryKind.Dictation => KindDictation, HistoryKind.Ask => KindAsk, _ => KindAll }).IsChecked = true;

    private void OnExpandClick(object sender, RoutedEventArgs e)
    {
        if (sender is Button { Tag: HistoryRow row }) row.Expanded = !row.Expanded;
    }

    private void OnSearchKeyDown(object sender, KeyEventArgs e)
    {
        if (e.Key == Key.Escape && SearchBox.Text.Length > 0)
        {
            SearchBox.Clear();
            e.Handled = true;
        }
    }

    private void OnRetentionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_updatingRetention || RetentionBox.SelectedIndex < 0) return;
        var retention = Retentions[RetentionBox.SelectedIndex];
        var current = _services.State.Settings.HistoryRetention;
        if (retention == current) return;

        if (retention.MaxAge() is { } maxAge)
        {
            int removed = _services.State.History.Count(e => e.Date < DateTimeOffset.Now - maxAge);
            if (removed > 0 && !Dialogs.Confirm(Window.GetWindow(this), "變更保留期限",
                    $"會刪除 {removed:N0} 筆超過{retention.DisplayName()}的紀錄，而且無法復原。", "刪除並變更"))
            {
                SyncRetention();
                return;
            }
        }
        _services.State.UpdateSettings(s => s with { HistoryRetention = retention });
    }

    private void OnClearClick(object sender, RoutedEventArgs e)
    {
        if (Dialogs.Confirm(Window.GetWindow(this), "刪除全部紀錄", "所有歷史紀錄都會被刪除，而且無法復原。", "全部刪除"))
            _services.State.ClearHistory();
    }

    private async void OnCopyClick(object sender, RoutedEventArgs e)
    {
        if (sender is Button { Tag: HistoryRow row } button)
        {
            if (await TextInserter.CopyAsync(row.Entry.CopyText))
            {
                button.Content = ""; // 打勾
                Motion.Pop(button, 0.85);
                await Task.Delay(1200);
                button.Content = "";
                Motion.Pop(button, 0.85);
            }
        }
    }

    private void OnMoreClick(object sender, RoutedEventArgs e)
    {
        if (sender is not Button { Tag: HistoryRow row } button) return;
        var delete = new MenuItem { Header = "刪除" };
        delete.SetResourceReference(MenuItem.ForegroundProperty, "Danger");
        delete.Click += (_, _) => DeleteWithAnimation(row);
        var menu = new ContextMenu { PlacementTarget = button, Placement = System.Windows.Controls.Primitives.PlacementMode.Bottom };
        menu.Items.Add(delete);
        menu.IsOpen = true;
    }

    /// <summary>這一列先淡出並收起高度，再真正刪除。</summary>
    private void DeleteWithAnimation(HistoryRow row)
    {
        if (List.ItemContainerGenerator.ContainerFromItem(row) is not FrameworkElement container)
        {
            _services.State.DeleteHistory(row.Entry.Id);
            return;
        }
        container.IsHitTestVisible = false;
        Motion.CollapseAway(container, () =>
        {
            _services.State.DeleteHistory(row.Entry.Id);
            // 清單會重複使用這個容器，要恢復原狀
            container.LayoutTransform = null;
            Motion.Set(container, OpacityProperty, 1);
            container.IsHitTestVisible = true;
        });
    }
}
