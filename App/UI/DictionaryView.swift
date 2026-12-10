import SwiftUI
import VoicecribeCore

struct DictionaryView: View {
    @EnvironmentObject var state: AppState
    @State private var newTerm = ""
    @State private var newNote = ""
    @State private var duplicateWarning = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text("字典")
                    .font(.title2.weight(.bold))
                Text("加入人名、公司名稱、產品名稱或專業術語，轉寫與潤飾時會照這裡的寫法輸出。")
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 24)
            .padding(.top, 16)

            HStack {
                TextField("詞彙，例如：Voicecribe", text: $newTerm)
                    .onSubmit(add)
                TextField("備註（選填）", text: $newNote)
                    .onSubmit(add)
                Button("新增", action: add)
                    .keyboardShortcut(.defaultAction)
                    .disabled(newTerm.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .textFieldStyle(.roundedBorder)
            .padding(.horizontal, 24)
            .padding(.vertical, 12)

            if duplicateWarning {
                Text("這個詞彙已經在字典裡了。")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 8)
            }

            Divider()

            if state.dictionary.isEmpty {
                ContentUnavailableView("字典是空的", systemImage: "character.book.closed", description: Text("在上方輸入框新增第一個詞彙。"))
            } else {
                List {
                    ForEach(state.dictionary) { term in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(term.term)
                                    .font(.body.weight(.medium))
                                    .textSelection(.enabled)
                                if let note = term.note {
                                    Text(note)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Button {
                                state.deleteTerm(term.id)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                            .help("刪除")
                        }
                        .padding(.vertical, 2)
                    }
                }
                .listStyle(.inset)
            }
        }
    }

    private func add() {
        if state.addTerm(newTerm, note: newNote) {
            newTerm = ""
            newNote = ""
            duplicateWarning = false
        } else if !newTerm.trimmingCharacters(in: .whitespaces).isEmpty {
            duplicateWarning = true
        }
    }
}
