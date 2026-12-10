import Foundation

/// 一筆聽寫紀錄。
public struct HistoryEntry: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var date: Date
    /// STT 回傳的原始轉寫。
    public var rawText: String
    /// 實際插入的文字（潤飾後；潤飾關閉或失敗時等於 rawText）。
    public var finalText: String
    /// 錄音長度（秒）。
    public var duration: TimeInterval
    public var appName: String?
    public var appBundleID: String?
    /// finalText 是否經過 LLM 潤飾。
    public var polished: Bool

    public init(
        id: UUID = UUID(),
        date: Date = Date(),
        rawText: String,
        finalText: String,
        duration: TimeInterval,
        appName: String? = nil,
        appBundleID: String? = nil,
        polished: Bool
    ) {
        self.id = id
        self.date = date
        self.rawText = rawText
        self.finalText = finalText
        self.duration = duration
        self.appName = appName
        self.appBundleID = appBundleID
        self.polished = polished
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

    // AI 潤飾（OpenAI 相容 API）
    public var polishEnabled: Bool = true
    public var llmBaseURL: String = "http://localhost:11434/v1"
    public var llmModel: String = "qwen2.5:7b-instruct"
    public var llmAPIKey: String = ""
    public var llmTimeoutSeconds: Double = 8
    public var preferTraditionalChinese: Bool = true

    // 快捷鍵與音訊
    public var dictationHotkeys: [HotkeyCombo] = [.fn]
    public var microphoneDeviceUID: String? = nil
    public var maxRecordingSeconds: Double = 300
    public var interactionSounds: Bool = true
    public var muteWhileDictating: Bool = false

    // 一般
    public var appearance: AppearanceMode = .system
    public var showInDock: Bool = false
    public var restoreClipboard: Bool = true
    public var launchAtLogin: Bool = false
    public var onboardingCompleted: Bool = false
    public var historyRetention: HistoryRetention = .forever
    /// 用來計算「節省時間」的打字速度（每分鐘字數）。
    public var typingWPM: Double = 40

    public init() {}

    /// 主要快捷鍵的顯示文字（例如「Fn」）。
    public var primaryHotkeyName: String {
        dictationHotkeys.first?.displayName ?? "未設定"
    }

    enum CodingKeys: String, CodingKey {
        case sttUseMock, sttEndpoint, sttModel, sttAPIKey, sttSendDictionaryPrompt, language
        case polishEnabled, llmBaseURL, llmModel, llmAPIKey, llmTimeoutSeconds, preferTraditionalChinese
        case dictationHotkeys, hotkey, microphoneDeviceUID, maxRecordingSeconds, interactionSounds, muteWhileDictating
        case appearance, showInDock, restoreClipboard, launchAtLogin, onboardingCompleted, historyRetention, typingWPM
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
        polishEnabled = value(.polishEnabled, d.polishEnabled)
        llmBaseURL = value(.llmBaseURL, d.llmBaseURL)
        llmModel = value(.llmModel, d.llmModel)
        llmAPIKey = value(.llmAPIKey, d.llmAPIKey)
        llmTimeoutSeconds = value(.llmTimeoutSeconds, d.llmTimeoutSeconds)
        preferTraditionalChinese = value(.preferTraditionalChinese, d.preferTraditionalChinese)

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
        try c.encode(polishEnabled, forKey: .polishEnabled)
        try c.encode(llmBaseURL, forKey: .llmBaseURL)
        try c.encode(llmModel, forKey: .llmModel)
        try c.encode(llmAPIKey, forKey: .llmAPIKey)
        try c.encode(llmTimeoutSeconds, forKey: .llmTimeoutSeconds)
        try c.encode(preferTraditionalChinese, forKey: .preferTraditionalChinese)
        try c.encode(dictationHotkeys, forKey: .dictationHotkeys)
        try c.encodeIfPresent(microphoneDeviceUID, forKey: .microphoneDeviceUID)
        try c.encode(maxRecordingSeconds, forKey: .maxRecordingSeconds)
        try c.encode(interactionSounds, forKey: .interactionSounds)
        try c.encode(muteWhileDictating, forKey: .muteWhileDictating)
        try c.encode(appearance, forKey: .appearance)
        try c.encode(showInDock, forKey: .showInDock)
        try c.encode(restoreClipboard, forKey: .restoreClipboard)
        try c.encode(launchAtLogin, forKey: .launchAtLogin)
        try c.encode(onboardingCompleted, forKey: .onboardingCompleted)
        try c.encode(historyRetention, forKey: .historyRetention)
        try c.encode(typingWPM, forKey: .typingWPM)
    }
}
