using System.Collections;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.Json.Serialization;
using Voicecribe.Core.Models;

namespace Voicecribe.Core.Store;

public static class JsonDefaults
{
    public static readonly JsonSerializerOptions Options = Create();

    private static JsonSerializerOptions Create()
    {
        var options = new JsonSerializerOptions
        {
            PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
            WriteIndented = true,
            DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,
            ReadCommentHandling = JsonCommentHandling.Skip,
            AllowTrailingCommas = true,
        };
        options.Converters.Add(new JsonStringEnumConverter(JsonNamingPolicy.CamelCase));
        return options;
    }
}

/// <summary>把一個值存成 JSON 檔（先寫暫存檔再取代，避免寫到一半）。</summary>
public sealed class JsonFileStore<T>(string path)
{
    public string Path { get; } = path;

    public T? Load()
    {
        if (!File.Exists(Path)) return default;
        using var stream = File.OpenRead(Path);
        return JsonSerializer.Deserialize<T>(stream, JsonDefaults.Options);
    }

    /// <summary>
    /// 讀取；檔案不存在時回傳 defaultValue。檔案有問題時先備份成 .corrupt，再盡量把讀得懂的部分救回來
    /// （清單逐筆讀、設定逐欄讀），完全讀不懂才回傳 defaultValue。
    /// </summary>
    public T Load(Func<T> defaultValue)
    {
        try
        {
            return Load() ?? defaultValue();
        }
        catch (Exception ex) when (IsUnreadable(ex))
        {
            T? salvaged = default;
            try
            {
                salvaged = Salvage(File.ReadAllText(Path));
                File.Copy(Path, BackupPath());
                if (salvaged is null) File.Delete(Path);
                else Save(salvaged);
            }
            catch (Exception io) when (io is IOException or UnauthorizedAccessException)
            {
            }
            return salvaged ?? defaultValue();
        }
    }

    /// <summary>還沒用過的備份檔名：.corrupt、.corrupt.2…。不蓋掉之前的備份，那可能是唯一完整的一份。</summary>
    private string BackupPath()
    {
        var path = Path + ".corrupt";
        for (int i = 2; File.Exists(path); i++) path = $"{Path}.corrupt.{i}";
        return path;
    }

    /// <summary>一筆或一個欄位讀不懂時，只丟掉那一筆或那個欄位。整個檔案都不是 JSON 時回傳 default。</summary>
    private static T? Salvage(string json)
    {
        try
        {
            var root = JsonNode.Parse(json, documentOptions: new JsonDocumentOptions
            {
                CommentHandling = JsonCommentHandling.Skip,
                AllowTrailingCommas = true,
            });
            if (root is JsonArray array && typeof(IList).IsAssignableFrom(typeof(T)) && typeof(T).IsGenericType)
            {
                var itemType = typeof(T).GetGenericArguments()[0];
                for (int i = array.Count - 1; i >= 0; i--)
                {
                    if (!CanRead(array[i], itemType)) array.RemoveAt(i);
                }
            }
            // 每個欄位都有預設值的型別（可以不帶參數建立）才逐欄救；其他型別少一個欄位就沒有意義
            else if (root is JsonObject obj && typeof(T).GetConstructor(Type.EmptyTypes) is not null)
            {
                foreach (var name in obj.Select(p => p.Key).ToList())
                {
                    if (!CanRead(new JsonObject { [name] = obj[name]?.DeepClone() }, typeof(T))) obj.Remove(name);
                }
            }
            return root.Deserialize<T>(JsonDefaults.Options);
        }
        catch (Exception ex) when (IsUnreadable(ex))
        {
            return default;
        }
    }

    private static bool CanRead(JsonNode? node, Type type)
    {
        try
        {
            return node.Deserialize(type, JsonDefaults.Options) is not null;
        }
        catch (Exception ex) when (IsUnreadable(ex))
        {
            return false;
        }
    }

    private static bool IsUnreadable(Exception ex) => ex is JsonException or NotSupportedException or InvalidOperationException;

    public void Save(T value)
    {
        var directory = System.IO.Path.GetDirectoryName(Path);
        if (!string.IsNullOrEmpty(directory)) Directory.CreateDirectory(directory);
        var temp = Path + ".tmp";
        File.WriteAllText(temp, JsonSerializer.Serialize(value, JsonDefaults.Options));
        File.Move(temp, Path, overwrite: true);
    }
}

/// <summary>App 資料放在 %APPDATA%\Voicecribe\。</summary>
public static class AppPaths
{
    public static string DataDirectory(string appName = "Voicecribe") =>
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), appName);
}

/// <summary>歷史紀錄的純邏輯操作（新的在前、有上限）。</summary>
public static class HistoryLog
{
    public const int DefaultLimit = 10_000;

    public static List<HistoryEntry> Adding(HistoryEntry entry, IEnumerable<HistoryEntry> entries, int limit = DefaultLimit)
    {
        var result = new List<HistoryEntry> { entry };
        result.AddRange(entries);
        if (result.Count > limit) result.RemoveRange(limit, result.Count - limit);
        return result;
    }

    /// <summary>依保留期限移除太舊的紀錄。</summary>
    public static List<HistoryEntry> Pruned(IEnumerable<HistoryEntry> entries, HistoryRetention retention, DateTimeOffset now)
    {
        if (retention.MaxAge() is not TimeSpan maxAge) return entries.ToList();
        var cutoff = now - maxAge;
        return entries.Where(e => e.Date >= cutoff).ToList();
    }

    public static List<HistoryEntry> Search(IEnumerable<HistoryEntry> entries, string? query)
    {
        var q = (query ?? "").Trim();
        if (q.Length == 0) return entries.ToList();
        return entries.Where(e =>
            e.Text.Contains(q, StringComparison.CurrentCultureIgnoreCase)
            || (e.Answer?.Contains(q, StringComparison.CurrentCultureIgnoreCase) ?? false)
            || (e.AppName?.Contains(q, StringComparison.CurrentCultureIgnoreCase) ?? false)).ToList();
    }

    /// <summary>只留某一種紀錄；kind 是 null 時全部保留。</summary>
    public static List<HistoryEntry> Filter(IEnumerable<HistoryEntry> entries, HistoryKind? kind) =>
        kind is { } k ? entries.Where(e => e.Kind == k).ToList() : entries.ToList();
}

/// <summary>字典的純邏輯操作。</summary>
public static class DictionaryOps
{
    /// <summary>新增詞彙；空白或重複（不分大小寫）時回傳 null。</summary>
    public static List<DictionaryTerm>? Adding(IReadOnlyList<DictionaryTerm> terms, string term, string? note = null)
    {
        var trimmed = (term ?? "").Trim();
        if (trimmed.Length == 0 || terms.Any(t => string.Equals(t.Term, trimmed, StringComparison.CurrentCultureIgnoreCase)))
            return null;
        var result = new List<DictionaryTerm> { new() { Term = trimmed, Note = DictionaryTerm.CleanNote(note) } };
        result.AddRange(terms);
        return result;
    }

    /// <summary>修改詞彙（語意不變）；空白、找不到或和其他詞重複時回傳 null。</summary>
    public static List<DictionaryTerm>? Updating(IReadOnlyList<DictionaryTerm> terms, Guid id, string term)
    {
        var current = terms.FirstOrDefault(t => t.Id == id);
        return Updating(terms, id, term, current?.Note);
    }

    /// <summary>修改詞彙和語意；詞彙空白、找不到或和其他詞重複時回傳 null。</summary>
    public static List<DictionaryTerm>? Updating(IReadOnlyList<DictionaryTerm> terms, Guid id, string term, string? note)
    {
        var trimmed = (term ?? "").Trim();
        int index = terms.ToList().FindIndex(t => t.Id == id);
        if (trimmed.Length == 0 || index < 0
            || terms.Any(t => t.Id != id && string.Equals(t.Term, trimmed, StringComparison.CurrentCultureIgnoreCase)))
            return null;
        var result = terms.ToList();
        result[index] = result[index] with { Term = trimmed, Note = DictionaryTerm.CleanNote(note) };
        return result;
    }
}
