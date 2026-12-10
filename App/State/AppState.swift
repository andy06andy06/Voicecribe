import Combine
import Foundation
import ServiceManagement
import VoicecribeCore

enum DictationPhase: Equatable {
    case idle
    case recording
    case processing
}

/// App 的共用狀態：設定、歷史紀錄、字典（存成 JSON），以及目前的聽寫階段。
@MainActor
final class AppState: ObservableObject {
    @Published var settings: AppSettings {
        didSet {
            guard settings != oldValue else { return }
            save(settings, to: settingsStore)
            if settings.launchAtLogin != oldValue.launchAtLogin {
                applyLaunchAtLogin(settings.launchAtLogin)
            }
        }
    }
    @Published private(set) var history: [HistoryEntry]
    @Published private(set) var dictionary: [DictionaryTerm]
    @Published var phase: DictationPhase = .idle
    @Published var lastError: String?

    private let settingsStore: JSONFileStore<AppSettings>
    private let historyStore: JSONFileStore<[HistoryEntry]>
    private let dictionaryStore: JSONFileStore<[DictionaryTerm]>

    init(directory: URL = AppPaths.supportDirectory()) {
        settingsStore = JSONFileStore(url: directory.appendingPathComponent("settings.json"))
        historyStore = JSONFileStore(url: directory.appendingPathComponent("history.json"))
        dictionaryStore = JSONFileStore(url: directory.appendingPathComponent("dictionary.json"))
        settings = settingsStore.load(default: AppSettings())
        history = historyStore.load(default: [])
        dictionary = dictionaryStore.load(default: [])
    }

    var stats: DictationStats {
        StatsCalculator.compute(entries: history, typingWPM: settings.typingWPM)
    }

    var dictionaryTerms: [String] {
        dictionary.map(\.term)
    }

    // MARK: History

    func addHistory(_ entry: HistoryEntry) {
        history = HistoryLog.adding(entry, to: history)
        save(history, to: historyStore)
    }

    func deleteHistory(_ id: HistoryEntry.ID) {
        history.removeAll { $0.id == id }
        save(history, to: historyStore)
    }

    func clearHistory() {
        history = []
        save(history, to: historyStore)
    }

    // MARK: Dictionary

    /// 新增詞彙；空白或重複（不分大小寫）時回傳 false。
    @discardableResult
    func addTerm(_ term: String, note: String?) -> Bool {
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !dictionary.contains(where: { $0.term.caseInsensitiveCompare(trimmed) == .orderedSame }) else {
            return false
        }
        let cleanNote = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        dictionary.insert(DictionaryTerm(term: trimmed, note: cleanNote?.isEmpty == true ? nil : cleanNote), at: 0)
        save(dictionary, to: dictionaryStore)
        return true
    }

    func deleteTerm(_ id: DictionaryTerm.ID) {
        dictionary.removeAll { $0.id == id }
        save(dictionary, to: dictionaryStore)
    }

    // MARK: Launch at login

    var launchAtLoginStatus: SMAppService.Status {
        SMAppService.mainApp.status
    }

    private func applyLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            lastError = "無法設定開機啟動：\(error.localizedDescription)"
        }
    }

    // MARK: Persistence

    private func save<T: Codable>(_ value: T, to store: JSONFileStore<T>) {
        do {
            try store.save(value)
        } catch {
            lastError = "無法儲存資料：\(error.localizedDescription)"
        }
    }
}
