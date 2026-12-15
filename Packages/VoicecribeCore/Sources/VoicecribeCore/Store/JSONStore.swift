import Foundation

/// 把一個 Codable 值存成 JSON 檔（原子寫入）。
public struct JSONFileStore<Value: Codable> {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    public func load() throws -> Value? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let data = try Data(contentsOf: url)
        return try Self.decoder.decode(Value.self, from: data)
    }

    /// 讀取；檔案不存在或壞掉時回傳 defaultValue（壞掉的檔案會先備份成 .corrupt）。
    public func load(default defaultValue: @autoclosure () -> Value) -> Value {
        do {
            return try load() ?? defaultValue()
        } catch {
            let backup = url.appendingPathExtension("corrupt")
            try? FileManager.default.removeItem(at: backup)
            try? FileManager.default.moveItem(at: url, to: backup)
            return defaultValue()
        }
    }

    public func save(_ value: Value) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try Self.encoder.encode(value)
        try data.write(to: url, options: .atomic)
    }

    static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }

    static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}

/// App 資料放在 ~/Library/Application Support/Voicecribe/。
public enum AppPaths {
    public static func supportDirectory(appName: String = "Voicecribe") -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent(appName, isDirectory: true)
    }
}

/// 歷史紀錄的純邏輯操作（新的在前、有上限）。
public enum HistoryLog {
    public static let defaultLimit = 10_000

    public static func adding(_ entry: HistoryEntry, to entries: [HistoryEntry], limit: Int = defaultLimit) -> [HistoryEntry] {
        var result = [entry] + entries
        if result.count > limit { result.removeLast(result.count - limit) }
        return result
    }

    /// 刪掉超過保留期限的紀錄。
    public static func pruned(_ entries: [HistoryEntry], retention: HistoryRetention, now: Date = Date()) -> [HistoryEntry] {
        guard let maxAge = retention.maxAge else { return entries }
        let cutoff = now.addingTimeInterval(-maxAge)
        return entries.filter { $0.date >= cutoff }
    }

    public static func search(_ entries: [HistoryEntry], query: String) -> [HistoryEntry] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return entries }
        return entries.filter {
            $0.text.localizedCaseInsensitiveContains(q)
                || ($0.answer?.localizedCaseInsensitiveContains(q) ?? false)
                || ($0.appName?.localizedCaseInsensitiveContains(q) ?? false)
        }
    }

    /// 依種類篩選；nil 代表全部。
    public static func filter(_ entries: [HistoryEntry], kind: HistoryKind?) -> [HistoryEntry] {
        guard let kind else { return entries }
        return entries.filter { $0.kind == kind }
    }
}
