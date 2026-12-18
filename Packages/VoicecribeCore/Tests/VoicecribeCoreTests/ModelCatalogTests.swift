import XCTest
@testable import VoicecribeCore

final class ModelCatalogTests: XCTestCase {
    func testBaseURLStripsKnownPaths() throws {
        for endpoint in [
            "https://llm.example.com",
            "https://llm.example.com/",
            " https://llm.example.com/v1 ",
            "https://llm.example.com/v1/",
            "https://llm.example.com/v1/models",
            "https://llm.example.com/v1/chat/completions",
            "https://llm.example.com/v1/audio/transcriptions",
        ] {
            XCTAssertEqual(try ModelCatalog.baseURL(endpoint: endpoint).absoluteString, "https://llm.example.com", endpoint)
        }
        XCTAssertEqual(try ModelCatalog.modelsURL(endpoint: "http://h:4000/v1").absoluteString, "http://h:4000/v1/models")
        XCTAssertEqual(try ModelCatalog.modelInfoURL(endpoint: "http://h:4000").absoluteString, "http://h:4000/v1/model/info")
        XCTAssertEqual(try ModelCatalog.baseURL(endpoint: "https://h/litellm/v1").absoluteString, "https://h/litellm")
    }

    func testBaseURLRejectsInvalid() {
        XCTAssertThrowsError(try ModelCatalog.baseURL(endpoint: ""))
        XCTAssertThrowsError(try ModelCatalog.baseURL(endpoint: "ftp://h"))
        XCTAssertThrowsError(try ModelCatalog.baseURL(endpoint: "not a url"))
    }

    func testParsesModels() throws {
        let json = #"{"object":"list","data":[{"id":"qwen4"},{"id":"cohere"},{"id":"qwen4"},{"id":""},{"object":"model"}]}"#
        XCTAssertEqual(try ModelCatalog.parseModels(Data(json.utf8)), ["cohere", "qwen4"])
        XCTAssertThrowsError(try ModelCatalog.parseModels(Data("[]".utf8)))
        XCTAssertThrowsError(try ModelCatalog.parseModels(Data("oops".utf8)))
    }

    func testFiltersModelInfoByMode() throws {
        let json = """
        {"data":[
          {"model_name":"cohere","model_info":{"mode":"audio_transcription"}},
          {"model_name":"whisper","model_info":{"mode":"audio_transcription"}},
          {"model_name":"qwen4","model_info":{"mode":"chat"}},
          {"model_name":"qwen4","model_info":{"mode":"chat"}},
          {"model_name":"gpt-old","model_info":{"mode":"completion"}},
          {"model_name":"embed","model_info":{"mode":"embedding"}},
          {"model_name":"custom","model_info":{"mode":null}},
          {"model_name":"bare"}
        ]}
        """
        let info = try ModelCatalog.parseModelInfo(Data(json.utf8))
        XCTAssertEqual(ModelCatalog.filter(info, kind: .transcription), ["bare", "cohere", "custom", "whisper"])
        XCTAssertEqual(ModelCatalog.filter(info, kind: .chat), ["bare", "custom", "gpt-old", "qwen4"])
    }

    func testNoModesMeansNoFilter() throws {
        let json = #"{"data":[{"model_name":"a","model_info":{}},{"model_name":"b"}]}"#
        let info = try ModelCatalog.parseModelInfo(Data(json.utf8))
        XCTAssertNil(ModelCatalog.filter(info, kind: .chat))
    }

    func testSortsNaturally() throws {
        XCTAssertEqual(ModelCatalog.unique(["model10", "model2", "model1", "model2"]), ["model1", "model2", "model10"])
        XCTAssertEqual(try ModelCatalog.baseURL(endpoint: "https://models.example.com/models").absoluteString, "https://models.example.com")
    }

    func testEmptyEndpointAsksToFillIn() {
        XCTAssertThrowsError(try ModelCatalog.baseURL(endpoint: "  ")) { error in
            XCTAssertEqual(error as? ModelCatalogError, ModelCatalogError("請先填伺服器位址。"))
        }
    }

    func testSearchPutsPrefixMatchesFirst() {
        let names = ["gpt-4o", "my-qwen", "Qwen4", "cohere", "qwen4-mini"]
        XCTAssertEqual(ModelCatalog.search(names, query: "qwen"), ["Qwen4", "qwen4-mini", "my-qwen"])
        XCTAssertEqual(ModelCatalog.search(names, query: " "), names)
        XCTAssertEqual(ModelCatalog.search(names, query: "whisper"), [])
    }
}
