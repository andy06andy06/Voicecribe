import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// 送給文字模型的一次對話：System Prompt 加一則使用者訊息。
public struct ChatRequest: Sendable, Equatable {
    public var systemPrompt: String
    public var userMessage: String

    public init(systemPrompt: String, userMessage: String) {
        self.systemPrompt = systemPrompt
        self.userMessage = userMessage
    }
}

public enum LLMError: Error, LocalizedError, Equatable {
    case invalidEndpoint(String)
    case server(status: Int, message: String)
    case emptyResponse
    case timedOut(seconds: Int)
    case connection(String)

    public var errorDescription: String? {
        switch self {
        case .invalidEndpoint(let s):
            return "文字模型伺服器位址無效：\(s)"
        case .server(let status, let message):
            return "文字模型伺服器錯誤（\(status)）：\(message)"
        case .emptyResponse:
            return "文字模型伺服器的回應無法解析。"
        case .timedOut(let seconds):
            return "文字模型伺服器超過 \(seconds) 秒沒有回應。"
        case .connection(let message):
            return "無法連線到文字模型伺服器：\(message)"
        }
    }
}

/// 文字模型後端（OpenAI 相容 chat API）。
public protocol LLMProvider: Sendable {
    /// 送出對話，等完整回應後回傳模型的文字。
    func complete(_ request: ChatRequest) async throws -> String
}

/// 口述後潤飾：組 System Prompt 與使用者訊息、清理模型的回應。
public enum PolishPrompt {
    static let openTag = "<transcript>"
    static let closeTag = "</transcript>"

    /// System Prompt；字典有詞彙時在後面附上專有名詞的寫法。
    public static func system(base: String, dictionary: [String]) -> String {
        let terms = dictionary
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !terms.isEmpty else { return base }
        return base + "\n\n以下專有名詞請照這個寫法：" + terms.joined(separator: "、")
    }

    /// 把轉寫文字包在標籤裡，讓模型分得清哪些是要整理的內容。
    public static func userMessage(_ transcript: String) -> String {
        "\(openTag)\n\(transcript)\n\(closeTag)"
    }

    /// 清理模型的回應：去頭尾空白；整段被標籤包住時去掉標籤。結果是空的就回傳 nil（改用原文）。
    public static func clean(_ response: String) -> String? {
        var text = response.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix(openTag), text.hasSuffix(closeTag), text.count >= openTag.count + closeTag.count {
            text = String(text.dropFirst(openTag.count).dropLast(closeTag.count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return text.isEmpty ? nil : text
    }

    /// 從使用者訊息取出標籤內的轉寫文字；沒有標籤時回傳 nil。
    static func transcript(in message: String) -> String? {
        guard let open = message.range(of: openTag),
              let close = message.range(of: closeTag, options: .backwards),
              open.upperBound <= close.lowerBound else { return nil }
        return String(message[open.upperBound..<close.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// 開發用的假文字模型：潤飾時在原文前面加上「（Mock 潤飾）」，其他時候回傳範例回答。
public struct MockLLMProvider: LLMProvider {
    public static let sampleAnswer = "這是 Mock 模式的範例回答。\n- 文字模型伺服器架好之後，到設定 › 服務關閉「使用 Mock」。\n- 之後就會使用真正的模型。"

    public var delay: TimeInterval

    public init(delay: TimeInterval = 0.5) {
        self.delay = delay
    }

    public func complete(_ request: ChatRequest) async throws -> String {
        if delay > 0 {
            try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
        }
        if let transcript = PolishPrompt.transcript(in: request.userMessage) {
            return "（Mock 潤飾）" + transcript
        }
        return Self.sampleAnswer
    }
}

/// OpenAI 相容的 `POST /v1/chat/completions`（例如 vLLM、Ollama、LM Studio）。
/// 不串流（`stream: false`），回應取 `choices[0].message.content`。
public struct ChatCompletionsProvider: LLMProvider {
    public var endpoint: String
    public var model: String
    public var apiKey: String?
    public var timeout: TimeInterval

    public init(endpoint: String, model: String, apiKey: String?, timeout: TimeInterval = 120) {
        self.endpoint = endpoint
        self.model = model
        self.apiKey = apiKey
        self.timeout = timeout
    }

    /// `http://host:8001` 或 `http://host:8001/v1` → `http://host:8001/v1/chat/completions`
    public static func completionsURL(endpoint: String) throws -> URL {
        var trimmed = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        if trimmed.hasSuffix("/chat/completions") {
            // 已經是完整路徑
        } else if trimmed.hasSuffix("/v1") {
            trimmed += "/chat/completions"
        } else {
            trimmed += "/v1/chat/completions"
        }
        guard let url = URL(string: trimmed), let scheme = url.scheme, ["http", "https"].contains(scheme), url.host != nil else {
            throw LLMError.invalidEndpoint(endpoint)
        }
        return url
    }

    public func makeURLRequest(_ request: ChatRequest, stream: Bool) throws -> URLRequest {
        let url = try Self.completionsURL(endpoint: endpoint)
        var urlRequest = URLRequest(url: url, timeoutInterval: timeout)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let key = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty {
            urlRequest.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        let body: [String: Any] = [
            "model": model,
            "stream": stream,
            "messages": [
                ["role": "system", "content": request.systemPrompt],
                ["role": "user", "content": request.userMessage]
            ]
        ]
        urlRequest.httpBody = try JSONSerialization.data(withJSONObject: body)
        return urlRequest
    }

    private struct CompletionResponse: Decodable {
        struct Choice: Decodable {
            struct Message: Decodable { var content: String? }
            var message: Message
        }
        var choices: [Choice]
    }

    public static func parseCompletion(data: Data) throws -> String {
        guard let decoded = try? JSONDecoder().decode(CompletionResponse.self, from: data),
              let content = decoded.choices.first?.message.content else {
            throw LLMError.emptyResponse
        }
        return content
    }

    public func complete(_ request: ChatRequest) async throws -> String {
        let urlRequest = try makeURLRequest(request, stream: false)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: urlRequest)
        } catch let error as URLError where error.code == .timedOut {
            throw LLMError.timedOut(seconds: Int(timeout))
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch let error as URLError {
            throw LLMError.connection(error.localizedDescription)
        }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            let message = String(decoding: data.prefix(300), as: UTF8.self)
            throw LLMError.server(status: http.statusCode, message: message)
        }
        return try Self.parseCompletion(data: data)
    }
}
