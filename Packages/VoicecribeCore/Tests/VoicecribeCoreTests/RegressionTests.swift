import XCTest
@testable import VoicecribeCore

// 全面審查時找到的 bug：每一個都先用測試重現，再修正。

final class HeatmapPagingTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    // 2026-12-23 是週三
    private var now: Date { date(2026, 12, 23, hour: 10) }

    /// 往前翻一頁（8 週）時，最後一週是 10/25（日）到 10/31（六），週四之後也是過去的日子。
    func testOlderPageShowsWholeLastWeek() throws {
        let entry = HistoryEntry(date: date(2026, 10, 30), text: "你好", duration: 1)
        let weeks = StatsCalculator.heatmap(entries: [entry], weeks: 8, weeksBack: 8, now: now, calendar: calendar)
        let last = try XCTUnwrap(weeks.last)
        XCTAssertEqual(last.startDate, date(2026, 10, 25, hour: 0))
        XCTAssertEqual(last.days.map(\.isFuture), Array(repeating: false, count: 7))
        XCTAssertEqual(last.days[5].words, 2)
        XCTAssertGreaterThan(last.days[5].level, 0)
    }

    func testLatestPageStillHidesDaysAfterToday() throws {
        let last = try XCTUnwrap(StatsCalculator.heatmap(entries: [], weeks: 8, now: now, calendar: calendar).last)
        XCTAssertEqual(last.days.map(\.isFuture), [false, false, false, false, true, true, true])
    }

    func testPagesDoNotOverlapOrSkipWeeks() throws {
        let latest = StatsCalculator.heatmap(entries: [], weeks: 8, now: now, calendar: calendar)
        let older = StatsCalculator.heatmap(entries: [], weeks: 8, weeksBack: 8, now: now, calendar: calendar)
        XCTAssertEqual(latest.first?.startDate, date(2026, 11, 1, hour: 0))
        XCTAssertEqual(older.last?.startDate, date(2026, 10, 25, hour: 0))
    }
}

final class HotkeyResetTests: XCTestCase {
    /// 錄製完 Fn + Shift + D 後先放開 Shift 再放開 Fn：這是同一次按壓的尾巴，不是「單按 Fn」。
    func testReleasingKeysHeldDuringResetDoesNotTrigger() {
        var matcher = HotkeyMatcher(combos: [.fn])
        matcher.reset(held: [.fn, .leftShift])
        XCTAssertEqual(matcher.handleFlagsChanged(held: [.fn], time: 0.1), .none)
        XCTAssertEqual(matcher.handleFlagsChanged(held: [], time: 0.2), .none)

        // 之後正常單按 Fn 照樣觸發
        XCTAssertEqual(matcher.handleFlagsChanged(held: [.fn], time: 1), .none)
        XCTAssertEqual(matcher.handleFlagsChanged(held: [], time: 1.1), .trigger)
    }

    /// 按住修飾鍵點滑鼠（例如 ⌘ + 點連結）不是「單按一下」。
    func testModifierWithMouseClickDoesNotTrigger() {
        var matcher = HotkeyMatcher(combos: [HotkeyCombo(modifiers: [.rightCommand])])
        _ = matcher.handleFlagsChanged(held: [.rightCommand], time: 0)
        matcher.noteOtherInput()
        XCTAssertEqual(matcher.handleFlagsChanged(held: [], time: 0.3), .none)

        _ = matcher.handleFlagsChanged(held: [.rightCommand], time: 1)
        XCTAssertEqual(matcher.handleFlagsChanged(held: [], time: 1.1), .trigger)
    }

    func testMouseClickWithoutModifierIsIgnored() {
        var matcher = HotkeyMatcher(combos: [.fn])
        matcher.noteOtherInput()
        _ = matcher.handleFlagsChanged(held: [.fn], time: 1)
        XCTAssertEqual(matcher.handleFlagsChanged(held: [], time: 1.1), .trigger)
    }
}

/// 假的伺服器：回傳固定的 HTTP 回應，讓 provider 走真正的 URLSession。
final class StubServer: URLProtocol {
    static var status = 200
    static var body = Data()

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "stub.test" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let response = HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class StreamErrorTests: XCTestCase {
    override func setUp() {
        super.setUp()
        URLProtocol.registerClass(StubServer.self)
    }

    override func tearDown() {
        URLProtocol.unregisterClass(StubServer.self)
        super.tearDown()
    }

    private func read(_ body: String) async -> (text: String, error: Error?) {
        StubServer.status = 200
        StubServer.body = Data(body.utf8)
        let provider = ChatCompletionsProvider(endpoint: "http://stub.test", model: "m", apiKey: nil)
        var text = ""
        do {
            for try await piece in provider.stream(ChatRequest(systemPrompt: "S", userMessage: "Q")) { text += piece }
            return (text, nil)
        } catch {
            return (text, error)
        }
    }

    /// 伺服器回答到一半出錯（HTTP 已經是 200）：不能把半截的回答當成完整的回答。
    func testErrorInTheMiddleOfStreamThrows() async throws {
        let result = await read(
            "data: {\"choices\":[{\"delta\":{\"content\":\"前半段\"}}]}\n\n"
                + "data: {\"error\":{\"message\":\"CUDA out of memory\",\"type\":\"InternalServerError\",\"code\":500}}\n\n"
                + "data: [DONE]\n\n")
        XCTAssertEqual(result.text, "前半段")
        let error = try XCTUnwrap(result.error)
        XCTAssertTrue(error.localizedDescription.contains("CUDA out of memory"), error.localizedDescription)
    }

    func testErrorAsFirstEventKeepsServerMessage() async throws {
        for line in ["{\"error\":\"model overloaded\"}", "{\"object\":\"error\",\"message\":\"model overloaded\",\"code\":400}"] {
            let result = await read("data: \(line)\n\ndata: [DONE]\n\n")
            let error = try XCTUnwrap(result.error)
            XCTAssertTrue(error.localizedDescription.contains("model overloaded"), error.localizedDescription)
        }
    }

    func testNullErrorFieldIsNotAnError() async {
        let result = await read("data: {\"error\":null,\"choices\":[{\"delta\":{\"content\":\"好\"}}]}\n\ndata: [DONE]\n\n")
        XCTAssertNil(result.error)
        XCTAssertEqual(result.text, "好")
    }
}

final class ReasoningTextTests: XCTestCase {
    func testRemovesReasoning() {
        let cases: [(String, String)] = [
            ("<think>\n使用者想整理文字。\n</think>\n\n明天下午四點開會。", "明天下午四點開會。"),
            ("\n<think></think>\n明天開會。", "明天開會。"),
            // 有些模型的 chat template 已經先放了 <think>，回應裡只看得到結尾
            ("先看看逐字稿。\n</think>\n\n明天開會。", "明天開會。"),
            // 還在思考就被截斷：沒有可用的內容
            ("<think>\n使用者想", ""),
            // 一般文字和內文提到標籤時都不動
            ("明天開會。", "明天開會。"),
            ("Qwen 會輸出 <think>…</think> 標籤。", "Qwen 會輸出 <think>…</think> 標籤。"),
            ("結尾的 </think> 標籤不見了。", "結尾的 </think> 標籤不見了。"),
        ]
        for (input, expected) in cases {
            XCTAssertEqual(ReasoningText.strip(input), expected)
        }
    }

    func testPolishNeverInsertsReasoning() {
        XCTAssertEqual(PolishPrompt.clean("<think>\n整理一下\n</think>\n\n<transcript>\n你好。\n</transcript>"), "你好。")
        XCTAssertNil(PolishPrompt.clean("<think>\n想到一半"))
    }
}

final class SalvageStoreTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("voicecribe-salvage-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    private func write(_ json: String) throws -> JSONFileStore<[HistoryEntry]> {
        let url = directory.appendingPathComponent("history.json")
        try Data(json.utf8).write(to: url)
        return JSONFileStore(url: url)
    }

    private func backups() throws -> [String] {
        try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("history.json.corrupt") }
            .map { try String(contentsOf: $0, encoding: .utf8) }
    }

    /// 一筆讀不懂時，其他筆不能跟著消失。
    func testOneBadHistoryEntryDoesNotDropTheRest() throws {
        let store = try write("""
            [
              { "id": "6B1F3C52-0000-4000-8000-000000000001", "date": "2026-12-23T02:00:00Z", "text": "第一筆", "duration": 1, "kind": "dictation" },
              { "id": "6B1F3C52-0000-4000-8000-000000000002", "date": "昨天", "text": "第二筆", "duration": 1 },
              { "id": "6B1F3C52-0000-4000-8000-000000000003", "date": "2026-12-21T02:00:00Z", "text": "第三筆", "duration": 1 }
            ]
            """)
        XCTAssertEqual(store.load(default: []).map(\.text), ["第一筆", "第三筆"])
        // 原檔留一份備份，之後讀到的是救回來的內容
        XCTAssertTrue(try backups().contains { $0.contains("第二筆") })
        XCTAssertEqual(store.load(default: []).count, 2)
    }

    func testTruncatedFileFallsBackToDefaultAndKeepsBackup() throws {
        let store = try write("[ { \"text\": \"寫到一半")
        XCTAssertEqual(store.load(default: []), [])
        XCTAssertTrue(try backups().contains { $0.contains("寫到一半") })
    }

    /// 檔案第二次壞掉時，第一次的備份（可能是唯一完整的一份）不能被蓋掉。
    func testSecondCorruptionKeepsTheFirstBackup() throws {
        _ = try write("第一次壞掉").load(default: [])
        _ = try write("第二次壞掉").load(default: [])
        XCTAssertEqual(Set(try backups()), ["第一次壞掉", "第二次壞掉"])
    }
}

final class LocalServerSettingsTests: XCTestCase {
    private let localModel = "CohereLabs/cohere-transcribe-03-2026"

    private func read(_ json: String) throws -> AppSettings {
        try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
    }

    /// 伺服器跑在同一台電腦時，位址就是 localhost、模型名稱就是 vLLM 的完整名稱。
    /// 這些剛好是 0.1.0 的預設值，但使用者自己填的不能在下次打開 App 時被清掉。
    func testLocalServerTypedByUserIsKept() throws {
        var typed = AppSettings()
        typed.sttEndpoint = "http://localhost:8000"
        typed.sttModel = localModel
        typed.llmEndpoint = "http://localhost:8001"
        let reopened = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(typed))
        XCTAssertEqual(reopened.sttEndpoint, "http://localhost:8000")
        XCTAssertEqual(reopened.sttModel, localModel)
        XCTAssertEqual(reopened.llmEndpoint, "http://localhost:8001")
    }

    /// 從 0.1.0 的設定檔（有 sttUseMock 欄位）升級後，再填 localhost 也要留得住。
    func testLocalServerTypedAfterUpgradeIsKept() throws {
        var upgraded = try read(
            #"{"sttUseMock":true,"sttEndpoint":"http://localhost:8000","sttModel":"\#(localModel)","llmEndpoint":"http://localhost:8001"}"#)
        XCTAssertEqual(upgraded.sttEndpoint, "")
        XCTAssertEqual(upgraded.sttModel, "cohere")
        XCTAssertEqual(upgraded.llmEndpoint, "")

        upgraded.sttEndpoint = "http://localhost:8000"
        let reopened = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(upgraded))
        XCTAssertEqual(reopened.sttEndpoint, "http://localhost:8000")
    }
}

final class RequestDetailTests: XCTestCase {
    private var audio: TranscriptionRequest {
        TranscriptionRequest(audio: AudioPayload(samples: [0, 0], sampleRate: 16_000), language: .auto)
    }

    /// 從網頁複製 API Key 常帶到換行或空白；語音和文字模型要一樣處理。
    func testTranscriptionTrimsAPIKey() throws {
        let request = try TranscribeHTTPProvider(endpoint: "http://h", model: "m", apiKey: " sk-1\n").makeURLRequest(audio)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer sk-1")
        let blank = try TranscribeHTTPProvider(endpoint: "http://h", model: "m", apiKey: "  ").makeURLRequest(audio)
        XCTAssertNil(blank.value(forHTTPHeaderField: "Authorization"))
    }

    func testSchemeIsCaseInsensitive() throws {
        XCTAssertNoThrow(try TranscribeHTTPProvider.transcriptionsURL(endpoint: "HTTP://gpu:8000"))
        XCTAssertNoThrow(try ChatCompletionsProvider.completionsURL(endpoint: "Https://gpu:8001"))
        XCTAssertThrowsError(try ChatCompletionsProvider.completionsURL(endpoint: "ftp://gpu"))
    }

    /// 伺服器前面的登入頁或錯誤頁（HTTP 200）不能被當成轉錄結果貼出去。
    func testHTMLPageIsNotATranscript() throws {
        for body in ["<!DOCTYPE html>\n<html><body>Sign in</body></html>", "  <html lang=\"zh\"><head></head></html>"] {
            XCTAssertThrowsError(try TranscribeHTTPProvider.parseResponse(data: Data(body.utf8)))
        }
        XCTAssertEqual(try TranscribeHTTPProvider.parseResponse(data: Data("明天開會。\n".utf8)), "明天開會。")
    }

    /// 選取的內容本身有 ``` 時（例如 README），外層要用更長的圍欄，模型才分得清哪裡結束。
    func testSelectionWithCodeFenceUsesLongerFence() {
        XCTAssertEqual(
            AskPrompt.userMessage(question: "解釋", selection: "```js\nlet x\n```"),
            "以下是我選取的內容：\n````\n```js\nlet x\n```\n````\n\n解釋")
    }
}
