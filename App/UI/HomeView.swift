import SwiftUI
import VoicecribeCore

/// 首頁：「說話，不要打字」、4 張統計卡、使用熱力圖、App 類別圓餅圖，右側顯示快捷鍵。
struct HomeView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        let stats = state.stats
        ScrollView {
            HStack(alignment: .top, spacing: 24) {
                VStack(alignment: .leading, spacing: 16) {
                    Text("說話，不要打字")
                        .font(.pageTitle)
                        .padding(.bottom, 8)

                    Text("洞察")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(.secondary)

                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 14) {
                        StatCard(value: Formatters.compact(stats.totalWords), unit: "字", title: "口述字數")
                        DurationStatCard(seconds: stats.timeSaved, title: "節省時間")
                        StatCard(value: "\(Int(stats.averageWPM.rounded()))", unit: "每分鐘字數", title: "平均口述速度")
                        DurationStatCard(seconds: stats.totalDuration, title: "總口述時間")
                    }

                    HeatmapCard(stats: stats)

                    CategoryCard()

                    if state.settings.sttUseMock {
                        Label("目前使用 Mock 轉寫，會插入範例文字。到 設定 › 服務 串接 Cohere Transcribe 2。", systemImage: "info.circle")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: 820, alignment: .leading)

                ShortcutsColumn()
                    .frame(width: 190)
            }
            .padding(.horizontal, 32)
            .padding(.vertical, 24)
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
            .animation(Motion.standard, value: value)
            Text(title)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(hoverable: true)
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
            .animation(Motion.standard, value: Int(seconds.rounded()))
            Text(title)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(hoverable: true)
    }
}

private struct HeatmapCard: View {
    @EnvironmentObject var state: AppState
    let stats: DictationStats

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                StreakNumber(value: stats.activeDays, title: "活躍天數")
                StreakNumber(value: stats.streakDays, title: "目前連續天數")
                StreakNumber(value: stats.longestStreak, title: "最長連續天數")
            }
            HeatmapView(entries: state.history)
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
                    .frame(height: 200)
                    .transition(.opacity)
            }
        }
        .animation(Motion.standard, value: shares.isEmpty)
        .card(padding: 18)
    }
}

/// 右側欄：目前的口述快捷鍵與使用提示。
private struct ShortcutsColumn: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("口述")
                .font(.callout)
                .foregroundStyle(.secondary)
            ForEach(state.settings.dictationHotkeys, id: \.self) { combo in
                HStack(spacing: 4) {
                    ForEach(combo.parts, id: \.self) { KeyCap(label: $0) }
                }
            }
            Divider().padding(.vertical, 4)
            Text("按一下開始說話，再按一下就會把文字輸入到游標位置。錄音中按 Esc 可以取消。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 14)
        .padding(.top, 60)
    }
}
