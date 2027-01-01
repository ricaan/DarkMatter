import AppKit
import SwiftUI
import XCTest
@testable import DarkMatter

final class WorkLogTests: XCTestCase {
    func testOnlyShortTextBeforeToolsIsANote() {
        XCTAssertTrue(WorkLog.isNote("Continúo: leo el archivo."))
        XCTAssertFalse(WorkLog.isNote("  "))
        XCTAssertFalse(WorkLog.isNote("Mira:\n```swift\nlet a = 1\n```"))
        XCTAssertFalse(WorkLog.isNote("Resultado\n| A | B |\n|---|---|"))
        XCTAssertFalse(WorkLog.isNote(String(repeating: "a", count: 501)))
    }

    func testRows() {
        var msg = UIMessage(role: .assistant, text: "", toolCalls: [])
        XCTAssertTrue(WorkLog.rows([msg], running: true).isEmpty)
        msg.notes = ["Leo A", "Leo B", "leo a"]
        XCTAssertEqual(WorkLog.rows([msg], running: true).map(\.status), ["done", "in_progress"])
        XCTAssertEqual(WorkLog.rows([msg], running: false).map(\.status), ["done", "stopped"])
        msg.text = "Listo."
        XCTAssertEqual(WorkLog.rows([msg], running: false).map(\.status), ["done", "done"])
        msg.plan = [PlanStep(title: "Uno", status: "done"), PlanStep(title: "Dos", status: "in_progress")]
        XCTAssertEqual(WorkLog.rows([msg], running: true).map(\.title), ["Uno", "Dos"])
        XCTAssertEqual(WorkLog.rows([msg], running: false).map(\.status), ["done", "stopped"])
    }

    func testTurnsJoinLinkedChats() {
        func m(_ id: String, _ role: MessageRole, _ text: String) -> UIMessage { UIMessage(id: id, role: role, text: text) }
        let resume = HandoffController.buildResumePrompt(previousChatId: "x")
        let turns = ChatTurn.make([m("1", .user, "hola"), m("2", .assistant, ""), m("3", .user, resume), m("4", .assistant, "ok"), m("5", .user, "otra"), m("6", .assistant, "b")])
        XCTAssertEqual(turns.map(\.messageIds), [["1"], ["2", "4"], ["5"], ["6"]])
        XCTAssertEqual(ChatTurn.make([m("3", .user, resume), m("4", .assistant, "ok")]).map(\.messageIds), [["4"]])
    }

    @MainActor
    func testMemoryOfferOnlyWhenItHelps() {
        func offer(_ model: String = "org/Qwen4-35B", running: Bool = true, saving: Bool = false, never: Bool = false, until: Date = .distantPast) -> Bool {
            MemoryWatch.shouldOffer(model: model, running: running, alreadySaving: saving, neverAsk: never, snoozedUntil: until)
        }
        XCTAssertTrue(offer())
        XCTAssertFalse(offer("org/Gemma"))
        XCTAssertFalse(offer(running: false))
        XCTAssertFalse(offer(saving: true))
        XCTAssertFalse(offer(never: true))
        XCTAssertFalse(offer(until: Date().addingTimeInterval(60)))
    }

    func testSidebarShowsSubfoldersAndFoldersWithChats() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("side-\(UUID().uuidString)")
        let loose = root.appendingPathComponent("suelta"), home = root.appendingPathComponent("home")
        for u in [loose, home] { try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true) }
        defer { try? FileManager.default.removeItem(at: root) }
        func chat(_ id: String, _ path: String) -> ConversationSummary { ConversationSummary(id: id, title: id, updatedAt: Date(), workspacePath: path, messageCount: 1) }
        let project = ProjectRecord(id: "GBA", name: "GBA", path: "/work/GBA", createdAt: Date())
        let groups = ChatGroup.make(chats: [chat("1", "/work/GBA/core"), chat("2", loose.path), chat("3", home.path), chat("4", "/no/existe"), chat("5", "/work/GBAotro")],
                                    projects: [project], general: [home.standardizedFileURL.path])
        XCTAssertEqual(groups.map { $0.chats.map(\.id) }, [["1"], ["2"], ["3", "4", "5"]])
        XCTAssertEqual(groups[1].project?.name, "suelta")
        XCTAssertEqual(groups[1].project?.isFolderOnly, true)
    }

    /// Set DM_RENDER_DIR to look at the whole window with its buttons.
    @MainActor
    func testRenderWindows() async throws {
        guard let dir = ProcessInfo.processInfo.environment["DM_RENDER_DIR"] else { throw XCTSkip("Set DM_RENDER_DIR") }
        let d = UserDefaults.standard
        d.set(true, forKey: "dm_completed_onboarding")
        d.set(false, forKey: "dm_splash_auto_check")
        d.set(AppLanguage.spanish.rawValue, forKey: L10n.languageKey)
        d.set(ChatProviderMode.local.rawValue, forKey: ChatProviderMode.defaultsKey)
        defer { for k in ["dm_completed_onboarding", L10n.languageKey, ChatProviderMode.defaultsKey, ClassesFeature.key] { d.removeObject(forKey: k) } }
        let store = AgentStore()
        let now = Date()
        store.projects = [ProjectRecord(id: "GBA", name: "SwiftGBA", path: "/work/SwiftGBA", createdAt: now)]
        store.conversations = [ConversationSummary(id: "a", title: "Hey que tal", updatedAt: now, workspacePath: "/work/SwiftGBA/Core", messageCount: 2),
                               ConversationSummary(id: "b", title: "Receta de pan", updatedAt: now, workspacePath: "/home", messageCount: 2)]
        store.currentConvId = "a"
        store.selectedModel = "unsloth/Qwen4-35B-A3B-GGUF:UD-Q2_K_XL"
        let notes = ["Continúo: leo `HANDOFF.md` y el estado del repo.", "Reviso `MMU.swift` para ver el mapeo de memoria.", "Reproduzco el fallo con la ROM de prueba.",
                     "El fallo está en `decodeThumb`, línea 212.", "Corrijo el desplazamiento de `LDR`.", "Compilo otra vez.", "Corro las pruebas de la CPU.", "Reviso el temporizador.", "Ajusto el audio."]
        func tools(_ n: Int) -> [ToolCallItem] { (0..<n).map { ToolCallItem(id: "t\($0)-\(UUID())", name: "read_file", argumentsJSON: "{\"path\":\"MMU.swift\"}", ok: true, summary: "Listo") } }
        var first = UIMessage(role: .assistant, text: "", toolCalls: tools(12), timestamp: now.addingTimeInterval(-900), endedAt: now.addingTimeInterval(-600))
        var second = UIMessage(role: .assistant, text: "Las pruebas de la CPU pasan: 214 de 214. Falta el audio, que suena con ruido.", toolCalls: tools(9), timestamp: now.addingTimeInterval(-590), endedAt: now)
        first.notes = Array(notes.prefix(4))
        second.notes = Array(notes.suffix(5))
        let chain = [UIMessage(role: .user, text: "Sigue con el emulador"), first, UIMessage(role: .user, text: HandoffController.buildResumePrompt(previousChatId: "a")), second]
        var planned = second
        planned.plan = [("Inicialización del proyecto", "done"), ("Corregir `decodeThumb`", "done"), ("Corregir la MMU", "in_progress"), ("Audio sin ruido", "pending"), ("Tests sin fallos", "failed")].map { PlanStep(title: $0.0, status: $0.1) }
        planned.isStreaming = true
        planned.text = ""
        let long = (0..<8).flatMap { i in [UIMessage(role: .user, text: "Pregunta \(i)"), UIMessage(role: .assistant, text: String(repeating: "Respuesta larga \(i). ", count: 60))] }

        func shot(_ name: String, _ look: NSAppearance.Name = .darkAqua, settings: Bool = false) async throws {
            let size = settings ? NSSize(width: 880, height: 640) : NSSize(width: 1120, height: 760)
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.appearance = NSAppearance(named: look)
            window.contentView = settings ? NSHostingView(rootView: SettingsWindow(store: store)) : NSHostingView(rootView: ContentView(store: store))
            window.setContentSize(size)
            window.orderFrontRegardless()
            try await Task.sleep(nanoseconds: 900_000_000)
            let view = try XCTUnwrap(window.contentView?.superview)
            let image = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: image)
            try image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/win-\(name).png"))
            window.orderOut(nil)
            window.contentView = nil
        }
        store.messages = chain
        try await shot("log-dark")
        try await shot("log-light", .aqua)
        store.messages = [chain[0], planned]
        store.isRunning = true
        try await shot("plan-running")
        store.isRunning = false
        store.messages = long
        try await shot("scroll")
        store.messages = []
        d.set(false, forKey: ClassesFeature.key)
        store.projects = []
        store.conversations = [ConversationSummary(id: "b", title: "Receta de pan", updatedAt: now, workspacePath: "/home", messageCount: 2)]
        try await shot("welcome-noclasses")
        d.set(true, forKey: ClassesFeature.key)
        for page in ["skills", "general", "engine", "connections"] {
            store.requestedSettingsCategory = page
            try await shot("settings-\(page)", page == "engine" ? .aqua : .darkAqua, settings: true)
        }
    }
}
