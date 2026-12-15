import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct TranscriptionRequest: Sendable {
    public var audio: AudioPayload
    public var language: TranscriptionLanguage
    /// 個人字典裡的詞彙，給支援 prompt 或 hotwords 的 STT 模型參考。
    public var hints: [String]

    public init(audio: AudioPayload, language: TranscriptionLanguage, hints: [String] = []) {
        self.audio = audio
        self.language = language
        self.hints = hints
    }
}

public enum STTError: Error, LocalizedError, Equatable {
    case invalidEndpoint(String)
    case server(status: Int, message: String)
    case emptyResponse

    public var errorDescription: String? {
        switch self {
        case .invalidEndpoint(let s):
            return "語音轉文字伺服器位址無效：\(s)"
        case .server(let status, let message):
            return "語音轉文字伺服器錯誤（\(status)）：\(message)"
        case .emptyResponse:
            return "語音轉文字伺服器的回應無法解析。"
        }
    }
}

/// 語音轉文字後端。之後換成真正的 Transcribe 2 API 時，只要實作這個 protocol。
public protocol STTProvider: Sendable {
    func transcribe(_ request: TranscriptionRequest) async throws -> String
}

/// 開發用的假轉寫：等一下後回傳一段範例文字，方便在伺服器架好前測試整個聽寫與插入流程。
public struct MockSTTProvider: STTProvider {
    public static let samples: [String] = [
        "嗯，那個，我想跟大家說一下，明天的會議改到三點，不對，改到四點，地點在三樓會議室。",
        "嗯我們今天要討論三件事情，第一是預算，第二是時程，第三是人力安排，然後那個大家有問題可以再問我。",
        "um so basically the first thing is we need to like finalize the budget and uh the second thing is the timeline",
        "就是說，呃，這個功能我覺得可以先上線，然後，嗯，下週再根據使用者回饋調整。"
    ]

    public var delay: TimeInterval
    public var fixedText: String?

    public init(delay: TimeInterval = 0.6, fixedText: String? = nil) {
        self.delay = delay
        self.fixedText = fixedText
    }

    public func transcribe(_ request: TranscriptionRequest) async throws -> String {
        if delay > 0 {
            try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
        }
        return fixedText ?? Self.samples.randomElement() ?? ""
    }
}

/// 本地 Cohere Transcribe 2 伺服器（vLLM）的串接。
///
/// vLLM 自架時提供 OpenAI 相容的 `POST /v1/audio/transcriptions`，以 multipart/form-data 上傳：
/// - `file`：音訊檔（這裡送 16 kHz 單聲道 WAV）
/// - `model`：伺服器上的模型名稱
/// - `language`：語言代碼（自動偵測時不送）
/// - `prompt`：字典詞彙（選用，模型不一定支援）
/// - `transcript_mode=clean`：請伺服器回傳整理過的逐字稿（選用）
/// - `response_format=json` → 回應 `{"text": "..."}`
///
/// 規格依據是第一代 cohere-transcribe-03-2026 模型卡上的 vLLM 範例；Transcribe 2 若有差異，只需要改這裡。
public struct TranscribeHTTPProvider: STTProvider {
    public var endpoint: String
    public var model: String
    public var apiKey: String?
    public var sendPrompt: Bool
    /// 是否送出 `transcript_mode=clean`。
    public var cleanTranscript: Bool
    public var timeout: TimeInterval

    public init(endpoint: String, model: String, apiKey: String? = nil, sendPrompt: Bool = false,
                cleanTranscript: Bool = false, timeout: TimeInterval = 60) {
        self.endpoint = endpoint
        self.model = model
        self.apiKey = apiKey
        self.sendPrompt = sendPrompt
        self.cleanTranscript = cleanTranscript
        self.timeout = timeout
    }

    /// `http://host:8000` 或 `http://host:8000/v1` → `http://host:8000/v1/audio/transcriptions`
    public static func transcriptionsURL(endpoint: String) throws -> URL {
        var trimmed = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        if trimmed.hasSuffix("/audio/transcriptions") {
            // 已經是完整路徑
        } else if trimmed.hasSuffix("/v1") {
            trimmed += "/audio/transcriptions"
        } else {
            trimmed += "/v1/audio/transcriptions"
        }
        guard let url = URL(string: trimmed), let scheme = url.scheme, ["http", "https"].contains(scheme), url.host != nil else {
            throw STTError.invalidEndpoint(endpoint)
        }
        return url
    }

    /// 送給 API 的語言代碼。
    public static func languageCode(_ language: TranscriptionLanguage) -> String? {
        switch language {
        case .auto: return nil
        case .zhTW: return "zh"
        case .en: return "en"
        }
    }

    public func makeURLRequest(_ request: TranscriptionRequest, boundary: String = "VoicecribeBoundary-\(UUID().uuidString)") throws -> URLRequest {
        let url = try Self.transcriptionsURL(endpoint: endpoint)
        var urlRequest = URLRequest(url: url, timeoutInterval: timeout)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        if let key = apiKey, !key.isEmpty {
            urlRequest.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }

        var form = MultipartFormData(boundary: boundary)
        form.addField(name: "model", value: model)
        form.addField(name: "response_format", value: "json")
        if cleanTranscript {
            form.addField(name: "transcript_mode", value: "clean")
        }
        if let code = Self.languageCode(request.language) {
            form.addField(name: "language", value: code)
        }
        let hints = request.hints.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if sendPrompt && !hints.isEmpty {
            form.addField(name: "prompt", value: hints.joined(separator: ", "))
        }
        form.addFile(name: "file", filename: "audio.wav", contentType: "audio/wav", data: request.audio.wavData)
        urlRequest.httpBody = form.finalize()
        return urlRequest
    }

    struct TranscriptionResponse: Decodable {
        var text: String
    }

    public static func parseResponse(data: Data) throws -> String {
        if let decoded = try? JSONDecoder().decode(TranscriptionResponse.self, from: data) {
            return decoded.text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // response_format=text 時伺服器直接回傳純文字
        if let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !text.isEmpty, !text.hasPrefix("{"), !text.hasPrefix("[") {
            return text
        }
        throw STTError.emptyResponse
    }

    public func transcribe(_ request: TranscriptionRequest) async throws -> String {
        let urlRequest = try makeURLRequest(request)
        let (data, response) = try await URLSession.shared.data(for: urlRequest)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            let message = String(data: data.prefix(300), encoding: .utf8) ?? ""
            throw STTError.server(status: http.statusCode, message: message)
        }
        return try Self.parseResponse(data: data)
    }
}

/// 組 multipart/form-data 的 body。
public struct MultipartFormData {
    public let boundary: String
    private var body = Data()

    public init(boundary: String) {
        self.boundary = boundary
    }

    public mutating func addField(name: String, value: String) {
        append("--\(boundary)\r\n")
        append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n")
        append("\(value)\r\n")
    }

    public mutating func addFile(name: String, filename: String, contentType: String, data: Data) {
        append("--\(boundary)\r\n")
        append("Content-Disposition: form-data; name=\"\(name)\"; filename=\"\(filename)\"\r\n")
        append("Content-Type: \(contentType)\r\n\r\n")
        body.append(data)
        append("\r\n")
    }

    public mutating func finalize() -> Data {
        append("--\(boundary)--\r\n")
        return body
    }

    private mutating func append(_ string: String) {
        body.append(contentsOf: Array(string.utf8))
    }
}
