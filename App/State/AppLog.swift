import Foundation

/// 記錄檔：錯誤和每次口述各階段花的時間，寫在 ~/Library/Logs/Voicecribe/voicecribe.log，
/// 「主控台」App 的「記錄報告」也看得到。超過 1 MB 時把舊的改名成 voicecribe.log.old 再重新開始。
enum AppLog {
    static let fileURL: URL = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Logs/Voicecribe/voicecribe.log")

    private static let queue = DispatchQueue(label: "Voicecribe.AppLog")
    private static let maxSize = 1_000_000

    static func info(_ message: String) {
        write("INFO", message)
    }

    static func error(_ message: String) {
        write("ERROR", message)
    }

    /// 確定記錄檔存在（「在 Finder 中顯示」之前呼叫）。
    static func ensureFileExists() {
        queue.sync {
            guard !FileManager.default.fileExists(atPath: fileURL.path) else { return }
            append("\(timestamp(Date())) [INFO] 建立記錄檔\n")
        }
    }

    private static func write(_ level: String, _ message: String) {
        NSLog("Voicecribe: %@", message)
        let date = Date()
        queue.async {
            append("\(timestamp(date)) [\(level)] \(message)\n")
        }
    }

    /// 只在 queue 上呼叫。
    private static func append(_ line: String) {
        let fileManager = FileManager.default
        try? fileManager.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let size = (try? fileManager.attributesOfItem(atPath: fileURL.path))?[.size] as? Int, size > maxSize {
            let old = fileURL.appendingPathExtension("old")
            try? fileManager.removeItem(at: old)
            try? fileManager.moveItem(at: fileURL, to: old)
        }
        let data = Data(line.utf8)
        if let handle = try? FileHandle(forWritingTo: fileURL) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: fileURL)
        }
    }

    /// 只在 queue 上呼叫（DateFormatter 不要同時在多個執行緒用）。
    private static func timestamp(_ date: Date) -> String {
        formatter.string(from: date)
    }

    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS ZZZZZ"
        return formatter
    }()
}
