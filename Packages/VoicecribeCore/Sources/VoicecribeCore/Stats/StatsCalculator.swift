import Foundation

/// 字數計算：中日韓文字每個字算 1，英文、數字以連續字串算 1 個詞。
public enum WordCounter {
    public static func count(_ text: String) -> Int {
        var total = 0
        var inWord = false
        for scalar in text.unicodeScalars {
            if isCJK(scalar) {
                total += 1
                inWord = false
            } else if scalar.properties.isAlphabetic || (48...57).contains(scalar.value) || (scalar == "'" && inWord) {
                if !inWord {
                    total += 1
                    inWord = true
                }
            } else {
                inWord = false
            }
        }
        return total
    }

    static func isCJK(_ s: Unicode.Scalar) -> Bool {
        switch s.value {
        case 0x4E00...0x9FFF,   // CJK Unified Ideographs
             0x3400...0x4DBF,   // Extension A
             0x20000...0x2EBEF, // Extensions B–F
             0xF900...0xFAFF,   // Compatibility Ideographs
             0x3040...0x309F,   // Hiragana
             0x30A0...0x30FF,   // Katakana
             0xAC00...0xD7AF:   // Hangul
            return true
        default:
            return false
        }
    }
}

public struct DictationStats: Equatable, Sendable {
    public var totalDictations: Int
    public var totalWords: Int
    /// 總錄音秒數。
    public var totalDuration: TimeInterval
    /// 和打字相比節省的秒數。
    public var timeSaved: TimeInterval
    /// 平均說話速度（字／分鐘）。
    public var averageWPM: Double
    /// 連續有使用的天數（今天沒用的話從昨天往回算）。
    public var streakDays: Int

    public static let empty = DictationStats(totalDictations: 0, totalWords: 0, totalDuration: 0, timeSaved: 0, averageWPM: 0, streakDays: 0)
}

public enum StatsCalculator {
    public static func compute(
        entries: [HistoryEntry],
        typingWPM: Double = 40,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> DictationStats {
        guard !entries.isEmpty else { return .empty }

        let words = entries.reduce(0) { $0 + WordCounter.count($1.finalText) }
        let duration = entries.reduce(0) { $0 + max(0, $1.duration) }
        let typingSeconds = typingWPM > 0 ? Double(words) / typingWPM * 60 : 0
        let saved = max(0, typingSeconds - duration)
        let wpm = duration > 0 ? Double(words) / (duration / 60) : 0

        return DictationStats(
            totalDictations: entries.count,
            totalWords: words,
            totalDuration: duration,
            timeSaved: saved,
            averageWPM: wpm,
            streakDays: streak(dates: entries.map(\.date), now: now, calendar: calendar)
        )
    }

    public static func streak(dates: [Date], now: Date, calendar: Calendar) -> Int {
        let days = Set(dates.map { calendar.startOfDay(for: $0) })
        var day = calendar.startOfDay(for: now)
        if !days.contains(day) {
            guard let yesterday = calendar.date(byAdding: .day, value: -1, to: day), days.contains(yesterday) else { return 0 }
            day = yesterday
        }
        var count = 0
        while days.contains(day) {
            count += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: day) else { break }
            day = previous
        }
        return count
    }
}
