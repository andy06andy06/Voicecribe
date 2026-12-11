import SwiftUI
import VoicecribeCore

/// 每日使用熱力圖：7 列（週日到週六）× N 週，可以用左右箭頭往前後翻。
struct HeatmapView: View {
    let entries: [HistoryEntry]

    /// 一次顯示的週數。
    var visibleWeeks = 30
    /// 往前翻了幾頁（0 = 最新）。
    @State private var page = 0
    @State private var hovered: HeatmapDay?

    private let cell: CGFloat = 14
    private let gap: CGFloat = 4
    private static let weekdayLabels = ["S", "M", "T", "W", "T", "F", "S"]
    private static let monthNames = ["一月", "二月", "三月", "四月", "五月", "六月", "七月", "八月", "九月", "十月", "十一月", "十二月"]

    private var weeks: [HeatmapWeek] {
        let now = Calendar.current.date(byAdding: .day, value: -7 * visibleWeeks * page, to: Date()) ?? Date()
        return StatsCalculator.heatmap(entries: entries, weeks: visibleWeeks, now: now)
    }

    private var canGoBack: Bool {
        guard let oldest = entries.map(\.date).min(), let first = weeks.first?.startDate else { return false }
        return oldest < first
    }

    var body: some View {
        let weeks = self.weeks
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: gap) {
                // 星期標籤
                VStack(spacing: gap) {
                    ForEach(0..<7, id: \.self) { i in
                        Text(Self.weekdayLabels[i])
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 12, height: cell)
                    }
                }
                ForEach(weeks) { week in
                    VStack(spacing: gap) {
                        ForEach(week.days) { day in
                            DayCell(day: day, size: cell)
                                .onHover { inside in
                                    if inside { hovered = day } else if hovered == day { hovered = nil }
                                }
                        }
                    }
                }
            }

            // 月份標籤：在每個月的第一週下方標示
            HStack(spacing: gap) {
                Color.clear.frame(width: 12, height: 12)
                ForEach(Array(weeks.enumerated()), id: \.offset) { index, week in
                    Text(monthLabel(for: week, index: index, in: weeks))
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                        .fixedSize()
                        .frame(width: cell, alignment: .leading)
                }
            }

            HStack(spacing: 6) {
                Button { withAnimation(Motion.standard) { page += 1 } } label: { Image(systemName: "chevron.left") }
                    .buttonStyle(.borderless)
                    .disabled(!canGoBack)
                Button { withAnimation(Motion.standard) { page = max(0, page - 1) } } label: { Image(systemName: "chevron.right") }
                    .buttonStyle(.borderless)
                    .disabled(page == 0)

                if let hovered {
                    Text("\(Formatters.fullDate.string(from: hovered.date))：\(hovered.words) 字")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .transition(.opacity)
                }

                Spacer()

                Text("較少").font(.caption2).foregroundStyle(.secondary)
                ForEach(1...4, id: \.self) { level in
                    RoundedRectangle(cornerRadius: 3)
                        .fill(DayCell.color(for: level))
                        .frame(width: 10, height: 10)
                }
                Text("較多").font(.caption2).foregroundStyle(.secondary)
            }
            .font(.caption)
            .animation(Motion.hover, value: hovered)
        }
    }

    private func monthLabel(for week: HeatmapWeek, index: Int, in weeks: [HeatmapWeek]) -> String {
        let calendar = Calendar.current
        let month = calendar.component(.month, from: week.startDate)
        if index == 0 { return "" }
        let previousMonth = calendar.component(.month, from: weeks[index - 1].startDate)
        return month != previousMonth ? Self.monthNames[month - 1] : ""
    }
}

private struct DayCell: View {
    let day: HeatmapDay
    let size: CGFloat

    static func color(for level: Int) -> Color {
        switch level {
        case 1: return Color.blue.opacity(0.3)
        case 2: return Color.blue.opacity(0.5)
        case 3: return Color.blue.opacity(0.75)
        case 4: return Color.blue
        default: return Color.primary.opacity(0.08)
        }
    }

    var body: some View {
        RoundedRectangle(cornerRadius: 3, style: .continuous)
            .fill(day.isFuture ? Color.clear : Self.color(for: day.level))
            .frame(width: size, height: size)
            .help(day.isFuture ? "" : "\(Formatters.fullDate.string(from: day.date))：\(day.words) 字")
    }
}
