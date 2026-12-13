import Foundation

/// 一筆聽寫紀錄。
public struct HistoryEntry: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var date: Date
    /// 語音轉文字伺服器回傳、實際插入的文字。
    public var text: String
    /// 錄音長度（秒）。
    public var duration: TimeInterval
    public var appName: String?
    public var appBundleID: String?

    public init(
        id: UUID = UUID(),
        date: Date = Date(),
        text: String,
        duration: TimeInterval,
        appName: String? = nil,
        appBundleID: String? = nil
    ) {
        self.id = id
        self.date = date
        self.text = text
        self.duration = duration
        self.appName = appName
        self.appBundleID = appBundleID
    }

    enum CodingKeys: String, CodingKey {
        case id, date, text, duration, appName, appBundleID
        // 舊版（App 內建潤飾時）的欄位，只用來讀取舊的 history.json。
        case finalText, rawText
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        date = try c.decode(Date.self, forKey: .date)
        text = try c.decodeIfPresent(String.self, forKey: .text)
            ?? c.decodeIfPresent(String.self, forKey: .finalText)
            ?? c.decodeIfPresent(String.self, forKey: .rawText)
            ?? ""
        duration = try c.decode(TimeInterval.self, forKey: .duration)
        appName = try c.decodeIfPresent(String.self, forKey: .appName)
        appBundleID = try c.decodeIfPresent(String.self, forKey: .appBundleID)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(date, forKey: .date)
        try c.encode(text, forKey: .text)
        try c.encode(duration, forKey: .duration)
        try c.encodeIfPresent(appName, forKey: .appName)
        try c.encodeIfPresent(appBundleID, forKey: .appBundleID)
    }
}

/// 個人字典裡的一個詞彙（專有名詞、人名、術語）。
public struct DictionaryTerm: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var term: String
    public var note: String?
    public var createdAt: Date

    public init(id: UUID = UUID(), term: String, note: String? = nil, createdAt: Date = Date()) {
        self.id = id
        self.term = term
        self.note = note
        self.createdAt = createdAt
    }
}

public enum TranscriptionLanguage: String, Codable, CaseIterable, Sendable {
    case auto
    case zhTW = "zh-TW"
    case en

    public var displayName: String {
        switch self {
        case .auto: return "自動偵測"
        case .zhTW: return "繁體中文"
        case .en: return "English"
        }
    }
}

/// 第一版的觸發鍵設定，只用來把舊設定檔轉換成 `dictationHotkeys`。
public enum HotkeyChoice: String, Codable, CaseIterable, Sendable {
    case fn
    case rightOption
    case rightCommand

    public var combo: HotkeyCombo {
        switch self {
        case .fn: return .fn
        case .rightOption: return HotkeyCombo(modifiers: [.rightOption])
        case .rightCommand: return HotkeyCombo(modifiers: [.rightCommand])
        }
    }
}

public enum AppearanceMode: String, Codable, CaseIterable, Sendable {
    case system, light, dark

    public var displayName: String {
        switch self {
        case .system: return "系統"
        case .light: return "淺色"
        case .dark: return "深色"
        }
    }
}

public enum HistoryRetention: String, Codable, CaseIterable, Sendable {
    case forever, oneYear, thirtyDays, sevenDays

    public var displayName: String {
        switch self {
        case .forever: return "永遠"
        case .oneYear: return "1 年"
        case .thirtyDays: return "30 天"
        case .sevenDays: return "7 天"
        }
    }

    /// 保留的最長時間；nil 代表永久保留。
    public var maxAge: TimeInterval? {
        switch self {
        case .forever: return nil
        case .oneYear: return 365 * 86_400
        case .thirtyDays: return 30 * 86_400
        case .sevenDays: return 7 * 86_400
        }
    }
}

/// App 的所有設定。新增欄位時記得在 init(from:) 補上預設值，舊的設定檔才讀得進來。
public struct AppSettings: Codable, Equatable, Sendable {
    // 語音轉文字（Cohere Transcribe 2，vLLM OpenAI 相容 API）
    public var sttUseMock: Bool = true
    public var sttEndpoint: String = "http://localhost:8000"
    public var sttModel: String = "CohereLabs/cohere-transcribe-03-2026"
    public var sttAPIKey: String = ""
    /// 是否把字典詞彙當作 prompt 傳給語音模型（模型不一定支援）。
    public var sttSendDictionaryPrompt: Bool = false
    public var language: TranscriptionLanguage = .auto
    /// 把轉錄結果的簡體中文轉成繁體中文（台灣字形）。語言設為 English 時不轉換。
    public var convertToTraditional: Bool = true

    // 快捷鍵與音訊
    public var dictationHotkeys: [HotkeyCombo] = [.fn]
    public var microphoneDeviceUID: String? = nil
    public var maxRecordingSeconds: Double = 300
    public var interactionSounds: Bool = true
    public var muteWhileDictating: Bool = false

    // 一般
    public var appearance: AppearanceMode = .system
    public var showInDock: Bool = false
    /// 在選單列（螢幕右上角）顯示 Voicecribe 圖示。
    public var showInMenuBar: Bool = true
    public var restoreClipboard: Bool = true
    public var launchAtLogin: Bool = false
    public var onboardingCompleted: Bool = false
    public var historyRetention: HistoryRetention = .forever
    /// 用來計算「節省時間」的打字速度（每分鐘字數）。
    public var typingWPM: Double = 40

    public init() {}

    /// 這次轉錄是否要做簡轉繁。
    public var shouldConvertToTraditional: Bool {
        convertToTraditional && language != .en
    }

    /// 主要快捷鍵的顯示文字（例如「Fn」）。
    public var primaryHotkeyName: String {
        dictationHotkeys.first?.displayName ?? "未設定"
    }

    enum CodingKeys: String, CodingKey {
        case sttUseMock, sttEndpoint, sttModel, sttAPIKey, sttSendDictionaryPrompt, language, convertToTraditional
        case dictationHotkeys, hotkey, microphoneDeviceUID, maxRecordingSeconds, interactionSounds, muteWhileDictating
        case appearance, showInDock, showInMenuBar, restoreClipboard, launchAtLogin, onboardingCompleted, historyRetention, typingWPM
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            ((try? c.decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback
        }
        sttUseMock = value(.sttUseMock, d.sttUseMock)
        sttEndpoint = value(.sttEndpoint, d.sttEndpoint)
        sttModel = value(.sttModel, d.sttModel)
        sttAPIKey = value(.sttAPIKey, d.sttAPIKey)
        sttSendDictionaryPrompt = value(.sttSendDictionaryPrompt, d.sttSendDictionaryPrompt)
        language = value(.language, d.language)
        convertToTraditional = value(.convertToTraditional, d.convertToTraditional)

        let hotkeys = value(.dictationHotkeys, [HotkeyCombo]()).filter(\.isAcceptable)
        if !hotkeys.isEmpty {
            dictationHotkeys = hotkeys
        } else if let legacy = ((try? c.decodeIfPresent(HotkeyChoice.self, forKey: .hotkey)) ?? nil) {
            dictationHotkeys = [legacy.combo]
        } else {
            dictationHotkeys = d.dictationHotkeys
        }

        microphoneDeviceUID = value(.microphoneDeviceUID, d.microphoneDeviceUID)
        maxRecordingSeconds = value(.maxRecordingSeconds, d.maxRecordingSeconds)
        interactionSounds = value(.interactionSounds, d.interactionSounds)
        muteWhileDictating = value(.muteWhileDictating, d.muteWhileDictating)
        appearance = value(.appearance, d.appearance)
        showInDock = value(.showInDock, d.showInDock)
        showInMenuBar = value(.showInMenuBar, d.showInMenuBar)
        restoreClipboard = value(.restoreClipboard, d.restoreClipboard)
        launchAtLogin = value(.launchAtLogin, d.launchAtLogin)
        onboardingCompleted = value(.onboardingCompleted, d.onboardingCompleted)
        historyRetention = value(.historyRetention, d.historyRetention)
        typingWPM = value(.typingWPM, d.typingWPM)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(sttUseMock, forKey: .sttUseMock)
        try c.encode(sttEndpoint, forKey: .sttEndpoint)
        try c.encode(sttModel, forKey: .sttModel)
        try c.encode(sttAPIKey, forKey: .sttAPIKey)
        try c.encode(sttSendDictionaryPrompt, forKey: .sttSendDictionaryPrompt)
        try c.encode(language, forKey: .language)
        try c.encode(convertToTraditional, forKey: .convertToTraditional)
        try c.encode(dictationHotkeys, forKey: .dictationHotkeys)
        try c.encodeIfPresent(microphoneDeviceUID, forKey: .microphoneDeviceUID)
        try c.encode(maxRecordingSeconds, forKey: .maxRecordingSeconds)
        try c.encode(interactionSounds, forKey: .interactionSounds)
        try c.encode(muteWhileDictating, forKey: .muteWhileDictating)
        try c.encode(appearance, forKey: .appearance)
        try c.encode(showInDock, forKey: .showInDock)
        try c.encode(showInMenuBar, forKey: .showInMenuBar)
        try c.encode(restoreClipboard, forKey: .restoreClipboard)
        try c.encode(launchAtLogin, forKey: .launchAtLogin)
        try c.encode(onboardingCompleted, forKey: .onboardingCompleted)
        try c.encode(historyRetention, forKey: .historyRetention)
        try c.encode(typingWPM, forKey: .typingWPM)
    }
}
