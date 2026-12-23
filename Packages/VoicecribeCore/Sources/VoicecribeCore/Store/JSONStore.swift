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

    /// 讀取；檔案不存在時回傳 defaultValue。檔案有問題時先備份成 .corrupt；
    /// 是清單的話只丟掉讀不懂的那幾筆，其他筆救回來。完全讀不懂才回傳 defaultValue。
    public func load(default defaultValue: @autoclosure () -> Value) -> Value {
        do {
            return try load() ?? defaultValue()
        } catch {
            let salvaged = (try? Data(contentsOf: url)).flatMap { data in
                (Value.self as? SalvageableList.Type)?.salvage(from: data, using: Self.decoder) as? Value
            }
            try? FileManager.default.moveItem(at: url, to: backupURL())
            guard let salvaged else { return defaultValue() }
            try? save(salvaged)
            return salvaged
        }
    }

    /// 還沒用過的備份檔名：.corrupt、.corrupt.2…。不蓋掉之前的備份，那可能是唯一完整的一份。
    private func backupURL() -> URL {
        let first = url.appendingPathExtension("corrupt")
        var backup = first
        var number = 2
        while FileManager.default.fileExists(atPath: backup.path) {
            backup = first.appendingPathExtension(String(number))
            number += 1
        }
        return backup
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

/// 可以逐筆讀取的清單：有一筆讀不懂時，其他筆照樣讀得出來。
private protocol SalvageableList {
    /// 整個檔案都不是 JSON 清單時回傳 nil。
    static func salvage(from data: Data, using decoder: JSONDecoder) -> Any?
}

extension Array: SalvageableList where Element: Decodable {
    static func salvage(from data: Data, using decoder: JSONDecoder) -> Any? {
        (try? decoder.decode([Lossy<Element>].self, from: data))?.compactMap(\.value)
    }
}

/// 讀不懂時是 nil，不會讓整個清單讀取失敗。
private struct Lossy<Wrapped: Decodable>: Decodable {
    let value: Wrapped?

    init(from decoder: Decoder) throws {
        value = try? Wrapped(from: decoder)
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
