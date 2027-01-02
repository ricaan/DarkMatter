import XCTest
import SwiftUI
import Network
@testable import DarkMatter

/// Answers like Splash with a script, so each pause lands at a known moment.
final class ScriptedEngine: @unchecked Sendable {
    struct Reply {
        var text = ""
        var calls: [(name: String, args: [String: Any])] = []
        /// Sends the text and never finishes.
        var hangs = false
        /// Seconds before it answers.
        var delay = 0.0
    }
    private let listener: NWListener
    private let queue = DispatchQueue(label: "scripted-engine")
    private var replies: [Reply]
    private var _requests: [[[String: Any]]] = []
    var requests: [[[String: Any]]] { queue.sync { _requests } }
    var url: String { "http://127.0.0.1:\(listener.port!.rawValue)" }

    init(_ replies: [Reply]) throws {
        self.replies = replies
        listener = try NWListener(using: .tcp, on: .any)
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
        listener.newConnectionHandler = { [unowned self] c in c.start(queue: queue); read(c, Data()) }
        listener.start(queue: queue)
        ready.wait()
    }
    deinit { listener.cancel() }

    private func read(_ c: NWConnection, _ soFar: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, done, _ in
            guard let self, let data else { return }
            let all = soFar + data
            guard let end = all.range(of: Data("\r\n\r\n".utf8)) else { if !done { read(c, all) }; return }
            let head = String(decoding: all[..<end.lowerBound], as: UTF8.self)
            let length = head.lowercased().components(separatedBy: "content-length: ").dropFirst().first.flatMap { Int($0.prefix { $0.isNumber }) } ?? 0
            let body = all[end.upperBound...]
            if body.count < length { read(c, all); return }
            answer(c, head: head, body: Data(body))
        }
    }

    private func answer(_ c: NWConnection, head: String, body: Data) {
        func send(_ type: String, _ text: String, close: Bool = true) {
            let out = "HTTP/1.1 200 OK\r\nContent-Type: \(type)\r\nConnection: close\r\n\r\n" + text
            c.send(content: Data(out.utf8), completion: .contentProcessed { _ in if close { c.cancel() } })
        }
        guard head.hasPrefix("POST") else {
            send("application/json", head.contains("/v1/models") ? #"{"data":[{"id":"test-model","max_model_len":32768}]}"# : "{}")
            return
        }
        let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
        _requests.append(json["messages"] as? [[String: Any]] ?? [])
        let reply = replies.isEmpty ? Reply(text: "Sin guion") : replies.removeFirst()
        if json["stream"] as? Bool == false {
            var message: [String: Any] = ["role": "assistant", "content": reply.text]
            if !reply.calls.isEmpty {
                message["tool_calls"] = reply.calls.enumerated().map { i, call in
                    ["id": "h-\(i)", "type": "function", "function": ["name": call.name, "arguments": String(decoding: try! JSONSerialization.data(withJSONObject: call.args), as: UTF8.self)]]
                }
            }
            let whole: [String: Any] = ["choices": [["message": message]]]
            send("application/json", String(decoding: try! JSONSerialization.data(withJSONObject: whole), as: UTF8.self))
            return
        }
        func chunk(_ delta: [String: Any], _ finish: String? = nil) -> String {
            let choice: [String: Any] = ["index": 0, "delta": delta, "finish_reason": finish ?? NSNull()]
            return "data: " + String(decoding: try! JSONSerialization.data(withJSONObject: ["choices": [choice]]), as: UTF8.self) + "\n\n"
        }
        var out = chunk(["content": reply.text])
        if reply.hangs { send("text/event-stream", out, close: false); return }
        for (i, call) in reply.calls.enumerated() {
            let args = String(decoding: try! JSONSerialization.data(withJSONObject: call.args), as: UTF8.self)
            out += chunk(["tool_calls": [["index": i, "id": "call-\(_requests.count)-\(i)", "function": ["name": call.name, "arguments": args]]]])
        }
        let whole = out + chunk([:], reply.calls.isEmpty ? "stop" : "tool_calls") + "data: [DONE]\n\n"
        queue.asyncAfter(deadline: .now() + reply.delay) { send("text/event-stream", whole) }
    }
}

final class PauseTests: XCTestCase {
    private typealias Reply = ScriptedEngine.Reply

    private func write(_ name: String, _ text: String = "hola") -> (name: String, args: [String: Any]) {
        ("write_file", ["path": name, "content": text])
    }

    @MainActor
    func store(_ engine: ScriptedEngine, workspace: URL, mode: PermissionMode = .auto) -> AgentStore {
        UserDefaults.standard.set(false, forKey: "dm_splash_auto_check")
        UserDefaults.standard.set(ChatProviderMode.local.rawValue, forKey: ChatProviderMode.defaultsKey)
        UserDefaults.standard.set(false, forKey: AutoContinue.key)
        let store = AgentStore()
        store.engine.splashURL = engine.url
        store.selectedModel = "test-model"
        store.permissionMode = mode
        store.autoThinking = false
        store.workspaceURL = workspace
        return store
    }

    func folder() throws -> URL {
        let url = AgentStore.stateDir.appendingPathComponent("pause-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @MainActor
    func wait(_ what: String, line: UInt = #line, _ condition: @escaping @MainActor () -> Bool) async throws {
        let limit = Date().addingTimeInterval(8)
        while !condition() {
            guard Date() < limit else { XCTFail("Timed out: \(what)", line: line); throw CancellationError() }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
    }

    private func exists(_ name: String, _ ws: URL) -> Bool {
        FileManager.default.fileExists(atPath: ws.appendingPathComponent(name).path)
    }

    /// Every tool call sent to the model has exactly one answer, right after it.
    private func assertPaired(_ messages: [[String: Any]], line: UInt = #line) {
        var open: [String] = []
        for m in messages {
            if m["role"] as? String == "tool" {
                let id = m["tool_call_id"] as? String ?? ""
                XCTAssertTrue(open.contains(id), "Answer without its call: \(id)", line: line)
                open.removeAll { $0 == id }
            } else {
                XCTAssertEqual(open, [], "Calls without an answer", line: line)
                open = (m["tool_calls"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
            }
        }
        XCTAssertEqual(open, [], line: line)
    }

    /// Pauses while a permission is pending, closes the chat, opens it in a new store and goes on.
    @MainActor
    func testPauseSurvivesReopeningAndRunsTheWaitingTools() async throws {
        let ws = try folder()
        let plan: (name: String, args: [String: Any]) = ("update_plan", ["steps": [["title": "Uno", "status": "in_progress"], ["title": "Dos", "status": "pending"]]])
        let engine = try ScriptedEngine([
            Reply(text: "Voy a crear dos archivos.", calls: [plan, write("uno.txt"), write("dos.txt")]),
            Reply(text: "Terminé los dos.")
        ])
        let first = store(engine, workspace: ws, mode: .ask)
        first.sendPrompt("Crea uno y dos")
        try await wait("permission") { first.pendingApproval != nil }
        XCTAssertTrue(first.canPause)
        first.pauseGeneration()
        try await wait("pause") { first.paused != nil && !first.isRunning }
        let id = try XCTUnwrap(first.currentConvId)
        XCTAssertNil(first.pendingApproval)
        XCTAssertFalse(exists("uno.txt", ws))
        XCTAssertEqual(first.paused?.plan.map(\.title), ["Uno", "Dos"])
        XCTAssertEqual(first.paused?.step, 1)
        XCTAssertEqual(first.messages.last?.toolCalls.map(\.name), ["update_plan"])
        XCTAssertEqual(first.conversations.first { $0.id == id }?.isPaused, true)

        let second = store(engine, workspace: ws, mode: .auto)
        second.loadConversation(id)
        XCTAssertEqual(second.paused, first.paused)
        XCTAssertEqual(second.messages.last?.toolCalls.map(\.name), ["update_plan"])
        second.resumePaused()
        try await wait("end") { !second.isRunning }
        XCTAssertTrue(exists("uno.txt", ws) && exists("dos.txt", ws))
        XCTAssertNil(second.paused)
        XCTAssertEqual(second.messages.filter { $0.role == .assistant }.count, 1, "It goes on in the same answer")
        XCTAssertEqual(second.messages.last?.toolCalls.count, 3)
        XCTAssertEqual(second.messages.last?.text, "Terminé los dos.")
        XCTAssertEqual(second.messages.last?.notes, ["Voy a crear dos archivos."])
        XCTAssertEqual(second.messages.last?.plan.map(\.title), ["Uno", "Dos"])
        XCTAssertEqual(second.conversations.first { $0.id == id }?.isPaused, false)
        XCTAssertEqual(engine.requests.count, 2, "The waiting tools ran without asking the model again")
        engine.requests.forEach { assertPaired($0) }
    }

    /// The first click waits for the running tool; the tools after it wait for Continue.
    @MainActor
    func testARunningToolFinishesBeforePausing() async throws {
        let ws = try folder()
        let engine = try ScriptedEngine([
            Reply(calls: [("run_command", ["command": "sleep 0.6; echo listo > lento.txt"]), write("despues.txt")]),
            Reply(text: "Listo.")
        ])
        let store = store(engine, workspace: ws)
        store.sendPrompt("Hazlo")
        try await wait("tool") { store.currentConvId.flatMap { store.coordinator.session(for: $0) }?.isRunningTool == true }
        store.pauseGeneration()
        XCTAssertTrue(store.isPausing)
        XCTAssertFalse(store.canPauseNow)
        store.pauseGeneration()
        try await wait("pause") { store.paused != nil && !store.isRunning }
        XCTAssertTrue(exists("lento.txt", ws), "A running tool always finishes")
        XCTAssertFalse(exists("despues.txt", ws))
        store.resumePaused()
        try await wait("end") { !store.isRunning }
        XCTAssertTrue(exists("despues.txt", ws))
        engine.requests.forEach { assertPaired($0) }
    }

    /// A second click while the model writes drops that step, which runs again.
    @MainActor
    func testSecondClickPausesAtOnce() async throws {
        let ws = try folder()
        let engine = try ScriptedEngine([
            Reply(text: "Primero uno.", calls: [write("uno.txt")]),
            Reply(text: "Texto a medias", hangs: true),
            Reply(text: "Terminado.")
        ])
        let store = store(engine, workspace: ws)
        store.sendPrompt("Crea uno")
        try await wait("half an answer") { store.messages.last?.text.contains("a medias") == true }
        store.pauseGeneration()
        XCTAssertTrue(store.canPauseNow)
        XCTAssertTrue(store.isRunning)
        store.pauseGeneration()
        try await wait("pause") { store.paused != nil && !store.isRunning }
        XCTAssertEqual(store.messages.last?.text, "")
        XCTAssertEqual(store.messages.last?.notes, ["Primero uno."])
        XCTAssertEqual(store.paused?.step, 1)
        store.resumePaused()
        try await wait("end") { !store.isRunning }
        XCTAssertEqual(store.messages.last?.text, "Terminado.")
        let last = try XCTUnwrap(engine.requests.last)
        XCTAssertFalse(last.contains { ($0["content"] as? String)?.contains("a medias") == true })
        XCTAssertTrue((last.last?["content"] as? String)?.contains("resumed") == true)
    }

    /// A message during the pause guides the task, and files changed meanwhile are announced.
    @MainActor
    func testMessageAndChangedFilesDuringThePause() async throws {
        let ws = try folder()
        let engine = try ScriptedEngine([
            Reply(calls: [write("uno.txt")]),
            Reply(text: "a medias", hangs: true),
            Reply(text: "Hecho en inglés.")
        ])
        let store = store(engine, workspace: ws)
        store.sendPrompt("Crea uno")
        try await wait("half an answer") { store.messages.last?.text == "a medias" }
        store.pauseGeneration(); store.pauseGeneration()
        try await wait("pause") { store.paused != nil && !store.isRunning }
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: ws.appendingPathComponent("uno.txt").path)
        store.sendPrompt("Mejor en inglés")
        try await wait("end") { !store.isRunning }
        XCTAssertNil(store.paused)
        let last = try XCTUnwrap(engine.requests.last)
        assertPaired(last)
        XCTAssertEqual(last.dropLast().last?["content"] as? String, "Mejor en inglés")
        XCTAssertTrue((last.last?["content"] as? String)?.contains("uno.txt") == true)
        XCTAssertFalse(store.messages.contains { $0.text.contains("changed during the pause") }, "The note is not shown in the chat")
    }

    /// A tool that waited does not overwrite a file the user edited meanwhile.
    @MainActor
    func testWaitingToolSkipsAFileTheUserChanged() async throws {
        let ws = try folder()
        let engine = try ScriptedEngine([
            Reply(calls: [write("uno.txt", "primera")]),
            Reply(calls: [write("uno.txt", "segunda")]),
            Reply(text: "Lo leeré de nuevo.")
        ])
        let store = store(engine, workspace: ws, mode: .ask)
        store.sendPrompt("Crea uno")
        try await wait("first permission") { store.pendingApproval != nil }
        store.resolveApproval(.allowOnce)
        try await wait("second permission") { store.pendingApproval != nil && self.exists("uno.txt", ws) }
        store.pauseGeneration()
        try await wait("pause") { store.paused != nil && !store.isRunning }
        let file = ws.appendingPathComponent("uno.txt")
        try "del usuario".write(to: file, atomically: true, encoding: .utf8)
        store.permissionMode = .auto
        store.resumePaused()
        try await wait("end") { !store.isRunning }
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "del usuario")
        engine.requests.forEach { assertPaired($0) }
    }

    /// Pausing frees the model; a queued chat can pause before starting; ending or stopping leaves no pause.
    @MainActor
    func testQueueEndAndStop() async throws {
        let ws = try folder()
        let engine = try ScriptedEngine([Reply(text: "larga", hangs: true), Reply(text: "Segundo listo."), Reply(text: "otra", hangs: true)])
        let store = store(engine, workspace: ws)
        store.sendPrompt("Primero")
        try await wait("first") { store.messages.last?.text == "larga" }
        let first = try XCTUnwrap(store.currentConvId)
        store.newChat()
        store.sendPrompt("Segundo")
        let second = try XCTUnwrap(store.currentConvId)
        try await wait("queue") { store.coordinator.isQueued(second) }
        store.pauseGeneration()
        try await wait("queued pause") { store.paused != nil && !store.isRunning }
        XCTAssertEqual(store.paused?.step, 0)
        store.resumePaused()
        try await wait("queue again") { store.coordinator.isQueued(second) }
        store.loadConversation(first)
        store.pauseGeneration(); store.pauseGeneration()
        try await wait("first paused") { store.paused != nil }
        try await wait("second ends") { !store.coordinator.isRunning(second) }
        XCTAssertEqual(store.coordinator.session(for: second)?.messages.last?.text, "Segundo listo.")
        XCTAssertNil(store.coordinator.session(for: second)?.paused)
        store.resumePaused()
        try await wait("resumed") { store.messages.last?.text == "otra" }
        store.stopGeneration()
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertNil(store.paused)
        XCTAssertFalse(store.isRunning)
        XCTAssertFalse(store.canPause)
    }

    /// If the engine is not there when continuing, the task stays paused.
    @MainActor
    func testFailedResumeStaysPausedAndEndTaskClearsIt() async throws {
        let ws = try folder()
        let engine = try ScriptedEngine([Reply(calls: [write("uno.txt")]), Reply(text: "a medias", hangs: true)])
        let store = store(engine, workspace: ws)
        store.sendPrompt("Crea uno")
        try await wait("half an answer") { store.messages.last?.text == "a medias" }
        store.pauseGeneration(); store.pauseGeneration()
        try await wait("pause") { store.paused != nil && !store.isRunning }
        let record = store.paused
        store.engine.splashURL = "http://[not-a-url"
        store.resumePaused()
        try await wait("failure") { !store.isRunning }
        XCTAssertEqual(store.paused, record)
        store.discardPause()
        XCTAssertNil(store.paused)
        let id = try XCTUnwrap(store.currentConvId)
        XCTAssertEqual(store.conversations.first { $0.id == id }?.isPaused, false)
    }

    /// Set DM_RENDER_DIR to look at the buttons in the real window.
    @MainActor
    func testRenderPause() async throws {
        guard let dir = ProcessInfo.processInfo.environment["DM_RENDER_DIR"] else { throw XCTSkip("Set DM_RENDER_DIR") }
        let defaults = UserDefaults.standard
        defaults.set(true, forKey: "dm_completed_onboarding")
        defer { defaults.removeObject(forKey: "dm_completed_onboarding") }
        let engine = try ScriptedEngine([
            Reply(text: "Voy a crear tres archivos.", calls: [
                ("update_plan", ["steps": [["title": "Crear uno.txt", "status": "done"], ["title": "Crear dos.txt", "status": "in_progress"], ["title": "Crear tres.txt", "status": "pending"]]]),
                write("uno.txt")
            ]),
            Reply(text: "Ahora escribo el segundo", hangs: true)
        ])
        let store = store(engine, workspace: try folder())
        for look in [NSAppearance.Name.darkAqua, .aqua] {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 700), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: look)
            window.contentView = NSHostingView(rootView: ContentView(store: store))
            window.setContentSize(NSSize(width: 1100, height: 700))
            window.orderFrontRegardless()
            func shot(_ name: String) async throws {
                try await Task.sleep(nanoseconds: 500_000_000)
                let view = try XCTUnwrap(window.contentView)
                let image = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: image)
                try image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/pause-\(name)-\(look == .aqua ? "light" : "dark").png"))
            }
            if look == .darkAqua {
                store.sendPrompt("Crea tres archivos")
                try await wait("half an answer") { store.messages.last?.text.contains("segundo") == true }
                try await shot("1-working")
                store.pauseGeneration()
                try await shot("2-pausing")
                store.pauseGeneration()
                try await wait("pause") { store.paused != nil && !store.isRunning }
            }
            try await shot("3-paused")
            window.orderOut(nil)
            window.contentView = nil
        }
    }

    func testOldChatsStillOpen() throws {
        let old = #"{"id":"a","title":"t","updatedAt":0,"workspacePath":"/","messages":[]}"#
        XCTAssertNil(try JSONDecoder().decode(ConversationRecord.self, from: Data(old.utf8)).paused)
    }
}
