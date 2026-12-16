using System.Net;
using System.Net.Http.Headers;
using System.Security.Cryptography;
using System.Text.Json;

namespace Voicecribe.Core.Update;

/// <summary>GitHub Releases 上比目前版本新的安裝程式。</summary>
public sealed record UpdateInfo(Version Version, string Tag, string FileName, string DownloadUrl, long Size, string? Sha256);

public sealed class UpdateException(string message, Exception? inner = null) : Exception(message, inner);

/// <summary>
/// 查 GitHub 最新版（releases/latest，不含草稿與預先發行版），找出 Voicecribe-版本-Setup.exe，
/// 下載後核對大小與 SHA-256（GitHub 有提供 digest 時）。
/// </summary>
public static class UpdateCheck
{
    public const string LatestReleaseUrl = "https://api.github.com/repos/andy06andy06/Voicecribe/releases/latest";
    public const string UserAgent = "Voicecribe-Updater";

    /// <summary>把 "v1.2.3"、"1.2"、"1.2.3-beta" 之類的字串轉成三段版本號。</summary>
    public static bool TryParseVersion(string? text, out Version version)
    {
        version = new Version(0, 0, 0);
        if (string.IsNullOrWhiteSpace(text)) return false;
        var s = text.Trim();
        if (s.StartsWith('v') || s.StartsWith('V')) s = s[1..];
        int cut = s.IndexOfAny(['-', '+', ' ']);
        if (cut >= 0) s = s[..cut];
        if (!Version.TryParse(s.Contains('.') ? s : s + ".0", out var parsed)) return false;
        version = Normalize(parsed);
        return true;
    }

    /// <summary>只比較前三段（組件版本是四段，例如 1.0.0.0）。</summary>
    public static Version Normalize(Version v) => new(v.Major, Math.Max(0, v.Minor), Math.Max(0, v.Build));

    /// <summary>解析 releases/latest 的 JSON；沒有比 current 新的安裝程式時回傳 null。</summary>
    public static UpdateInfo? ParseLatest(string json, Version current)
    {
        using var doc = JsonDocument.Parse(json);
        var root = doc.RootElement;
        if (Bool(root, "draft") || Bool(root, "prerelease")) return null;
        var tag = Str(root, "tag_name");
        if (!TryParseVersion(tag, out var latest) || latest <= Normalize(current)) return null;
        if (!root.TryGetProperty("assets", out var assets) || assets.ValueKind != JsonValueKind.Array) return null;

        var expected = $"Voicecribe-{latest.ToString(3)}-Setup.exe";
        JsonElement? match = null;
        foreach (var asset in assets.EnumerateArray())
        {
            var name = Str(asset, "name");
            if (string.Equals(name, expected, StringComparison.OrdinalIgnoreCase)) { match = asset; break; }
            if (match is null && name is not null && name.EndsWith("-Setup.exe", StringComparison.OrdinalIgnoreCase)) match = asset;
        }
        if (match is not { } chosen) return null;

        var url = Str(chosen, "browser_download_url");
        if (string.IsNullOrEmpty(url) || !url.StartsWith("https://", StringComparison.OrdinalIgnoreCase)) return null;
        long size = chosen.TryGetProperty("size", out var sz) && sz.TryGetInt64(out var n) ? n : 0;
        string? sha = null;
        var digest = Str(chosen, "digest");
        if (digest is not null && digest.StartsWith("sha256:", StringComparison.OrdinalIgnoreCase))
            sha = digest["sha256:".Length..].Trim().ToLowerInvariant();
        return new UpdateInfo(latest, tag!, Str(chosen, "name")!, url, size, sha);
    }

    /// <summary>查有沒有新版。沒有任何 Release 時回傳 null；連線或伺服器錯誤時丟出 UpdateException。</summary>
    public static async Task<UpdateInfo?> CheckAsync(HttpClient http, Version current, CancellationToken ct = default)
    {
        using var request = new HttpRequestMessage(HttpMethod.Get, LatestReleaseUrl);
        request.Headers.UserAgent.ParseAdd(UserAgent);
        request.Headers.Accept.Add(new MediaTypeWithQualityHeaderValue("application/vnd.github+json"));
        HttpResponseMessage response;
        try
        {
            response = await http.SendAsync(request, ct).ConfigureAwait(false);
        }
        catch (Exception ex) when (ex is HttpRequestException or TaskCanceledException && !ct.IsCancellationRequested)
        {
            throw new UpdateException("無法連線到 GitHub 檢查更新。", ex);
        }
        using (response)
        {
            if (response.StatusCode == HttpStatusCode.NotFound) return null;
            if (!response.IsSuccessStatusCode)
                throw new UpdateException($"檢查更新失敗（HTTP {(int)response.StatusCode}）。");
            var json = await response.Content.ReadAsStringAsync(ct).ConfigureAwait(false);
            try
            {
                return ParseLatest(json, current);
            }
            catch (JsonException ex)
            {
                throw new UpdateException("GitHub 回傳的版本資訊無法解析。", ex);
            }
        }
    }

    /// <summary>下載安裝程式到 directory，核對大小與 SHA-256，回傳檔案路徑。progress 是 0–1。</summary>
    public static async Task<string> DownloadAsync(HttpClient http, UpdateInfo info, string directory,
        IProgress<double>? progress = null, CancellationToken ct = default)
    {
        Directory.CreateDirectory(directory);
        var path = Path.Combine(directory, Path.GetFileName(info.FileName));
        var part = path + ".part";
        try
        {
            using var request = new HttpRequestMessage(HttpMethod.Get, info.DownloadUrl);
            request.Headers.UserAgent.ParseAdd(UserAgent);
            using var response = await http.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, ct).ConfigureAwait(false);
            if (!response.IsSuccessStatusCode)
                throw new UpdateException($"下載新版失敗（HTTP {(int)response.StatusCode}）。");
            long total = response.Content.Headers.ContentLength ?? info.Size;
            using var sha = SHA256.Create();
            await using (var input = await response.Content.ReadAsStreamAsync(ct).ConfigureAwait(false))
            await using (var output = new FileStream(part, FileMode.Create, FileAccess.Write, FileShare.None, 81920, useAsync: true))
            {
                var buffer = new byte[81920];
                long done = 0;
                int read;
                while ((read = await input.ReadAsync(buffer, ct).ConfigureAwait(false)) > 0)
                {
                    await output.WriteAsync(buffer.AsMemory(0, read), ct).ConfigureAwait(false);
                    sha.TransformBlock(buffer, 0, read, null, 0);
                    done += read;
                    if (total > 0) progress?.Report(Math.Min(1, (double)done / total));
                }
                sha.TransformFinalBlock([], 0, 0);
                if (info.Size > 0 && done != info.Size)
                    throw new UpdateException("下載的檔案大小不對，已放棄這次更新。");
            }
            var hash = Convert.ToHexString(sha.Hash!).ToLowerInvariant();
            if (info.Sha256 is not null && hash != info.Sha256)
                throw new UpdateException("下載的檔案驗證失敗（SHA-256 不符），已放棄這次更新。");
            File.Move(part, path, overwrite: true);
            progress?.Report(1);
            return path;
        }
        catch (Exception ex) when (ex is HttpRequestException or IOException or TaskCanceledException && !ct.IsCancellationRequested)
        {
            throw new UpdateException("下載新版失敗：" + ex.Message, ex);
        }
        finally
        {
            try { if (File.Exists(part)) File.Delete(part); } catch { }
        }
    }

    private static string? Str(JsonElement e, string name) =>
        e.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString() : null;

    private static bool Bool(JsonElement e, string name) =>
        e.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.True;
}
