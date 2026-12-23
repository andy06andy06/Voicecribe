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
    /// HTTP 是 200，但伺服器在串流裡回報錯誤（例如產生到一半記憶體不足）。
    case streamError(String)
    case emptyResponse
    case timedOut(seconds: Int)
    case connection(String)

    public var errorDescription: String? {
        switch self {
        case .invalidEndpoint(let s):
            if s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return "還沒填文字模型的伺服器位址，請到「設定 › 服務」填寫。"
            }
            return "文字模型伺服器位址無效：\(s)"
        case .server(let status, let message):
            return "文字模型伺服器錯誤（\(status)）：\(message)"
        case .streamError(let message):
            return "文字模型伺服器回報錯誤：\(message)"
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
    /// 串流送出對話，每次產生一段新的文字（增量）。
    func stream(_ request: ChatRequest) -> AsyncThrowingStream<String, Error>
}

/// 直接問：把口述的問題和選取的內容組成使用者訊息。
public enum AskPrompt {
    /// 選取內容最多送出這麼多字元，超過就截斷。
    public static let selectionLimit = 8_000

    public static func userMessage(question: String, selection: String?) -> String {
        let trimmed = selection?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty else { return question }
        var context = trimmed
        if context.count > selectionLimit {
            context = String(context.prefix(selectionLimit)) + "（已截斷）"
        }
        let marks = fence(for: context)
        return "以下是我選取的內容：\n\(marks)\n\(context)\n\(marks)\n\n\(question)"
    }

    /// 圍欄要比內容裡最長的一串 ` 還長，模型才分得清選取的內容到哪裡結束。
    private static func fence(for text: String) -> String {
        var longest = 0
        var run = 0
        for character in text {
            run = character == "`" ? run + 1 : 0
            longest = max(longest, run)
        }
        return String(repeating: "`", count: max(3, longest + 1))
    }
}

/// Server-Sent Events 的一個事件：一段新文字、串流結束，或伺服器回報的錯誤。
public enum SSEEvent: Equatable, Sendable {
    case delta(String)
    case done
    case error(String)
}

/// 解析 chat completions 的串流回應（`data: {...}` 每行一則，`data: [DONE]` 結束）。
/// 以位元組累積，遇到換行才解碼，網路分包切在一行或一個中文字中間都不會亂碼。
public struct SSEParser {
    private var buffer = Data()

    public init() {}

    public mutating func feed(_ bytes: Data) -> [SSEEvent] {
        buffer.append(bytes)
        var events: [SSEEvent] = []
        while let newline = buffer.firstIndex(of: UInt8(ascii: "\n")) {
            let lineData = buffer[buffer.startIndex..<newline]
            buffer.removeSubrange(buffer.startIndex...newline)
            var line = String(decoding: lineData, as: UTF8.self)
            if line.hasSuffix("\r") { line.removeLast() }
            if let event = Self.parse(line: line) { events.append(event) }
        }
        return events
    }

    private struct Chunk: Decodable {
        struct Choice: Decodable {
            struct Delta: Decodable { var content: String? }
            var delta: Delta?
        }
        var choices: [Choice]
    }

    static func parse(line: String) -> SSEEvent? {
        guard line.hasPrefix("data:") else { return nil }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        if payload == "[DONE]" { return .done }
        if let message = errorMessage(in: payload) { return .error(message) }
        guard let chunk = try? JSONDecoder().decode(Chunk.self, from: Data(payload.utf8)),
              let content = chunk.choices.first?.delta?.content,
              !content.isEmpty else { return nil }
        return .delta(content)
    }

    /// 錯誤的幾種寫法：`{"error":{"message":"…"}}`、`{"error":"…"}`、`{"object":"error","message":"…"}`。
    /// 不是錯誤時回傳 nil。
    private static func errorMessage(in payload: String) -> String? {
        // 絕大多數是一般的文字片段，先用字串比對排除，不用每段都解析兩次
        guard payload.contains("\"error\""),
              let root = (try? JSONSerialization.jsonObject(with: Data(payload.utf8))) as? [String: Any] else { return nil }
        if let error = root["error"] as? [String: Any] { return error["message"] as? String ?? payload }
        if let error = root["error"] as? String { return error }
        if root["object"] as? String == "error" { return root["message"] as? String ?? payload }
        return nil
    }
}

/// 推理模型（例如 Qwen3、DeepSeek-R1）的伺服器沒有設定 reasoning parser 時，思考過程會用
/// `<think>…</think>` 夾在回應前面。這裡把它拿掉，只留下答案。
public enum ReasoningText {
    private static let openTag = "<think>"
    private static let closeTag = "</think>"

    /// 只處理放在最前面的思考過程，內文提到這個標籤時不動。還沒思考完時回傳空字串。
    public static func strip(_ text: String) -> String {
        if text.drop(while: \.isWhitespace).hasPrefix(openTag) {
            guard let close = text.range(of: closeTag) else { return "" }
            return text[close.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // 有些模型的 chat template 已經先放了 <think>，回應裡只看得到自成一行的 </think>
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        guard let end = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == closeTag }) else { return text }
        return lines[(end + 1)...].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// 口述後潤飾：組 System Prompt 與使用者訊息、清理模型的回應。
public enum PolishPrompt {
    static let openTag = "<transcript>"
    static let closeTag = "</transcript>"

    /// System Prompt；字典有詞彙時在後面附上，請模型把聽錯的地方依上下文改回來。
    public static func system(base: String, dictionary: [String]) -> String {
        system(base: base, hints: dictionary, hasMeanings: false)
    }

    /// 同上，詞彙有語意時附在詞的後面，例如「個咪（一對一開會）」。
    public static func system(base: String, terms: [DictionaryTerm]) -> String {
        let usable = terms.filter { !$0.term.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return system(
            base: base,
            hints: usable.map(\.promptHint),
            hasMeanings: usable.contains { DictionaryTerm.cleanNote($0.note) != nil }
        )
    }

    private static func system(base: String, hints: [String], hasMeanings: Bool) -> String {
        let terms = hints
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !terms.isEmpty else { return base }
        var text = base + "\n\n這段話裡可能提到以下專有名詞：" + terms.joined(separator: "、") + "。語音辨識常把它們聽錯，寫成發音相近的其他字。"
            + "如果某個地方的發音和其中一個詞相近，而且依上下文應該是這個詞，就改成這個寫法；"
            + "上下文說得通的一般詞語不要改。這些詞也可能都沒有出現。"
        if hasMeanings {
            text += "詞後面括號裡是這個詞的意思，只用來判斷，不要寫進結果。"
        }
        return text
    }

    /// 把轉寫文字包在標籤裡，讓模型分得清哪些是要整理的內容。
    public static func userMessage(_ transcript: String) -> String {
        "\(openTag)\n\(transcript)\n\(closeTag)"
    }

    /// 清理模型的回應：去掉思考過程和頭尾空白；整段被標籤包住時去掉標籤。結果是空的就回傳 nil（改用原文）。
    public static func clean(_ response: String) -> String? {
        var text = ReasoningText.strip(response).trimmingCharacters(in: .whitespacesAndNewlines)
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

/// 測試用的假文字模型：潤飾時在原文前面加上「（Mock 潤飾）」，其他時候回傳範例回答。App 本身不會用到。
public struct MockLLMProvider: LLMProvider {
    public static let sampleAnswer = "這是測試用的範例回答。\n- 第一點\n- 第二點"

    public var delay: TimeInterval
    public var chunkDelay: TimeInterval

    public init(delay: TimeInterval = 0.5, chunkDelay: TimeInterval = 0.05) {
        self.delay = delay
        self.chunkDelay = chunkDelay
    }

    /// 等一下後每次吐出 3 個字元，最後拼起來就是 `sampleAnswer`。
    public func stream(_ request: ChatRequest) -> AsyncThrowingStream<String, Error> {
        let delay = delay, chunkDelay = chunkDelay
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    if delay > 0 { try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
                    var rest = Substring(Self.sampleAnswer)
                    while !rest.isEmpty {
                        let piece = rest.prefix(3)
                        rest = rest.dropFirst(3)
                        continuation.yield(String(piece))
                        if chunkDelay > 0 { try await Task.sleep(nanoseconds: UInt64(chunkDelay * 1_000_000_000)) }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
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
/// `complete` 不串流，回應取 `choices[0].message.content`；`stream` 用 SSE，取 `choices[0].delta.content`。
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
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), url.host != nil else {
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

    public func stream(_ request: ChatRequest) -> AsyncThrowingStream<String, Error> {
        let timeout = timeout
        let urlRequest: URLRequest
        do {
            urlRequest = try makeURLRequest(request, stream: true)
        } catch {
            return AsyncThrowingStream { $0.finish(throwing: error) }
        }
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var parser = SSEParser()
                    var received = false
                    func handle(_ events: [SSEEvent]) throws -> Bool {
                        for event in events {
                            switch event {
                            case .delta(let text):
                                received = true
                                continuation.yield(text)
                            case .done:
                                return true
                            case .error(let message):
                                throw LLMError.streamError(message)
                            }
                        }
                        return false
                    }
                    #if canImport(FoundationNetworking)
                    // Linux 的 Foundation 沒有 bytes(for:)：整包收完再解析，只為了能編譯與測試。
                    let (data, response) = try await URLSession.shared.data(for: urlRequest)
                    try Self.check(response, body: data)
                    _ = try handle(parser.feed(data))
                    #else
                    let (bytes, response) = try await URLSession.shared.bytes(for: urlRequest)
                    if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                        var body = Data()
                        for try await byte in bytes {
                            body.append(byte)
                            if body.count >= 300 { break }
                        }
                        try Self.check(response, body: body)
                    }
                    var pending = Data()
                    var finished = false
                    for try await byte in bytes {
                        pending.append(byte)
                        // 一行結束才交給 parser，避免每個位元組都解析一次。
                        if byte == UInt8(ascii: "\n") {
                            finished = try handle(parser.feed(pending))
                            pending.removeAll(keepingCapacity: true)
                            if finished { break }
                        }
                    }
                    if !finished, !pending.isEmpty { _ = try handle(parser.feed(pending + Data([UInt8(ascii: "\n")]))) }
                    #endif
                    if !received { throw LLMError.emptyResponse }
                    continuation.finish()
                } catch let error as URLError where error.code == .timedOut {
                    continuation.finish(throwing: LLMError.timedOut(seconds: Int(timeout)))
                } catch let error as URLError where error.code == .cancelled {
                    continuation.finish(throwing: CancellationError())
                } catch let error as URLError {
                    continuation.finish(throwing: LLMError.connection(error.localizedDescription))
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// 非 2xx 時丟出 `LLMError.server`，訊息取回應的前 300 位元組。
    static func check(_ response: URLResponse, body: Data) throws {
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            let message = String(decoding: body.prefix(300), as: UTF8.self)
            throw LLMError.server(status: http.statusCode, message: message)
        }
    }
}
