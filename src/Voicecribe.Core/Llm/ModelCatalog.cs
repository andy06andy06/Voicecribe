using System.Net;
using System.Net.Http.Headers;
using System.Text.Json;

namespace Voicecribe.Core.Llm;

/// <summary>要列出哪一種模型。</summary>
public enum ModelKind
{
    /// <summary>語音轉文字（LiteLLM 的 mode 是 audio_transcription）。</summary>
    Transcription,
    /// <summary>文字模型（mode 是 chat、completion 或 responses）。</summary>
    Chat,
}

/// <summary>伺服器上可用的模型名稱。Filtered 為 true 時是依 LiteLLM 的 /model/info 分類過的結果。</summary>
public sealed record ModelList(IReadOnlyList<string> Names, bool Filtered);

public sealed class ModelCatalogException(string message, Exception? inner = null) : Exception(message, inner);

/// <summary>
/// 向 OpenAI 相容伺服器（例如 LiteLLM）查詢有哪些模型。
/// 先試 LiteLLM 的 /v1/model/info：它會標出每個模型的 mode，可以只列出語音或文字模型；沒有 mode 的模型兩邊都列。
/// 這個端點不存在、或沒有任何模型標了 mode 時，改用標準的 /v1/models 列出全部。
/// </summary>
public static class ModelCatalog
{
    private static readonly string[] KnownSuffixes = ["/chat/completions", "/audio/transcriptions", "/models", "/v1"];

    /// <summary>伺服器的根位址：去掉路徑結尾的 /v1、/v1/models、/v1/chat/completions、/v1/audio/transcriptions。</summary>
    public static Uri BaseUri(string endpoint)
    {
        var trimmed = (endpoint ?? "").Trim();
        if (trimmed.Length == 0) throw new ModelCatalogException("請先填伺服器位址。");
        if (!Uri.TryCreate(trimmed, UriKind.Absolute, out var uri)
            || (uri.Scheme != Uri.UriSchemeHttp && uri.Scheme != Uri.UriSchemeHttps)
            || string.IsNullOrEmpty(uri.Host))
            throw new ModelCatalogException("伺服器位址格式不對。");

        // 只處理路徑的部分，主機名稱不動
        var path = uri.AbsolutePath.TrimEnd('/');
        foreach (var suffix in KnownSuffixes)
        {
            if (path.EndsWith(suffix, StringComparison.OrdinalIgnoreCase)) path = path[..^suffix.Length];
            path = path.TrimEnd('/');
        }
        var builder = new UriBuilder(uri) { Path = path, Query = "", Fragment = "" };
        return builder.Uri;
    }

    public static Uri ModelsUri(string endpoint) => Append(BaseUri(endpoint), "v1/models");

    public static Uri ModelInfoUri(string endpoint) => Append(BaseUri(endpoint), "v1/model/info");

    private static Uri Append(Uri baseUri, string relative) =>
        new(baseUri.GetLeftPart(UriPartial.Path).TrimEnd('/') + "/" + relative);

    /// <summary>解析 /v1/models：{"data": [{"id": "..."}]}。</summary>
    public static IReadOnlyList<string> ParseModels(string json)
    {
        try
        {
            using var doc = JsonDocument.Parse(json);
            if (doc.RootElement.ValueKind != JsonValueKind.Object
                || !doc.RootElement.TryGetProperty("data", out var data) || data.ValueKind != JsonValueKind.Array)
                throw new ModelCatalogException("伺服器回傳的模型清單無法解析。");
            var names = new List<string>();
            foreach (var item in data.EnumerateArray())
                if (item.ValueKind == JsonValueKind.Object && item.TryGetProperty("id", out var id) && id.ValueKind == JsonValueKind.String)
                    names.Add(id.GetString()!);
            return Unique(names);
        }
        catch (JsonException ex)
        {
            throw new ModelCatalogException("伺服器回傳的模型清單無法解析。", ex);
        }
    }

    /// <summary>解析 LiteLLM 的 /model/info：{"data": [{"model_name": "...", "model_info": {"mode": "chat"}}]}。</summary>
    public static IReadOnlyList<(string Name, string? Mode)> ParseModelInfo(string json)
    {
        try
        {
            using var doc = JsonDocument.Parse(json);
            if (doc.RootElement.ValueKind != JsonValueKind.Object
                || !doc.RootElement.TryGetProperty("data", out var data) || data.ValueKind != JsonValueKind.Array)
                throw new ModelCatalogException("伺服器回傳的模型資訊無法解析。");
            var result = new List<(string, string?)>();
            foreach (var item in data.EnumerateArray())
            {
                if (item.ValueKind != JsonValueKind.Object
                    || !item.TryGetProperty("model_name", out var name) || name.ValueKind != JsonValueKind.String
                    || string.IsNullOrEmpty(name.GetString())) continue;
                string? mode = null;
                if (item.TryGetProperty("model_info", out var info) && info.ValueKind == JsonValueKind.Object
                    && info.TryGetProperty("mode", out var m) && m.ValueKind == JsonValueKind.String)
                    mode = string.IsNullOrEmpty(m.GetString()) ? null : m.GetString();
                result.Add((name.GetString()!, mode));
            }
            return result;
        }
        catch (JsonException ex)
        {
            throw new ModelCatalogException("伺服器回傳的模型資訊無法解析。", ex);
        }
    }

    /// <summary>依 mode 挑出這一種模型（沒有 mode 的也列進來）。沒有任何模型標了 mode 時回傳 null，表示沒辦法分類。</summary>
    public static IReadOnlyList<string>? Filter(IReadOnlyList<(string Name, string? Mode)> info, ModelKind kind)
    {
        if (!info.Any(i => i.Mode is not null)) return null;
        return Unique(info.Where(i => i.Mode is null || Accepts(kind, i.Mode)).Select(i => i.Name));
    }

    private static bool Accepts(ModelKind kind, string mode) => kind switch
    {
        ModelKind.Transcription => mode == "audio_transcription",
        _ => mode is "chat" or "completion" or "responses",
    };

    /// <summary>查詢伺服器上的模型。</summary>
    public static async Task<ModelList> FetchAsync(HttpClient http, string endpoint, string? apiKey, ModelKind kind,
        CancellationToken ct = default)
    {
        try
        {
            var json = await GetAsync(http, ModelInfoUri(endpoint), apiKey, ct).ConfigureAwait(false);
            if (Filter(ParseModelInfo(json), kind) is { } names) return new ModelList(names, true);
        }
        catch (ModelCatalogException)
        {
            // 不是 LiteLLM 或沒有權限讀 /model/info：改用 /v1/models
        }
        var all = await GetAsync(http, ModelsUri(endpoint), apiKey, ct).ConfigureAwait(false);
        return new ModelList(ParseModels(all), false);
    }

    private static async Task<string> GetAsync(HttpClient http, Uri uri, string? apiKey, CancellationToken ct)
    {
        using var request = new HttpRequestMessage(HttpMethod.Get, uri);
        request.Headers.Accept.Add(new MediaTypeWithQualityHeaderValue("application/json"));
        var key = apiKey?.Trim();
        if (!string.IsNullOrEmpty(key)) request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", key);
        HttpResponseMessage response;
        try
        {
            response = await http.SendAsync(request, ct).ConfigureAwait(false);
        }
        catch (Exception ex) when (ex is HttpRequestException or TaskCanceledException && !ct.IsCancellationRequested)
        {
            throw new ModelCatalogException("無法連線到伺服器。", ex);
        }
        using (response)
        {
            if (response.StatusCode is HttpStatusCode.Unauthorized or HttpStatusCode.Forbidden)
                throw new ModelCatalogException("API Key 不對，或沒有權限讀取模型清單。");
            if (!response.IsSuccessStatusCode)
                throw new ModelCatalogException($"取得模型清單失敗（HTTP {(int)response.StatusCode}）。");
            return await response.Content.ReadAsStringAsync(ct).ConfigureAwait(false);
        }
    }

    /// <summary>去掉重複（LiteLLM 同一個名稱可能有多個部署），依名稱排序（數字依大小）。</summary>
    /// <summary>清單的搜尋：不分大小寫，名稱開頭符合的排前面，其餘照原本順序。空白的搜尋字回傳全部。</summary>
    public static IReadOnlyList<string> Search(IEnumerable<string> names, string? query)
    {
        var q = (query ?? "").Trim();
        var list = names.ToList();
        if (q.Length == 0) return list;
        var prefix = new List<string>();
        var contains = new List<string>();
        foreach (var name in list)
        {
            int index = name.IndexOf(q, StringComparison.CurrentCultureIgnoreCase);
            if (index == 0) prefix.Add(name);
            else if (index > 0) contains.Add(name);
        }
        return [.. prefix, .. contains];
    }

    public static IReadOnlyList<string> Unique(IEnumerable<string> names) =>
        names.Where(n => !string.IsNullOrEmpty(n)).Distinct(StringComparer.Ordinal).Order(NaturalComparer.Instance).ToList();

    private sealed class NaturalComparer : IComparer<string>
    {
        public static readonly NaturalComparer Instance = new();

        public int Compare(string? a, string? b)
        {
            a ??= "";
            b ??= "";
            int i = 0, j = 0;
            while (i < a.Length && j < b.Length)
            {
                if (char.IsDigit(a[i]) && char.IsDigit(b[j]))
                {
                    int si = i, sj = j;
                    while (i < a.Length && char.IsDigit(a[i])) i++;
                    while (j < b.Length && char.IsDigit(b[j])) j++;
                    var na = a[si..i].TrimStart('0');
                    var nb = b[sj..j].TrimStart('0');
                    int c = na.Length != nb.Length ? na.Length.CompareTo(nb.Length) : string.CompareOrdinal(na, nb);
                    if (c != 0) return c;
                }
                else
                {
                    int c = char.ToLowerInvariant(a[i]).CompareTo(char.ToLowerInvariant(b[j]));
                    if (c != 0) return c;
                    i++;
                    j++;
                }
            }
            int rest = (a.Length - i).CompareTo(b.Length - j);
            return rest != 0 ? rest : string.CompareOrdinal(a, b);
        }
    }
}
