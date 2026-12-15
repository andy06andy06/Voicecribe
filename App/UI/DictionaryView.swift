import SwiftUI
import VoicecribeCore

/// 字典：詞彙卡片（欄數依視窗寬度自動調整），右上角「新增詞彙」與搜尋；滑鼠移到卡片上可編輯或刪除。
struct DictionaryView: View {
    @EnvironmentObject var state: AppState
    @State private var showAdd = false
    @State private var editing: DictionaryTerm?
    @State private var showSearch = false
    @State private var query = ""
    @FocusState private var searchFocused: Bool

    private var filtered: [DictionaryTerm] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return state.dictionary }
        return state.dictionary.filter { $0.term.localizedCaseInsensitiveContains(q) }
    }

    private var dictionaryDescription: String {
        let settings = state.settings
        let detail: String
        if !settings.polishEnabled {
            detail = "開啟「口述後潤飾」後，文字模型會照這些寫法整理。"
        } else if settings.llmSendDictionary {
            detail = "潤飾時會把這些詞送給文字模型，請它照這些寫法。"
        } else {
            detail = "目前沒有送給文字模型；可以在 設定 › 服務 › ② 文字模型 › 進階設定 開啟「送出字典詞彙」。"
        }
        return "加入人名、公司或產品名稱、專業術語。" + detail
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("字典")
                        .font(.pageTitle)
                    Spacer()
                    Button {
                        setSearch(!showSearch)
                    } label: {
                        Image(systemName: "magnifyingglass")
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(HoverIconButtonStyle())
                    .help("搜尋")
                    Button("新增詞彙") { showAdd = true }
                        .buttonStyle(.borderedProminent)
                }

                Text(dictionaryDescription)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if showSearch {
                    TextField("搜尋字典", text: $query)
                        .textFieldStyle(.roundedBorder)
                        .focused($searchFocused)
                        .onExitCommand { setSearch(false) }
                        .transition(Motion.reveal)
                }

                if state.dictionary.isEmpty {
                    ContentUnavailableView {
                        Label("字典是空的", systemImage: "book.closed")
                    } description: {
                        Text("新增常用的專有名詞，讓轉寫結果更準確。")
                    } actions: {
                        Button("新增詞彙") { showAdd = true }
                    }
                    .padding(.top, 40)
                    .transition(.opacity)
                } else if filtered.isEmpty {
                    ContentUnavailableView.search(text: query)
                        .padding(.top, 40)
                        .transition(.opacity)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 10)], spacing: 10) {
                        ForEach(filtered) { term in
                            TermCard(term: term, onEdit: { editing = term })
                                .transition(Motion.pop)
                        }
                    }
                }
            }
            .pageContent()
            .animation(Motion.standard, value: filtered.map(\.id))
            .animation(Motion.standard, value: state.dictionary.isEmpty)
        }
        .sheet(isPresented: $showAdd) {
            TermEditor(title: "新增詞彙", initial: "") { text in
                state.addTerm(text, note: nil)
            }
        }
        .sheet(item: $editing) { term in
            TermEditor(title: "編輯詞彙", initial: term.term) { text in
                state.updateTerm(term.id, term: text)
            }
        }
    }

    /// 打開時把游標放進搜尋框；關閉時清空搜尋。
    private func setSearch(_ open: Bool) {
        withAnimation(Motion.quick) {
            showSearch = open
            if !open { query = "" }
        }
        if open {
            DispatchQueue.main.async { searchFocused = true }
        }
    }
}

private struct TermCard: View {
    @EnvironmentObject var state: AppState
    let term: DictionaryTerm
    let onEdit: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "pencil.line")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(term.term)
                .lineLimit(1)
                .truncationMode(.tail)
                .textSelection(.enabled)
            Spacer(minLength: 4)
            // 一直保留按鈕的位置，只切換透明度，滑鼠移上去時文字才不會被擠開。
            HStack(spacing: 6) {
                Button(action: onEdit) {
                    Image(systemName: "square.and.pencil")
                }
                .buttonStyle(.borderless)
                .help("編輯")
                Button(action: delete) {
                    Image(systemName: "minus.circle")
                }
                .buttonStyle(.borderless)
                .help("刪除")
            }
            .opacity(hovering ? 1 : 0)
            .allowsHitTesting(hovering)
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
        .background(
            RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous)
                .fill(Color.primary.opacity(0.04))
                .overlay(
                    RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous)
                        .strokeBorder(Color.primary.opacity(Metrics.hairline))
                )
        )
        .onHover { hovering = $0 }
        .animation(Motion.hover, value: hovering)
        .contextMenu {
            Button("編輯", action: onEdit)
            Button("刪除", role: .destructive, action: delete)
        }
    }

    private func delete() {
        withAnimation(Motion.standard) {
            state.deleteTerm(term.id)
        }
    }
}

/// 新增或編輯詞彙的小視窗。onSave 回傳 false 代表空白或重複。
private struct TermEditor: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let initial: String
    let onSave: (String) -> Bool
    @State private var text = ""
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(.title3.weight(.semibold))
            TextField("例如：Voicecribe、王小明、Kubernetes", text: $text)
                .textFieldStyle(.roundedBorder)
                .onSubmit(save)
            if let error {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .transition(Motion.reveal)
            }
            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("儲存", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 380)
        .animation(Motion.standard, value: error)
        .onAppear { text = initial }
    }

    private func save() {
        if onSave(text) {
            dismiss()
        } else {
            error = "這個詞彙是空白的，或已經在字典裡了。"
        }
    }
}
