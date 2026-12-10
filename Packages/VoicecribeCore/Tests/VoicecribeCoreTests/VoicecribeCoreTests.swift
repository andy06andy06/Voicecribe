import XCTest
@testable import VoicecribeCore

final class WordCounterTests: XCTestCase {
    func testChineseCountsEachCharacter() {
        XCTAssertEqual(WordCounter.count("今天天氣很好"), 6)
    }

    func testEnglishCountsWords() {
        XCTAssertEqual(WordCounter.count("Hello world, it's 2026!"), 4)
    }

    func testMixedText() {
        XCTAssertEqual(WordCounter.count("我用 Swift 寫 app"), 5)
    }

    func testPunctuationIgnored() {
        XCTAssertEqual(WordCounter.count("，。！？ ... ---"), 0)
    }
}

final class StatsCalculatorTests: XCTestCase {
    var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Taipei")!
        return c
    }

    func date(_ day: Int, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    func testEmpty() {
        XCTAssertEqual(StatsCalculator.compute(entries: []), .empty)
    }

    func testTotalsAndTimeSaved() {
        // 40 字、說了 15 秒；用 40 WPM 打字需要 60 秒 → 省 45 秒，速度 160 WPM
        let text = String(repeating: "字", count: 40)
        let entry = HistoryEntry(date: date(10), rawText: text, finalText: text, duration: 15, polished: false)
        let stats = StatsCalculator.compute(entries: [entry], typingWPM: 40, now: date(10), calendar: calendar)
        XCTAssertEqual(stats.totalWords, 40)
        XCTAssertEqual(stats.totalDictations, 1)
        XCTAssertEqual(stats.timeSaved, 45, accuracy: 0.001)
        XCTAssertEqual(stats.averageWPM, 160, accuracy: 0.001)
    }

    func testStreakCountsConsecutiveDays() {
        let dates = [date(10), date(9), date(8, hour: 1), date(6)]
        XCTAssertEqual(StatsCalculator.streak(dates: dates, now: date(10, hour: 23), calendar: calendar), 3)
    }

    func testStreakStartsYesterdayWhenTodayEmpty() {
        let dates = [date(9), date(8)]
        XCTAssertEqual(StatsCalculator.streak(dates: dates, now: date(10), calendar: calendar), 2)
    }

    func testStreakBrokenReturnsZero() {
        XCTAssertEqual(StatsCalculator.streak(dates: [date(7)], now: date(10), calendar: calendar), 0)
    }
}

final class PromptBuilderTests: XCTestCase {
    func testToneResolver() {
        XCTAssertEqual(AppToneResolver.tone(forBundleID: "com.apple.mail"), .formal)
        XCTAssertEqual(AppToneResolver.tone(forBundleID: "com.tinyspeck.slackmacgap"), .casual)
        XCTAssertEqual(AppToneResolver.tone(forBundleID: "com.jetbrains.intellij"), .code)
        XCTAssertEqual(AppToneResolver.tone(forBundleID: "com.example.unknown"), .neutral)
        XCTAssertEqual(AppToneResolver.tone(forBundleID: nil), .neutral)
    }

    func testSystemPromptIncludesDictionaryAndTone() {
        let ctx = PolishContext(appName: "Mail", bundleID: "com.apple.mail", dictionary: ["Voicecribe", " ", "王小明"])
        let prompt = PromptBuilder.systemPrompt(for: ctx)
        XCTAssertTrue(prompt.contains("Voicecribe, 王小明"))
        XCTAssertTrue(prompt.contains("professional"))
        XCTAssertTrue(prompt.contains("Traditional Chinese"))
    }

    func testSystemPromptOmitsDictionaryWhenEmpty() {
        let prompt = PromptBuilder.systemPrompt(for: PolishContext(preferTraditionalChinese: false))
        XCTAssertFalse(prompt.contains("Personal dictionary"))
        XCTAssertFalse(prompt.contains("Traditional Chinese"))
    }

    func testUserMessageWrapsTranscript() {
        XCTAssertEqual(PromptBuilder.userMessage(transcript: "你好"), "<transcript>\n你好\n</transcript>")
    }

    func testCleanResponseStripsThinkAndFences() {
        XCTAssertEqual(PromptBuilder.cleanResponse("<think>推理中</think>\n\n明天四點開會。"), "明天四點開會。")
        XCTAssertEqual(PromptBuilder.cleanResponse("```text\n明天四點開會。\n```"), "明天四點開會。")
        XCTAssertEqual(PromptBuilder.cleanResponse("「明天四點開會。」"), "明天四點開會。")
        XCTAssertEqual(PromptBuilder.cleanResponse("<transcript>\n明天開會\n</transcript>"), "明天開會")
    }

    func testCleanResponseKeepsInnerQuotes() {
        XCTAssertEqual(PromptBuilder.cleanResponse("「A」和「B」"), "「A」和「B」")
    }
}

final class PolisherRequestTests: XCTestCase {
    func testCompletionsURL() throws {
        XCTAssertEqual(try OpenAICompatiblePolisher.completionsURL(baseURL: "http://localhost:11434/v1/").absoluteString,
                       "http://localhost:11434/v1/chat/completions")
        XCTAssertEqual(try OpenAICompatiblePolisher.completionsURL(baseURL: "http://h:8000/v1/chat/completions").absoluteString,
                       "http://h:8000/v1/chat/completions")
        XCTAssertThrowsError(try OpenAICompatiblePolisher.completionsURL(baseURL: "not a url"))
    }

    func testRequestBody() throws {
        let polisher = OpenAICompatiblePolisher(baseURL: "http://localhost:11434/v1", model: "qwen", apiKey: "k")
        let request = try polisher.makeURLRequest(transcript: "嗯你好", context: PolishContext())
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer k")
        let body = try JSONDecoder().decode(OpenAICompatiblePolisher.ChatRequest.self, from: request.httpBody!)
        XCTAssertEqual(body.model, "qwen")
        XCTAssertEqual(body.messages.map(\.role), ["system", "user"])
        XCTAssertTrue(body.messages[1].content.contains("嗯你好"))
        XCTAssertFalse(body.stream)
    }

    func testNoAuthorizationWithoutKey() throws {
        let polisher = OpenAICompatiblePolisher(baseURL: "http://localhost:11434/v1", model: "qwen", apiKey: "")
        let request = try polisher.makeURLRequest(transcript: "x", context: PolishContext())
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
    }

    func testParseResponse() throws {
        let json = #"{"choices":[{"message":{"role":"assistant","content":"  明天四點開會。 "}}]}"#
        XCTAssertEqual(try OpenAICompatiblePolisher.parseResponse(data: Data(json.utf8)), "明天四點開會。")
        XCTAssertThrowsError(try OpenAICompatiblePolisher.parseResponse(data: Data("{}".utf8)))
    }
}

final class WAVEncoderTests: XCTestCase {
    func testHeaderAndSize() {
        let data = WAVEncoder.encode(samples: [0, 1, -1, 0.5], sampleRate: 16000)
        XCTAssertEqual(data.count, WAVEncoder.headerSize + 8)
        XCTAssertEqual(String(decoding: data[0..<4], as: UTF8.self), "RIFF")
        XCTAssertEqual(String(decoding: data[8..<12], as: UTF8.self), "WAVE")
        XCTAssertEqual(String(decoding: data[36..<40], as: UTF8.self), "data")
    }

    func testPayloadDuration() {
        let payload = AudioPayload(samples: [Float](repeating: 0, count: 8000), sampleRate: 16000)
        XCTAssertEqual(payload.duration, 0.5, accuracy: 0.0001)
    }
}

final class JSONStoreTests: XCTestCase {
    var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    func testRoundTrip() throws {
        let store = JSONFileStore<[DictionaryTerm]>(url: dir.appendingPathComponent("dict.json"))
        XCTAssertNil(try store.load())
        let terms = [DictionaryTerm(term: "Voicecribe", createdAt: Date(timeIntervalSince1970: 1_000_000))]
        try store.save(terms)
        XCTAssertEqual(try store.load(), terms)
    }

    func testCorruptFileFallsBackToDefault() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("settings.json")
        try Data("not json".utf8).write(to: url)
        let store = JSONFileStore<AppSettings>(url: url)
        XCTAssertEqual(store.load(default: AppSettings()), AppSettings())
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.appendingPathExtension("corrupt").path))
    }

    func testSettingsDecodeMissingKeysUsesDefaults() throws {
        let json = #"{"llmModel":"llama3","hotkey":"unknownKey"}"#
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        XCTAssertEqual(settings.llmModel, "llama3")
        XCTAssertEqual(settings.hotkey, .fn)
        XCTAssertTrue(settings.sttUseMock)
    }

    func testHistoryLogLimitAndSearch() {
        var entries: [HistoryEntry] = []
        for i in 0..<5 {
            entries = HistoryLog.adding(HistoryEntry(rawText: "r\(i)", finalText: "第\(i)筆", duration: 1, polished: false), to: entries, limit: 3)
        }
        XCTAssertEqual(entries.map(\.finalText), ["第4筆", "第3筆", "第2筆"])
        XCTAssertEqual(HistoryLog.search(entries, query: "3").map(\.finalText), ["第3筆"])
        XCTAssertEqual(HistoryLog.search(entries, query: " ").count, 3)
    }
}

struct FailingPolisher: PolishProvider {
    func polish(_ transcript: String, context: PolishContext) async throws -> String {
        throw PolishError.server(status: 500, message: "boom")
    }
}

struct SlowPolisher: PolishProvider {
    func polish(_ transcript: String, context: PolishContext) async throws -> String {
        try await Task.sleep(nanoseconds: 2_000_000_000)
        return "too late"
    }
}

struct UppercasePolisher: PolishProvider {
    func polish(_ transcript: String, context: PolishContext) async throws -> String {
        transcript.uppercased()
    }
}

final class DictationPipelineTests: XCTestCase {
    let request = TranscriptionRequest(audio: AudioPayload(samples: [0], sampleRate: 16000), language: .auto)

    func pipeline(_ text: String) -> DictationPipeline {
        DictationPipeline(stt: MockSTTProvider(delay: 0, fixedText: text))
    }

    func testWithoutPolish() async throws {
        let result = try await pipeline(" hello ").run(request: request, polish: nil)
        XCTAssertEqual(result, PipelineResult(rawText: "hello", finalText: "hello", polished: false))
    }

    func testPolishSuccess() async throws {
        let options = PolishOptions(provider: UppercasePolisher(), context: PolishContext(), timeout: 1)
        let result = try await pipeline("hello").run(request: request, polish: options)
        XCTAssertEqual(result.finalText, "HELLO")
        XCTAssertTrue(result.polished)
        XCTAssertNil(result.polishError)
    }

    func testPolishFailureFallsBackToRaw() async throws {
        let options = PolishOptions(provider: FailingPolisher(), context: PolishContext(), timeout: 1)
        let result = try await pipeline("hello").run(request: request, polish: options)
        XCTAssertEqual(result.finalText, "hello")
        XCTAssertFalse(result.polished)
        XCTAssertNotNil(result.polishError)
    }

    func testPolishTimeoutFallsBackToRaw() async throws {
        let options = PolishOptions(provider: SlowPolisher(), context: PolishContext(), timeout: 0.1)
        let result = try await pipeline("hello").run(request: request, polish: options)
        XCTAssertEqual(result.finalText, "hello")
        XCTAssertFalse(result.polished)
    }

    func testEmptyTranscriptSkipsPolish() async throws {
        let options = PolishOptions(provider: FailingPolisher(), context: PolishContext(), timeout: 1)
        let result = try await pipeline("   ").run(request: request, polish: options)
        XCTAssertEqual(result.finalText, "")
        XCTAssertNil(result.polishError)
    }

    func testHTTPProviderNotImplementedYet() async {
        do {
            _ = try await TranscribeHTTPProvider(endpoint: "http://localhost:8000").transcribe(request)
            XCTFail("should throw")
        } catch {
            XCTAssertEqual(error as? STTError, .notImplemented)
        }
    }
}
