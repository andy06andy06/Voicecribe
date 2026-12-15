using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using Voicecribe.Core.Audio;
using Voicecribe.Core.Models;

namespace Voicecribe.Core.Stt;

public sealed record TranscriptionRequest(AudioPayload Audio, TranscriptionLanguage Language, IReadOnlyList<string>? Hints = null);

/// <summary>語音轉文字失敗。訊息是給使用者看的中文。</summary>
public sealed class SttException(string message, int? status = null) : Exception(message)
{
    public int? Status { get; } = status;

    public static SttException InvalidEndpoint(string endpoint) => new($"語音轉文字伺服器位址無效：{endpoint}");
    public static SttException Server(int status, string body) => new($"語音轉文字伺服器錯誤（{status}）：{body}", status);
    public static SttException EmptyResponse() => new("語音轉文字伺服器的回應無法解析。");
}

/// <summary>語音轉文字後端。</summary>
public interface ISttProvider
{
    Task<string> TranscribeAsync(TranscriptionRequest request, CancellationToken cancellationToken = default);
}

/// <summary>開發用的假轉寫：等一下後回傳一段範例文字，方便在伺服器架好前測試整個流程。</summary>
public sealed class MockSttProvider(TimeSpan? delay = null, string? fixedText = null) : ISttProvider
{
    public static readonly string[] Samples =
    [
        "明天的會議改到下午四點，地點在三樓會議室。",
        "我們今天要討論三件事情：預算、時程和人力安排。",
        "The first thing is to finalize the budget, and the second is the timeline.",
        "這個功能可以先上線，下週再根據使用者回饋調整。",
    ];

    public async Task<string> TranscribeAsync(TranscriptionRequest request, CancellationToken cancellationToken = default)
    {
        var wait = delay ?? TimeSpan.FromMilliseconds(600);
        if (wait > TimeSpan.Zero) await Task.Delay(wait, cancellationToken);
        return fixedText ?? Samples[Random.Shared.Next(Samples.Length)];
    }
}

/// <summary>
/// 本地 Cohere Transcribe 伺服器（vLLM）的串接。vLLM 提供 OpenAI 相容的 <c>POST /v1/audio/transcriptions</c>，
/// 以 multipart/form-data 上傳：file（16 kHz 單聲道 WAV）、model、language（自動偵測時不送）、
/// prompt（字典詞彙，選用）、transcript_mode=clean（選用）、response_format=json → 回應 <c>{"text": "..."}</c>。
/// 規格依據是 cohere-transcribe-03-2026 模型卡上的 vLLM 範例；Transcribe 2 若有差異，只需要改這裡。
/// </summary>
public sealed class TranscribeHttpProvider : ISttProvider
{
    private static readonly HttpClient SharedClient = new() { Timeout = System.Threading.Timeout.InfiniteTimeSpan };
    private readonly HttpClient _client;

    public TranscribeHttpProvider(string endpoint, string model, string? apiKey = null, bool sendPrompt = false,
        TimeSpan? timeout = null, HttpClient? client = null, bool cleanTranscript = false)
    {
        CleanTranscript = cleanTranscript;
        Endpoint = endpoint;
        Model = model;
        ApiKey = apiKey;
        SendPrompt = sendPrompt;
        Timeout = timeout ?? TimeSpan.FromSeconds(60);
        _client = client ?? SharedClient;
    }

    public string Endpoint { get; }
    public string Model { get; }
    public string? ApiKey { get; }
    public bool SendPrompt { get; }
    /// <summary>是否送出 <c>transcript_mode=clean</c>。</summary>
    public bool CleanTranscript { get; }
    public TimeSpan Timeout { get; }

    /// <summary><c>http://host:8000</c> 或 <c>http://host:8000/v1</c> → <c>http://host:8000/v1/audio/transcriptions</c></summary>
    public static Uri TranscriptionsUri(string endpoint)
    {
        var trimmed = (endpoint ?? "").Trim().TrimEnd('/');
        if (trimmed.EndsWith("/audio/transcriptions", StringComparison.OrdinalIgnoreCase))
        {
            // 已經是完整路徑
        }
        else if (trimmed.EndsWith("/v1", StringComparison.OrdinalIgnoreCase))
        {
            trimmed += "/audio/transcriptions";
        }
        else
        {
            trimmed += "/v1/audio/transcriptions";
        }

        if (!Uri.TryCreate(trimmed, UriKind.Absolute, out var uri)
            || (uri.Scheme != Uri.UriSchemeHttp && uri.Scheme != Uri.UriSchemeHttps)
            || string.IsNullOrEmpty(uri.Host))
        {
            throw SttException.InvalidEndpoint(endpoint ?? "");
        }
        return uri;
    }

    /// <summary>送給 API 的語言代碼。</summary>
    public static string? LanguageCode(TranscriptionLanguage language) => language switch
    {
        TranscriptionLanguage.ZhTw => "zh",
        TranscriptionLanguage.En => "en",
        _ => null,
    };

    public HttpRequestMessage BuildRequest(TranscriptionRequest request, string? boundary = null)
    {
        var uri = TranscriptionsUri(Endpoint);
        var form = new MultipartFormData(boundary ?? $"VoicecribeBoundary-{Guid.NewGuid():N}");
        form.AddField("model", Model);
        form.AddField("response_format", "json");
        if (CleanTranscript) form.AddField("transcript_mode", "clean");
        if (LanguageCode(request.Language) is string code) form.AddField("language", code);

        var hints = (request.Hints ?? []).Select(h => h.Trim()).Where(h => h.Length > 0).ToList();
        if (SendPrompt && hints.Count > 0) form.AddField("prompt", string.Join(", ", hints));
        form.AddFile("file", "audio.wav", "audio/wav", request.Audio.WavData);

        var content = new ByteArrayContent(form.Finish());
        // 用 TryAddWithoutValidation，boundary 不會被加上引號
        content.Headers.TryAddWithoutValidation("Content-Type", $"multipart/form-data; boundary={form.Boundary}");

        var message = new HttpRequestMessage(HttpMethod.Post, uri) { Content = content };
        if (!string.IsNullOrWhiteSpace(ApiKey))
            message.Headers.Authorization = new AuthenticationHeaderValue("Bearer", ApiKey.Trim());
        return message;
    }

    public static string ParseResponse(string body)
    {
        var trimmed = (body ?? "").Trim();
        if (trimmed.StartsWith('{'))
        {
            try
            {
                using var doc = JsonDocument.Parse(trimmed);
                if (doc.RootElement.ValueKind == JsonValueKind.Object
                    && doc.RootElement.TryGetProperty("text", out var text)
                    && text.ValueKind == JsonValueKind.String)
                {
                    return (text.GetString() ?? "").Trim();
                }
            }
            catch (JsonException)
            {
            }
            throw SttException.EmptyResponse();
        }
        // response_format=text 時伺服器直接回傳純文字
        if (trimmed.Length > 0 && !trimmed.StartsWith('[')) return trimmed;
        throw SttException.EmptyResponse();
    }

    public async Task<string> TranscribeAsync(TranscriptionRequest request, CancellationToken cancellationToken = default)
    {
        using var message = BuildRequest(request);
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        timeout.CancelAfter(Timeout);
        HttpResponseMessage response;
        try
        {
            response = await _client.SendAsync(message, timeout.Token).ConfigureAwait(false);
        }
        catch (OperationCanceledException) when (!cancellationToken.IsCancellationRequested)
        {
            throw new SttException($"語音轉文字伺服器超過 {(int)Timeout.TotalSeconds} 秒沒有回應。");
        }
        catch (HttpRequestException ex)
        {
            throw new SttException($"無法連線到語音轉文字伺服器：{ex.Message}");
        }

        using (response)
        {
            var body = await response.Content.ReadAsStringAsync(timeout.Token).ConfigureAwait(false);
            if (!response.IsSuccessStatusCode)
                throw SttException.Server((int)response.StatusCode, body.Length > 300 ? body[..300] : body);
            return ParseResponse(body);
        }
    }
}

/// <summary>組 multipart/form-data 的 body（欄位名稱加引號，和一般瀏覽器相同）。</summary>
public sealed class MultipartFormData(string boundary)
{
    private readonly MemoryStream _body = new();

    public string Boundary { get; } = boundary;

    public void AddField(string name, string value)
    {
        Append($"--{Boundary}\r\n");
        Append($"Content-Disposition: form-data; name=\"{name}\"\r\n\r\n");
        Append($"{value}\r\n");
    }

    public void AddFile(string name, string fileName, string contentType, byte[] data)
    {
        Append($"--{Boundary}\r\n");
        Append($"Content-Disposition: form-data; name=\"{name}\"; filename=\"{fileName}\"\r\n");
        Append($"Content-Type: {contentType}\r\n\r\n");
        _body.Write(data);
        Append("\r\n");
    }

    public byte[] Finish()
    {
        Append($"--{Boundary}--\r\n");
        return _body.ToArray();
    }

    private void Append(string text) => _body.Write(Encoding.UTF8.GetBytes(text));
}
