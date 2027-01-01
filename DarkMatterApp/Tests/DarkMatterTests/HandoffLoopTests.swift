import XCTest
@testable import DarkMatter

/// A long task moves to new chats without investigating again each time.
final class HandoffLoopTests: XCTestCase {
    private typealias Reply = ScriptedEngine.Reply
    private let help = PauseTests()

    private func content(_ messages: [[String: Any]]) -> String { messages.compactMap { $0["content"] as? String }.joined(separator: "\n") }

    /// Every chat is "full" from its second step.
    @MainActor
    private func run(_ replies: [Reply]) async throws -> (AgentStore, ScriptedEngine, URL) {
        UserDefaults.standard.set(0.02, forKey: "dm.handoffThreshold")
        defer { UserDefaults.standard.removeObject(forKey: "dm.handoffThreshold") }
        let ws = try help.folder()
        try "let x = 1".write(to: ws.appendingPathComponent("a.swift"), atomically: true, encoding: .utf8)
        let engine = try ScriptedEngine(replies)
        let store = help.store(engine, workspace: ws)
        store.sendPrompt("Arregla a.swift")
        try await help.wait("all replies used") { engine.requests.count >= replies.count && !store.coordinator.anyRunning }
        return (store, engine, ws)
    }

    @MainActor
    func testNextChatGetsWhatWasLearned() async throws {
        let read = (name: "read_file", args: ["path": "a.swift"] as [String: Any])
        let (store, engine, ws) = try await run([
            Reply(text: "Leo el archivo.", calls: [read]),
            Reply(text: "FOUND: a.swift:1 has x = 1. NEXT: change it to 2."),
            Reply(text: "Corrijo.", calls: [("write_file", ["path": "a.swift", "content": "let x = 2"])]),
            Reply(text: "FOUND: fixed."),
            Reply(text: "Listo, ya quedó.")
        ])
        let second = content(engine.requests[2])
        XCTAssertTrue(second.contains("NEXT: change it to 2."))
        XCTAssertTrue(second.contains("Do not read HANDOFF.md"))
        XCTAssertTrue(second.contains("changed no project file"), "It is told that reading again is not progress")
        XCTAssertFalse(content(engine.requests[4]).contains("changed no project file"), "The second chat did change a file")
        // One note in the file, however many chats there were.
        let file = try String(contentsOf: ws.appendingPathComponent("HANDOFF.md"), encoding: .utf8)
        XCTAssertEqual(file.components(separatedBy: "## Auto-handoff").count, 2)
        XCTAssertTrue(file.contains("FOUND: fixed."))
        // The chat shows one answer, not one per linked chat.
        let turns = ChatTurn.make(store.messages)
        XCTAssertEqual(turns.count, 2)
        XCTAssertEqual(turns.last?.messageIds.count, 3)
        let parts = store.messages.filter { $0.role == .assistant }
        XCTAssertEqual(WorkLog.rows(parts, running: false).map(\.title), ["Leo el archivo.", "Corrijo."])
        XCTAssertEqual(WorkLog.rows(parts, running: false).map(\.status), ["done", "done"])
    }

    @MainActor
    func testReadingWithoutChangesStopsTheChain() async throws {
        let read = (name: "read_file", args: ["path": "a.swift"] as [String: Any])
        // Marking steps as done used to count as progress, so this went on for 20 chats.
        let plan = (name: "update_plan", args: ["steps": [["title": "Revisar", "status": "done"], ["title": "Corregir", "status": "pending"]]] as [String: Any])
        let (store, engine, _) = try await run([
            Reply(text: "Leo.", calls: [read, plan]), Reply(text: "FOUND: x."),
            Reply(text: "Leo otra vez.", calls: [read, plan]),
            Reply(text: "Me falta saber qué valor quieres.")
        ])
        XCTAssertEqual(store.handoffState.handoffCount, 1)
        XCTAssertTrue(content(engine.requests[3]).contains("Stop investigating"))
        XCTAssertEqual(store.messages.last?.text, "Me falta saber qué valor quieres.")
    }

    /// Accepting the memory offer mid-task pauses, restarts the engine and goes on without the user.
    @MainActor
    func testSavingMemoryKeepsTheTaskGoing() async throws {
        defer { UserDefaults.standard.removeObject(forKey: EngineManager.saveMemoryKey) }
        let ws = try help.folder()
        let engine = try ScriptedEngine([
            Reply(text: "Creo uno.", calls: [("run_command", ["command": "sleep 1; echo 1 > uno.txt"])]),
            Reply(text: "Terminado.")
        ])
        let store = help.store(engine, workspace: ws)
        store.sendPrompt("Crea uno")
        try await help.wait("tool running") { engine.requests.count == 1 && store.canPause }
        store.memoryWatch.accept(store)
        try await help.wait("resumed and done") { engine.requests.count == 2 && !store.isRunning && !store.memoryWatch.isApplying }
        XCTAssertTrue(UserDefaults.standard.bool(forKey: EngineManager.saveMemoryKey))
        XCTAssertNil(store.paused)
        XCTAssertEqual(store.messages.last?.text, "Terminado.")
        XCTAssertTrue(FileManager.default.fileExists(atPath: ws.appendingPathComponent("uno.txt").path))
    }

    func testOldNotesMoveToAnotherFile() throws {
        let ws = try help.folder()
        let url = ws.appendingPathComponent("HANDOFF.md")
        let old = "# Mi proyecto\n\nMis reglas.\n\n## Auto-handoff 2026-12-30 10:00:00 +0000\n\nuno\n\n## Auto-handoff 2026-12-30 11:00:00 +0000\n\ndos\n\n## Lo mío\n\ntexto\n"
        try old.write(to: url, atomically: true, encoding: .utf8)
        ProjectContext.replaceAutoNote("tres", in: ws)
        ProjectContext.replaceAutoNote("cuatro", in: ws)
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(text.contains("Mis reglas.") && text.contains("## Lo mío\n\ntexto") && text.contains("cuatro"))
        XCTAssertFalse(text.contains("uno") || text.contains("dos") || text.contains("tres"))
        XCTAssertEqual(try String(contentsOf: ws.appendingPathComponent(ProjectContext.historyFile), encoding: .utf8), old)
    }

    func testOnlyProjectFilesAreProgress() {
        XCTAssertTrue(HandoffController.isProgress("Sources/CPU.swift"))
        XCTAssertFalse(HandoffController.isProgress("HANDOFF.md"))
        XCTAssertFalse(HandoffController.isProgress("/x/PROGRESS.md"))
    }
}
