import XCTest
@testable import DarkMatter

final class ContextBudgetTests: XCTestCase {
    private func call(_ id: String, _ args: [String: Any]) -> [String: Any] {
        let data = try! JSONSerialization.data(withJSONObject: args)
        return ["role": "assistant", "content": "", "reasoning_content": String(repeating: "think ", count: 500),
                "tool_calls": [["id": id, "type": "function",
                                "function": ["name": "write_file", "arguments": String(data: data, encoding: .utf8)!]]]]
    }

    private func tool(_ id: String, _ text: String) -> [String: Any] {
        ["role": "tool", "tool_call_id": id, "name": "write_file", "content": text]
    }

    private func assertFits(_ messages: [[String: Any]], request: String, file: StaticString = #filePath, line: UInt = #line) {
        for window in [24576, 65536, 98304] {
            for level in [ReasoningLevel.off, .high, .xhigh] {
                for scale in [1.0, 3.0] {
                    let r = ContextBudget.fit(messages, window: window, maxOutput: level.maxOutputTokens,
                                              toolTokens: 2500, scale: scale, currentRequest: request)
                    XCTAssertLessThanOrEqual(r.promptTokens + r.maxOutputTokens, window,
                                             "window \(window) level \(level) scale \(scale)", file: file, line: line)
                    assertValid(r.messages, file: file, line: line)
                }
            }
        }
    }

    /// Every tool result follows its call, and arguments are still JSON.
    private func assertValid(_ messages: [[String: Any]], file: StaticString, line: UInt) {
        var open: Set<String> = []
        XCTAssertEqual(messages.first?["role"] as? String, "system", file: file, line: line)
        for m in messages {
            switch m["role"] as? String {
            case "assistant":
                open = []
                for c in m["tool_calls"] as? [[String: Any]] ?? [] {
                    open.insert(c["id"] as! String)
                    let args = (c["function"] as! [String: Any])["arguments"] as! String
                    XCTAssertNotNil(try? JSONSerialization.jsonObject(with: Data(args.utf8)), file: file, line: line)
                }
            case "tool":
                XCTAssertTrue(open.contains(m["tool_call_id"] as! String), file: file, line: line)
            default:
                open = []
            }
        }
    }

    func testHugeRecentResultsAndArgumentsFit() {
        // The reported case: about 145K tokens against 65K, all of it in the latest messages.
        let request = "Crea un emulador de GBA"
        let messages: [[String: Any]] = [
            ["role": "system", "content": "rules"],
            ["role": "user", "content": request],
            call("a", ["path": "cpu.c", "content": String(repeating: "mov r0, r1\n", count: 20_000)]),
            tool("a", String(repeating: "0x08000000 ", count: 20_000)),
            call("b", ["path": "mmu.c", "edits": [["old": String(repeating: "x", count: 50_000), "new": "y"]]]),
            tool("b", String(repeating: "error: bad\n", count: 10_000))
        ]
        XCTAssertGreaterThan(AgentStore.estimateTokens(messages), 140_000)
        assertFits(messages, request: request)

        let r = ContextBudget.fit(messages, window: 65536, maxOutput: 8192, toolTokens: 2500, scale: 1, currentRequest: request)
        XCTAssertTrue(r.messages.contains { ($0["content"] as? String) == request })
        XCTAssertEqual(r.messages.last?["tool_call_id"] as? String, "b")
    }

    func testManySmallStepsFitAndKeepRequestWithInjectedNotes() {
        let request = "Arregla los tests"
        var messages: [[String: Any]] = [
            ["role": "system", "content": "rules"],
            ["role": "user", "content": "old goal"],
            ["role": "user", "content": request]
        ]
        for i in 0..<400 {
            messages.append(call("c\(i)", ["path": "f\(i).swift"]))
            messages.append(tool("c\(i)", String(repeating: "line 42 ", count: 60)))
        }
        messages.append(["role": "user", "content": "DIAGNOSTIC PAUSE"])
        assertFits(messages, request: request)
        let r = ContextBudget.fit(messages, window: 32768, maxOutput: 4096, toolTokens: 2500, scale: 1, currentRequest: request)
        XCTAssertTrue(r.messages.contains { ($0["content"] as? String) == request })
    }

    func testFirstRequestLargerThanWindowFits() {
        let request = String(repeating: "número 12345 你好 ", count: 40_000)
        assertFits([["role": "system", "content": String(repeating: "rule ", count: 40_000)],
                    ["role": "user", "content": request]], request: request)
    }

    func testImagesFit() {
        let image: [String: Any] = ["type": "image_url", "image_url": ["url": "data:"]]
        let parts: [[String: Any]] = [["type": "text", "text": "mira"]] + Array(repeating: image, count: 200)
        assertFits([["role": "system", "content": "rules"], ["role": "user", "content": parts]], request: "mira")
    }

    func testSmallConversationIsUntouched() {
        let messages: [[String: Any]] = [["role": "system", "content": "rules"], ["role": "user", "content": "hola"], call("a", ["p": "x"]), tool("a", "ok")]
        let r = ContextBudget.fit(messages, window: 32768, maxOutput: 4096, toolTokens: 2500, scale: 1, currentRequest: "hola")
        XCTAssertEqual(r.messages as NSArray, messages as NSArray)
        XCTAssertEqual(r.maxOutputTokens, 4096)
    }

    func testWindowUsesRunningEngineNotSelectedLevel() {
        XCTAssertEqual(ContextBudget.window(reported: 65536, managedLabel: "96K", level: .xhigh), 65536)
        XCTAssertEqual(ContextBudget.window(reported: nil, managedLabel: "64K", level: .xhigh), 65536)
        XCTAssertEqual(ContextBudget.window(reported: nil, managedLabel: "", level: .xhigh), 32768)
    }

    func testDisplayedWindowIsTheRunningOne() {
        XCTAssertEqual(ContextBudget.displayWindow(reported: 65536, expected: ReasoningLevel.xhigh.serverContextTokens), 65536)
        XCTAssertEqual(ContextBudget.displayWindow(reported: nil, expected: ReasoningLevel.xhigh.serverContextTokens), 98304)
    }

    func testScaleLearnsFromEngineAndNeverLowers() {
        XCTAssertEqual(ContextBudget.calibratedScale(observed: 1500, estimated: 1000), 1.5)
        XCTAssertEqual(ContextBudget.calibratedScale(observed: 500, estimated: 1000), 1)
    }
}
