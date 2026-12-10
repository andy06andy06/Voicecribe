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
        XCTAssertEqual(settings.dictationHotkeys, [.fn])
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

    func testHTTPProviderInvalidEndpoint() async {
        do {
            _ = try await TranscribeHTTPProvider(endpoint: "not a url", model: "m").transcribe(request)
            XCTFail("should throw")
        } catch {
            XCTAssertEqual(error as? STTError, .invalidEndpoint("not a url"))
        }
    }
}

final class SettingsMigrationTests: XCTestCase {
    func testLegacyHotkeyIsMigrated() throws {
        let json = #"{"hotkey":"rightOption"}"#
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        XCTAssertEqual(settings.dictationHotkeys, [HotkeyCombo(modifiers: [.rightOption])])
    }

    func testRoundTrip() throws {
        var settings = AppSettings()
        settings.dictationHotkeys = [.fn, HotkeyCombo(modifiers: [.leftControl, .leftOption], keyCode: 2, keyLabel: "D")]
        settings.historyRetention = .thirtyDays
        settings.appearance = .dark
        settings.microphoneDeviceUID = "mic-1"
        let data = try JSONEncoder().encode(settings)
        XCTAssertEqual(try JSONDecoder().decode(AppSettings.self, from: data), settings)
    }

    func testEmptyHotkeysFallBackToFn() throws {
        let json = #"{"dictationHotkeys":[]}"#
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        XCTAssertEqual(settings.dictationHotkeys, [.fn])
    }
}

final class HotkeyMatcherTests: XCTestCase {
    func testFnTapTriggers() {
        var m = HotkeyMatcher(combos: [.fn])
        XCTAssertEqual(m.handleFlagsChanged(held: [.fn], time: 0), .none)
        XCTAssertEqual(m.handleFlagsChanged(held: [], time: 0.2), .trigger)
    }

    func testFnWithOtherKeyDoesNotTrigger() {
        var m = HotkeyMatcher(combos: [.fn])
        _ = m.handleFlagsChanged(held: [.fn], time: 0)
        XCTAssertEqual(m.handleKeyDown(keyCode: 0x7A, isRepeat: false), .none) // F1
        XCTAssertEqual(m.handleFlagsChanged(held: [], time: 0.3), .none)
    }

    func testHoldingTooLongDoesNotTrigger() {
        var m = HotkeyMatcher(combos: [.fn], maxTapDuration: 1)
        _ = m.handleFlagsChanged(held: [.fn], time: 0)
        XCTAssertEqual(m.handleFlagsChanged(held: [], time: 1.5), .none)
    }

    func testModifierPairMustMatchExactly() {
        let pair = HotkeyCombo(modifiers: [.fn, .leftShift])
        var m = HotkeyMatcher(combos: [.fn, pair])
        _ = m.handleFlagsChanged(held: [.fn], time: 0)
        _ = m.handleFlagsChanged(held: [.fn, .leftShift], time: 0.1)
        _ = m.handleFlagsChanged(held: [.fn], time: 0.2)
        XCTAssertEqual(m.handleFlagsChanged(held: [], time: 0.3), .trigger)

        var onlyFn = HotkeyMatcher(combos: [.fn])
        _ = onlyFn.handleFlagsChanged(held: [.fn], time: 0)
        _ = onlyFn.handleFlagsChanged(held: [.fn, .leftShift], time: 0.1)
        XCTAssertEqual(onlyFn.handleFlagsChanged(held: [], time: 0.2), .none)
    }

    func testKeyComboTriggersAndConsumes() {
        let combo = HotkeyCombo(modifiers: [.leftControl, .leftOption], keyCode: 2, keyLabel: "D")
        var m = HotkeyMatcher(combos: [combo])
        _ = m.handleFlagsChanged(held: [.leftControl], time: 0)
        _ = m.handleFlagsChanged(held: [.leftControl, .leftOption], time: 0.05)
        XCTAssertEqual(m.handleKeyDown(keyCode: 2, isRepeat: false), .triggerAndConsume)
        XCTAssertEqual(m.handleKeyDown(keyCode: 2, isRepeat: true), .consume)
        XCTAssertEqual(m.handleKeyUp(keyCode: 2), .consume)
        _ = m.handleFlagsChanged(held: [.leftControl], time: 0.3)
        XCTAssertEqual(m.handleFlagsChanged(held: [], time: 0.35), .none)
    }

    func testKeyComboRequiresExactModifiers() {
        let combo = HotkeyCombo(modifiers: [.leftControl, .leftOption], keyCode: 2, keyLabel: "D")
        var m = HotkeyMatcher(combos: [combo])
        _ = m.handleFlagsChanged(held: [.leftControl], time: 0)
        XCTAssertEqual(m.handleKeyDown(keyCode: 2, isRepeat: false), .none)
    }

    func testHeldFromFlags() {
        XCTAssertEqual(ModifierKey.held(fromFlags: 0x0080_0000 | 0x0000_0002), [.fn, .leftShift])
        XCTAssertEqual(ModifierKey.held(fromFlags: 0x0000_0040), [.rightOption])
    }

    func testComboAcceptability() {
        XCTAssertTrue(HotkeyCombo.fn.isAcceptable)
        XCTAssertTrue(HotkeyCombo(modifiers: [], keyCode: 0x69, keyLabel: "F13").isAcceptable)
        XCTAssertFalse(HotkeyCombo(modifiers: [], keyCode: 2, keyLabel: "D").isAcceptable)
        XCTAssertFalse(HotkeyCombo(modifiers: []).isAcceptable)
    }

    func testDisplayParts() {
        let combo = HotkeyCombo(modifiers: [.leftShift, .fn], keyCode: nil)
        XCTAssertEqual(combo.parts, ["Fn", "Left Shift"])
    }
}

final class ExtendedStatsTests: XCTestCase {
    var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Taipei")!
        return c
    }

    func date(_ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: 12))!
    }

    func entry(_ date: Date, _ text: String, app: String? = nil) -> HistoryEntry {
        HistoryEntry(date: date, rawText: text, finalText: text, duration: 5, appBundleID: app, polished: false)
    }

    func testActiveAndLongestStreak() {
        let entries = [date(12, 1), date(12, 2), date(12, 3), date(12, 7), date(12, 8), date(12, 8)].map { entry($0, "字") }
        let stats = StatsCalculator.compute(entries: entries, now: date(12, 8), calendar: calendar)
        XCTAssertEqual(stats.activeDays, 5)
        XCTAssertEqual(stats.longestStreak, 3)
        XCTAssertEqual(stats.streakDays, 2)
    }

    func testHeatmapShape() {
        // 2026-12-10 是週四
        let entries = [entry(date(12, 10), "一二三"), entry(date(12, 6), "一")]
        let weeks = StatsCalculator.heatmap(entries: entries, weeks: 4, now: date(12, 10), calendar: calendar)
        XCTAssertEqual(weeks.count, 4)
        XCTAssertTrue(weeks.allSatisfy { $0.days.count == 7 })
        let last = weeks[3]
        XCTAssertEqual(calendar.component(.weekday, from: last.days[0].date), 1) // 週日
        XCTAssertEqual(last.days[0].words, 1)  // 12/6
        XCTAssertEqual(last.days[4].words, 3)  // 12/10
        XCTAssertFalse(last.days[4].isFuture)
        XCTAssertTrue(last.days[5].isFuture)
        XCTAssertGreaterThan(last.days[4].level, last.days[0].level)
        XCTAssertEqual(last.days[1].level, 0)
    }

    func testCategoryBreakdown() {
        let entries = [
            entry(date(12, 1), "一二三", app: "com.apple.mail"),
            entry(date(12, 1), "一", app: "com.tinyspeck.slackmacgap"),
            entry(date(12, 1), "一二三四", app: "com.unknown.app")
        ]
        let shares = StatsCalculator.categoryBreakdown(entries: entries)
        XCTAssertEqual(shares.map(\.category), [.other, .email, .chat])
        XCTAssertEqual(shares.map(\.fraction).reduce(0, +), 1, accuracy: 0.0001)
    }

    func testAppCategory() {
        XCTAssertEqual(AppCategory.category(forBundleID: "com.apple.Notes"), .document)
        XCTAssertEqual(AppCategory.category(forBundleID: "com.openai.chat"), .aiAssistant)
        XCTAssertEqual(AppCategory.category(forBundleID: "com.jetbrains.pycharm"), .development)
        XCTAssertEqual(AppCategory.category(forBundleID: nil), .other)
    }

    func testRetentionPruning() {
        let now = date(12, 10)
        let entries = [entry(date(12, 9), "a"), entry(date(11, 1), "b")]
        XCTAssertEqual(HistoryLog.pruned(entries, retention: .sevenDays, now: now).map(\.finalText), ["a"])
        XCTAssertEqual(HistoryLog.pruned(entries, retention: .forever, now: now).count, 2)
    }
}

final class TranscribeHTTPProviderTests: XCTestCase {
    func testURLBuilding() throws {
        XCTAssertEqual(try TranscribeHTTPProvider.transcriptionsURL(endpoint: "http://localhost:8000").absoluteString,
                       "http://localhost:8000/v1/audio/transcriptions")
        XCTAssertEqual(try TranscribeHTTPProvider.transcriptionsURL(endpoint: "http://h:8000/v1/").absoluteString,
                       "http://h:8000/v1/audio/transcriptions")
        XCTAssertEqual(try TranscribeHTTPProvider.transcriptionsURL(endpoint: "https://h/v1/audio/transcriptions").absoluteString,
                       "https://h/v1/audio/transcriptions")
        XCTAssertThrowsError(try TranscribeHTTPProvider.transcriptionsURL(endpoint: "ftp://h"))
    }

    func testMultipartRequest() throws {
        let provider = TranscribeHTTPProvider(endpoint: "http://localhost:8000", model: "cohere", apiKey: "k", sendPrompt: true)
        let audio = AudioPayload(samples: [0, 0.5], sampleRate: 16000)
        let request = TranscriptionRequest(audio: audio, language: .zhTW, hints: ["Voicecribe", " "])
        let urlRequest = try provider.makeURLRequest(request, boundary: "B")
        XCTAssertEqual(urlRequest.value(forHTTPHeaderField: "Content-Type"), "multipart/form-data; boundary=B")
        XCTAssertEqual(urlRequest.value(forHTTPHeaderField: "Authorization"), "Bearer k")
        let body = try XCTUnwrap(urlRequest.httpBody)
        let text = String(decoding: body, as: UTF8.self)
        XCTAssertTrue(text.contains("name=\"model\"\r\n\r\ncohere\r\n"))
        XCTAssertTrue(text.contains("name=\"language\"\r\n\r\nzh\r\n"))
        XCTAssertTrue(text.contains("name=\"prompt\"\r\n\r\nVoicecribe\r\n"))
        XCTAssertTrue(text.contains("name=\"file\"; filename=\"audio.wav\""))
        XCTAssertTrue(text.hasSuffix("--B--\r\n"))
        XCTAssertTrue(body.count > audio.wavData.count)
    }

    func testNoLanguageOrPromptByDefault() throws {
        let provider = TranscribeHTTPProvider(endpoint: "http://localhost:8000", model: "cohere")
        let request = TranscriptionRequest(audio: AudioPayload(samples: [0], sampleRate: 16000), language: .auto, hints: ["X"])
        let text = String(decoding: try provider.makeURLRequest(request, boundary: "B").httpBody!, as: UTF8.self)
        XCTAssertFalse(text.contains("name=\"language\""))
        XCTAssertFalse(text.contains("name=\"prompt\""))
    }

    func testParseResponse() throws {
        XCTAssertEqual(try TranscribeHTTPProvider.parseResponse(data: Data(#"{"text":" 你好 "}"#.utf8)), "你好")
        XCTAssertEqual(try TranscribeHTTPProvider.parseResponse(data: Data(#"{"text":""}"#.utf8)), "")
        XCTAssertEqual(try TranscribeHTTPProvider.parseResponse(data: Data("plain text".utf8)), "plain text")
        XCTAssertThrowsError(try TranscribeHTTPProvider.parseResponse(data: Data(#"{"error":"x"}"#.utf8)))
    }
}
