import SwiftUI
import VoicecribeCore

/// 打開過的模型清單先記在這裡，下次打開時立刻顯示，同時在背景重新取得。
@MainActor
enum ModelListCache {
    private static var lists: [String: ModelList] = [:]

    static func key(endpoint: String, apiKey: String, kind: ModelKind) -> String {
        "\(kind)\n\(endpoint.trimmingCharacters(in: .whitespacesAndNewlines))\n\(apiKey)"
    }

    static func get(_ key: String) -> ModelList? { lists[key] }
    static func set(_ list: ModelList, for key: String) { lists[key] = list }
}

/// 模型名稱欄位右邊的按鈕：上下箭頭，和 macOS 的彈出式選單一樣。
struct ModelPickerButton: View {
    let isOpen: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(isOpen ? Color.accentColor : Color.secondary)
                .frame(width: 22, height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.primary.opacity(hovering || isOpen ? 0.1 : 0.05))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.1))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(Motion.hover, value: hovering)
        .help("從伺服器上的模型選")
        .accessibilityLabel("選擇模型")
    }
}

/// 模型清單的浮出面板：上方搜尋，中間是模型（目前使用的打勾），下方是分類說明和重新整理。
/// 上下鍵移動、Return 選取、Esc 關閉；搜尋字不在清單上時可以直接用這個名稱。
struct ModelPickerPopover: View {
    @Binding var selection: String
    let endpoint: String
    let apiKey: String
    let kind: ModelKind
    let close: () -> Void

    private enum Phase: Equatable {
        case loading
        case loaded(ModelList)
        case failed(String)
    }

    @State private var phase: Phase = .loading
    @State private var refreshing = false
    @State private var query = ""
    @State private var highlighted: String?
    @State private var reload = 0
    @FocusState private var searchFocused: Bool

    private static let width: CGFloat = 300
    private static let rowHeight: CGFloat = 26
    private static let maxListHeight: CGFloat = 300
    /// 「使用自己輸入的名稱」那一列的 id，不會和模型名稱撞到。
    private static let customID = "\u{0}custom"

    private var cacheKey: String { ModelListCache.key(endpoint: endpoint, apiKey: apiKey, kind: kind) }

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var results: [String] {
        guard case .loaded(let list) = phase else { return [] }
        return ModelCatalog.search(list.names, query: query)
    }

    /// 搜尋字不是清單上的名稱時，多一列「使用「…」」。
    private var customName: String? {
        let q = trimmedQuery
        guard !q.isEmpty else { return nil }
        if case .loaded(let list) = phase, list.names.contains(q) { return nil }
        return q
    }

    /// 可以用鍵盤移動到的列，依畫面上的順序。
    private var rowIDs: [String] {
        results + (customName == nil ? [] : [Self.customID])
    }

    var body: some View {
        VStack(spacing: 0) {
            searchField
                .padding(10)
            Divider()
            content
            Divider()
            footer
        }
        .frame(width: Self.width)
        .task(id: reload) { await load() }
        .onAppear { searchFocused = true }
    }

    // MARK: - 搜尋

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            TextField("搜尋或輸入模型名稱", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($searchFocused)
                .onSubmit(chooseHighlighted)
                .onKeyPress(.downArrow) { move(by: 1); return .handled }
                .onKeyPress(.upArrow) { move(by: -1); return .handled }
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除搜尋")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.primary.opacity(0.06))
        )
        .onChange(of: query) { _, _ in
            // 搜尋結果變了：反白第一個結果
            highlighted = rowIDs.first
        }
    }

    // MARK: - 清單

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .loading:
            VStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("正在取得模型清單…")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 110)
        case .failed(let message):
            VStack(spacing: 0) {
                VStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 18))
                        .foregroundStyle(.orange)
                    Text(message)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("重試") { reload += 1 }
                        .controlSize(.small)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity)
                if let customName {
                    customRow(customName)
                        .padding(.horizontal, 6)
                        .padding(.bottom, 6)
                }
            }
        case .loaded(let list):
            listView(list)
        }
    }

    private func listView(_ list: ModelList) -> some View {
        let names = results
        let rows = names.count + (customName == nil ? 0 : 1)
        let emptyHeight: CGFloat = names.isEmpty && customName == nil ? 60 : 0
        let height = min(Self.maxListHeight, 6 + 24 + CGFloat(rows) * Self.rowHeight + emptyHeight + 6)

        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(header(list))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .frame(height: 24, alignment: .bottomLeading)

                    if names.isEmpty && customName == nil {
                        Text(list.names.isEmpty ? "伺服器沒有回傳任何模型。" : "沒有符合的模型。")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 60)
                    }

                    ForEach(names, id: \.self) { name in
                        ModelPickerRow(
                            title: name,
                            selected: name == selection,
                            highlighted: highlighted == name
                        )
                        .id(name)
                        .onHover { if $0 { highlighted = name } }
                        .onTapGesture { choose(name) }
                    }

                    if let customName {
                        customRow(customName)
                    }
                }
                .padding(6)
            }
            .frame(height: height)
            .onChange(of: highlighted) { _, id in
                guard let id else { return }
                proxy.scrollTo(id)
            }
            .onAppear {
                if names.contains(selection) {
                    highlighted = selection
                    proxy.scrollTo(selection, anchor: .center)
                }
            }
        }
    }

    private func customRow(_ name: String) -> some View {
        ModelPickerRow(
            title: "使用「\(name)」",
            selected: false,
            highlighted: highlighted == Self.customID,
            systemImage: "return"
        )
        .id(Self.customID)
        .onHover { if $0 { highlighted = Self.customID } }
        .onTapGesture { choose(name) }
    }

    private func header(_ list: ModelList) -> String {
        let title: String
        if list.filtered {
            title = kind == .transcription ? "語音轉文字模型" : "文字模型"
        } else {
            title = "伺服器上的模型"
        }
        return "\(title)・\(list.names.count)"
    }

    // MARK: - 下方說明

    private var footer: some View {
        HStack(spacing: 8) {
            Text(footnote)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 0)
            if refreshing {
                ProgressView().controlSize(.mini)
            }
            Button {
                reload += 1
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .disabled(phase == .loading || refreshing)
            .help("重新取得清單")
            .accessibilityLabel("重新整理清單")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }

    private var footnote: String {
        switch phase {
        case .loading: return "向伺服器查詢中"
        case .failed: return "仍可在搜尋框輸入名稱直接使用"
        case .loaded(let list):
            return list.filtered ? "依 LiteLLM 的分類列出" : "伺服器沒有分類，列出全部模型"
        }
    }

    // MARK: - 動作

    private func move(by step: Int) {
        let ids = rowIDs
        guard !ids.isEmpty else { return }
        guard let current = highlighted, let index = ids.firstIndex(of: current) else {
            highlighted = step > 0 ? ids.first : ids.last
            return
        }
        highlighted = ids[max(0, min(ids.count - 1, index + step))]
    }

    private func chooseHighlighted() {
        if highlighted == Self.customID, let customName {
            choose(customName)
        } else if let highlighted, results.contains(highlighted) {
            choose(highlighted)
        } else if let customName {
            choose(customName)
        }
    }

    private func choose(_ name: String) {
        selection = name
        close()
    }

    private func load() async {
        let key = cacheKey
        if let cached = ModelListCache.get(key) {
            if phase != .loaded(cached) { phase = .loaded(cached) }
            refreshing = true
        } else {
            phase = .loading
        }
        defer { refreshing = false }
        do {
            let list = try await ModelCatalog.fetch(endpoint: endpoint, apiKey: apiKey, kind: kind)
            guard !Task.isCancelled else { return }
            ModelListCache.set(list, for: key)
            phase = .loaded(list)
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            // 有舊清單時照樣顯示舊的，避免一時連不上就整個清空
            if ModelListCache.get(key) == nil {
                phase = .failed(error.localizedDescription)
            }
        }
        if !rowIDs.contains(highlighted ?? "") {
            highlighted = results.contains(selection) ? selection : rowIDs.first
        }
    }
}

/// 清單的一列：左邊勾選記號，滑過或用鍵盤選到時整列用強調色反白，和 macOS 選單一樣。
private struct ModelPickerRow: View {
    let title: String
    let selected: Bool
    let highlighted: Bool
    var systemImage: String? = nil

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage ?? "checkmark")
                .font(.system(size: 11, weight: .semibold))
                .opacity(selected || systemImage != nil ? 1 : 0)
                .frame(width: 14)
            Text(title)
                .font(.system(size: 13))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
        }
        .foregroundStyle(highlighted ? Color.white : Color.primary)
        .padding(.horizontal, 8)
        .frame(height: 26)
        .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(highlighted ? Color.accentColor : Color.clear)
        )
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}
