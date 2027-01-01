import XCTest
import SwiftUI
@testable import DarkMatter

final class CheckpointTests: XCTestCase {
    private typealias Reply = ScriptedEngine.Reply

    @MainActor
    private func store(_ engine: ScriptedEngine, workspace: URL) -> AgentStore {
        UserDefaults.standard.set(false, forKey: "dm_splash_auto_check")
        UserDefaults.standard.set(ChatProviderMode.local.rawValue, forKey: ChatProviderMode.defaultsKey)
        UserDefaults.standard.set(false, forKey: AutoContinue.key)
        let store = AgentStore()
        store.engine.splashURL = engine.url
        store.selectedModel = "test-model"
        store.permissionMode = .auto
        store.autoThinking = false
        store.workspaceURL = workspace
        return store
    }

    private func folder() throws -> URL {
        let url = AgentStore.stateDir.appendingPathComponent("undo-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url.resolvingSymlinksInPath()
    }

    @MainActor
    private func finish(_ store: AgentStore, line: UInt = #line) async throws {
        let limit = Date().addingTimeInterval(8)
        while store.isRunning {
            guard Date() < limit else { XCTFail("Timed out", line: line); throw CancellationError() }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
    }

    private func text(_ name: String, _ ws: URL) -> String? { try? String(contentsOf: ws.appendingPathComponent(name), encoding: .utf8) }

    @MainActor
    func testUndoAndRedoSurviveReopening() async throws {
        let ws = try folder()
        try "original".write(to: ws.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        try "#!/bin/sh".write(to: ws.appendingPathComponent("run.sh"), atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: ws.appendingPathComponent("run.sh").path)
        let engine = try ScriptedEngine([
            Reply(text: "Cambio.", calls: [
                ("write_file", ["path": "a.txt", "content": "uno"]),
                ("edit_file", ["path": "a.txt", "target": "uno", "replacement": "dos"]),
                ("write_file", ["path": "sub/nuevo.txt", "content": "nuevo"]),
                ("delete_file", ["path": "run.sh"])
            ]),
            Reply(text: "Listo."),
            Reply(text: "Entendido.")
        ])
        let first = store(engine, workspace: ws)
        first.sendPrompt("Cambia los archivos")
        try await finish(first)
        XCTAssertEqual(first.fileChanges?.files, ["a.txt", "sub/nuevo.txt", "run.sh"])
        XCTAssertEqual(text("a.txt", ws), "dos")
        let id = try XCTUnwrap(first.currentConvId)

        let second = store(engine, workspace: ws)
        second.loadConversation(id)
        second.toggleFileChanges()
        XCTAssertEqual(second.fileChanges?.undone, true)
        XCTAssertEqual(second.fileChanges?.conflicts, [])
        XCTAssertEqual(text("a.txt", ws), "original")
        XCTAssertNil(text("sub/nuevo.txt", ws))
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: ws.appendingPathComponent("run.sh").path))

        second.toggleFileChanges()
        XCTAssertEqual(text("a.txt", ws), "dos")
        XCTAssertEqual(text("sub/nuevo.txt", ws), "nuevo")
        XCTAssertNil(text("run.sh", ws))

        second.toggleFileChanges()
        second.sendPrompt("¿Qué hay?")
        try await finish(second)
        let sent = try XCTUnwrap(engine.requests.last)
        XCTAssertTrue((sent[sent.count - 2]["content"] as? String ?? "").contains("undid your last changes to these files: a.txt"))
        XCTAssertEqual(second.coordinator.session(for: id)?.checkpoint?.needsNote, false)

        second.deleteConversation(id)
        XCTAssertNil(FileCheckpoint.load(id))
    }

    @MainActor
    func testUndoLeavesTheUsersOwnEdits() async throws {
        let ws = try folder()
        let engine = try ScriptedEngine([
            Reply(text: "Cambio.", calls: [
                ("write_file", ["path": "a.txt", "content": "agente"]),
                ("write_file", ["path": "b.txt", "content": "agente"])
            ]),
            Reply(text: "Listo.")
        ])
        let store = store(engine, workspace: ws)
        store.sendPrompt("Crea dos archivos")
        try await finish(store)
        try "mío".write(to: ws.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        store.toggleFileChanges()
        XCTAssertEqual(text("a.txt", ws), "mío")
        XCTAssertNil(text("b.txt", ws))
        XCTAssertEqual(store.fileChanges?.conflicts, ["a.txt"])
        store.toggleFileChanges()
        XCTAssertEqual(text("a.txt", ws), "mío")
        XCTAssertEqual(text("b.txt", ws), "agente")
    }

    func testLargeFilesAreNamedNotKept() throws {
        let ws = try folder()
        let url = ws.appendingPathComponent("big.bin")
        try Data(count: FileCheckpoint.maxBytes + 1).write(to: url)
        var checkpoint = FileCheckpoint(workspace: ws.path)
        let before = Result { try FileCheckpoint.Version.read(url) }
        try FileManager.default.removeItem(at: url)
        checkpoint.record("big.bin", before: before, url: url)
        XCTAssertEqual(checkpoint.entries, [])
        XCTAssertEqual(checkpoint.notKept, ["big.bin"])
    }

    func testProjectInstructions() throws {
        let ws = try folder()
        XCTAssertEqual(ProjectContext.instructions(in: ws), "")
        ProjectContext.ensureProjectFiles(in: ws)
        XCTAssertEqual(ProjectContext.instructions(in: ws), "", "The empty template says nothing")
        try "Usa tabuladores.".write(to: ws.appendingPathComponent("CLAUDE.md"), atomically: true, encoding: .utf8)
        XCTAssertTrue(ProjectContext.instructions(in: ws).hasSuffix("### CLAUDE.md\nUsa tabuladores."))
        try String(repeating: "x", count: 9000).write(to: ws.appendingPathComponent("AGENTS.md"), atomically: true, encoding: .utf8)
        XCTAssertLessThan(ProjectContext.instructions(in: ws).count, 6200)
    }

    func testMemoryIsReleasedOnlyWhenTheEngineSaysSo() async throws {
        let busy = try ScriptedEngine([]) // answers with text, never "released"
        let kept = await ImageGenerator.releaseSplashMemory(splashURL: busy.url, attempts: 1)
        XCTAssertFalse(kept)
        let none = await ImageGenerator.releaseSplashMemory(splashURL: "http://127.0.0.1:9", attempts: 1)
        XCTAssertTrue(none, "Without an engine there is nothing in memory")
    }

    @MainActor
    func testRenderChanges() async throws {
        guard let dir = ProcessInfo.processInfo.environment["DM_RENDER_DIR"] else { throw XCTSkip("Set DM_RENDER_DIR") }
        let defaults = UserDefaults.standard
        defaults.set(true, forKey: "dm_completed_onboarding")
        defer { defaults.removeObject(forKey: "dm_completed_onboarding") }
        let engine = try ScriptedEngine([
            Reply(text: "Actualizo los dos archivos.", calls: [
                ("write_file", ["path": "Player.swift", "content": "struct Player {}"]),
                ("write_file", ["path": "Enemy.swift", "content": "struct Enemy {}"])
            ]),
            Reply(text: "Listo: creé `Player.swift` y `Enemy.swift`."),
            Reply(text: "Pensando", hangs: true)
        ])
        let store = store(engine, workspace: try folder())
        store.reasoningLevel = .high
        store.autoThinking = false
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 700), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = NSHostingView(rootView: ContentView(store: store))
        window.setContentSize(NSSize(width: 1100, height: 700))
        window.orderFrontRegardless()
        func shot(_ name: String) async throws {
            try await Task.sleep(nanoseconds: 600_000_000)
            let view = try XCTUnwrap(window.contentView)
            let image = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: image)
            try image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
        }
        store.sendPrompt("Crea Player y Enemy")
        try await finish(store)
        try await shot("cambios-1")
        store.toggleFileChanges()
        try await shot("cambios-2-deshechos")
        store.selectedModel = "unsloth/Qwen4-35B-A3B-GGUF:UD-Q2_K_XL"
        store.sendPrompt("Sigue")
        let limit = Date().addingTimeInterval(8)
        while store.messages.last?.text.contains("Pensando") != true, Date() < limit { try await Task.sleep(nanoseconds: 20_000_000) }
        store.pauseGeneration()
        store.autoThinking = true
        store.reasoningLevel = .high
        store.permissionMode = .ask
        try await shot("boton-pausa")
        store.stopGeneration()
        store.requestedSettingsCategory = "storage"
        window.contentView = NSHostingView(rootView: SettingsWindow(store: store))
        try await shot("ajustes-memoria")
        window.orderOut(nil)
        window.contentView = nil
    }
}
