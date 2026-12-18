import Foundation

/// 要列出哪一種模型。
public enum ModelKind: Sendable {
    /// 語音轉文字（LiteLLM 的 mode 是 audio_transcription）。
    case transcription
    /// 文字模型（mode 是 chat、completion 或 responses）。
    case chat

    func accepts(mode: String) -> Bool {
        switch self {
        case .transcription: return mode == "audio_transcription"
        case .chat: return ["chat", "completion", "responses"].contains(mode)
        }
    }
}

/// 伺服器上可用的模型名稱。
public struct ModelList: Equatable, Sendable {
    public var names: [String]
    /// true：依 LiteLLM 的 /model/info 分類過，只列出這一種模型；false：伺服器上的全部模型。
    public var filtered: Bool

    public init(names: [String], filtered: Bool) {
        self.names = names
        self.filtered = filtered
    }
}

/// 取得模型清單失敗，message 是給使用者看的說明。
public struct ModelCatalogError: LocalizedError, Equatable, Sendable {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// 向 OpenAI 相容伺服器（例如 LiteLLM）查詢有哪些模型。
///
/// 先試 LiteLLM 的 /v1/model/info：它會標出每個模型的 mode，可以只列出語音或文字模型；
/// 沒有 mode 的模型兩邊都列。這個端點不存在、或沒有任何模型標了 mode 時，改用標準的 /v1/models 列出全部。
public enum ModelCatalog {
    /// 伺服器的根位址：去掉結尾的 /v1、/v1/models、/v1/chat/completions、/v1/audio/transcriptions 等路徑。
    public static func baseURL(endpoint: String) throws -> URL {
        let trimmed = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ModelCatalogError("請先填伺服器位址。") }
        guard var components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = components.host, !host.isEmpty else {
            throw ModelCatalogError("伺服器位址格式不對。")
        }
        // 只處理路徑的部分，主機名稱不動
        var path = components.path
        while path.hasSuffix("/") { path.removeLast() }
        for suffix in ["/chat/completions", "/audio/transcriptions", "/models", "/v1"] {
            if path.lowercased().hasSuffix(suffix) { path.removeLast(suffix.count) }
            while path.hasSuffix("/") { path.removeLast() }
        }
        components.path = path
        components.query = nil
        components.fragment = nil
        guard let url = components.url else { throw ModelCatalogError("伺服器位址格式不對。") }
        return url
    }

    public static func modelsURL(endpoint: String) throws -> URL {
        try baseURL(endpoint: endpoint).appendingPathComponent("v1/models")
    }

    public static func modelInfoURL(endpoint: String) throws -> URL {
        try baseURL(endpoint: endpoint).appendingPathComponent("v1/model/info")
    }

    /// 解析 /v1/models：{"data": [{"id": "..."}]}。
    public static func parseModels(_ data: Data) throws -> [String] {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let items = root["data"] as? [[String: Any]] else {
            throw ModelCatalogError("伺服器回傳的模型清單無法解析。")
        }
        return unique(items.compactMap { $0["id"] as? String })
    }

    /// 解析 LiteLLM 的 /model/info：{"data": [{"model_name": "...", "model_info": {"mode": "chat"}}]}。
    public static func parseModelInfo(_ data: Data) throws -> [(name: String, mode: String?)] {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let items = root["data"] as? [[String: Any]] else {
            throw ModelCatalogError("伺服器回傳的模型資訊無法解析。")
        }
        return items.compactMap { item in
            guard let name = item["model_name"] as? String, !name.isEmpty else { return nil }
            let mode = (item["model_info"] as? [String: Any])?["mode"] as? String
            return (name, mode?.isEmpty == true ? nil : mode)
        }
    }

    /// 依 mode 挑出這一種模型（沒有 mode 的也列進來）。沒有任何模型標了 mode 時回傳 nil，表示沒辦法分類。
    public static func filter(_ info: [(name: String, mode: String?)], kind: ModelKind) -> [String]? {
        guard info.contains(where: { $0.mode != nil }) else { return nil }
        return unique(info.filter { $0.mode.map(kind.accepts) ?? true }.map(\.name))
    }

    /// 查詢伺服器上的模型。
    /// 清單的搜尋：不分大小寫，名稱開頭符合的排前面，其餘照原本順序。空白的搜尋字回傳全部。
    public static func search(_ names: [String], query: String) -> [String] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return names }
        var prefix: [String] = []
        var contains: [String] = []
        for name in names {
            guard let range = name.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) else { continue }
            if range.lowerBound == name.startIndex { prefix.append(name) } else { contains.append(name) }
        }
        return prefix + contains
    }

    public static func fetch(endpoint: String, apiKey: String, kind: ModelKind,
                             session: URLSession = .shared) async throws -> ModelList {
        if let data = try? await get(try modelInfoURL(endpoint: endpoint), apiKey: apiKey, session: session),
           let info = try? parseModelInfo(data),
           let names = filter(info, kind: kind) {
            return ModelList(names: names, filtered: true)
        }
        let data = try await get(try modelsURL(endpoint: endpoint), apiKey: apiKey, session: session)
        return ModelList(names: try parseModels(data), filtered: false)
    }

    private static func get(_ url: URL, apiKey: String, session: URLSession) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw ModelCatalogError("無法連線到伺服器。")
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200..<300: return data
        case 401, 403: throw ModelCatalogError("API Key 不對，或沒有權限讀取模型清單。")
        default: throw ModelCatalogError("取得模型清單失敗（HTTP \(status)）。")
        }
    }

    /// 去掉重複（LiteLLM 同一個名稱可能有多個部署），依名稱排序。
    static func unique(_ names: [String]) -> [String] {
        Array(Set(names.filter { !$0.isEmpty })).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}
