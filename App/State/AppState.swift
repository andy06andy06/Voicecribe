import AppKit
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
            // 連續改動（例如拉滑桿）時只在停下來後存一次，而且在背景寫檔。
            scheduleSettingsSave()
            if settings.launchAtLogin != oldValue.launchAtLogin {
                applyLaunchAtLogin(settings.launchAtLogin)
            }
            if settings.historyRetention != oldValue.historyRetention {
                pruneHistory()
            }
            if settings.typingWPM != oldValue.typingWPM {
                refreshStats()
            }
        }
    }
    @Published private(set) var history: [HistoryEntry] {
        didSet {
            historyVersion &+= 1
            refreshStats()
        }
    }
    /// 歷史紀錄每變一次就加一；畫面用它判斷要不要做動畫，不用每次比對整份紀錄。
    private(set) var historyVersion = 0
    /// 首頁的統計。只在歷史紀錄、打字速度改變或回到 App 時重算，畫面重畫時直接讀。
    @Published private(set) var stats: DictationStats = .empty
    /// 使用情境（依 App 類別的字數占比）。
    @Published private(set) var categoryShares: [CategoryShare] = []
    /// 有口述的日子（當天 0 點）。
    @Published private(set) var activeDays: Set<Date> = []
    /// 登入項目的狀態。讀系統狀態要跨行程，所以只在需要時更新，不在畫面重畫時讀。
    @Published private(set) var launchAtLoginStatus: SMAppService.Status = .notRegistered
    @Published private(set) var dictionary: [DictionaryTerm]
    @Published var phase: DictationPhase = .idle
    @Published var lastError: String?

    private let settingsStore: JSONFileStore<AppSettings>
    private let historyStore: JSONFileStore<[HistoryEntry]>
    private let dictionaryStore: JSONFileStore<[DictionaryTerm]>

    /// 寫檔都排進同一個背景佇列，依序寫入，不卡住畫面。
    private static let ioQueue = DispatchQueue(label: "Voicecribe.save", qos: .utility)
    private var settingsSaveTask: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []

    init(directory: URL = AppPaths.supportDirectory()) {
        settingsStore = JSONFileStore(url: directory.appendingPathComponent("settings.json"))
        historyStore = JSONFileStore(url: directory.appendingPathComponent("history.json"))
        dictionaryStore = JSONFileStore(url: directory.appendingPathComponent("dictionary.json"))
        settings = settingsStore.load(default: AppSettings())
        history = historyStore.load(default: [])
        dictionary = dictionaryStore.load(default: [])
        pruneHistory()
        refreshStats()
        refreshLaunchAtLoginStatus()

        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.flushPendingSaves() }
        })
        // 回到 App 時更新：跨過午夜時連續天數會變；使用者可能剛在系統設定裡允許登入項目。
        observers.append(center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshStats()
                self?.refreshLaunchAtLoginStatus()
            }
        })
    }

    /// 重算首頁的統計；結果沒變時不發出更新。
    func refreshStats() {
        let newStats = StatsCalculator.compute(entries: history, typingWPM: settings.typingWPM)
        if newStats != stats { stats = newStats }
        let shares = StatsCalculator.categoryBreakdown(entries: history)
        if shares != categoryShares { categoryShares = shares }
        let calendar = Calendar.current
        let days = Set(history.map { calendar.startOfDay(for: $0.date) })
        if days != activeDays { activeDays = days }
    }

    var dictionaryTerms: [String] {
        dictionary.map(\.term)
    }

    // MARK: History

    func addHistory(_ entry: HistoryEntry) {
        history = HistoryLog.pruned(HistoryLog.adding(entry, to: history), retention: settings.historyRetention)
        save(history, to: historyStore)
    }

    /// 刪掉超過保留期限的紀錄。
    func pruneHistory() {
        let pruned = HistoryLog.pruned(history, retention: settings.historyRetention)
        guard pruned.count != history.count else { return }
        history = pruned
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

    /// 修改詞彙；空白或和其他詞彙重複時回傳 false。
    @discardableResult
    func updateTerm(_ id: DictionaryTerm.ID, term: String) -> Bool {
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let index = dictionary.firstIndex(where: { $0.id == id }),
              !dictionary.contains(where: { $0.id != id && $0.term.caseInsensitiveCompare(trimmed) == .orderedSame }) else {
            return false
        }
        dictionary[index].term = trimmed
        save(dictionary, to: dictionaryStore)
        return true
    }

    func deleteTerm(_ id: DictionaryTerm.ID) {
        dictionary.removeAll { $0.id == id }
        save(dictionary, to: dictionaryStore)
    }

    // MARK: Launch at login

    func refreshLaunchAtLoginStatus() {
        let status = SMAppService.mainApp.status
        if status != launchAtLoginStatus { launchAtLoginStatus = status }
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
        refreshLaunchAtLoginStatus()
    }

    // MARK: Persistence

    private func scheduleSettingsSave() {
        settingsSaveTask?.cancel()
        settingsSaveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard let self, !Task.isCancelled else { return }
            self.settingsSaveTask = nil
            self.save(self.settings, to: self.settingsStore)
        }
    }

    /// App 結束前：還沒存的設定馬上存，並等背景佇列寫完。
    func flushPendingSaves() {
        if settingsSaveTask != nil {
            settingsSaveTask?.cancel()
            settingsSaveTask = nil
            save(settings, to: settingsStore)
        }
        Self.ioQueue.sync {}
    }

    private func save<T: Codable>(_ value: T, to store: JSONFileStore<T>) {
        Self.ioQueue.async {
            do {
                try store.save(value)
            } catch {
                let message = "無法儲存資料：\(error.localizedDescription)"
                Task { @MainActor in self.lastError = message }
            }
        }
    }
}
