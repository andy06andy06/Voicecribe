import Foundation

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
    case notImplemented
    case invalidEndpoint(String)
    case server(status: Int, message: String)
    case emptyResponse

    public var errorDescription: String? {
        switch self {
        case .notImplemented:
            return "Transcribe 2 API 尚未串接，請先在設定中開啟「使用 Mock 轉寫」。"
        case .invalidEndpoint(let s):
            return "語音轉文字伺服器位址無效：\(s)"
        case .server(let status, let message):
            return "語音轉文字伺服器錯誤（\(status)）：\(message)"
        case .emptyResponse:
            return "語音轉文字伺服器沒有回傳內容。"
        }
    }
}

/// 語音轉文字後端。之後換成真正的 Transcribe 2 API 時，只要實作這個 protocol。
public protocol STTProvider: Sendable {
    func transcribe(_ request: TranscriptionRequest) async throws -> String
}

/// 開發用的假轉寫：等一下後回傳一段含贅字的範例文字，方便測試潤飾與插入流程。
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

/// 本地 Transcribe 2 伺服器的串接，API 規格確定前先留空。
///
/// 拿到 API 規格後，要在這裡實作：
/// 1. 端點路徑與 HTTP 方法（例如 `POST {endpoint}/transcribe`）
/// 2. 上傳格式：multipart/form-data 檔案、raw `audio/wav` body，或 base64 JSON
/// 3. 語言參數名稱，以及 `request.hints`（字典詞彙）要怎麼傳（prompt、hotwords……）
/// 4. 回應 JSON 的欄位（例如 `{"text": "..."}`）
/// 5. 驗證方式（有的話）
public struct TranscribeHTTPProvider: STTProvider {
    public var endpoint: String

    public init(endpoint: String) {
        self.endpoint = endpoint
    }

    public func transcribe(_ request: TranscriptionRequest) async throws -> String {
        guard URL(string: endpoint) != nil else { throw STTError.invalidEndpoint(endpoint) }
        // TODO: 等 Transcribe 2 API 規格確定後實作。
        throw STTError.notImplemented
    }
}
