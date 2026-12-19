using System.Net.Http.Headers;
using System.Runtime.CompilerServices;
using System.Text;
using System.Text.Json;
using Voicecribe.Core.Models;

namespace Voicecribe.Core.Llm;

/// <summary>送給文字模型的一次對話：System Prompt 加一則使用者訊息。</summary>
public sealed record ChatRequest(string SystemPrompt, string UserMessage);

/// <summary>文字模型呼叫失敗。訊息是給使用者看的中文。</summary>
public sealed class LlmException(string message, int? status = null) : Exception(message)
{
    public int? Status { get; } = status;

    public static LlmException InvalidEndpoint(string endpoint) => string.IsNullOrWhiteSpace(endpoint)
        ? new("還沒填文字模型的伺服器位址，請到「設定 › 服務」填寫。")
        : new($"文字模型伺服器位址無效：{endpoint}");
    public static LlmException Server(int status, string body) => new($"文字模型伺服器錯誤（{status}）：{body}", status);
    public static LlmException EmptyResponse() => new("文字模型伺服器的回應無法解析。");
}

/// <summary>文字模型後端（OpenAI 相容 chat API）。</summary>
public interface ILlmProvider
{
    /// <summary>送出對話，等完整回應後回傳模型的文字。</summary>
    Task<string> CompleteAsync(ChatRequest request, CancellationToken cancellationToken = default);

    /// <summary>送出對話，邊產生邊回傳文字片段（直接問用）。</summary>
    IAsyncEnumerable<string> StreamAsync(ChatRequest request, CancellationToken cancellationToken = default);
}

/// <summary>直接問：把口述的問題和選取的文字組成使用者訊息。</summary>
public static class AskPrompt
{
    /// <summary>選取的文字最多送出這麼多字，太長的截斷。</summary>
    public const int MaxSelectionLength = 8000;

    public static string UserMessage(string question, string? selection)
    {
        var selected = (selection ?? "").Trim();
        if (selected.Length == 0) return question;
        if (selected.Length > MaxSelectionLength) selected = selected[..MaxSelectionLength] + "（已截斷）";
        return $"以下是我選取的內容：\n```\n{selected}\n```\n\n{question}";
    }
}

/// <summary>OpenAI 相容串流回應（Server-Sent Events）的一行。</summary>
public abstract record SseEvent
{
    public sealed record Delta(string Text) : SseEvent;
    public sealed record Done : SseEvent;
}

/// <summary>解析 SSE 的一行：<c>data: {...}</c> 取出 choices[0].delta.content，<c>data: [DONE]</c> 表示結束。</summary>
public static class SseParser
{
    public static SseEvent? ParseLine(string? line)
    {
        var text = (line ?? "").TrimEnd('\r');
        if (!text.StartsWith("data:", StringComparison.Ordinal)) return null;
        var data = text[5..].Trim();
        if (data == "[DONE]") return new SseEvent.Done();
        try
        {
            using var doc = JsonDocument.Parse(data);
            if (doc.RootElement.ValueKind == JsonValueKind.Object
                && doc.RootElement.TryGetProperty("choices", out var choices)
                && choices.ValueKind == JsonValueKind.Array
                && choices.GetArrayLength() > 0
                && choices[0].TryGetProperty("delta", out var delta)
                && delta.ValueKind == JsonValueKind.Object
                && delta.TryGetProperty("content", out var content)
                && content.ValueKind == JsonValueKind.String)
            {
                var piece = content.GetString() ?? "";
                return piece.Length == 0 ? null : new SseEvent.Delta(piece);
            }
        }
        catch (JsonException)
        {
        }
        return null;
    }
}

/// <summary>口述後潤飾：組 System Prompt 與使用者訊息、清理模型的回應。</summary>
public static class PolishPrompt
{
    private const string OpenTag = "<transcript>";
    private const string CloseTag = "</transcript>";

    /// <summary>System Prompt；字典有詞彙時在後面附上，請模型把聽錯的地方依上下文改回來。</summary>
    public static string System(string basePrompt, IReadOnlyList<string> dictionary) =>
        Build(basePrompt, dictionary, hasMeanings: false);

    /// <summary>同上，詞彙有語意時附在詞的後面，例如「個咪（一對一開會）」。</summary>
    public static string System(string basePrompt, IReadOnlyList<DictionaryTerm> terms)
    {
        var usable = terms.Where(t => !string.IsNullOrWhiteSpace(t.Term)).ToList();
        return Build(basePrompt, usable.Select(t => t.PromptHint).Distinct().ToList(),
            hasMeanings: usable.Any(t => DictionaryTerm.CleanNote(t.Note) is not null));
    }

    private static string Build(string basePrompt, IReadOnlyList<string> hints, bool hasMeanings)
    {
        var terms = hints.Select(t => t.Trim()).Where(t => t.Length > 0).ToList();
        if (terms.Count == 0) return basePrompt;
        var text = $"{basePrompt}\n\n這段話裡可能提到以下專有名詞：{string.Join("、", terms)}。語音辨識常把它們聽錯，寫成發音相近的其他字。" +
            "如果某個地方的發音和其中一個詞相近，而且依上下文應該是這個詞，就改成這個寫法；" +
            "上下文說得通的一般詞語不要改。這些詞也可能都沒有出現。";
        if (hasMeanings) text += "詞後面括號裡是這個詞的意思，只用來判斷，不要寫進結果。";
        return text;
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

/// <summary>測試用的假文字模型：潤飾時在原文前面加上「（Mock 潤飾）」，其他時候回傳範例回答。只給單元測試和 CI 的自我檢查使用。</summary>
public sealed class MockLlmProvider(TimeSpan? delay = null, TimeSpan? chunkDelay = null) : ILlmProvider
{
    public const string SampleAnswer = "這是測試用的範例回答。";
    /// <summary>串流時回傳的範例回答（含條列，測試畫面用）。</summary>
    public const string SampleStreamAnswer = "這是測試用的範例回答。\n- 第一點\n- **第二點**";

    /// <summary>每次回傳三個字。</summary>
    public async IAsyncEnumerable<string> StreamAsync(ChatRequest request, [EnumeratorCancellation] CancellationToken cancellationToken = default)
    {
        var wait = delay ?? TimeSpan.FromMilliseconds(500);
        if (wait > TimeSpan.Zero) await Task.Delay(wait, cancellationToken);
        var step = chunkDelay ?? TimeSpan.FromMilliseconds(40);
        for (int i = 0; i < SampleStreamAnswer.Length; i += 3)
        {
            cancellationToken.ThrowIfCancellationRequested();
            if (step > TimeSpan.Zero) await Task.Delay(step, cancellationToken);
            yield return SampleStreamAnswer.Substring(i, Math.Min(3, SampleStreamAnswer.Length - i));
        }
    }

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

    public HttpRequestMessage CreateRequest(ChatRequest request, bool stream = false)
    {
        var body = new
        {
            model = Model,
            stream,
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

    /// <summary>串流（<c>stream: true</c>）：讀 SSE，每收到一段文字就回傳。整個回答超過 Timeout 也會中止。</summary>
    public async IAsyncEnumerable<string> StreamAsync(ChatRequest request, [EnumeratorCancellation] CancellationToken cancellationToken = default)
    {
        using var message = CreateRequest(request, stream: true);
        message.Headers.Accept.Add(new MediaTypeWithQualityHeaderValue("text/event-stream"));
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        timeout.CancelAfter(Timeout);

        HttpResponseMessage response;
        try
        {
            response = await _client.SendAsync(message, HttpCompletionOption.ResponseHeadersRead, timeout.Token).ConfigureAwait(false);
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
            if (!response.IsSuccessStatusCode)
            {
                var body = await response.Content.ReadAsStringAsync(timeout.Token).ConfigureAwait(false);
                throw LlmException.Server((int)response.StatusCode, body.Length > 300 ? body[..300] : body);
            }

            using var stream = await response.Content.ReadAsStreamAsync(timeout.Token).ConfigureAwait(false);
            using var reader = new StreamReader(stream, Encoding.UTF8);
            bool any = false;
            while (true)
            {
                string? line;
                try
                {
                    line = await reader.ReadLineAsync(timeout.Token).ConfigureAwait(false);
                }
                catch (OperationCanceledException) when (!cancellationToken.IsCancellationRequested)
                {
                    throw new LlmException($"文字模型伺服器超過 {(int)Timeout.TotalSeconds} 秒沒有回完。");
                }
                catch (IOException ex)
                {
                    throw new LlmException($"和文字模型伺服器的連線中斷：{ex.Message}");
                }
                if (line is null) break;
                var parsed = SseParser.ParseLine(line);
                if (parsed is SseEvent.Done) break;
                if (parsed is SseEvent.Delta delta)
                {
                    any = true;
                    yield return delta.Text;
                }
            }
            if (!any) throw LlmException.EmptyResponse();
        }
    }
}
