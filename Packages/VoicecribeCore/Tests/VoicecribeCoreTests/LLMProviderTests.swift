import XCTest
@testable import VoicecribeCore

final class LLMProviderTests: XCTestCase {
    func testCompletionsURL() throws {
        for e in ["http://h:8001", "http://h:8001/", "http://h:8001/v1", " http://h:8001/v1/chat/completions "] {
            XCTAssertEqual(try ChatCompletionsProvider.completionsURL(endpoint: e).absoluteString, "http://h:8001/v1/chat/completions")
        }
        XCTAssertThrowsError(try ChatCompletionsProvider.completionsURL(endpoint: "ftp://h"))
        XCTAssertThrowsError(try ChatCompletionsProvider.completionsURL(endpoint: ""))
    }

    func testRequestBody() throws {
        let p = ChatCompletionsProvider(endpoint: "http://h:8001", model: "qwen", apiKey: "sk")
        let r = try p.makeURLRequest(ChatRequest(systemPrompt: "S", userMessage: "Q"), stream: false)
        XCTAssertEqual(r.httpMethod, "POST")
        XCTAssertEqual(r.url?.absoluteString, "http://h:8001/v1/chat/completions")
        XCTAssertEqual(r.value(forHTTPHeaderField: "Authorization"), "Bearer sk")
        XCTAssertEqual(r.value(forHTTPHeaderField: "Content-Type"), "application/json")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(r.httpBody)) as? [String: Any])
        XCTAssertEqual(body["model"] as? String, "qwen")
        XCTAssertEqual(body["stream"] as? Bool, false)
        let msgs = try XCTUnwrap(body["messages"] as? [[String: String]])
        XCTAssertEqual(msgs, [["role": "system", "content": "S"], ["role": "user", "content": "Q"]])
    }

    func testNoAuthorizationWithoutKey() throws {
        for key in [nil, "", "  "] as [String?] {
            let p = ChatCompletionsProvider(endpoint: "http://h:8001", model: "m", apiKey: key)
            let r = try p.makeURLRequest(ChatRequest(systemPrompt: "S", userMessage: "Q"), stream: false)
            XCTAssertNil(r.value(forHTTPHeaderField: "Authorization"))
        }
    }

    func testParseCompletion() throws {
        let data = Data(#"{"choices":[{"message":{"role":"assistant","content":"整理好了"}}]}"#.utf8)
        XCTAssertEqual(try ChatCompletionsProvider.parseCompletion(data: data), "整理好了")
        XCTAssertThrowsError(try ChatCompletionsProvider.parseCompletion(data: Data("{}".utf8)))
        XCTAssertThrowsError(try ChatCompletionsProvider.parseCompletion(data: Data(#"{"choices":[]}"#.utf8)))
        XCTAssertThrowsError(try ChatCompletionsProvider.parseCompletion(data: Data("not json".utf8)))
    }

    func testErrorMessages() {
        XCTAssertEqual(LLMError.server(status: 500, message: "boom").errorDescription, "文字模型伺服器錯誤（500）：boom")
        XCTAssertTrue(LLMError.emptyResponse.errorDescription?.hasPrefix("文字模型伺服器") == true)
    }

    func testPolishPrompt() {
        XCTAssertEqual(PolishPrompt.system(base: "B", dictionary: []), "B")
        XCTAssertEqual(PolishPrompt.system(base: "B", terms: []), "B")
        let withMeaning = PolishPrompt.system(base: "B", terms: [
            DictionaryTerm(term: "個咪", note: " 一對一\n開會 "),
            DictionaryTerm(term: "何坪"),
            DictionaryTerm(term: " ", note: "空的詞不送"),
        ])
        XCTAssertTrue(withMeaning.contains("以下專有名詞：個咪（一對一 開會）、何坪。"))
        XCTAssertTrue(withMeaning.hasSuffix("詞後面括號裡是這個詞的意思，只用來判斷，不要寫進結果。"))
        XCTAssertFalse(withMeaning.contains("空的詞不送"))
        // 都沒有語意時和只給詞彙一樣
        XCTAssertEqual(
            PolishPrompt.system(base: "B", terms: [DictionaryTerm(term: "Claude", note: "  "), DictionaryTerm(term: "vLLM")]),
            PolishPrompt.system(base: "B", dictionary: ["Claude", "vLLM"])
        )
        XCTAssertEqual(PolishPrompt.system(base: "B", dictionary: [" ", ""]), "B")
        XCTAssertEqual(
            PolishPrompt.system(base: "B", dictionary: ["Claude", " vLLM "]),
            "B\n\n這段話裡可能提到以下專有名詞：Claude、vLLM。語音辨識常把它們聽錯，寫成發音相近的其他字。"
                + "如果某個地方的發音和其中一個詞相近，而且依上下文應該是這個詞，就改成這個寫法；"
                + "上下文說得通的一般詞語不要改。這些詞也可能都沒有出現。"
        )
        XCTAssertEqual(PolishPrompt.userMessage("嗯 你好"), "<transcript>\n嗯 你好\n</transcript>")
        XCTAssertEqual(PolishPrompt.clean("  你好。\n"), "你好。")
        XCTAssertEqual(PolishPrompt.clean("<transcript>\n你好。\n</transcript>"), "你好。")
        XCTAssertNil(PolishPrompt.clean(" \n "))
        XCTAssertNil(PolishPrompt.clean("<transcript></transcript>"))
    }

    func testMockPolishesTranscript() async throws {
        let mock = MockLLMProvider(delay: 0)
        let polished = try await mock.complete(ChatRequest(systemPrompt: "S", userMessage: PolishPrompt.userMessage("嗯 你好")))
        XCTAssertEqual(polished, "（Mock 潤飾）嗯 你好")
        let answer = try await mock.complete(ChatRequest(systemPrompt: "S", userMessage: "問題"))
        XCTAssertEqual(answer, MockLLMProvider.sampleAnswer)
    }

    // MARK: - 直接問

    func testUserMessageWithoutSelection() {
        XCTAssertEqual(AskPrompt.userMessage(question: "什麼是防抖？", selection: nil), "什麼是防抖？")
        XCTAssertEqual(AskPrompt.userMessage(question: "什麼是防抖？", selection: "  "), "什麼是防抖？")
    }

    func testUserMessageWithSelection() {
        XCTAssertEqual(
            AskPrompt.userMessage(question: "幫我解釋這段", selection: " let x = 1\n"),
            "以下是我選取的內容：\n```\nlet x = 1\n```\n\n幫我解釋這段")
    }

    func testUserMessageTruncatesLongSelection() {
        let long = String(repeating: "字", count: 9_000)
        let msg = AskPrompt.userMessage(question: "Q", selection: long)
        XCTAssertTrue(msg.contains(String(repeating: "字", count: 8_000) + "（已截斷）"))
        XCTAssertFalse(msg.contains(String(repeating: "字", count: 8_001)))
    }

    func testStreamingRequestBody() throws {
        let p = ChatCompletionsProvider(endpoint: "http://h:8001", model: "qwen", apiKey: "sk")
        let r = try p.makeURLRequest(ChatRequest(systemPrompt: "S", userMessage: "Q"), stream: true)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(r.httpBody)) as? [String: Any])
        XCTAssertEqual(body["stream"] as? Bool, true)
        XCTAssertEqual(r.value(forHTTPHeaderField: "Authorization"), "Bearer sk")
    }

    func testSSEParserDeltasAndDone() {
        var parser = SSEParser()
        let text = "data: {\"choices\":[{\"delta\":{\"role\":\"assistant\"}}]}\n\n" +
            "data: {\"choices\":[{\"delta\":{\"content\":\"你好\"}}]}\r\n\r\n" +
            ": keep-alive\n\n" +
            "data: {\"choices\":[{\"delta\":{\"content\":\"！\"}}]}\n\n" +
            "data: not json\n\n" +
            "data: [DONE]\n\n"
        XCTAssertEqual(parser.feed(Data(text.utf8)), [.delta("你好"), .delta("！"), .done])
    }

    func testSSEParserHandlesSplitUTF8AndLines() {
        var parser = SSEParser()
        let bytes = Array("data: {\"choices\":[{\"delta\":{\"content\":\"中文\"}}]}\n\ndata: [DONE]\n\n".utf8)
        var events: [SSEEvent] = []
        for b in bytes { events += parser.feed(Data([b])) }
        XCTAssertEqual(events, [.delta("中文"), .done])
    }

    func testMockStreamsWholeSample() async throws {
        var out = ""
        var pieces = 0
        for try await piece in MockLLMProvider(delay: 0, chunkDelay: 0).stream(ChatRequest(systemPrompt: "S", userMessage: "Q")) {
            out += piece
            pieces += 1
        }
        XCTAssertEqual(out, MockLLMProvider.sampleAnswer)
        XCTAssertGreaterThan(pieces, 1)
    }

    func testStreamWithInvalidEndpointThrows() async {
        let p = ChatCompletionsProvider(endpoint: "ftp://h", model: "m", apiKey: nil)
        do {
            for try await _ in p.stream(ChatRequest(systemPrompt: "S", userMessage: "Q")) {}
            XCTFail("應該要丟出錯誤")
        } catch {
            XCTAssertEqual(error as? LLMError, .invalidEndpoint("ftp://h"))
        }
    }

    func testServerErrorCheck() {
        let response = HTTPURLResponse(url: URL(string: "http://h")!, statusCode: 500, httpVersion: nil, headerFields: nil)!
        XCTAssertThrowsError(try ChatCompletionsProvider.check(response, body: Data("boom".utf8))) { error in
            XCTAssertEqual(error as? LLMError, .server(status: 500, message: "boom"))
        }
        let ok = HTTPURLResponse(url: URL(string: "http://h")!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        XCTAssertNoThrow(try ChatCompletionsProvider.check(ok, body: Data()))
    }
}
