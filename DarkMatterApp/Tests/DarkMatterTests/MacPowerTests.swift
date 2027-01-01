import XCTest
@testable import DarkMatter

final class MacPowerTests: XCTestCase {
    private let qwen4 = "unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_M"

    func testASmallMacKeepsItsMeasuredLimits() {
        for memory in [8, 16, 24] {
            for level in ReasoningLevel.allCases {
                XCTAssertEqual(MacPower.contextTokens(level, model: qwen4, modelGB: 11, memoryGB: memory), level.serverContextTokens)
            }
        }
        XCTAssertEqual(MacPower.agentSteps(window: 49_152), AgentStore.maxAgentSteps)
        XCTAssertEqual(MacPower.maxOutput(.xhigh, window: 98_304), ReasoningLevel.xhigh.maxOutputTokens)
        XCTAssertEqual(MacPower.documentCharacters(window: 32_768), 12_288)
        XCTAssertNil(AgentStore.evaluateStallAlert(silentSeconds: 40, promptTokens: 30_000))
        XCTAssertEqual(AgentStore.evaluateStallAlert(silentSeconds: 90, promptTokens: 30_000)?.id, "stall-crit")
    }

    func testABigMacGetsMoreRoomOnlyWhenTheModelLeavesIt() {
        XCTAssertEqual(MacPower.contextTokens(.low, model: qwen4, modelGB: 37, memoryGB: 128), 131_072)
        XCTAssertEqual(MacPower.contextTokens(.xhigh, model: qwen4, modelGB: 37, memoryGB: 128), 262_144)
        XCTAssertEqual(MacPower.contextTokens(.low, model: qwen4, modelGB: 37, memoryGB: 64), 65_536)
        XCTAssertEqual(MacPower.contextTokens(.xhigh, model: "unsloth/Qwen3.8-27B-GGUF:UD-Q4_K_M", modelGB: 21, memoryGB: 128), 131_072)
        XCTAssertEqual(MacPower.contextTokens(.high, model: "ISTA-DASLab/Qwen3.8-Flash-Next-GSQ-RCO-GGUF:IQ3_S", modelGB: 86, memoryGB: 96), 65_536)
        XCTAssertEqual(MacPower.contextTokens(.high, model: qwen4, modelGB: nil, memoryGB: 128), 65_536, "Unknown size: no guess")
        for level in ReasoningLevel.allCases {
            let label = MacPower.label(MacPower.contextTokens(level, model: qwen4, modelGB: 37, memoryGB: 128))
            XCTAssertNotNil(ContextBudget.parseLabel(label))
        }
        XCTAssertEqual(MacPower.agentSteps(window: 262_144), AgentStore.maxAgentSteps * 2)
        // 200K tokens read in silence are not a stuck model.
        XCTAssertNil(AgentStore.evaluateStallAlert(silentSeconds: 300, promptTokens: 200_000))
        XCTAssertNotNil(AgentStore.evaluateStallAlert(silentSeconds: 700, promptTokens: 200_000))
    }

    func testTheBestInstalledVariantForEachMac() {
        func model(_ id: String, _ gb: Int64) -> SharedModelInfo {
            SharedModelInfo(id: id, source: "Splash Ready", path: "/m", sizeBytes: gb * 1_000_000_000, sizeHuman: "\(gb) GB", ready: true, supportsNVFP4: false, supportsPLE: false)
        }
        let ready = [model("unsloth/Qwen4-35B-A3B-GGUF:UD-Q2_K_XL", 29), model(qwen4, 37), model("org/Otro", 5)]
        XCTAssertEqual(AgentStore.preferredDefaultModel(shared: ready, live: [], memoryGB: 16), "unsloth/Qwen4-35B-A3B-GGUF:UD-Q2_K_XL")
        XCTAssertEqual(AgentStore.preferredDefaultModel(shared: ready, live: [], memoryGB: 64), qwen4)
    }
}
