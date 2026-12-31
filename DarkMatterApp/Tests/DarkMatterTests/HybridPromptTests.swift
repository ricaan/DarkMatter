import XCTest
@testable import DarkMatter

final class HybridPromptTests: XCTestCase {
    func testPlanIsOnlyGuidance() {
        let plan = HybridPlan(summaryForUser: "Resumen", steps: [
            HybridStep(step: 1, objective: "Crear CPU", allowedTools: ["write_file"], contextSummary: "ctx", doneCriteria: "compila")
        ])
        let guide = HybridOrchestrator.guide(for: plan)
        XCTAssertTrue(guide.contains("guidance only"))
        XCTAssertTrue(guide.contains("Crear CPU"))
    }

    func testRouterNoteIsDroppedWhenItRepeatsTheRequest() {
        XCTAssertEqual(HybridOrchestrator.guide(routerNote: " crea X ", original: "crea X"), "")
        XCTAssertTrue(HybridOrchestrator.guide(routerNote: "usa swift", original: "crea X").contains("usa swift"))
    }

    func testStepTextIsKeptNotOverwritten() {
        let a = AgentStore.joinVisible("", "Voy a crear X.\n")
        let b = AgentStore.joinVisible(a, "")
        let c = AgentStore.joinVisible(b, "Listo.")
        XCTAssertEqual(c, "Voy a crear X.\n\nListo.")
        XCTAssertEqual(AgentStore.joinVisible(c, "Listo."), c)
    }

    func testHandoffKeepsOriginalAndLaterRequests() {
        let resume = HandoffController.buildResumePrompt(previousChatId: "a", workspaceURL: FileManager.default.temporaryDirectory)
        XCTAssertEqual(HandoffController.goal(previous: nil, latest: "crea X"), "crea X")
        XCTAssertEqual(HandoffController.goal(previous: "crea X", latest: resume), "crea X")
        let both = HandoffController.goal(previous: "crea X", latest: "agrega Y")
        XCTAssertTrue(both.hasPrefix("crea X") && both.hasSuffix("agrega Y"))
    }
}
