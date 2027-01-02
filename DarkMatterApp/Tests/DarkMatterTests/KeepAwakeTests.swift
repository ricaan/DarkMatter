import XCTest
@testable import DarkMatter

private final class SpySleepProvider: SleepActivityProvider {
    private(set) var beginCount = 0
    private(set) var endCount = 0
    private(set) var activeCount = 0

    func begin(reason: String) -> NSObjectProtocol {
        beginCount += 1
        activeCount += 1
        return NSObject()
    }

    func end(_ token: NSObjectProtocol) {
        endCount += 1
        activeCount -= 1
    }
}

/// Tests for Phase 0.4: keeping the Mac awake only during active/queued work
/// and releasing after the approval wait timeout.
final class KeepAwakeTests: XCTestCase {
    private typealias Reply = ScriptedEngine.Reply
    private let help = PauseTests()

    private func write(_ name: String) -> (name: String, args: [String: Any]) {
        ("write_file", ["path": name, "content": "hola"])
    }

    @MainActor
    func testAcquiresOnceForMultipleTasksAndReleasesOnIdle() {
        let spy = SpySleepProvider()
        let manager = KeepAwakeManager(provider: spy, approvalTimeout: 0.2)

        XCTAssertFalse(manager.isAwake)
        manager.reconcile(runningCount: 1, queuedCount: 0, approvalPendingCount: 0, generatingImage: false)
        XCTAssertTrue(manager.isAwake)
        XCTAssertEqual(spy.beginCount, 1)
        XCTAssertEqual(spy.activeCount, 1)

        // Second task queued: must not double-acquire.
        manager.reconcile(runningCount: 2, queuedCount: 1, approvalPendingCount: 0, generatingImage: false)
        XCTAssertEqual(spy.beginCount, 1)
        XCTAssertEqual(spy.activeCount, 1)

        // Back to idle: releases cleanly.
        manager.reconcile(runningCount: 0, queuedCount: 0, approvalPendingCount: 0, generatingImage: false)
        XCTAssertFalse(manager.isAwake)
        XCTAssertEqual(spy.endCount, 1)
        XCTAssertEqual(spy.activeCount, 0)
    }

    @MainActor
    func testReleasesAfterApprovalTimeoutAndReacquiresOnResponse() async throws {
        let spy = SpySleepProvider()
        let manager = KeepAwakeManager(provider: spy, approvalTimeout: 0.12)

        // Running and waiting for approval: starts awake, then releases after timeout.
        manager.reconcile(runningCount: 1, queuedCount: 0, approvalPendingCount: 1, generatingImage: false)
        XCTAssertTrue(manager.isAwake)
        XCTAssertEqual(spy.activeCount, 1)

        try await Task.sleep(nanoseconds: 220_000_000)
        XCTAssertFalse(manager.isAwake)
        XCTAssertEqual(spy.activeCount, 0)

        // User responds to approval: immediately re-acquires while task continues.
        manager.reconcile(runningCount: 1, queuedCount: 0, approvalPendingCount: 0, generatingImage: false)
        XCTAssertTrue(manager.isAwake)
        XCTAssertEqual(spy.beginCount, 2)
        XCTAssertEqual(spy.activeCount, 1)

        // Task ends: releases again.
        manager.reconcile(runningCount: 0, queuedCount: 0, approvalPendingCount: 0, generatingImage: false)
        XCTAssertFalse(manager.isAwake)
        XCTAssertEqual(spy.activeCount, 0)
    }

    @MainActor
    func testQueuedTaskBehindBlockedApprovalAllowsSleepWhileActiveQueueStaysAwake() async throws {
        let spy = SpySleepProvider()
        let manager = KeepAwakeManager(provider: spy, approvalTimeout: 0.1)

        // 1. Task A is waiting for approval and B is queued behind A: nothing can progress -> releases after timeout.
        manager.reconcile(runningCount: 2, queuedCount: 1, approvalPendingCount: 1, generatingImage: false)
        XCTAssertTrue(manager.isAwake)
        try await Task.sleep(nanoseconds: 180_000_000)
        XCTAssertFalse(manager.isAwake)
        XCTAssertEqual(spy.activeCount, 0)

        // 2. Task A is actively running (not waiting for approval) with B queued behind A -> queue IS progressing -> stays awake.
        manager.reconcile(runningCount: 2, queuedCount: 1, approvalPendingCount: 0, generatingImage: false)
        try await Task.sleep(nanoseconds: 180_000_000)
        XCTAssertTrue(manager.isAwake)
        XCTAssertEqual(spy.activeCount, 1)

        manager.release()
        XCTAssertFalse(manager.isAwake)
        XCTAssertEqual(spy.activeCount, 0)
    }

    @MainActor
    func testStoreKeepAwakeIntegrationAcrossFinishPauseStopAndShutdown() async throws {
        let ws = try help.folder()
        let spy = SpySleepProvider()

        // 1. Normal finish + approval timeout & reacquire
        let engine = try ScriptedEngine([
            Reply(text: "Escribo.", calls: [write("a.txt")]),
            Reply(text: "Listo."),
            Reply(text: "Colgado 1", hangs: true),
            Reply(text: "Colgado 2", hangs: true)
        ])
        let store = help.store(engine, workspace: ws, mode: .ask)
        store.keepAwake = KeepAwakeManager(provider: spy, approvalTimeout: 0.12)

        store.sendPrompt("Crea a.txt")
        try await help.wait("approval pending") { store.pendingApproval != nil }
        XCTAssertTrue(store.keepAwake.isAwake)

        // Wait past approval timeout -> should release while waiting for approval.
        try await Task.sleep(nanoseconds: 220_000_000)
        XCTAssertFalse(store.keepAwake.isAwake)
        XCTAssertEqual(spy.activeCount, 0)

        // Approve -> re-acquires and then releases upon finish.
        store.resolveApproval(.allowOnce)
        try await help.wait("finished") { !store.isRunning }
        XCTAssertFalse(store.keepAwake.isAwake)
        XCTAssertEqual(spy.activeCount, 0)

        // 2. Pause releases
        let idP = store.startInBackground("Pausa", workspace: ws, mode: .auto)
        try await help.wait("streaming P") { store.coordinator.session(for: idP)?.messages.last?.text == "Colgado 1" }
        XCTAssertTrue(store.keepAwake.isAwake)
        XCTAssertEqual(store.pauseGeneration(for: idP), .done)
        XCTAssertEqual(store.pauseGeneration(for: idP), .done)
        try await help.wait("paused P") { !store.coordinator.isRunning(idP) && store.coordinator.session(for: idP)?.paused != nil }
        XCTAssertFalse(store.keepAwake.isAwake)
        XCTAssertEqual(spy.activeCount, 0)

        // 3. Stop / shutdownAll releases
        let idS = store.startInBackground("Stop", workspace: ws, mode: .auto)
        try await help.wait("streaming S") { store.coordinator.session(for: idS)?.messages.last?.text == "Colgado 2" }
        XCTAssertTrue(store.keepAwake.isAwake)
        store.shutdownAll()
        XCTAssertFalse(store.keepAwake.isAwake)
        XCTAssertEqual(spy.activeCount, 0)
    }
}
