import Foundation

/// 量一次口述各階段花的時間，寫進記錄檔：用來找出放開快捷鍵之後哪一段最慢。
public struct StageTimer: Sendable, Equatable {
    public struct Stage: Sendable, Equatable {
        public var name: String
        public var seconds: TimeInterval
    }

    public private(set) var stages: [Stage] = []
    private let start: TimeInterval
    private var last: TimeInterval

    /// `now` 是單調遞增的時間（預設是開機後經過的秒數），測試時可以自己給。
    public init(now: TimeInterval = StageTimer.now()) {
        start = now
        last = now
    }

    public static func now() -> TimeInterval {
        ProcessInfo.processInfo.systemUptime
    }

    /// 記下一個階段：從上一個階段結束（或開始計時）到現在。
    public mutating func mark(_ name: String, now: TimeInterval = StageTimer.now()) {
        stages.append(Stage(name: name, seconds: max(0, now - last)))
        last = max(last, now)
    }

    /// 從開始計時到最後一個階段結束。
    public var total: TimeInterval {
        last - start
    }

    /// 一行摘要，例如「口述計時：錄音 3.2 秒、音訊 100 KB｜轉文字 820 ms｜潤飾 1240 ms｜總共 2060 ms」。
    public func summary(_ title: String, details: [String] = []) -> String {
        var parts = [details.isEmpty ? title : title + "：" + details.joined(separator: "、")]
        parts += stages.map { "\($0.name) \(Self.milliseconds($0.seconds))" }
        parts.append("總共 \(Self.milliseconds(total))")
        return parts.joined(separator: "｜")
    }

    /// 錄音長度與上傳的音訊大小，例如「錄音 3.2 秒」「音訊 100 KB」。
    public static func recordingDetails(duration: TimeInterval, bytes: Int) -> [String] {
        [
            String(format: "錄音 %.1f 秒", duration),
            "音訊 \(Int((Double(bytes) / 1024).rounded())) KB",
        ]
    }

    static func milliseconds(_ seconds: TimeInterval) -> String {
        "\(Int((seconds * 1000).rounded())) ms"
    }
}
