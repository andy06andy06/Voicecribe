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

/// 觸發聽寫的按鍵。按一下開始錄音，再按一下結束。
public enum HotkeyChoice: String, Codable, CaseIterable, Sendable {
    case fn
    case rightOption
    case rightCommand

    public var displayName: String {
        switch self {
        case .fn: return "Fn（🌐）"
        case .rightOption: return "右 Option（⌥）"
        case .rightCommand: return "右 Command（⌘）"
        }
    }
}

/// App 的所有設定。新增欄位時記得在 init(from:) 補上預設值，舊的設定檔才讀得進來。
public struct AppSettings: Codable, Equatable, Sendable {
    // 語音轉文字
    public var sttUseMock: Bool = true
    public var sttEndpoint: String = "http://localhost:8000"
    public var language: TranscriptionLanguage = .auto

    // AI 潤飾（OpenAI 相容 API）
    public var polishEnabled: Bool = true
    public var llmBaseURL: String = "http://localhost:11434/v1"
    public var llmModel: String = "qwen2.5:7b-instruct"
    public var llmAPIKey: String = ""
    public var llmTimeoutSeconds: Double = 8
    public var preferTraditionalChinese: Bool = true

    // 錄音與快捷鍵
    public var hotkey: HotkeyChoice = .fn
    public var microphoneDeviceUID: String? = nil
    public var maxRecordingSeconds: Double = 300

    // 一般
    public var restoreClipboard: Bool = true
    public var launchAtLogin: Bool = false
    public var onboardingCompleted: Bool = false
    /// 用來計算「節省時間」的打字速度（每分鐘字數）。
    public var typingWPM: Double = 40

    public init() {}

    enum CodingKeys: String, CodingKey {
        case sttUseMock, sttEndpoint, language
        case polishEnabled, llmBaseURL, llmModel, llmAPIKey, llmTimeoutSeconds, preferTraditionalChinese
        case hotkey, microphoneDeviceUID, maxRecordingSeconds
        case restoreClipboard, launchAtLogin, onboardingCompleted, typingWPM
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        sttUseMock = (try? c.decodeIfPresent(Bool.self, forKey: .sttUseMock)) ?? d.sttUseMock
        sttEndpoint = (try? c.decodeIfPresent(String.self, forKey: .sttEndpoint)) ?? d.sttEndpoint
        language = (try? c.decodeIfPresent(TranscriptionLanguage.self, forKey: .language)) ?? d.language
        polishEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .polishEnabled)) ?? d.polishEnabled
        llmBaseURL = (try? c.decodeIfPresent(String.self, forKey: .llmBaseURL)) ?? d.llmBaseURL
        llmModel = (try? c.decodeIfPresent(String.self, forKey: .llmModel)) ?? d.llmModel
        llmAPIKey = (try? c.decodeIfPresent(String.self, forKey: .llmAPIKey)) ?? d.llmAPIKey
        llmTimeoutSeconds = (try? c.decodeIfPresent(Double.self, forKey: .llmTimeoutSeconds)) ?? d.llmTimeoutSeconds
        preferTraditionalChinese = (try? c.decodeIfPresent(Bool.self, forKey: .preferTraditionalChinese)) ?? d.preferTraditionalChinese
        hotkey = (try? c.decodeIfPresent(HotkeyChoice.self, forKey: .hotkey)) ?? d.hotkey
        microphoneDeviceUID = (try? c.decodeIfPresent(String.self, forKey: .microphoneDeviceUID)) ?? d.microphoneDeviceUID
        maxRecordingSeconds = (try? c.decodeIfPresent(Double.self, forKey: .maxRecordingSeconds)) ?? d.maxRecordingSeconds
        restoreClipboard = (try? c.decodeIfPresent(Bool.self, forKey: .restoreClipboard)) ?? d.restoreClipboard
        launchAtLogin = (try? c.decodeIfPresent(Bool.self, forKey: .launchAtLogin)) ?? d.launchAtLogin
        onboardingCompleted = (try? c.decodeIfPresent(Bool.self, forKey: .onboardingCompleted)) ?? d.onboardingCompleted
        typingWPM = (try? c.decodeIfPresent(Double.self, forKey: .typingWPM)) ?? d.typingWPM
    }
}
