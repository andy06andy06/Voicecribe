import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum PolishError: Error, LocalizedError, Equatable {
    case invalidBaseURL(String)
    case server(status: Int, message: String)
    case invalidResponse
    case emptyResult

    public var errorDescription: String? {
        switch self {
        case .invalidBaseURL(let s): return "LLM 位址無效：\(s)"
        case .server(let status, let message): return "LLM 伺服器錯誤（\(status)）：\(message)"
        case .invalidResponse: return "LLM 回應格式無法解析。"
        case .emptyResult: return "LLM 回傳空白內容。"
        }
    }
}

/// 把原始轉寫潤飾成要插入的文字。
public protocol PolishProvider: Sendable {
    func polish(_ transcript: String, context: PolishContext) async throws -> String
}

/// 打 OpenAI 相容的 `/chat/completions`（Ollama、vLLM、LM Studio、llama.cpp server 都支援）。
public struct OpenAICompatiblePolisher: PolishProvider {
    public var baseURL: String
    public var model: String
    public var apiKey: String?
    public var timeout: TimeInterval
    public var temperature: Double

    public init(baseURL: String, model: String, apiKey: String? = nil, timeout: TimeInterval = 8, temperature: Double = 0.2) {
        self.baseURL = baseURL
        self.model = model
        self.apiKey = apiKey
        self.timeout = timeout
        self.temperature = temperature
    }

    struct ChatMessage: Codable, Equatable {
        var role: String
        var content: String
    }

    struct ChatRequest: Codable, Equatable {
        var model: String
        var messages: [ChatMessage]
        var temperature: Double
        var stream: Bool
    }

    struct ChatResponse: Decodable {
        struct Choice: Decodable {
            struct Message: Decodable { var content: String? }
            var message: Message
        }
        var choices: [Choice]
    }

    /// `http://host:11434/v1` → `http://host:11434/v1/chat/completions`
    public static func completionsURL(baseURL: String) throws -> URL {
        var trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        if !trimmed.hasSuffix("/chat/completions") { trimmed += "/chat/completions" }
        guard let url = URL(string: trimmed), let scheme = url.scheme, ["http", "https"].contains(scheme), url.host != nil else {
            throw PolishError.invalidBaseURL(baseURL)
        }
        return url
    }

    public func makeURLRequest(transcript: String, context: PolishContext) throws -> URLRequest {
        let url = try Self.completionsURL(baseURL: baseURL)
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let key = apiKey, !key.isEmpty {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        let body = ChatRequest(
            model: model,
            messages: [
                ChatMessage(role: "system", content: PromptBuilder.systemPrompt(for: context)),
                ChatMessage(role: "user", content: PromptBuilder.userMessage(transcript: transcript))
            ],
            temperature: temperature,
            stream: false
        )
        request.httpBody = try JSONEncoder().encode(body)
        return request
    }

    public static func parseResponse(data: Data) throws -> String {
        guard let decoded = try? JSONDecoder().decode(ChatResponse.self, from: data),
              let content = decoded.choices.first?.message.content else {
            throw PolishError.invalidResponse
        }
        let cleaned = PromptBuilder.cleanResponse(content)
        guard !cleaned.isEmpty else { throw PolishError.emptyResult }
        return cleaned
    }

    public func polish(_ transcript: String, context: PolishContext) async throws -> String {
        let request = try makeURLRequest(transcript: transcript, context: context)
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            let message = String(data: data.prefix(300), encoding: .utf8) ?? ""
            throw PolishError.server(status: http.statusCode, message: message)
        }
        return try Self.parseResponse(data: data)
    }
}
