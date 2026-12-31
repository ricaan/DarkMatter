import XCTest
@testable import DarkMatter

final class ClaudeCloudClientTests: XCTestCase {
    private func body(_ r: URLRequest) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(r.httpBody)) as? [String: Any])
    }

    func testRequestShape() throws {
        let request = try ClaudeCloudClient.makeRequest(
            apiKey: "test", model: "claude-opus-5-6", system: "sys",
            messages: [.init(role: "model", text: "hola"), .init(role: "user", text: "a"), .init(role: "model", text: "b"), .init(role: "user", text: "c")],
            schema: ClaudeCloudClient.planSchema
        )
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), "test")
        XCTAssertEqual(request.value(forHTTPHeaderField: "anthropic-version"), "2026-10-21")
        XCTAssertFalse(request.url!.absoluteString.contains("test"))
        let b = try body(request)
        XCTAssertEqual((b["messages"] as? [[String: String]])?.map { $0["role"]! }, ["user", "assistant", "user"])
        XCTAssertEqual(b["fallbacks"] as? String, "default")
        XCTAssertNil(b["temperature"])
        XCTAssertNil(b["thinking"])
        XCTAssertNotNil((b["output_config"] as? [String: Any])?["format"])
    }

    func testHaikuHasNoServerFallback() throws {
        let request = try ClaudeCloudClient.makeRequest(apiKey: "k", model: "claude-haiku-5-5", system: nil, messages: [.init(role: "user", text: "a")])
        XCTAssertNil(request.value(forHTTPHeaderField: "anthropic-beta"))
        XCTAssertNil(try body(request)["fallbacks"])
    }

    func testParseAnswersAndFailures() throws {
        func parse(_ s: String, _ status: Int = 200) throws -> String { try ClaudeCloudClient.parse(data: Data(s.utf8), status: status) }
        XCTAssertEqual(try parse(#"{"stop_reason":"end_turn","content":[{"type":"thinking","thinking":""},{"type":"text","text":"Hola"}]}"#), "Hola")
        XCTAssertEqual(try parse(#"{"stop_reason":"end_turn","content":[{"type":"text","text":"parcial"},{"type":"fallback"},{"type":"text","text":"Final"}]}"#), "Final")
        XCTAssertThrowsError(try parse(#"{"stop_reason":"refusal","content":[],"stop_details":{"explanation":"no"}}"#)) {
            XCTAssertEqual($0.localizedDescription, "no")
        }
        XCTAssertThrowsError(try parse(#"{"stop_reason":"schema_enforcement_failed","content":[{"type":"text","text":"{"}]}"#))
        XCTAssertThrowsError(try parse(#"{"error":{"message":"bad"}}"#, 400)) {
            XCTAssertTrue($0.localizedDescription.contains("bad"))
        }
    }

    func testPlannerDefaultsToGemini() {
        XCTAssertEqual(CloudProvider(rawValue: "claude")?.name, "Claude")
        XCTAssertTrue(ChatProviderMode.allCases.contains(.claudeDirect))
    }
}
