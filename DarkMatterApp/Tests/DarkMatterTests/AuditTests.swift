import XCTest
@testable import DarkMatter
final class AuditTests: XCTestCase {
    private typealias Reply = ScriptedEngine.Reply
    private let help = PauseTests(); private var kept: [ScriptedEngine] = []
    private func eng(_ r: [Reply]) throws -> ScriptedEngine { let e = try ScriptedEngine(r); kept.append(e); return e }
    private func write(_ n: String) -> (name: String, args: [String: Any]) { ("write_file", ["path": n, "content": "x"]) }

    @MainActor private func done(_ s: AgentStore, _ id: String) async throws { try await help.wait("done") { !s.coordinator.isRunning(id) } }

    /// A fake task without steps, like a cloud answer.
    @MainActor private func cloudLike(_ s: AgentStore, _ id: String) {
        XCTAssertTrue(s.coordinator.beginTask(id: id) { try? await Task.sleep(nanoseconds: 300_000_000) })
    }

    @MainActor func test1MissingFolderAfterOpeningInWindow() async throws {
        let wsA = try help.folder(), wsB = try help.folder()
        let s1 = help.store(try eng([Reply(text: "B.")]), workspace: wsB)
        let b = s1.startInBackground("B", workspace: wsB, mode: .ask); try await done(s1, b); s1.shutdownAll()
        try FileManager.default.removeItem(at: wsB)
        let s2 = help.store(try eng([Reply(text: "En A.")]), workspace: wsA)
        s2.loadConversation(b); s2.newChat()
        let r = s2.sendPrompt("remoto", for: b)
        XCTAssertEqual(r, .folderMissing, "workspace usado: \(s2.coordinator.session(for: b)!.workspaceURL.path == wsA.path ? "A (otro proyecto)" : "B")")
        try await done(s2, b)
    }

    @MainActor func test2SavedFollowUpsAutoSentByRemote() async throws {
        let ws = try help.folder()
        let s1 = help.store(try eng([Reply(text: "B.")]), workspace: ws)
        let b = s1.startInBackground("B", workspace: ws, mode: .ask); try await done(s1, b)
        s1.coordinator.updateSession(b) { $0.followUps = [FollowUp(text: "VIEJO PENDIENTE")] }
        s1.shutdownAll()
        let e = try eng([Reply(text: "uno"), Reply(text: "dos"), Reply(text: "tres")])
        let s2 = help.store(e, workspace: ws)
        XCTAssertEqual(s2.sendPrompt("nuevo", for: b), .done); try await done(s2, b)
        XCTAssertFalse(e.requests.contains { $0.contains { "\($0["content"] ?? "")".contains("VIEJO PENDIENTE") } }, "se envio solo")
    }

    @MainActor func test3RemoteFollowUpOnOpenChatRunsAuto() async throws {
        let ws = try help.folder()
        let s = help.store(try eng([Reply(text: "Hola."), Reply(text: "Escribo.", calls: [write("r.txt")]), Reply(text: "Fin.")]), workspace: ws, mode: .auto)
        s.sendPrompt("hola"); let id = try XCTUnwrap(s.currentConvId); try await done(s, id)
        cloudLike(s, id)
        XCTAssertEqual(s.sendPrompt("remoto escribe", for: id), .done)
        try await help.wait("fin o permiso") { s.coordinator.session(for: id)?.pendingApproval != nil || s.messages.last?.text == "Fin." }
        XCTAssertFalse(FileManager.default.fileExists(atPath: ws.appendingPathComponent("r.txt").path), "escribio sin permiso")
        s.stopGeneration()
    }

    @MainActor func test4CloudModeAcceptsAndLoses() async throws {
        let ws = try help.folder()
        let s = help.store(try eng([Reply(text: "B."), Reply(text: "x")]), workspace: ws)
        let b = s.startInBackground("B", workspace: ws, mode: .ask); try await done(s, b)
        UserDefaults.standard.set(ChatProviderMode.geminiDirect.rawValue, forKey: ChatProviderMode.defaultsKey)
        defer { UserDefaults.standard.set(ChatProviderMode.local.rawValue, forKey: ChatProviderMode.defaultsKey) }
        cloudLike(s, b)
        XCTAssertEqual(s.sendPrompt("remoto", for: b), .unavailable, "acepto sumarse a una tarea de nube")
        // Also verify settleFollowUps never loses a pre-existing remote follow-up if mode switched to cloud.
        s.coordinator.updateSession(b) { $0.followUps = [FollowUp(text: "remoto", origin: .remote)] }
        try await done(s, b); try await Task.sleep(nanoseconds: 50_000_000)
        let x = s.coordinator.session(for: b)!
        XCTAssertTrue(x.followUps.contains { $0.text == "remoto" } || x.messages.contains { $0.text == "remoto" }, "mensaje perdido")
    }

    @MainActor func test5SleepWithQueuedBehindApproval() async throws {
        let ws = try help.folder()
        let s = help.store(try eng([Reply(text: "A", calls: [write("a.txt")]), Reply(text: "b"), Reply(text: "c")]), workspace: ws)
        s.keepAwake = KeepAwakeManager(provider: NoOpSleepActivityProvider(), approvalTimeout: 0.1)
        let a = s.startInBackground("A", workspace: ws, mode: .ask)
        try await help.wait("permiso") { s.coordinator.session(for: a)?.pendingApproval != nil }
        let b = s.startInBackground("B", workspace: ws, mode: .ask)
        try await help.wait("cola") { s.coordinator.isQueued(b) }
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertFalse(s.keepAwake.isAwake, "sigue despierta con B en cola detras del permiso de A")
        s.stopGeneration(for: b); s.stopGeneration(for: a)
    }

    @MainActor func test6ReturnedDraftOverwritten() async throws {
        let ws = try help.folder()
        let s = help.store(try eng([Reply(text: "A.")]), workspace: ws)
        s.sendPrompt("a"); let id = try XCTUnwrap(s.currentConvId); try await done(s, id)
        s.returnedDraft = "PRIMERO"
        s.coordinator.updateSession(id) { $0.followUps = [FollowUp(text: "SEGUNDO")] }
        s.returnFollowUps(id); s.absorbReturnedDraft()
        XCTAssertTrue(s.composerDraft.contains("PRIMERO"), "quedo: \(s.composerDraft)")
    }

    @MainActor func test7AttachmentPathsSurvive() async throws {
        let ws = try help.folder()
        let f = ws.appendingPathComponent("nota.txt"); try "dato".write(to: f, atomically: true, encoding: .utf8)
        let s1 = help.store(try eng([Reply(text: "A.")]), workspace: ws)
        let id = s1.startInBackground("A", workspace: ws, mode: .ask); try await done(s1, id)
        s1.coordinator.updateSession(id) { $0.followUps = [FollowUp(text: "", attachments: [ChatAttachment(name: "nota.txt", path: f.path, kind: "text", extractedText: "dato", charCount: 4)])] }
        s1.shutdownAll()
        let s2 = help.store(try eng([]), workspace: ws)
        s2.loadConversation(id); try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(s2.attachedFiles.map(\.path), [f.path])
    }

    @MainActor func test8ReadonlyDuringRemoteTask() async throws {
        let ws = try help.folder()
        let s = help.store(try eng([Reply(text: "A."), Reply(text: "w", calls: [write("z.txt")], delay: 0.4), Reply(text: "Fin.")]), workspace: ws, mode: .ask)
        let id = s.startInBackground("A", workspace: ws, mode: .ask); try await done(s, id)
        XCTAssertEqual(s.sendPrompt("remoto", for: id), .done)
        s.permissionMode = .readonly
        try await help.wait("fin") { s.coordinator.session(for: id)?.pendingApproval != nil || !s.coordinator.isRunning(id) }
        XCTAssertNil(s.coordinator.session(for: id)?.pendingApproval, "pide escribir aunque la ventana paso a solo lectura")
        s.stopGeneration(for: id)
    }

    @MainActor func test9DenyWhenFolderVanished() async throws {
        let ws = try help.folder()
        let s = help.store(try eng([Reply(text: "w", calls: [write("z.txt")]), Reply(text: "Fin.")]), workspace: ws, mode: .ask)
        s.sendPrompt("a"); let id = try XCTUnwrap(s.currentConvId)
        try await help.wait("permiso") { s.pendingApproval != nil }
        try FileManager.default.removeItem(at: ws)
        s.resolveApproval(.deny)
        XCTAssertNil(s.pendingApproval, "Denegar no hace nada en la ventana")
        s.stopGeneration(for: id)
    }
}
