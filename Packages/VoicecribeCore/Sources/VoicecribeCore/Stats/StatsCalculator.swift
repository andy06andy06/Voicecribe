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
    /// 總口述（錄音）秒數。
    public var totalDuration: TimeInterval
    /// 和打字相比節省的秒數。
    public var timeSaved: TimeInterval
    /// 平均口述速度（字／分鐘）。
    public var averageWPM: Double
    /// 目前連續使用天數（今天沒用的話從昨天往回算）。
    public var streakDays: Int
    /// 有使用的天數。
    public var activeDays: Int
    /// 最長連續使用天數。
    public var longestStreak: Int

    public static let empty = DictationStats(
        totalDictations: 0, totalWords: 0, totalDuration: 0, timeSaved: 0,
        averageWPM: 0, streakDays: 0, activeDays: 0, longestStreak: 0
    )
}

/// 熱力圖的一格（一天）。
public struct HeatmapDay: Equatable, Sendable, Identifiable {
    public var date: Date
    public var words: Int
    /// 0 = 沒有使用，1...4 = 由少到多。
    public var level: Int
    /// 今天之後的日期（畫成空白）。
    public var isFuture: Bool

    public var id: Date { date }
}

/// 熱力圖的一欄（一週，週日到週六）。
public struct HeatmapWeek: Equatable, Sendable, Identifiable {
    public var days: [HeatmapDay]
    public var id: Date { days.first?.date ?? .distantPast }
    public var startDate: Date { days.first?.date ?? .distantPast }
}

/// 某個 App 類別的使用占比。
public struct CategoryShare: Equatable, Sendable, Identifiable {
    public var category: AppCategory
    public var words: Int
    public var fraction: Double
    public var id: AppCategory { category }
}

public enum StatsCalculator {
    public static func compute(
        entries: [HistoryEntry],
        typingWPM: Double = 40,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> DictationStats {
        guard !entries.isEmpty else { return .empty }

        let words = entries.reduce(0) { $0 + WordCounter.count($1.text) }
        let duration = entries.reduce(0) { $0 + max(0, $1.duration) }
        let typingSeconds = typingWPM > 0 ? Double(words) / typingWPM * 60 : 0
        let saved = max(0, typingSeconds - duration)
        let wpm = duration > 0 ? Double(words) / (duration / 60) : 0
        let dates = entries.map(\.date)

        return DictationStats(
            totalDictations: entries.count,
            totalWords: words,
            totalDuration: duration,
            timeSaved: saved,
            averageWPM: wpm,
            streakDays: streak(dates: dates, now: now, calendar: calendar),
            activeDays: Set(dates.map { calendar.startOfDay(for: $0) }).count,
            longestStreak: longestStreak(dates: dates, calendar: calendar)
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

    public static func longestStreak(dates: [Date], calendar: Calendar) -> Int {
        let days = Set(dates.map { calendar.startOfDay(for: $0) }).sorted()
        guard var previous = days.first else { return 0 }
        var longest = 1
        var current = 1
        for day in days.dropFirst() {
            if let next = calendar.date(byAdding: .day, value: 1, to: previous),
               calendar.isDate(next, inSameDayAs: day) {
                current += 1
            } else {
                current = 1
            }
            longest = max(longest, current)
            previous = day
        }
        return longest
    }

    /// 熱力圖資料：最近 `weeks` 週，每週從週日開始，最後一週包含今天。
    public static func heatmap(
        entries: [HistoryEntry],
        weeks: Int,
        weeksBack: Int = 0,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [HeatmapWeek] {
        guard weeks > 0 else { return [] }
        var cal = calendar
        cal.firstWeekday = 1 // 週日

        var wordsByDay: [Date: Int] = [:]
        for entry in entries {
            wordsByDay[cal.startOfDay(for: entry.date), default: 0] += WordCounter.count(entry.text)
        }

        let today = cal.startOfDay(for: now)
        let weekday = cal.component(.weekday, from: today) // 1 = 週日
        // 翻頁（weeksBack）只移動顯示的範圍，「今天」不變：以前的日子都不是未來
        guard let thisWeekStart = cal.date(byAdding: .day, value: -(weekday - 1), to: today),
              let firstWeekStart = cal.date(byAdding: .day, value: -7 * (weeksBack + weeks - 1), to: thisWeekStart) else {
            return []
        }

        let thresholds = levelThresholds(Array(wordsByDay.values))
        var result: [HeatmapWeek] = []
        for w in 0..<weeks {
            var days: [HeatmapDay] = []
            for d in 0..<7 {
                guard let date = cal.date(byAdding: .day, value: w * 7 + d, to: firstWeekStart) else { continue }
                let words = wordsByDay[date] ?? 0
                days.append(HeatmapDay(
                    date: date,
                    words: words,
                    level: level(for: words, thresholds: thresholds),
                    isFuture: date > today
                ))
            }
            result.append(HeatmapWeek(days: days))
        }
        return result
    }

    /// 用有使用的日子的字數分佈（25%、50%、75%）切出 4 個等級。
    static func levelThresholds(_ values: [Int]) -> [Int] {
        let sorted = values.filter { $0 > 0 }.sorted()
        guard !sorted.isEmpty else { return [] }
        func percentile(_ p: Double) -> Int {
            sorted[min(sorted.count - 1, Int(Double(sorted.count - 1) * p))]
        }
        return [percentile(0.25), percentile(0.5), percentile(0.75)]
    }

    static func level(for words: Int, thresholds: [Int]) -> Int {
        guard words > 0 else { return 0 }
        guard thresholds.count == 3 else { return 1 }
        if words <= thresholds[0] { return 1 }
        if words <= thresholds[1] { return 2 }
        if words <= thresholds[2] { return 3 }
        return 4
    }

    /// 依前景 App 類別統計字數占比，由多到少排序。
    public static func categoryBreakdown(entries: [HistoryEntry]) -> [CategoryShare] {
        var words: [AppCategory: Int] = [:]
        for entry in entries {
            words[AppCategory.category(forBundleID: entry.appBundleID), default: 0] += WordCounter.count(entry.text)
        }
        let total = words.values.reduce(0, +)
        guard total > 0 else { return [] }
        return words
            .filter { $0.value > 0 }
            .map { CategoryShare(category: $0.key, words: $0.value, fraction: Double($0.value) / Double(total)) }
            .sorted { $0.words != $1.words ? $0.words > $1.words : $0.category.rawValue < $1.category.rawValue }
    }
}
