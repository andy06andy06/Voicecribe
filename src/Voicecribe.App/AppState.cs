using System.IO;
using Voicecribe.Core.Models;
using Voicecribe.Core.Store;

namespace Voicecribe.App;

/// <summary>設定、歷史紀錄、字典。只在 UI 執行緒上使用；存檔在背景執行。</summary>
public sealed class AppState
{
    private readonly JsonFileStore<AppSettings> _settingsStore;
    private readonly JsonFileStore<List<HistoryEntry>> _historyStore;
    private readonly JsonFileStore<List<DictionaryTerm>> _dictionaryStore;
    private Task _saving = Task.CompletedTask;

    public AppState(string? dataDirectory = null)
    {
        DataDirectory = dataDirectory ?? AppPaths.DataDirectory();
        Directory.CreateDirectory(DataDirectory);
        _settingsStore = new(Path.Combine(DataDirectory, "settings.json"));
        _historyStore = new(Path.Combine(DataDirectory, "history.json"));
        _dictionaryStore = new(Path.Combine(DataDirectory, "dictionary.json"));

        Settings = _settingsStore.Load(() => new AppSettings()).Normalized();
        History = HistoryLog.Pruned(_historyStore.Load(() => []), Settings.HistoryRetention, DateTimeOffset.Now)
            .OrderByDescending(e => e.Date)
            .ToList();
        Dictionary = _dictionaryStore.Load(() => []);
    }

    public string DataDirectory { get; }

    public AppSettings Settings { get; private set; }

    /// <summary>由新到舊。</summary>
    public IReadOnlyList<HistoryEntry> History { get; private set; }

    public IReadOnlyList<DictionaryTerm> Dictionary { get; private set; }

    public event Action<AppSettings, AppSettings>? SettingsChanged;
    public event Action? HistoryChanged;
    public event Action? DictionaryChanged;

    public void UpdateSettings(Func<AppSettings, AppSettings> change)
    {
        var old = Settings;
        var updated = change(old).Normalized();
        if (updated.Equals(old)) return;
        Settings = updated;
        SaveInBackground(_settingsStore, updated);

        if (updated.HistoryRetention != old.HistoryRetention)
            SetHistory(HistoryLog.Pruned(History, updated.HistoryRetention, DateTimeOffset.Now));

        SettingsChanged?.Invoke(old, updated);
    }

    public void AddHistory(HistoryEntry entry)
    {
        var updated = HistoryLog.Adding(entry, History);
        // 一般情況新的那筆就是最新的；保險起見依時間排序（由新到舊）
        if (updated.Count > 1 && updated[0].Date < updated[1].Date)
            updated = updated.OrderByDescending(e => e.Date).ToList();
        SetHistory(HistoryLog.Pruned(updated, Settings.HistoryRetention, DateTimeOffset.Now));
    }

    public void DeleteHistory(Guid id) => SetHistory(History.Where(e => e.Id != id).ToList());

    public void ClearHistory() => SetHistory([]);

    /// <summary>每天第一次打開時依保留期限清掉舊紀錄。</summary>
    public void PruneHistory()
    {
        var pruned = HistoryLog.Pruned(History, Settings.HistoryRetention, DateTimeOffset.Now);
        if (pruned.Count != History.Count) SetHistory(pruned);
    }

    /// <returns>空白或重複時回傳 false。</returns>
    public bool AddTerm(string term, string? note = null)
    {
        var updated = DictionaryOps.Adding(Dictionary, term, note);
        if (updated is null) return false;
        SetDictionary(updated);
        return true;
    }

    /// <returns>空白或和其他詞重複時回傳 false。</returns>
    public bool UpdateTerm(Guid id, string term)
    {
        var updated = DictionaryOps.Updating(Dictionary, id, term);
        if (updated is null) return false;
        SetDictionary(updated);
        return true;
    }

    public void DeleteTerm(Guid id) => SetDictionary(Dictionary.Where(t => t.Id != id).ToList());

    /// <summary>送給語音轉文字服務當提示的詞彙。</summary>
    public IReadOnlyList<string> DictionaryHints() =>
        Dictionary.Select(t => t.Term.Trim()).Where(t => t.Length > 0).Distinct().ToList();

    /// <summary>程式結束前把還沒寫完的存檔做完。</summary>
    public void Flush()
    {
        try { _saving.Wait(TimeSpan.FromSeconds(3)); } catch { }
    }

    private void SetHistory(List<HistoryEntry> entries)
    {
        History = entries;
        SaveInBackground(_historyStore, entries);
        HistoryChanged?.Invoke();
    }

    private void SetDictionary(List<DictionaryTerm> terms)
    {
        Dictionary = terms;
        SaveInBackground(_dictionaryStore, terms);
        DictionaryChanged?.Invoke();
    }

    private void SaveInBackground<T>(JsonFileStore<T> store, T value)
    {
        // 依序存檔，後面的存檔不會被前面的蓋掉
        _saving = _saving.ContinueWith(_ =>
        {
            try
            {
                store.Save(value);
            }
            catch (Exception ex)
            {
                Log.Error($"存檔失敗：{store.Path}", ex);
            }
        }, TaskScheduler.Default);
    }
}
