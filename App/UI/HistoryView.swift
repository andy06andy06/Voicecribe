import SwiftUI
import VoicecribeCore

/// 歷史紀錄：保留期限設定、隱私說明、依日期分組的轉錄列表（滑鼠移上去可複製、刪除）。
struct HistoryView: View {
    @EnvironmentObject var state: AppState
    @State private var confirmClear = false
    @State private var query = ""
    @State private var showSearch = false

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
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                infoCard

                if showSearch {
                    TextField("搜尋歷史紀錄", text: $query)
                        .textFieldStyle(.roundedBorder)
                }

                if state.history.isEmpty {
                    ContentUnavailableView("還沒有聽寫紀錄", systemImage: "clock", description: Text("完成的聽寫會出現在這裡，可以隨時複製。"))
                        .padding(.top, 40)
                } else if grouped.isEmpty {
                    ContentUnavailableView.search(text: query)
                        .padding(.top, 40)
                } else {
                    ForEach(grouped) { group in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(Formatters.day.string(from: group.day))
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            VStack(spacing: 0) {
                                ForEach(group.entries) { entry in
                                    if entry.id != group.entries.first?.id { Divider().padding(.leading, 12) }
                                    HistoryRow(entry: entry)
                                }
                            }
                            .background(
                                RoundedRectangle(cornerRadius: 12)
                                    .strokeBorder(Color.primary.opacity(0.08))
                            )
                        }
                    }
                }
            }
            .padding(.horizontal, 32)
            .padding(.vertical, 24)
            .frame(maxWidth: 1000, alignment: .leading)
        }
        .confirmationDialog("確定要刪除全部的歷史紀錄嗎？", isPresented: $confirmClear) {
            Button("全部刪除", role: .destructive) { state.clearHistory() }
        } message: {
            Text("這個動作無法復原，首頁的統計數字也會歸零。")
        }
    }

    private var header: some View {
        HStack {
            Text("歷史紀錄")
                .font(.system(size: 34, weight: .bold))
            Spacer()
            Button {
                showSearch.toggle()
                if !showSearch { query = "" }
            } label: {
                Image(systemName: "magnifyingglass")
            }
            .buttonStyle(.borderless)
            .help("搜尋")
            Menu {
                Button("全部刪除…", role: .destructive) { confirmClear = true }
                    .disabled(state.history.isEmpty)
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
    }

    private var infoCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Label("保留歷史紀錄", systemImage: "externaldrive")
                        .font(.headline)
                    Text("選擇在這台 Mac 上保留歷史紀錄的時間。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Picker("", selection: $state.settings.historyRetention) {
                    ForEach(HistoryRetention.allCases, id: \.self) { retention in
                        Text(retention.displayName).tag(retention)
                    }
                }
                .labelsHidden()
                .frame(width: 140)
            }
            Divider()
            VStack(alignment: .leading, spacing: 4) {
                Label("您的資料保持私密", systemImage: "lock")
                    .font(.headline)
                Text("轉錄內容只存在這台 Mac 上（不保存錄音），語音只會送到你設定的本地伺服器。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .card()
    }
}

/// 一筆紀錄：時間＋文字；滑鼠移上去時顯示複製與更多操作。
struct HistoryRow: View {
    @EnvironmentObject var state: AppState
    @Environment(\.coordinator) private var coordinator
    let entry: HistoryEntry
    @State private var hovering = false
    @State private var copied = false
    @State private var showRaw = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(Formatters.time.string(from: entry.date))
                .font(.system(size: 12).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 64, alignment: .leading)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 4) {
                Text(showRaw ? entry.rawText : entry.finalText)
                    .textSelection(.enabled)
                    .foregroundStyle(showRaw ? HierarchicalShapeStyle.secondary : HierarchicalShapeStyle.primary)
                    .fixedSize(horizontal: false, vertical: true)
                if hovering || showRaw, let app = entry.appName {
                    Text(showRaw ? "\(app) · 原始轉寫" : app)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 6) {
                Button {
                    coordinator?.copy(showRaw ? entry.rawText : entry.finalText)
                    copied = true
                    Task {
                        try? await Task.sleep(nanoseconds: 1_200_000_000)
                        copied = false
                    }
                } label: {
                    Label(copied ? "已複製" : "複製", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Menu {
                    Button("複製原始轉寫") { coordinator?.copy(entry.rawText) }
                    if entry.polished {
                        Button(showRaw ? "顯示潤飾後文字" : "顯示原始轉寫") { showRaw.toggle() }
                    }
                    Divider()
                    Button("刪除", role: .destructive) { state.deleteHistory(entry.id) }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            }
            .opacity(hovering || copied ? 1 : 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(hovering ? Color.primary.opacity(0.04) : Color.clear)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .contextMenu {
            Button("複製") { coordinator?.copy(entry.finalText) }
            Button("複製原始轉寫") { coordinator?.copy(entry.rawText) }
            Divider()
            Button("刪除", role: .destructive) { state.deleteHistory(entry.id) }
        }
    }
}
