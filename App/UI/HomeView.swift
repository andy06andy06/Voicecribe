import SwiftUI
import VoicecribeCore

struct HomeView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        let stats = state.stats
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("歡迎使用 Voicecribe")
                        .font(.largeTitle.weight(.bold))
                    Text("在任何 App 裡按一下 \(state.settings.hotkey.displayName) 開始說話，再按一下就會把文字輸入到游標位置。按 Esc 取消。")
                        .foregroundStyle(.secondary)
                }

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 14)], spacing: 14) {
                    StatCard(title: "聽寫字數", value: Formatters.number(stats.totalWords), icon: "text.word.spacing")
                    StatCard(title: "節省時間", value: Formatters.duration(stats.timeSaved), icon: "hourglass")
                    StatCard(title: "平均速度", value: "\(Int(stats.averageWPM.rounded())) 字/分", icon: "speedometer")
                    StatCard(title: "連續使用", value: "\(stats.streakDays) 天", icon: "flame")
                    StatCard(title: "聽寫次數", value: Formatters.number(stats.totalDictations), icon: "mic")
                }

                if !state.settings.polishEnabled || state.settings.sttUseMock {
                    VStack(alignment: .leading, spacing: 6) {
                        if state.settings.sttUseMock {
                            Label("目前使用 Mock 轉寫（Transcribe 2 API 尚未串接），會插入範例文字。", systemImage: "info.circle")
                        }
                        if !state.settings.polishEnabled {
                            Label("AI 潤飾已關閉，會直接插入原始轉寫。", systemImage: "info.circle")
                        }
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text("最近的聽寫")
                        .font(.title3.weight(.semibold))
                    if state.history.isEmpty {
                        Text("還沒有紀錄。試著在任何輸入框按一下 \(state.settings.hotkey.displayName) 說幾句話吧！")
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 8)
                    } else {
                        ForEach(state.history.prefix(5)) { entry in
                            HistoryRow(entry: entry)
                            Divider()
                        }
                    }
                }
            }
            .padding(28)
            .frame(maxWidth: 820, alignment: .leading)
        }
    }
}

struct StatCard: View {
    var title: String
    var value: String
    var icon: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(.tint)
            Text(value)
                .font(.title2.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(title)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(Color(nsColor: .controlBackgroundColor))
                .shadow(color: .black.opacity(0.06), radius: 3, y: 1)
        )
    }
}
