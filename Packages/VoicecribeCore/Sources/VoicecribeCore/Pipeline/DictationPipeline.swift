import Foundation

public struct TimeoutError: Error, LocalizedError, Equatable {
    public var seconds: TimeInterval
    public init(seconds: TimeInterval) { self.seconds = seconds }
    public var errorDescription: String? { "超過 \(Int(seconds)) 秒沒有回應。" }
}

/// 執行 operation，超過 seconds 就丟出 TimeoutError 並取消它。
public func withTimeout<T: Sendable>(
    seconds: TimeInterval,
    _ operation: @escaping @Sendable () async throws -> T
) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask { try await operation() }
        group.addTask {
            try await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
            throw TimeoutError(seconds: seconds)
        }
        defer { group.cancelAll() }
        guard let result = try await group.next() else { throw CancellationError() }
        return result
    }
}

public struct PolishOptions: Sendable {
    public var provider: PolishProvider
    public var context: PolishContext
    public var timeout: TimeInterval

    public init(provider: PolishProvider, context: PolishContext, timeout: TimeInterval) {
        self.provider = provider
        self.context = context
        self.timeout = timeout
    }
}

public struct PipelineResult: Sendable, Equatable {
    public var rawText: String
    public var finalText: String
    public var polished: Bool
    /// 潤飾失敗時的原因；此時 finalText 會退回原始轉寫。
    public var polishError: String?

    public init(rawText: String, finalText: String, polished: Bool, polishError: String? = nil) {
        self.rawText = rawText
        self.finalText = finalText
        self.polished = polished
        self.polishError = polishError
    }
}

/// 轉寫 → 潤飾。潤飾失敗或逾時時退回原始轉寫，不讓使用者說的話不見。
public struct DictationPipeline: Sendable {
    public var stt: STTProvider

    public init(stt: STTProvider) {
        self.stt = stt
    }

    public func run(request: TranscriptionRequest, polish: PolishOptions?) async throws -> PipelineResult {
        let raw = try await stt.transcribe(request).trimmingCharacters(in: .whitespacesAndNewlines)
        try Task.checkCancellation()

        guard !raw.isEmpty else {
            return PipelineResult(rawText: "", finalText: "", polished: false)
        }
        guard let polish else {
            return PipelineResult(rawText: raw, finalText: raw, polished: false)
        }

        do {
            let provider = polish.provider
            let context = polish.context
            let polished = try await withTimeout(seconds: polish.timeout) {
                try await provider.polish(raw, context: context)
            }
            try Task.checkCancellation()
            let final = polished.trimmingCharacters(in: .whitespacesAndNewlines)
            if final.isEmpty {
                return PipelineResult(rawText: raw, finalText: raw, polished: false, polishError: PolishError.emptyResult.localizedDescription)
            }
            return PipelineResult(rawText: raw, finalText: final, polished: true)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if Task.isCancelled { throw CancellationError() }
            return PipelineResult(rawText: raw, finalText: raw, polished: false, polishError: error.localizedDescription)
        }
    }
}
