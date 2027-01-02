import XCTest
@testable import DarkMatter

/// Tests for Phase 0.1: ID-addressed conversation actions, explicit `ChatActionResult`,
/// and shared disk-session loading without disturbing the active view.
final class RemoteFoundationTests: XCTestCase {
    private typealias Reply = ScriptedEngine.Reply
    private let help = PauseTests()

    private func write(_ name: String, _ content: String = "hola") -> (name: String, args: [String: Any]) {
        ("write_file", ["path": name, "content": content])
    }

    @MainActor
    func testResolveApprovalByIDInBackgroundLeavesOpenChatUntouched() async throws {
        let wsA = try help.folder()
        let wsB = try help.folder()
        let engine = try ScriptedEngine([
            Reply(text: "Hola desde A."),
            Reply(text: "Creo archivo.", calls: [write("b.txt", "ok")]),
            Reply(text: "Listo en B.")
        ])
        let store = help.store(engine, workspace: wsA, mode: .ask)

        // Open chat A and finish a turn.
        store.sendPrompt("Mensaje en A")
        try await help.wait("A ends") { !store.isRunning && store.messages.last?.text == "Hola desde A." }
        let idA = try XCTUnwrap(store.currentConvId)
        let messagesA = store.messages.map(\.text)

        // Start chat B in background; it should ask for approval without affecting A.
        let idB = store.startInBackground("Crea b.txt", workspace: wsB, mode: .ask)
        try await help.wait("B asks approval") { store.coordinator.session(for: idB)?.pendingApproval != nil }
        XCTAssertEqual(store.currentConvId, idA)
        XCTAssertNil(store.pendingApproval)

        let approvalID = try XCTUnwrap(store.coordinator.session(for: idB)?.pendingApproval?.id)
        XCTAssertEqual(store.resolveApproval(.allowOnce, for: idB, approvalID: approvalID), .done)
        try await help.wait("B finishes") { !store.coordinator.isRunning(idB) }

        XCTAssertEqual(store.currentConvId, idA)
        XCTAssertEqual(store.messages.map(\.text), messagesA)
        XCTAssertEqual(try String(contentsOf: wsB.appendingPathComponent("b.txt"), encoding: .utf8), "ok")
        XCTAssertEqual(store.coordinator.session(for: idB)?.messages.last?.text, "Listo en B.")
    }

    @MainActor
    func testStaleAndDuplicateApprovalIDsDoNothing() async throws {
        let ws = try help.folder()
        let engine = try ScriptedEngine([
            Reply(text: "Paso 1.", calls: [write("uno.txt", "1")]),
            Reply(text: "Paso 2.", calls: [write("dos.txt", "2")]),
            Reply(text: "Terminado.")
        ])
        let store = help.store(engine, workspace: ws, mode: .ask)

        XCTAssertEqual(store.resolveApproval(.allowOnce, for: "no-existe", approvalID: "x"), .notFound)

        let idB = store.startInBackground("Dos archivos", workspace: ws, mode: .ask)
        try await help.wait("approval 1") { store.coordinator.session(for: idB)?.pendingApproval != nil }
        let firstID = try XCTUnwrap(store.coordinator.session(for: idB)?.pendingApproval?.id)

        // First approval succeeds; immediate duplicate does nothing and returns .stale.
        XCTAssertEqual(store.resolveApproval(.allowOnce, for: idB, approvalID: firstID), .done)
        XCTAssertEqual(store.resolveApproval(.allowOnce, for: idB, approvalID: firstID), .stale)

        // Wait for second approval.
        try await help.wait("approval 2") {
            guard let pending = store.coordinator.session(for: idB)?.pendingApproval else { return false }
            return pending.id != firstID
        }
        let secondID = try XCTUnwrap(store.coordinator.session(for: idB)?.pendingApproval?.id)

        // Reusing the old approvalID must NOT approve the new pending request.
        XCTAssertEqual(store.resolveApproval(.allowOnce, for: idB, approvalID: firstID), .stale)
        XCTAssertEqual(store.coordinator.session(for: idB)?.pendingApproval?.id, secondID)
        XCTAssertFalse(FileManager.default.fileExists(atPath: ws.appendingPathComponent("dos.txt").path))

        // Approving with the current ID finishes the task.
        XCTAssertEqual(store.resolveApproval(.allowOnce, for: idB, approvalID: secondID), .done)
        try await help.wait("B finishes") { !store.coordinator.isRunning(idB) }
        XCTAssertEqual(try String(contentsOf: ws.appendingPathComponent("dos.txt"), encoding: .utf8), "2")
    }

    @MainActor
    func testResolveApprovalByIDWorksForOpenChat() async throws {
        let ws = try help.folder()
        let engine = try ScriptedEngine([
            Reply(text: "Escribo.", calls: [write("open.txt", "abierto")]),
            Reply(text: "Hecho.")
        ])
        let store = help.store(engine, workspace: ws, mode: .ask)

        store.sendPrompt("Escribe open.txt")
        try await help.wait("open chat approval") { store.pendingApproval != nil }
        let id = try XCTUnwrap(store.currentConvId)
        let approvalID = try XCTUnwrap(store.pendingApproval?.id)

        XCTAssertEqual(store.resolveApproval(.allowOnce, for: id, approvalID: approvalID), .done)
        XCTAssertNil(store.pendingApproval)
        XCTAssertEqual(store.resolveApproval(.allowOnce, for: id, approvalID: approvalID), .stale)

        try await help.wait("open chat finishes") { !store.isRunning }
        XCTAssertEqual(try String(contentsOf: ws.appendingPathComponent("open.txt"), encoding: .utf8), "abierto")
        XCTAssertEqual(store.messages.last?.text, "Hecho.")
    }

    @MainActor
    func testPauseAndResumeByIDInBackgroundLeavesOpenChatUntouched() async throws {
        let wsA = try help.folder()
        let wsB = try help.folder()
        let engine = try ScriptedEngine([
            Reply(text: "Respuesta A."),
            Reply(text: "Trabajando…", hangs: true),
            Reply(text: "Continuado y listo.")
        ])
        let store = help.store(engine, workspace: wsA, mode: .auto)

        store.sendPrompt("Hola A")
        try await help.wait("A finishes") { !store.isRunning && store.messages.last?.text == "Respuesta A." }
        let idA = try XCTUnwrap(store.currentConvId)
        let messagesA = store.messages.map(\.text)

        // Start B in background and pause it twice (immediate pause while streaming).
        let idB = store.startInBackground("Tarea en B", workspace: wsB, mode: .auto)
        try await help.wait("B streams") { store.coordinator.session(for: idB)?.messages.last?.text == "Trabajando…" }
        XCTAssertEqual(store.pauseGeneration(for: idB), .done)
        XCTAssertEqual(store.pauseGeneration(for: idB), .done)
        try await help.wait("B paused") {
            let s = store.coordinator.session(for: idB)
            return s?.isRunning == false && s?.paused != nil
        }

        // Already paused -> .stale.
        XCTAssertEqual(store.pauseGeneration(for: idB), .stale)
        XCTAssertEqual(store.currentConvId, idA)
        XCTAssertEqual(store.messages.map(\.text), messagesA)

        // Resume B in background without touching A.
        XCTAssertEqual(store.resumePaused(for: idB), .done)
        try await help.wait("B finishes") { !store.coordinator.isRunning(idB) }

        XCTAssertEqual(store.currentConvId, idA)
        XCTAssertEqual(store.messages.map(\.text), messagesA)
        XCTAssertEqual(store.coordinator.session(for: idB)?.messages.last?.text, "Continuado y listo.")
        XCTAssertNil(store.coordinator.session(for: idB)?.paused)

        // No longer paused or running.
        XCTAssertEqual(store.resumePaused(for: idB), .stale)
        XCTAssertEqual(store.discardPause(for: idB), .stale)
        XCTAssertEqual(store.pauseGeneration(for: idB), .unavailable)
    }

    @MainActor
    func testResumeAndDiscardPauseFromDiskWithoutTouchingOpenChat() async throws {
        let wsA = try help.folder()
        let wsB = try help.folder()
        let wsC = try help.folder()

        // Create two paused chats on disk in a first store instance.
        let engine1 = try ScriptedEngine([
            Reply(text: "A medias B", hangs: true),
            Reply(text: "A medias C", hangs: true)
        ])
        let store1 = help.store(engine1, workspace: wsB, mode: .auto)
        let idB = store1.startInBackground("Pausa B", workspace: wsB, mode: .auto)
        try await help.wait("B streams") { store1.coordinator.session(for: idB)?.messages.last?.text == "A medias B" }
        XCTAssertEqual(store1.pauseGeneration(for: idB), .done)
        XCTAssertEqual(store1.pauseGeneration(for: idB), .done)
        try await help.wait("B paused") { store1.coordinator.session(for: idB)?.paused != nil && !store1.coordinator.isRunning(idB) }

        let idC = store1.startInBackground("Pausa C", workspace: wsC, mode: .auto)
        try await help.wait("C streams") { store1.coordinator.session(for: idC)?.messages.last?.text == "A medias C" }
        XCTAssertEqual(store1.pauseGeneration(for: idC), .done)
        XCTAssertEqual(store1.pauseGeneration(for: idC), .done)
        try await help.wait("C paused") { store1.coordinator.session(for: idC)?.paused != nil && !store1.coordinator.isRunning(idC) }

        // Fresh store: neither B nor C is in coordinator memory yet. Open chat A on screen.
        let engine2 = try ScriptedEngine([
            Reply(text: "Abierto A."),
            Reply(text: "C terminado desde disco.")
        ])
        let store2 = help.store(engine2, workspace: wsA, mode: .auto)
        store2.sendPrompt("Chat A")
        try await help.wait("A ends") { !store2.isRunning && store2.messages.last?.text == "Abierto A." }
        let idA = try XCTUnwrap(store2.currentConvId)
        let messagesA = store2.messages.map(\.text)

        XCTAssertFalse(store2.coordinator.hasSession(idB))
        XCTAssertFalse(store2.coordinator.hasSession(idC))

        // Discard pause on B from disk: A stays untouched and B's disk file clears pause.
        XCTAssertEqual(store2.discardPause(for: idB), .done)
        XCTAssertEqual(store2.currentConvId, idA)
        XCTAssertEqual(store2.messages.map(\.text), messagesA)
        XCTAssertNil(store2.coordinator.session(for: idB)?.paused)
        XCTAssertEqual(store2.discardPause(for: idB), .stale)

        // Verify B was persisted without pause by checking in a third store.
        let store3 = help.store(engine2, workspace: wsA, mode: .auto)
        XCTAssertNil(store3.ensureSessionLoaded(idB)?.paused)

        // Resume C from disk without switching away from A.
        XCTAssertEqual(store2.resumePaused(for: idC), .done)
        try await help.wait("C finishes") { !store2.coordinator.isRunning(idC) }
        XCTAssertEqual(store2.currentConvId, idA)
        XCTAssertEqual(store2.messages.map(\.text), messagesA)
        XCTAssertEqual(store2.coordinator.session(for: idC)?.messages.last?.text, "C terminado desde disco.")
    }

    @MainActor
    func testDeletedConversationCannotBeLoadedOrActedOn() async throws {
        let ws = try help.folder()
        let engine = try ScriptedEngine([Reply(text: "Temporal.")])
        let store = help.store(engine, workspace: ws, mode: .auto)

        store.sendPrompt("Hola temporal")
        try await help.wait("ends") { !store.isRunning }
        let id = try XCTUnwrap(store.currentConvId)

        store.deleteConversation(id)
        XCTAssertNil(store.ensureSessionLoaded(id))
        XCTAssertEqual(store.pauseGeneration(for: id), .notFound)
        XCTAssertEqual(store.resumePaused(for: id), .notFound)
        XCTAssertEqual(store.discardPause(for: id), .notFound)
        XCTAssertEqual(store.resolveApproval(.allowOnce, for: id, approvalID: "any"), .notFound)
        XCTAssertEqual(store.stopGeneration(for: id), .notFound)
    }

    @MainActor
    func testMissingFolderReturnsFolderMissingWithoutMutatingChat() async throws {
        let wsA = try help.folder()
        let wsB = try help.folder()
        let engine1 = try ScriptedEngine([Reply(text: "A medias", hangs: true)])
        let store1 = help.store(engine1, workspace: wsB, mode: .auto)

        let idB = store1.startInBackground("Pausa en carpeta", workspace: wsB, mode: .auto)
        try await help.wait("B streams") { store1.coordinator.session(for: idB)?.messages.last?.text == "A medias" }
        XCTAssertEqual(store1.pauseGeneration(for: idB), .done)
        XCTAssertEqual(store1.pauseGeneration(for: idB), .done)
        try await help.wait("B paused") { store1.coordinator.session(for: idB)?.paused != nil && !store1.coordinator.isRunning(idB) }

        // Remove B's workspace folder from disk.
        try FileManager.default.removeItem(at: wsB)

        // Fresh store with wsA open: execution actions must return .folderMissing and not mutate workspacePath.
        let engine2 = try ScriptedEngine([Reply(text: "No debe correr")])
        let store2 = help.store(engine2, workspace: wsA, mode: .auto)
        XCTAssertEqual(store2.resumePaused(for: idB, origin: .remote), .folderMissing)
        XCTAssertEqual(store2.sendPrompt("remoto", for: idB, origin: .remote), .folderMissing)
        XCTAssertEqual(store2.resolveApproval(.allowOnce, for: idB, approvalID: "x"), .folderMissing)
        // Per A9, safe control actions (pause/stop/discard) work even when the folder is missing
        // while preserving the original workspacePath on disk.
        XCTAssertEqual(store2.pauseGeneration(for: idB), .stale)
        XCTAssertEqual(store2.stopGeneration(for: idB), .unavailable)
        XCTAssertEqual(store2.discardPause(for: idB), .done)
        XCTAssertEqual(engine2.requests.count, 0)

        // Disk file still keeps original wsB path (never overwritten with wsA).
        let fileURL = AgentStore.convsDir.appendingPathComponent("\(idB).json")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let rec = try decoder.decode(ConversationRecord.self, from: Data(contentsOf: fileURL))
        XCTAssertEqual(rec.workspacePath, wsB.path)
        XCTAssertNil(rec.paused)

        // Opening in the window still works as before (falls back to window workspace).
        store2.loadConversation(idB)
        XCTAssertEqual(store2.currentConvId, idB)
        XCTAssertEqual(store2.workspaceURL.standardizedFileURL, wsA.standardizedFileURL)
    }

    @MainActor
    func testMismatchedRecordIDIsRejected() async throws {
        let ws = try help.folder()
        let engine = try ScriptedEngine([])
        let store = help.store(engine, workspace: ws, mode: .ask)

        let badID = "file-\(UUID().uuidString.prefix(8))"
        let rec = ConversationRecord(
            chainId: nil,
            id: "different-id",
            title: "Mismatch",
            updatedAt: Date(),
            workspacePath: ws.path,
            messages: [SavedMessage(role: "user", content: "hola", timestamp: Date())]
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let fileURL = AgentStore.convsDir.appendingPathComponent("\(badID).json")
        try encoder.encode(rec).write(to: fileURL, options: .atomic)
        defer { try? FileManager.default.removeItem(at: fileURL) }

        XCTAssertNil(store.ensureSessionLoaded(badID))
        XCTAssertEqual(store.discardPause(for: badID), .notFound)
    }

    @MainActor
    func testRemoteResumeFromDiskCapsAutoToAskAndPreservesReadOnly() async throws {
        let wsA = try help.folder()
        let wsB = try help.folder()
        let wsC = try help.folder()

        // Pause B (auto) and C (readonly) on disk.
        let engine1 = try ScriptedEngine([
            Reply(text: "B a medias", hangs: true),
            Reply(text: "C a medias", hangs: true)
        ])
        let store1 = help.store(engine1, workspace: wsB, mode: .auto)
        let idB = store1.startInBackground("B", workspace: wsB, mode: .auto)
        try await help.wait("B streams") { store1.coordinator.session(for: idB)?.messages.last?.text == "B a medias" }
        XCTAssertEqual(store1.pauseGeneration(for: idB), .done)
        XCTAssertEqual(store1.pauseGeneration(for: idB), .done)
        try await help.wait("B paused") { store1.coordinator.session(for: idB)?.paused != nil && !store1.coordinator.isRunning(idB) }

        let idC = store1.startInBackground("C", workspace: wsC, mode: .readonly)
        try await help.wait("C streams") { store1.coordinator.session(for: idC)?.messages.last?.text == "C a medias" }
        XCTAssertEqual(store1.pauseGeneration(for: idC), .done)
        XCTAssertEqual(store1.pauseGeneration(for: idC), .done)
        try await help.wait("C paused") { store1.coordinator.session(for: idC)?.paused != nil && !store1.coordinator.isRunning(idC) }

        // Fresh store with window in .auto: remote resume of B must cap to .ask and require approval.
        let engine2 = try ScriptedEngine([
            Reply(text: "Escribo B.", calls: [write("b_remote.txt", "ok")]),
            Reply(text: "B listo."),
            Reply(text: "Intento C.", calls: [write("c_blocked.txt", "no")]),
            Reply(text: "C bloqueado.")
        ])
        let store2 = help.store(engine2, workspace: wsA, mode: .auto)
        XCTAssertEqual(store2.resumePaused(for: idB, origin: .remote), .done)
        try await help.wait("B asks approval despite window .auto") {
            store2.coordinator.session(for: idB)?.pendingApproval != nil
        }
        XCTAssertEqual(store2.coordinator.session(for: idB)?.ownMode, .ask)
        let approvalID = try XCTUnwrap(store2.coordinator.session(for: idB)?.pendingApproval?.id)
        XCTAssertEqual(store2.resolveApproval(.allowOnce, for: idB, approvalID: approvalID), .done)
        try await help.wait("B finishes") { !store2.coordinator.isRunning(idB) }
        XCTAssertEqual(try String(contentsOf: wsB.appendingPathComponent("b_remote.txt"), encoding: .utf8), "ok")

        // Remote resume of C (originally .readonly) while window is .auto must stay .readonly and block write_file.
        XCTAssertEqual(store2.resumePaused(for: idC, origin: .remote), .done)
        try await help.wait("C finishes") { !store2.coordinator.isRunning(idC) }
        XCTAssertEqual(store2.coordinator.session(for: idC)?.ownMode, .readonly)
        XCTAssertFalse(FileManager.default.fileExists(atPath: wsC.appendingPathComponent("c_blocked.txt").path))
    }

    @MainActor
    func testStopGenerationByIDReturnsChatActionResult() async throws {
        let ws = try help.folder()
        let engine = try ScriptedEngine([Reply(text: "Colgado", hangs: true)])
        let store = help.store(engine, workspace: ws, mode: .auto)

        XCTAssertEqual(store.stopGeneration(for: "no-existe"), .notFound)
        let id = store.startInBackground("Espera", workspace: ws, mode: .auto)
        try await help.wait("streams") { store.coordinator.session(for: id)?.messages.last?.text == "Colgado" }
        XCTAssertEqual(store.stopGeneration(for: id), .done)
        try await help.wait("stopped") { !store.coordinator.isRunning(id) }
        XCTAssertEqual(store.stopGeneration(for: id), .unavailable)
    }

    // MARK: - Phase 0.2a: Local sendPrompt by ID & strict permissions

    @MainActor
    func testSendPromptByIDInBackgroundAndFIFOQueue() async throws {
        let wsA = try help.folder()
        let wsB = try help.folder()
        let engine = try ScriptedEngine([
            Reply(text: "Inicio B."),
            Reply(text: "Trabajo en A.", delay: 0.35),
            Reply(text: "Respuesta B en cola.")
        ])
        let store = help.store(engine, workspace: wsA, mode: .ask)

        // Create chat B first so it exists as a saved conversation.
        let idB = store.startInBackground("Hola B", workspace: wsB, mode: .ask)
        try await help.wait("B initial done") { !store.coordinator.isRunning(idB) }

        // Start A on screen (delayed), and while A is running send to B by ID.
        store.sendPrompt("Hola A")
        try await help.wait("A running") { store.isRunning }
        let idA = try XCTUnwrap(store.currentConvId)

        XCTAssertEqual(store.sendPrompt("Segundo en B", for: idB, origin: .remote), .done)
        XCTAssertEqual(store.currentConvId, idA)
        try await help.wait("both done") { !store.coordinator.isRunning(idA) && !store.coordinator.isRunning(idB) }

        XCTAssertEqual(store.currentConvId, idA)
        XCTAssertEqual(store.messages.last?.text, "Trabajo en A.")
        XCTAssertEqual(store.coordinator.session(for: idB)?.messages.last?.text, "Respuesta B en cola.")
    }

    @MainActor
    func testSendPromptByIDNeverTouchesWindowAttachmentsOrActiveClassEvenWhenOpen() async throws {
        let ws = try help.folder()
        let engine = try ScriptedEngine([
            Reply(text: "Primero."),
            Reply(text: "Segundo.")
        ])
        let store = help.store(engine, workspace: ws, mode: .ask)

        store.sendPrompt("Inicio")
        try await help.wait("first done") { !store.isRunning }
        let id = try XCTUnwrap(store.currentConvId)

        // Populate window attachments and activeClassId before calling ID-addressed sendPrompt on the SAME open chat.
        let windowAttachment = ChatAttachment(name: "window.txt", path: "/tmp/window.txt", kind: "text", extractedText: "SECRET_WINDOW_ATTACHMENT", charCount: 24)
        store.attachedFiles = [windowAttachment]
        store.activeClassId = "class-window-1"
        store.activeClassSubfolder = "Week 1"

        XCTAssertEqual(store.sendPrompt("Solo remoto", for: id, attachments: [], origin: .remote), .done)
        try await help.wait("second done") { !store.isRunning }

        // Window attachments and activeClassId must remain untouched.
        XCTAssertEqual(store.attachedFiles, [windowAttachment])
        XCTAssertEqual(store.activeClassId, "class-window-1")
        XCTAssertEqual(store.activeClassSubfolder, "Week 1")
        // The sent request must NOT contain the window attachment's text.
        let lastPrompt = engine.requests.last?.last?["content"] as? String ?? ""
        XCTAssertFalse(lastPrompt.contains("SECRET_WINDOW_ATTACHMENT"))
    }

    @MainActor
    func testRemoteSendPromptCapsPermissionsAndDowngradesRunningAutoTask() async throws {
        let ws = try help.folder()
        let engine = try ScriptedEngine([
            Reply(text: "Paso 1.", calls: [write("uno.txt", "1")]),
            Reply(text: "Paso 2.", calls: [write("dos.txt", "2")]),
            Reply(text: "Listo.")
        ])
        let store = help.store(engine, workspace: ws, mode: .auto)

        // Start a task in .auto with allowAllThisTurn = true on a first step that pauses briefly on delay?
        // Instead, use a slow first reply so we can inject a remote follow-up before the second step's tool runs.
        let slowEngine = try ScriptedEngine([
            Reply(text: "Paso 1.", calls: [write("uno.txt", "1")], delay: 0.25),
            Reply(text: "Paso 2.", calls: [write("dos.txt", "2")]),
            Reply(text: "Listo.")
        ])
        let store2 = help.store(slowEngine, workspace: ws, mode: .auto)
        let id = store2.startInBackground("Crea uno y dos", workspace: ws, mode: .auto)
        store2.coordinator.updateSession(id) { s in s.allowAllThisTurn = true }
        try await help.wait("first request sent") { slowEngine.requests.count == 1 }

        // Send remote follow-up while running in .auto: must downgrade ownMode to .ask and clear allowAllThisTurn.
        XCTAssertEqual(store2.sendPrompt("También revisa dos", for: id, origin: .remote), .done)
        XCTAssertEqual(store2.coordinator.session(for: id)?.ownMode, .ask)
        XCTAssertEqual(store2.coordinator.session(for: id)?.allowAllThisTurn, false)

        // Step 1 or Step 2 write_file must now require approval (not auto-approved!).
        try await help.wait("requires approval after downgrade") {
            store2.coordinator.session(for: id)?.pendingApproval != nil
        }
        // Approve remaining tool calls to finish cleanly.
        while store2.coordinator.isRunning(id) {
            if let aid = store2.coordinator.session(for: id)?.pendingApproval?.id {
                XCTAssertEqual(store2.resolveApproval(.allowOnce, for: id, approvalID: aid), .done)
            }
            try await Task.sleep(nanoseconds: 30_000_000)
        }
        _ = engine
        _ = store
    }

    @MainActor
    func testRemoteSendPromptRespectsReadOnlyWindow() async throws {
        let ws = try help.folder()
        let engine = try ScriptedEngine([
            Reply(text: "Init."),
            Reply(text: "Intento escribir.", calls: [write("blocked.txt", "no")]),
            Reply(text: "Bloqueado.")
        ])
        let store = help.store(engine, workspace: ws, mode: .readonly)

        let id = store.startInBackground("Hola", workspace: ws, mode: .ask)
        try await help.wait("init done") { !store.coordinator.isRunning(id) }

        XCTAssertEqual(store.sendPrompt("Escribe algo", for: id, origin: .remote), .done)
        try await help.wait("second done") { !store.coordinator.isRunning(id) }
        XCTAssertEqual(store.coordinator.session(for: id)?.ownMode, .readonly)
        XCTAssertFalse(FileManager.default.fileExists(atPath: ws.appendingPathComponent("blocked.txt").path))
    }

    @MainActor
    func testRemoteSendPromptReturnsUnavailableInCloudAndHybridModes() async throws {
        let ws = try help.folder()
        let engine = try ScriptedEngine([Reply(text: "Init.")])
        let store = help.store(engine, workspace: ws, mode: .ask)

        let id = store.startInBackground("Hola", workspace: ws, mode: .ask)
        try await help.wait("init done") { !store.coordinator.isRunning(id) }
        let requestsBefore = engine.requests.count

        defer { UserDefaults.standard.set(ChatProviderMode.local.rawValue, forKey: ChatProviderMode.defaultsKey) }
        for mode in [ChatProviderMode.geminiDirect, .claudeDirect, .hybrid] {
            UserDefaults.standard.set(mode.rawValue, forKey: ChatProviderMode.defaultsKey)
            XCTAssertEqual(store.sendPrompt("Prueba nube", for: id, origin: .remote), .unavailable)
            XCTAssertNil(store.cloudConsent.current)
        }
        XCTAssertEqual(engine.requests.count, requestsBefore)
    }

    // MARK: - Phase 0.2b: Handoff chain routing & per-session isolation

    @MainActor
    func testBackgroundHandoffLeavesOpenChatAndAttachmentsIntactAndRoutesOldID() async throws {
        UserDefaults.standard.set(0.02, forKey: "dm.handoffThreshold")
        defer { UserDefaults.standard.removeObject(forKey: "dm.handoffThreshold") }

        let wsA = try help.folder()
        let wsB = try help.folder()
        try "let x = 1".write(to: wsB.appendingPathComponent("a.swift"), atomically: true, encoding: .utf8)

        let read = (name: "read_file", args: ["path": "a.swift"] as [String: Any])
        let engine = try ScriptedEngine([
            Reply(text: "Hola A."),
            Reply(text: "Leo a.swift.", calls: [read]),
            Reply(text: "FOUND: a.swift has x=1. NEXT: write x=2."),
            Reply(text: "Escribo en nuevo chat.", calls: [write("a.swift", "let x = 2")]),
            Reply(text: "FOUND: x=2 written."),
            Reply(text: "Listo tras relevo."),
            Reply(text: "Seguimiento en la cadena.")
        ])
        let store = help.store(engine, workspace: wsA, mode: .ask)

        // Open chat A and put an attachment in the window composer.
        store.sendPrompt("Mensaje A")
        try await help.wait("A ends") { !store.isRunning && store.messages.last?.text == "Hola A." }
        let idA = try XCTUnwrap(store.currentConvId)
        let messagesA = store.messages.map(\.text)
        let windowAttachment = ChatAttachment(name: "keep.txt", path: "/tmp/keep.txt", kind: "text", extractedText: "KEEP", charCount: 4)
        store.attachedFiles = [windowAttachment]

        // Start B in background; it triggers a handoff on step 2 and asks for approval in the new chat.
        let idB = store.startInBackground("Arregla a.swift", workspace: wsB, mode: .ask)
        try await help.wait("handoff new chat asks approval") {
            let head = store.resolveChainHead(idB)
            return head != idB && store.coordinator.session(for: head)?.pendingApproval != nil
        }

        // Open chat A and its attachments must be completely untouched.
        XCTAssertEqual(store.currentConvId, idA)
        XCTAssertEqual(store.messages.map(\.text), messagesA)
        XCTAssertEqual(store.attachedFiles, [windowAttachment])

        // Approving with the OLD idB must route to the new head of B's chain!
        let newHeadB = store.resolveChainHead(idB)
        XCTAssertNotEqual(newHeadB, idB)
        let approvalID = try XCTUnwrap(store.coordinator.session(for: newHeadB)?.pendingApproval?.id)
        XCTAssertEqual(store.resolveApproval(.allowOnce, for: idB, approvalID: approvalID), .done)
        try await help.wait("chain finishes") { !store.coordinator.anyRunning }

        XCTAssertEqual(try String(contentsOf: wsB.appendingPathComponent("a.swift"), encoding: .utf8), "let x = 2")
        XCTAssertEqual(store.currentConvId, idA)
        XCTAssertEqual(store.attachedFiles, [windowAttachment])

        // Restore normal threshold and send a follow-up prompt using the OLD idB: must route to the latest head.
        UserDefaults.standard.removeObject(forKey: "dm.handoffThreshold")
        let latestHeadB = store.resolveChainHead(idB)
        XCTAssertNotEqual(latestHeadB, idB)
        XCTAssertEqual(store.sendPrompt("¿Quedó listo?", for: idB, origin: .remote), .done)
        try await help.wait("follow-up on chain head finishes") { !store.coordinator.isRunning(latestHeadB) }
        XCTAssertEqual(store.coordinator.session(for: latestHeadB)?.messages.last?.text, "Seguimiento en la cadena.")
        XCTAssertEqual(store.currentConvId, idA)
    }

    @MainActor
    func testSendingToBackgroundChatDoesNotResetOpenChatHandoffOrStallState() async throws {
        let wsA = try help.folder()
        let wsB = try help.folder()
        let engine = try ScriptedEngine([
            Reply(text: "A listo."),
            Reply(text: "B init."),
            Reply(text: "B segundo.")
        ])
        let store = help.store(engine, workspace: wsA, mode: .ask)

        store.sendPrompt("Hola A")
        try await help.wait("A ends") { !store.isRunning }
        let idA = try XCTUnwrap(store.currentConvId)

        let idB = store.startInBackground("Hola B", workspace: wsB, mode: .ask)
        try await help.wait("B ends") { !store.coordinator.isRunning(idB) }

        // Mutate A's handoff and stall state as if A were mid-chain / recovering.
        store.coordinator.updateSession(idA) { s in
            s.handoffState.handoffCount = 2
            s.stallCount = 1
            s.stallRecoveryState = .recovering
        }

        // Sending to B must NOT reset A's handoffState or stall counters.
        XCTAssertEqual(store.sendPrompt("Otra cosa en B", for: idB, origin: .remote), .done)
        try await help.wait("B second ends") { !store.coordinator.isRunning(idB) }

        XCTAssertEqual(store.coordinator.session(for: idA)?.handoffState.handoffCount, 2)
        XCTAssertEqual(store.coordinator.session(for: idA)?.stallCount, 1)
        XCTAssertEqual(store.coordinator.session(for: idA)?.stallRecoveryState, .recovering)
    }

    // MARK: - Phase 0 Audit Extra Coverage (A1, A2, A3, A4, A7, A9)

    @MainActor
    func testA1OpeningMissingFolderAndSwitchingDoesNotOverwriteWorkspacePathOnDisk() async throws {
        let wsA = try help.folder()
        let wsB = try help.folder()
        let engine1 = try ScriptedEngine([Reply(text: "En B.")])
        let store1 = help.store(engine1, workspace: wsB, mode: .ask)
        let idB = store1.startInBackground("Hola B", workspace: wsB, mode: .ask)
        try await help.wait("B done") { !store1.coordinator.isRunning(idB) }
        store1.shutdownAll()

        try FileManager.default.removeItem(at: wsB)

        let engine2 = try ScriptedEngine([Reply(text: "En A.")])
        let store2 = help.store(engine2, workspace: wsA, mode: .ask)
        store2.loadConversation(idB)
        store2.newChat()
        store2.sendPrompt("Hola A")
        try await help.wait("A done") { !store2.isRunning }

        // B's disk file must STILL keep wsB.path, NOT wsA.path.
        let fileURL = AgentStore.convsDir.appendingPathComponent("\(idB).json")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let rec = try decoder.decode(ConversationRecord.self, from: Data(contentsOf: fileURL))
        XCTAssertEqual(rec.workspacePath, wsB.path)
        XCTAssertEqual(store2.sendPrompt("remoto", for: idB), .folderMissing)
    }

    @MainActor
    func testA2ResumePausedByIDDoesNotAutoSendSavedFollowUps() async throws {
        let ws = try help.folder()
        let engine1 = try ScriptedEngine([Reply(text: "A medias", hangs: true)])
        let store1 = help.store(engine1, workspace: ws, mode: .ask)
        let id = store1.startInBackground("Tarea", workspace: ws, mode: .ask)
        try await help.wait("streams") { store1.coordinator.session(for: id)?.messages.last?.text == "A medias" }
        XCTAssertEqual(store1.pauseGeneration(for: id), .done)
        XCTAssertEqual(store1.pauseGeneration(for: id), .done)
        try await help.wait("paused") { !store1.coordinator.isRunning(id) && store1.coordinator.session(for: id)?.paused != nil }
        store1.coordinator.updateSession(id) { $0.followUps = [FollowUp(text: "NO AUTOENVIAR", origin: .remote)] }
        store1.shutdownAll()

        let engine2 = try ScriptedEngine([Reply(text: "Reanudado sin leer.")])
        let store2 = help.store(engine2, workspace: ws, mode: .ask)
        XCTAssertEqual(store2.resumePaused(for: id, origin: .remote), .done)
        try await help.wait("resumed done") { !store2.coordinator.isRunning(id) }
        XCTAssertFalse(engine2.requests.contains { $0.contains { "\($0["content"] ?? "")".contains("NO AUTOENVIAR") } })

        // Still on disk until the user opens the chat in the window.
        store2.loadConversation(id)
        XCTAssertEqual(store2.returnedDraft, "NO AUTOENVIAR")
    }

    @MainActor
    func testA7MissingAttachmentPathWarnsWithoutLosingText() async throws {
        let ws = try help.folder()
        let good = ws.appendingPathComponent("existe.txt")
        let gone = ws.appendingPathComponent("borrado.txt")
        try "ok".write(to: good, atomically: true, encoding: .utf8)
        let engine1 = try ScriptedEngine([Reply(text: "Hola.")])
        let store1 = help.store(engine1, workspace: ws, mode: .ask)
        let id = store1.startInBackground("Hola", workspace: ws, mode: .ask)
        try await help.wait("done") { !store1.coordinator.isRunning(id) }
        store1.coordinator.updateSession(id) {
            $0.followUps = [FollowUp(
                text: "Texto conservado",
                attachments: [
                    ChatAttachment(name: "existe.txt", path: good.path, kind: "text", extractedText: "ok", charCount: 2),
                    ChatAttachment(name: "borrado.txt", path: gone.path, kind: "text", extractedText: "", charCount: 0)
                ],
                origin: .window
            )]
        }
        store1.shutdownAll()

        let store2 = help.store(try ScriptedEngine([]), workspace: ws, mode: .ask)
        store2.loadConversation(id)
        try await Task.sleep(nanoseconds: 250_000_000)
        XCTAssertEqual(store2.returnedDraft, "Texto conservado")
        XCTAssertEqual(store2.attachedFiles.map(\.path), [good.path])
        XCTAssertEqual(store2.modelAlert?.id, "missing-followup-attachments")
    }

    @MainActor
    func testA9SafeControlActionsWorkWhenFolderMissingWhileApproveAndResumeReject() async throws {
        let ws = try help.folder()
        let engine = try ScriptedEngine([Reply(text: "Colgado", hangs: true)])
        let store = help.store(engine, workspace: ws, mode: .auto)
        let id = store.startInBackground("Corre", workspace: ws, mode: .auto)
        try await help.wait("streams") { store.coordinator.session(for: id)?.messages.last?.text == "Colgado" }

        try FileManager.default.removeItem(at: ws)

        // Pause, discardPause, and stopGeneration must still work when the folder vanished.
        XCTAssertEqual(store.pauseGeneration(for: id), .done)
        XCTAssertEqual(store.pauseGeneration(for: id), .done)
        try await help.wait("paused") { !store.coordinator.isRunning(id) && store.coordinator.session(for: id)?.paused != nil }
        XCTAssertEqual(store.resumePaused(for: id, origin: .remote), .folderMissing)
        XCTAssertEqual(store.discardPause(for: id), .done)
        XCTAssertNil(store.coordinator.session(for: id)?.paused)
    }
}
