import Foundation

/// 節日：決定首頁和開場動畫要不要換上節日裝飾。只看使用者電腦的當地日期，不連網。
public enum Holidays {
    /// 12 月 20 日到 26 日（含）算聖誕期間。
    public static func isChristmasSeason(_ date: Date = Date(), calendar: Calendar = .current) -> Bool {
        let parts = calendar.dateComponents([.month, .day], from: date)
        guard parts.month == 12, let day = parts.day else { return false }
        return (20...26).contains(day)
    }
}
