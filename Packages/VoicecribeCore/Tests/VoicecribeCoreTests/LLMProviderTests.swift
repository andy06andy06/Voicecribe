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
        XCTAssertEqual(PolishPrompt.system(base: "B", dictionary: [" ", ""]), "B")
        XCTAssertEqual(PolishPrompt.system(base: "B", dictionary: ["Claude", " vLLM "]), "B\n\n以下專有名詞請照這個寫法：Claude、vLLM")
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
}
