import XCTest
@testable import DarkMatter

final class HandoffTests: XCTestCase {
    func testDoesNotHandoffBelow75PercentOrMidTool() {
        var state = HandoffState()
        let below = HandoffController.evaluate(
            usedTokens: 700, maxTokens: 1000,
            isMidTool: false, isStoppedByUser: false,
            isDestructiveNext: false, hasProgressThisStep: true,
            state: &state
        )
        XCTAssertEqual(below, .continueNormally)

        let midTool = HandoffController.evaluate(
            usedTokens: 800, maxTokens: 1000,
            isMidTool: true, isStoppedByUser: false,
            isDestructiveNext: false, hasProgressThisStep: true,
            state: &state
        )
        XCTAssertEqual(midTool, .continueNormally)
        XCTAssertEqual(state.handoffCount, 0)
    }

    func testTriggersHandoffAt75PercentBetweenSteps() {
        var state = HandoffState()
        let decision = HandoffController.evaluate(
            usedTokens: 750, maxTokens: 1000,
            isMidTool: false, isStoppedByUser: false,
            isDestructiveNext: false, hasProgressThisStep: true,
            state: &state
        )
        if case .triggerHandoff(let reason) = decision {
            XCTAssertTrue(reason.contains("75%"))
        } else {
            XCTFail("Expected triggerHandoff, got \(decision)")
        }
        XCTAssertEqual(state.handoffCount, 1)
    }

    func testStopsOnUserInterruptAndDestructiveAction() {
        var state = HandoffState()
        let stopped = HandoffController.evaluate(
            usedTokens: 900, maxTokens: 1000,
            isMidTool: false, isStoppedByUser: true,
            isDestructiveNext: false, hasProgressThisStep: true,
            state: &state
        )
        XCTAssertEqual(stopped, .pause(reason: "Stopped by user — handoff chain cancelled"))

        state.resetForNewTask()
        let destructive = HandoffController.evaluate(
            usedTokens: 900, maxTokens: 1000,
            isMidTool: false, isStoppedByUser: false,
            isDestructiveNext: true, hasProgressThisStep: true,
            state: &state
        )
        XCTAssertEqual(destructive, .pause(reason: "Confirmation required before destructive action"))
    }

    func testLoopLimitPausesAfter5HandoffsAnd2Stalls() {
        var stallState = HandoffState()
        _ = HandoffController.evaluate(
            usedTokens: 800, maxTokens: 1000,
            isMidTool: false, isStoppedByUser: false,
            isDestructiveNext: false, hasProgressThisStep: false,
            state: &stallState
        )
        let secondStall = HandoffController.evaluate(
            usedTokens: 800, maxTokens: 1000,
            isMidTool: false, isStoppedByUser: false,
            isDestructiveNext: false, hasProgressThisStep: false,
            state: &stallState
        )
        XCTAssertEqual(secondStall, .pause(reason: "Paused after 2 consecutive handoffs without verifiable file/plan progress"))

        var limitState = HandoffState()
        XCTAssertEqual(limitState.maxHandoffs, 20)
        for _ in 0..<20 {
            let d = HandoffController.evaluate(
                usedTokens: 800, maxTokens: 1000,
                isMidTool: false, isStoppedByUser: false,
                isDestructiveNext: false, hasProgressThisStep: true,
                state: &limitState
            )
            if case .triggerHandoff = d {} else {
                XCTFail("Expected triggerHandoff before reaching limit 20")
            }
        }
        let twentyFirst = HandoffController.evaluate(
            usedTokens: 800, maxTokens: 1000,
            isMidTool: false, isStoppedByUser: false,
            isDestructiveNext: false, hasProgressThisStep: true,
            state: &limitState
        )
        XCTAssertEqual(twentyFirst, .pause(reason: "Reached handoff limit (20)"))
        XCTAssertTrue(limitState.isPaused)

        // Tras pausar, no se crean más relevos hasta resetForNewTask()
        let whilePaused = HandoffController.evaluate(
            usedTokens: 800, maxTokens: 1000,
            isMidTool: false, isStoppedByUser: false,
            isDestructiveNext: false, hasProgressThisStep: true,
            state: &limitState
        )
        XCTAssertEqual(whilePaused, .pause(reason: "Handoff chain is paused"))

        limitState.resetForNewTask()
        XCTAssertFalse(limitState.isPaused)
        XCTAssertEqual(limitState.handoffCount, 0)
    }

    func testProjectContextDoesNotOverwriteExistingFiles() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("dm-proj-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let customAgents = "# MY CUSTOM AGENTS\n"
        try customAgents.write(to: tmp.appendingPathComponent("AGENTS.md"), atomically: true, encoding: .utf8)

        let created = ProjectContext.ensureProjectFiles(in: tmp)
        XCTAssertFalse(created.contains("AGENTS.md"))
        XCTAssertTrue(created.contains("PLAN.md"))
        XCTAssertTrue(created.contains("PROGRESS.md"))
        XCTAssertTrue(created.contains("HANDOFF.md"))

        let afterAgents = try String(contentsOf: tmp.appendingPathComponent("AGENTS.md"), encoding: .utf8)
        XCTAssertEqual(afterAgents, customAgents)

        let hybridFiles = HandoffController.filesForGeminiHybrid(in: tmp)
        XCTAssertEqual(hybridFiles, ProjectContext.managedFiles)
    }

    func testVerifiableProgressDetection() {
        var state = HandoffState()
        XCTAssertFalse(state.recordAndCheckVerifiableProgress(changedFilesCount: 0, completedPlanSteps: 0))
        XCTAssertTrue(state.recordAndCheckVerifiableProgress(changedFilesCount: 1, completedPlanSteps: 0))
        XCTAssertFalse(state.recordAndCheckVerifiableProgress(changedFilesCount: 1, completedPlanSteps: 0))
        XCTAssertTrue(state.recordAndCheckVerifiableProgress(changedFilesCount: 1, completedPlanSteps: 1))
    }
}
