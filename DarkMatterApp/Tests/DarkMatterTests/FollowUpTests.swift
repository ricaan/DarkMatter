import XCTest
import SwiftUI
@testable import DarkMatter

/// Messages sent while the agent works, and the chat that stays still while the user reads above.
final class FollowUpTests: XCTestCase {
    private typealias Reply = ScriptedEngine.Reply
    private let help = PauseTests()

    private func write(_ name: String) -> (name: String, args: [String: Any]) { ("write_file", ["path": name, "content": "hola"]) }

    /// It joins the task after the running step and before the next one.
    @MainActor
    func testItIsReadBeforeTheNextStep() async throws {
        let ws = try help.folder()
        let engine = try ScriptedEngine([Reply(text: "Creo uno.", calls: [write("uno.txt")]), Reply(text: "Hice los dos.")])
        let store = help.store(engine, workspace: ws, mode: .ask)
        store.sendPrompt("Crea uno")
        try await help.wait("permission") { store.pendingApproval != nil }
        store.sendPrompt("Que también haya un dos")
        XCTAssertEqual(store.followUps.map(\.text), ["Que también haya un dos"])
        XCTAssertEqual(engine.requests.count, 1, "The step in progress is not touched")
        store.resolveApproval(.allowOnce)
        try await help.wait("end") { !store.isRunning }

        let request = try XCTUnwrap(engine.requests.last)
        XCTAssertEqual(engine.requests.count, 2)
        XCTAssertEqual(request.suffix(3).compactMap { $0["role"] as? String }, ["assistant", "tool", "user"])
        XCTAssertEqual(request.last?["content"] as? String, "Que también haya un dos" + FollowUp.note)
        XCTAssertEqual(store.followUps, [])
        XCTAssertEqual(store.messages.map(\.role), [.user, .assistant, .user, .assistant])
        XCTAssertEqual(store.messages[1].toolCalls.count, 1)
        XCTAssertEqual(store.messages.last?.text, "Hice los dos.")
        XCTAssertFalse(store.messages.contains { $0.isStreaming })

        // The saved chat looks the same, without the note for the model.
        let id = try XCTUnwrap(store.currentConvId)
        let again = help.store(engine, workspace: ws)
        again.loadConversation(id)
        XCTAssertEqual(again.messages.map(\.role), store.messages.map(\.role))
        XCTAssertEqual(again.messages[2].text, "Que también haya un dos")
    }

    /// Sent while the last answer is being written: the task goes on instead of ending.
    @MainActor
    func testItIsReadWhenTheAnswerWasTheLastOne() async throws {
        let engine = try ScriptedEngine([Reply(text: "Listo.", delay: 0.6), Reply(text: "Y esto también.")])
        let store = help.store(engine, workspace: try help.folder())
        store.sendPrompt("Hola")
        try await help.wait("request") { engine.requests.count == 1 }
        store.sendPrompt("Una cosa más")
        store.sendPrompt("Y otra")
        try await help.wait("end") { !store.isRunning }
        XCTAssertEqual(store.messages.map(\.text), ["Hola", "Listo.", "Una cosa más", "Y otra", "Y esto también."])
        XCTAssertEqual(engine.requests.count, 2)
    }

    /// Stop, Pause and the button give the text back; nothing is lost.
    @MainActor
    func testWhatWasNotReadGoesBackToTheBox() async throws {
        let engine = try ScriptedEngine([Reply(text: "a medias", hangs: true), Reply(text: "otra", hangs: true)])
        let store = help.store(engine, workspace: try help.folder())
        store.sendPrompt("Hola")
        try await help.wait("half an answer") { store.messages.last?.text == "a medias" }
        store.sendPrompt("uno")
        store.sendPrompt("dos")
        store.returnFollowUps(only: store.followUps[0])
        XCTAssertEqual(store.returnedDraft, "uno")
        XCTAssertEqual(store.followUps.map(\.text), ["dos"])
        store.returnedDraft = nil
        store.stopGeneration()
        XCTAssertEqual(store.returnedDraft, "dos")
        XCTAssertEqual(store.followUps, [])
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertFalse(store.isRunning)

        store.returnedDraft = nil
        store.sendPrompt("Otra vez")
        try await help.wait("second half") { store.messages.last?.text == "otra" }
        store.sendPrompt("tres")
        store.pauseGeneration(); store.pauseGeneration()
        try await help.wait("pause") { store.paused != nil && !store.isRunning && store.returnedDraft != nil }
        XCTAssertEqual(store.returnedDraft, "tres")
    }

    /// A picture has no next step: the message goes as soon as it ends.
    @MainActor
    func testItIsSentAfterAPicture() async throws {
        let engine = try ScriptedEngine([Reply(text: "Es un gato.")])
        let store = help.store(engine, workspace: try help.folder())
        let before = store.enableImageGen
        defer { store.enableImageGen = before }
        store.enableImageGen = true
        store.imageMaker = { _, _ in
            try? await Task.sleep(nanoseconds: 500_000_000)
            return ToolExecutionResult(ok: true, contentJSON: #"{"ok":true}"#, summary: "ok")
        }
        store.sendPrompt("Crea una imagen de un gato")
        try await help.wait("drawing") { store.isGeneratingImage }
        store.sendPrompt("¿Qué es?")
        XCTAssertEqual(store.followUps.count, 1)
        try await help.wait("answer") { store.messages.last?.text == "Es un gato." && !store.isRunning }
        XCTAssertEqual(store.messages.filter { $0.role == .user }.map(\.text), ["Crea una imagen de un gato", "¿Qué es?"])
    }

    func testOnlyTheUserStopsFollowing() {
        func at(_ top: CGFloat, _ content: CGFloat, visible: CGFloat = 500) -> ChatFollow.Geometry { .init(top: top, visible: visible, content: content) }
        var follow = ChatFollow()
        follow.moved(from: at(1500, 2000), to: at(1500, 2300))
        XCTAssertTrue(follow.isOn, "New text below is not the user moving")
        follow.moved(from: at(1500, 2300), to: at(1400, 2000))
        XCTAssertTrue(follow.isOn, "Neither is a card that closes")
        follow.moved(from: at(1500, 2000), to: at(1300, 2000))
        XCTAssertFalse(follow.isOn)
        follow.moved(from: at(1300, 2000), to: at(1300, 2600))
        XCTAssertFalse(follow.isOn)
        follow.moved(from: at(1300, 2600), to: at(2090, 2600))
        XCTAssertTrue(follow.isOn, "Back at the bottom")
        follow.isArriving = true
        follow.moved(from: at(2050, 2607), to: at(1900, 2607))
        XCTAssertTrue(follow.isOn, "Corrected heights are not the user moving")
    }

    @MainActor
    private func scrollViews(_ view: NSView?) -> [NSScrollView] {
        guard let view else { return [] }
        return (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(scrollViews)
    }

    /// The real window. With DM_RENDER_DIR it also saves pictures of it.
    @MainActor
    func testTheChatStaysWhereTheUserReads() async throws {
        let defaults = UserDefaults.standard
        defaults.set(true, forKey: "dm_completed_onboarding")
        defer { defaults.removeObject(forKey: "dm_completed_onboarding") }
        let long = (1...70).map { "Párrafo \($0) de una respuesta larga que ocupa más que la ventana." }.joined(separator: "\n\n")
        let engine = try ScriptedEngine([Reply(text: long), Reply(text: long, calls: [write("uno.txt")]), Reply(text: long, hangs: true)])
        let store = help.store(engine, workspace: try help.folder(), mode: .ask)
        store.sendPrompt("Explícame todo")
        try await help.wait("first answer") { !store.isRunning }

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 700), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = NSHostingView(rootView: ContentView(store: store))
        window.setContentSize(NSSize(width: 1100, height: 700))
        window.orderFrontRegardless()
        defer { window.orderOut(nil); window.contentView = nil }
        func settle() async throws { try await Task.sleep(nanoseconds: 500_000_000) }
        func shot(_ name: String) async throws {
            guard let dir = ProcessInfo.processInfo.environment["DM_RENDER_DIR"] else { return }
            for look in [NSAppearance.Name.darkAqua, .aqua] {
                window.appearance = NSAppearance(named: look)
                try await settle()
                let view = try XCTUnwrap(window.contentView)
                let image = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: image)
                try image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/seguir-\(name)-\(look == .aqua ? "light" : "dark").png"))
            }
        }
        try await settle()
        let chat = try XCTUnwrap(scrollViews(window.contentView).max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height })
        func top() -> CGFloat { chat.contentView.bounds.minY }
        func distance() -> CGFloat { (chat.documentView?.frame.height ?? 0) - top() - chat.contentView.bounds.height }

        store.sendPrompt("Ahora crea uno")
        try await help.wait("permission") { store.pendingApproval != nil }
        try await settle()
        XCTAssertLessThan(distance(), 60, "At the bottom it follows the answer")

        func scrollUp(_ points: CGFloat) async throws {
            chat.contentView.scroll(to: NSPoint(x: 0, y: top() - points))
            chat.reflectScrolledClipView(chat.contentView)
            try await settle()
        }
        try await scrollUp(600)
        let reading = top()
        try await shot("1-permiso")
        store.resolveApproval(.allowOnce)
        try await help.wait("more text") { store.messages.last?.text.isEmpty == false && engine.requests.count == 3 }
        try await settle()
        XCTAssertEqual(top(), reading, accuracy: 2, "New text does not drag who reads above")
        try await shot("2-escribiendo")

        store.sendPrompt("Y que el título sea más corto")
        try await settle()
        XCTAssertLessThan(distance(), 60, "What was just sent is shown")
        try await shot("3-mensaje-en-espera")
        store.stopGeneration()
    }

    @MainActor
    func testPendingFollowUpsSurviveShutdownAllAndReturnWithoutAutoSend() async throws {
        let ws = try help.folder()
        let engine1 = try ScriptedEngine([Reply(text: "A medias", hangs: true)])
        let store1 = help.store(engine1, workspace: ws)
        store1.sendPrompt("Empieza")
        try await help.wait("streaming") { store1.messages.last?.text == "A medias" }
        let id = try XCTUnwrap(store1.currentConvId)
        store1.sendPrompt("Primero en espera")
        store1.sendPrompt("Segundo en espera")
        XCTAssertEqual(store1.followUps.map(\.text), ["Primero en espera", "Segundo en espera"])

        store1.shutdownAll()

        // Reopen in a fresh store: nothing is sent automatically, and the text returns to the user.
        let engine2 = try ScriptedEngine([Reply(text: "No debe enviarse")])
        let store2 = help.store(engine2, workspace: ws)
        store2.loadConversation(id)
        XCTAssertEqual(engine2.requests.count, 0)
        XCTAssertEqual(store2.returnedDraft, "Primero en espera\n\nSegundo en espera")
        XCTAssertEqual(store2.followUps, [])

        // Opening again in a third store must not duplicate or return the draft a second time.
        let store3 = help.store(engine2, workspace: ws)
        store3.loadConversation(id)
        XCTAssertNil(store3.returnedDraft)
        XCTAssertEqual(engine2.requests.count, 0)
    }

    @MainActor
    func testPendingFollowUpsSurviveAbruptCloseWithoutShutdownAll() async throws {
        let ws = try help.folder()
        let engine1 = try ScriptedEngine([Reply(text: "A medias", hangs: true)])
        let store1 = help.store(engine1, workspace: ws)
        store1.sendPrompt("Empieza")
        try await help.wait("streaming") { store1.messages.last?.text == "A medias" }
        let id = try XCTUnwrap(store1.currentConvId)
        store1.sendPrompt("Sin shutdown limpio")

        // Simulate abrupt exit (no shutdownAll() call): reopen directly from disk.
        let engine2 = try ScriptedEngine([Reply(text: "No debe enviarse")])
        let store2 = help.store(engine2, workspace: ws)
        store2.loadConversation(id)
        XCTAssertEqual(engine2.requests.count, 0)
        XCTAssertEqual(store2.returnedDraft, "Sin shutdown limpio")
        store1.stopGeneration()
    }

    func testOlderConversationRecordWithoutPendingFollowUpsDecodesCleanly() throws {
        let json = """
        {"id":"old-1","title":"Viejo","updatedAt":"2026-12-30T10:00:00Z","workspacePath":"/tmp","messages":[{"role":"user","content":"hola"}]}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let rec = try decoder.decode(ConversationRecord.self, from: Data(json.utf8))
        XCTAssertEqual(rec.id, "old-1")
        XCTAssertNil(rec.pendingFollowUps)
    }
}
