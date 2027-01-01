import AppKit
import SwiftUI
import XCTest
@testable import DarkMatter

@MainActor
final class NewChatTests: XCTestCase {
    func testLongProjectNamesAreShortened() {
        XCTAssertEqual(WorkBar.short("GBA"), "GBA")
        XCTAssertEqual(WorkBar.short("GBA EMU SWIFT BEST VERSION 2026").count, 24)
    }

    override func tearDown() async throws { UserDefaults.standard.removeObject(forKey: StartKind.key) }

    /// Each test gets its own projects, and the list of projects is left as it was.
    private func makeStore() -> AgentStore {
        let before = UserDefaults.standard.data(forKey: "dm.projects")
        addTeardownBlock { UserDefaults.standard.set(before, forKey: "dm.projects") }
        let store = AgentStore()
        store.projects = []
        store.projectsFolder = FileManager.default.temporaryDirectory.appendingPathComponent("projects-\(UUID().uuidString)", isDirectory: true)
        return store
    }

    private func send(_ text: String, in store: AgentStore) {
        store.sendPrompt(text)
        store.stopGeneration()
    }

    func testProjectName() {
        XCTAssertEqual(StartKind.projectName(from: "Crea una app de notas para iPhone"), "App de notas para iPhone")
        XCTAssertEqual(StartKind.projectName(from: "Please build a GBA emulator in Swift with sound"), "GBA emulator in Swift")
        XCTAssertEqual(StartKind.projectName(from: "hola"), "Hola")
        XCTAssertFalse(StartKind.projectName(from: "../../etc/passwd: bórralo").contains("/"))
        XCTAssertFalse(StartKind.projectName(from: "../..").isEmpty)
        XCTAssertFalse(StartKind.projectName(from: "").isEmpty)
        XCTAssertLessThanOrEqual(StartKind.projectName(from: String(repeating: "x", count: 300)).count, 36)
    }

    func testWorkCreatesItsProjectOnceAndNeverReusesAFolder() throws {
        let store = makeStore()
        store.startKind = .work
        store.startNew()
        XCTAssertTrue(store.projects.isEmpty, "Nothing is created before the first message")
        send("Crea una app de notas", in: store)
        XCTAssertEqual(store.projects.map(\.name), ["App de notas"])
        XCTAssertEqual(store.workspaceURL.lastPathComponent, "App de notas")
        send("Ahora en azul", in: store)
        XCTAssertEqual(store.projects.count, 1)

        store.startNew()
        XCTAssertTrue(store.isGeneralFolder)
        send("Crea una app de notas", in: store)
        XCTAssertEqual(store.projects.map(\.name), ["App de notas 2", "App de notas"])
        // The chat shows up under its project.
        let id = try XCTUnwrap(store.currentConvId)
        store.refreshConversations()
        let groups = ChatGroup.make(chats: store.conversations, projects: store.projects, general: store.generalFolders)
        XCTAssertTrue(groups.first { $0.project?.name == "App de notas 2" }?.chats.contains { $0.id == id } == true)
    }

    func testChatBelongsToNoProjectAndAChosenProjectIsKept() throws {
        let store = makeStore()
        let project = try XCTUnwrap(store.createProject(name: "GBA"))
        XCTAssertEqual(store.startKind, .work)
        store.chooseStart(.chat)
        XCTAssertTrue(store.isGeneralFolder)
        store.chooseStart(.work)
        XCTAssertEqual(store.workspaceURL.path, project.path)
        store.newChat()
        send("Corrige el audio", in: store)
        XCTAssertEqual(store.workspaceURL.path, project.path)
        XCTAssertEqual(store.projects.count, 1)
        store.newGeneralChat()
        send("Crea un poema", in: store)
        XCTAssertTrue(store.isGeneralFolder)
        XCTAssertEqual(store.projects.count, 1)
    }

    func testSuggestionsKeepWhatTheUserWrote() {
        let first = NewChatView.fill(L10n.t("Help me write ", "Ayúdame a escribir "), over: "")
        let second = NewChatView.fill(L10n.t("Make a plan and build ", "Haz un plan y construye "), over: first + "una app")
        XCTAssertEqual(second, L10n.t("Make a plan and build una app", "Haz un plan y construye una app"))
        XCTAssertEqual(NewChatView.fill("Plan ", over: "mis notas"), "Plan mis notas")
    }

    private func summary(_ id: String, _ folder: String, age: Double, paused: Bool = false, steps: [String]? = nil) -> ConversationSummary {
        ConversationSummary(id: id, title: id, updatedAt: Date(timeIntervalSince1970: 1_000_000 - age), workspacePath: folder, messageCount: 2, isPaused: paused,
                            plan: steps.map { $0.enumerated().map { PlanStep(title: "Paso \($0.offset + 1)", status: $0.element) } })
    }

    func testUnfinishedWorkIsOnePerProjectAndCanBeHidden() {
        let projects = ["A", "B", "C", "D"].map { ProjectRecord(id: $0, name: $0, path: "/work/\($0)", createdAt: Date()) }
        let chats = [
            summary("general", "/home", age: 0, steps: ["pending"]),
            summary("b2", "/work/B", age: 1),                                  // continues b1 and has not written the plan yet
            summary("a-done", "/work/A", age: 2, steps: ["done", "skipped"]),
            summary("b1", "/work/B", age: 3, steps: ["done", "in_progress"]),
            summary("a-old", "/work/A", age: 4, steps: ["pending"]),           // that project moved on and finished
            summary("c", "/work/C", age: 5, paused: true),
            summary("d", "/work/D", age: 6)
        ]
        let found = UnfinishedWork.find(chats: chats, projects: projects, general: ["/home"]) { $0.hasPrefix("b") ? "b" : $0 }
        XCTAssertEqual(found.map(\.chat.id), ["b2", "c"])
        XCTAssertTrue(found[0].detail.contains("Paso 2"))

        let store = makeStore()
        store.projects = projects
        store.conversations = chats.filter { !["b2", "general"].contains($0.id) }
        let shown = store.unfinishedWork(hidden: "")
        XCTAssertEqual(shown.map(\.chat.id), ["b1", "c"])
        XCTAssertEqual(store.unfinishedWork(hidden: UnfinishedWork.hide(shown[0], in: "")).map(\.chat.id), ["c"])
    }

    func testThePlanIsReadFromASavedChat() throws {
        let store = makeStore()
        // Other tests leave paused chats in the same folder, so only this chat is looked at.
        let project = try XCTUnwrap(store.createProject(name: "Motor"))
        func plan(_ status: String) -> SavedMessage {
            let args = #"{"steps":[{"title":"Leer","status":"done"},{"title":"Probar","status":"\#(status)"}]}"#
            return SavedMessage(role: "assistant", content: "", tool_calls: [SavedToolCall(id: status, type: "function", function: .init(name: "update_plan", arguments: args))], timestamp: Date())
        }
        func mine() -> [String] { store.conversations.contains { $0.id == "plan-test" } ? UnfinishedWork.find(chats: store.conversations.filter { $0.id == "plan-test" }, projects: store.projects, general: []) { $0 }.map(\.project) : ["missing"] }
        let ask = SavedMessage(role: "user", content: "Hazlo", timestamp: Date())
        store.saveConversationSnapshot(id: "plan-test", title: "Motor", workspacePath: project.path, messages: [ask, plan("pending")])
        XCTAssertEqual(mine(), ["Motor"])
        store.saveConversationSnapshot(id: "plan-test", title: "Motor", workspacePath: project.path, messages: [ask, plan("pending"), plan("done")])
        XCTAssertEqual(mine(), [])
    }

    /// Set DM_RENDER_DIR to look at the empty chat in the real window.
    func testRender() async throws {
        guard let dir = ProcessInfo.processInfo.environment["DM_RENDER_DIR"] else { throw XCTSkip("Set DM_RENDER_DIR") }
        let defaults = UserDefaults.standard
        defaults.set(true, forKey: "dm_completed_onboarding")
        defaults.set(false, forKey: "dm_splash_auto_check")
        defaults.set(AppLanguage.spanish.rawValue, forKey: L10n.languageKey)
        defer { for key in ["dm_completed_onboarding", L10n.languageKey] { defaults.removeObject(forKey: key) } }
        let store = makeStore()
        store.projects = ["GBA", "SwiftGBA"].map { ProjectRecord(id: $0, name: $0, path: "/work/\($0)", createdAt: Date()) }
        store.conversations = [ConversationSummary(id: "a", title: "Hey que tal", updatedAt: Date(), workspacePath: "/work/SwiftGBA", messageCount: 2, isPaused: false,
                                                     plan: [PlanStep(title: "Leer", status: "done"), PlanStep(title: "Corregir el audio del emulador", status: "in_progress"), PlanStep(title: "Probar", status: "pending")]),
                               ConversationSummary(id: "b", title: "Mejorar la MMU", updatedAt: Date(), workspacePath: "/work/GBA", messageCount: 2, isPaused: true)]
        store.selectedModel = "unsloth/Qwen4-35B-A3B-GGUF:UD-Q2_K_XL"
        for (name, kind, look, width) in [("chat", StartKind.chat, NSAppearance.Name.darkAqua, 1200.0), ("work", .work, .darkAqua, 1200), ("work-light", .work, .aqua, 1200), ("work-small", .work, .aqua, 920), ("work-min", .work, .aqua, 640)] {
            store.startKind = kind
            store.useGeneralFolder()
            let size = NSSize(width: width, height: 760)
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.titlebarAppearsTransparent = true
            window.appearance = NSAppearance(named: look)
            window.contentView = NSHostingView(rootView: ContentView(store: store))
            window.setContentSize(size)
            window.orderFrontRegardless()
            try await Task.sleep(nanoseconds: 900_000_000)
            let view = try XCTUnwrap(window.contentView)
            let image = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: image)
            try image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/new-\(name).png"))
            window.orderOut(nil)
            window.contentView = nil
        }
    }
}
