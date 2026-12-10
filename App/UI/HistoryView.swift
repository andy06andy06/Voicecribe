import SwiftUI
import VoicecribeCore

struct HistoryView: View {
    @EnvironmentObject var state: AppState
    @State private var query = ""
    @State private var confirmClear = false

    private struct DayGroup: Identifiable {
        var day: Date
        var entries: [HistoryEntry]
        var id: Date { day }
    }

    private var grouped: [DayGroup] {
        let calendar = Calendar.current
        let filtered = HistoryLog.search(state.history, query: query)
        let groups = Dictionary(grouping: filtered) { calendar.startOfDay(for: $0.date) }
        return groups
            .map { DayGroup(day: $0.key, entries: $0.value.sorted { $0.date > $1.date }) }
            .sorted { $0.day > $1.day }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("歷史紀錄")
                    .font(.title2.weight(.bold))
                Spacer()
                TextField("搜尋", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 220)
                Button("全部清除", role: .destructive) { confirmClear = true }
                    .disabled(state.history.isEmpty)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)

            Divider()

            if state.history.isEmpty {
                ContentUnavailableView("還沒有聽寫紀錄", systemImage: "clock", description: Text("完成的聽寫會出現在這裡。"))
            } else if grouped.isEmpty {
                ContentUnavailableView.search(text: query)
            } else {
                List {
                    ForEach(grouped) { group in
                        Section(Formatters.day.string(from: group.day)) {
                            ForEach(group.entries) { entry in
                                HistoryRow(entry: entry, showActions: true)
                            }
                        }
                    }
                }
                .listStyle(.inset)
            }
        }
        .confirmationDialog("確定要刪除全部的歷史紀錄嗎？", isPresented: $confirmClear) {
            Button("全部刪除", role: .destructive) { state.clearHistory() }
        } message: {
            Text("這個動作無法復原。首頁的統計數字也會歸零。")
        }
    }
}

struct HistoryRow: View {
    @EnvironmentObject var state: AppState
    @Environment(\.coordinator) private var coordinator
    let entry: HistoryEntry
    var showActions = false
    @State private var showRaw = false
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(Formatters.time.string(from: entry.date))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                if let app = entry.appName {
                    Text(app)
                        .font(.caption)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.secondary.opacity(0.15)))
                }
                if entry.polished {
                    Image(systemName: "sparkles")
                        .font(.caption)
                        .foregroundStyle(.tint)
                        .help("已經過 AI 潤飾")
                }
                Text(Formatters.duration(entry.duration))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                Spacer()
                if showActions {
                    if entry.polished {
                        Button(showRaw ? "顯示潤飾後" : "顯示原始轉寫") { showRaw.toggle() }
                            .buttonStyle(.link)
                            .font(.caption)
                    }
                    Button {
                        coordinator?.copy(showRaw ? entry.rawText : entry.finalText)
                        copied = true
                        Task {
                            try? await Task.sleep(nanoseconds: 1_200_000_000)
                            copied = false
                        }
                    } label: {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    }
                    .buttonStyle(.borderless)
                    .help("複製")
                    Button {
                        state.deleteHistory(entry.id)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .help("刪除")
                }
            }
            Text(showRaw ? entry.rawText : entry.finalText)
                .textSelection(.enabled)
                .foregroundStyle(showRaw ? HierarchicalShapeStyle.secondary : HierarchicalShapeStyle.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 4)
        .contextMenu {
            Button("複製") { coordinator?.copy(entry.finalText) }
            Button("複製原始轉寫") { coordinator?.copy(entry.rawText) }
            Divider()
            Button("刪除", role: .destructive) { state.deleteHistory(entry.id) }
        }
    }
}
