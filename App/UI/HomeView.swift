import SwiftUI
import VoicecribeCore

/// 首頁：「說話，不要打字」、4 張統計卡、使用熱力圖、App 類別圓餅圖，右側顯示快捷鍵。
/// 視窗窄的時候，快捷鍵移到標題下方，統計卡改成兩欄。
struct HomeView: View {
    @EnvironmentObject var state: AppState
    /// 內容區的寬度（MainView 從視窗大小算出來的），用來決定版面。
    @Environment(\.pageWidth) private var width

    /// 快捷鍵欄的寬度與間距。
    private let sideColumnWidth: CGFloat = 200
    private let columnSpacing: CGFloat = 24
    /// 熱力圖卡片的內距（用來算熱力圖可用的寬度）。
    private let heatmapCardPadding: CGFloat = 18

    /// 內容區（扣掉左右留白）的寬度。
    private var contentWidth: CGFloat {
        min(width, Metrics.pageMaxWidth) - Metrics.pageHorizontalPadding * 2
    }

    /// 寬度不夠放右側欄時，改成上下排列。量到寬度之前先用寬版。
    private var isCompact: Bool {
        width > 0 && contentWidth < Metrics.homeWideContentWidth
    }

    /// 主要欄位的寬度，用來決定統計卡要排幾欄。
    private var mainColumnWidth: CGFloat {
        isCompact ? contentWidth : contentWidth - sideColumnWidth - columnSpacing
    }

    var body: some View {
        ScrollView {
            Group {
                if isCompact {
                    VStack(alignment: .leading, spacing: 16) {
                        title
                        ShortcutsCard(compact: true)
                        mainColumn
                    }
                } else {
                    HStack(alignment: .top, spacing: columnSpacing) {
                        VStack(alignment: .leading, spacing: 16) {
                            title
                            mainColumn
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        ShortcutsCard(compact: false)
                            .frame(width: sideColumnWidth)
                            .padding(.top, 60)
                    }
                }
            }
            // 內容寬度固定為算出來的可用寬度：裡面就算有東西太寬，也不會把整排卡片撐出視窗。
            .frame(width: width > 0 ? max(0, contentWidth) : nil, alignment: .topLeading)
            .pageContent()
        }
    }

    private var title: some View {
        Text("說話，不要打字")
            .font(.pageTitle)
            .padding(.bottom, 8)
    }

    @ViewBuilder
    private var mainColumn: some View {
        let stats = state.stats
        // 夠寬時 4 張卡排一列，否則 2 × 2。
        let columnCount = mainColumnWidth >= 640 ? 4 : 2

        Text("洞察")
            .font(.title2.weight(.semibold))
            .foregroundStyle(.secondary)

        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: columnCount), spacing: 14) {
            StatCard(value: Formatters.compact(stats.totalWords), unit: "字", title: "口述字數")
            DurationStatCard(seconds: stats.timeSaved, title: "節省時間")
            StatCard(value: "\(Int(stats.averageWPM.rounded()))", unit: "每分鐘字數", title: "平均口述速度")
            DurationStatCard(seconds: stats.totalDuration, title: "總口述時間")
        }

        HeatmapCard(stats: stats, availableWidth: mainColumnWidth - heatmapCardPadding * 2)

        CategoryCard()

        if state.settings.sttUseMock {
            Label("目前使用 Mock 轉寫，會插入範例文字。到 設定 › 服務 連接語音轉文字伺服器。", systemImage: "info.circle")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// 例如「20.8K 字」＋「口述字數」。
struct StatCard: View {
    var value: String
    var unit: String
    var title: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value)
                    .font(.system(size: 24, weight: .bold))
                    .contentTransition(.numericText())
                Text(unit)
                    .font(.system(size: 12, weight: .semibold))
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .animation(Motion.standard, value: value)
            Text(title)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

/// 例如「9 小時 31 分鐘」：數字大、單位小。
struct DurationStatCard: View {
    var seconds: TimeInterval
    var title: String

    private var parts: [(String, String)] {
        let total = Int(seconds.rounded())
        if total < 60 { return [("\(total)", "秒")] }
        let minutes = total / 60
        if minutes < 60 { return [("\(minutes)", "分鐘")] }
        return [("\(minutes / 60)", "小時"), ("\(minutes % 60)", "分鐘")]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                    Text(part.0)
                        .font(.system(size: 24, weight: .bold))
                        .contentTransition(.numericText())
                    Text(part.1)
                        .font(.system(size: 12, weight: .semibold))
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .animation(Motion.standard, value: Int(seconds.rounded()))
            Text(title)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

private struct HeatmapCard: View {
    @EnvironmentObject var state: AppState
    let stats: DictationStats
    /// 卡片內可以放熱力圖的寬度；0 代表不知道（熱力圖自己量）。
    var availableWidth: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                StreakNumber(value: stats.activeDays, title: "活躍天數")
                StreakNumber(value: stats.streakDays, title: "目前連續天數")
                StreakNumber(value: stats.longestStreak, title: "最長連續天數")
            }
            HeatmapView(entries: state.history, availableWidth: max(0, availableWidth))
        }
        .card(padding: 18)
    }
}

private struct StreakNumber: View {
    let value: Int
    let title: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("\(value)")
                    .font(.system(size: 24, weight: .bold))
                    .contentTransition(.numericText(value: Double(value)))
                    .animation(Motion.standard, value: value)
                Text("天")
                    .font(.system(size: 12, weight: .semibold))
            }
            Text(title)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct CategoryCard: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        let shares = StatsCalculator.categoryBreakdown(entries: state.history)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "chart.pie")
                    .foregroundStyle(.secondary)
                Text("使用情境")
                    .font(.headline)
            }
            Text("依你聽寫時所在的 App 類別，統計口述字數的比例。")
                .font(.callout)
                .foregroundStyle(.secondary)
            if shares.isEmpty {
                Text("還沒有資料。開始聽寫後這裡會顯示你最常在哪些地方用說的打字。")
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 20)
                    .transition(.opacity)
            } else {
                CategoryPieView(shares: shares)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.opacity)
            }
        }
        .animation(Motion.standard, value: shares.isEmpty)
        .card(padding: 18)
    }
}

/// 目前的口述快捷鍵與使用提示。寬版放在右側欄，窄版放在標題下方（橫向排列）。
private struct ShortcutsCard: View {
    @EnvironmentObject var state: AppState
    let compact: Bool

    var body: some View {
        Group {
            if compact {
                HStack(alignment: .center, spacing: 16) {
                    keys
                    Divider().frame(height: 28)
                    hint
                    Spacer(minLength: 0)
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    keys
                    Divider().padding(.vertical, 4)
                    hint
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 14)
    }

    private var keys: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("口述")
                .font(.callout)
                .foregroundStyle(.secondary)
            ForEach(state.settings.dictationHotkeys, id: \.self) { combo in
                HStack(spacing: 4) {
                    ForEach(combo.parts, id: \.self) { KeyCap(label: $0) }
                }
                .fixedSize()
            }
        }
    }

    private var hint: some View {
        Text("按一下開始說話，再按一下就會把文字輸入到游標位置。錄音中按 Esc 可以取消。")
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
