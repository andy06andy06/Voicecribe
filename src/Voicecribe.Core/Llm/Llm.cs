using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;

namespace Voicecribe.Core.Llm;

/// <summary>送給文字模型的一次對話：System Prompt 加一則使用者訊息。</summary>
public sealed record ChatRequest(string SystemPrompt, string UserMessage);

/// <summary>文字模型呼叫失敗。訊息是給使用者看的中文。</summary>
public sealed class LlmException(string message, int? status = null) : Exception(message)
{
    public int? Status { get; } = status;

    public static LlmException InvalidEndpoint(string endpoint) => new($"文字模型伺服器位址無效：{endpoint}");
    public static LlmException Server(int status, string body) => new($"文字模型伺服器錯誤（{status}）：{body}", status);
    public static LlmException EmptyResponse() => new("文字模型伺服器的回應無法解析。");
}

/// <summary>文字模型後端（OpenAI 相容 chat API）。</summary>
public interface ILlmProvider
{
    /// <summary>送出對話，等完整回應後回傳模型的文字。</summary>
    Task<string> CompleteAsync(ChatRequest request, CancellationToken cancellationToken = default);
}

/// <summary>口述後潤飾：組 System Prompt 與使用者訊息、清理模型的回應。</summary>
public static class PolishPrompt
{
    private const string OpenTag = "<transcript>";
    private const string CloseTag = "</transcript>";

    /// <summary>System Prompt；字典有詞彙時在後面附上專有名詞的寫法。</summary>
    public static string System(string basePrompt, IReadOnlyList<string> dictionary)
    {
        var terms = dictionary.Select(t => t.Trim()).Where(t => t.Length > 0).ToList();
        return terms.Count == 0 ? basePrompt : $"{basePrompt}\n\n以下專有名詞請照這個寫法：{string.Join("、", terms)}";
    }

    /// <summary>把轉寫文字包在標籤裡，讓模型分得清哪些是要整理的內容。</summary>
    public static string UserMessage(string transcript) => $"{OpenTag}\n{transcript}\n{CloseTag}";

    /// <summary>清理模型的回應：去頭尾空白；整段被標籤包住時去掉標籤。結果是空的就回傳 null（改用原文）。</summary>
    public static string? Clean(string? response)
    {
        var text = (response ?? "").Trim();
        if (text.StartsWith(OpenTag, StringComparison.Ordinal) && text.EndsWith(CloseTag, StringComparison.Ordinal))
            text = text[OpenTag.Length..^CloseTag.Length].Trim();
        return text.Length == 0 ? null : text;
    }
}

/// <summary>開發用的假文字模型：潤飾時在原文前面加上「（Mock 潤飾）」，其他時候回傳範例回答。</summary>
public sealed class MockLlmProvider(TimeSpan? delay = null) : ILlmProvider
{
    public const string SampleAnswer = "這是 Mock 模式的範例回答。\n- 文字模型伺服器架好之後，到設定 › 服務關閉「使用 Mock」。\n- 之後就會使用真正的模型。";

    public async Task<string> CompleteAsync(ChatRequest request, CancellationToken cancellationToken = default)
    {
        var wait = delay ?? TimeSpan.FromMilliseconds(500);
        if (wait > TimeSpan.Zero) await Task.Delay(wait, cancellationToken);
        var message = request.UserMessage;
        int open = message.IndexOf("<transcript>", StringComparison.Ordinal);
        int close = message.LastIndexOf("</transcript>", StringComparison.Ordinal);
        if (open >= 0 && close > open)
        {
            var transcript = message[(open + "<transcript>".Length)..close].Trim();
            return "（Mock 潤飾）" + transcript;
        }
        return SampleAnswer;
    }
}

/// <summary>
/// OpenAI 相容的 <c>POST /v1/chat/completions</c>（例如 vLLM、Ollama、LM Studio）。
/// 不串流（<c>stream: false</c>），回應取 <c>choices[0].message.content</c>。
/// </summary>
public sealed class ChatCompletionsProvider : ILlmProvider
{
    private static readonly HttpClient SharedClient = new() { Timeout = System.Threading.Timeout.InfiniteTimeSpan };
    private readonly HttpClient _client;

    public ChatCompletionsProvider(string endpoint, string model, string? apiKey = null, TimeSpan? timeout = null, HttpClient? client = null)
    {
        Endpoint = endpoint;
        Model = model;
        ApiKey = apiKey;
        Timeout = timeout ?? TimeSpan.FromSeconds(120);
        _client = client ?? SharedClient;
    }

    public string Endpoint { get; }
    public string Model { get; }
    public string? ApiKey { get; }
    public TimeSpan Timeout { get; }

    /// <summary><c>http://host:8001</c> 或 <c>http://host:8001/v1</c> → <c>http://host:8001/v1/chat/completions</c></summary>
    public static Uri CompletionsUri(string endpoint)
    {
        var trimmed = (endpoint ?? "").Trim().TrimEnd('/');
        if (trimmed.EndsWith("/chat/completions", StringComparison.OrdinalIgnoreCase))
        {
            // 已經是完整路徑
        }
        else if (trimmed.EndsWith("/v1", StringComparison.OrdinalIgnoreCase))
        {
            trimmed += "/chat/completions";
        }
        else
        {
            trimmed += "/v1/chat/completions";
        }

        if (!Uri.TryCreate(trimmed, UriKind.Absolute, out var uri)
            || (uri.Scheme != Uri.UriSchemeHttp && uri.Scheme != Uri.UriSchemeHttps)
            || string.IsNullOrEmpty(uri.Host))
        {
            throw LlmException.InvalidEndpoint(endpoint ?? "");
        }
        return uri;
    }

    public HttpRequestMessage CreateRequest(ChatRequest request)
    {
        var body = new
        {
            model = Model,
            stream = false,
            messages = new[]
            {
                new { role = "system", content = request.SystemPrompt },
                new { role = "user", content = request.UserMessage },
            },
        };
        var json = JsonSerializer.Serialize(body);
        var message = new HttpRequestMessage(HttpMethod.Post, CompletionsUri(Endpoint))
        {
            Content = new StringContent(json, Encoding.UTF8, "application/json"),
        };
        if (!string.IsNullOrWhiteSpace(ApiKey))
            message.Headers.Authorization = new AuthenticationHeaderValue("Bearer", ApiKey.Trim());
        return message;
    }

    public static string ParseCompletion(string body)
    {
        try
        {
            using var doc = JsonDocument.Parse(body ?? "");
            if (doc.RootElement.ValueKind == JsonValueKind.Object
                && doc.RootElement.TryGetProperty("choices", out var choices)
                && choices.ValueKind == JsonValueKind.Array
                && choices.GetArrayLength() > 0
                && choices[0].TryGetProperty("message", out var message)
                && message.TryGetProperty("content", out var content)
                && content.ValueKind == JsonValueKind.String)
            {
                return content.GetString() ?? "";
            }
        }
        catch (JsonException)
        {
        }
        throw LlmException.EmptyResponse();
    }

    public async Task<string> CompleteAsync(ChatRequest request, CancellationToken cancellationToken = default)
    {
        using var message = CreateRequest(request);
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        timeout.CancelAfter(Timeout);
        HttpResponseMessage response;
        try
        {
            response = await _client.SendAsync(message, timeout.Token).ConfigureAwait(false);
        }
        catch (OperationCanceledException) when (!cancellationToken.IsCancellationRequested)
        {
            throw new LlmException($"文字模型伺服器超過 {(int)Timeout.TotalSeconds} 秒沒有回應。");
        }
        catch (HttpRequestException ex)
        {
            throw new LlmException($"無法連線到文字模型伺服器：{ex.Message}");
        }

        using (response)
        {
            var body = await response.Content.ReadAsStringAsync(timeout.Token).ConfigureAwait(false);
            if (!response.IsSuccessStatusCode)
                throw LlmException.Server((int)response.StatusCode, body.Length > 300 ? body[..300] : body);
            return ParseCompletion(body);
        }
    }
}
