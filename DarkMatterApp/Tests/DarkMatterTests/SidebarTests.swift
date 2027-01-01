import AppKit
import SwiftUI
import XCTest
@testable import DarkMatter

final class SidebarTests: XCTestCase {
    private func chat(_ id: String, _ title: String, _ folder: String, paused: Bool = false) -> ConversationSummary {
        ConversationSummary(id: id, title: title, updatedAt: Date(), workspacePath: folder, messageCount: 2, isPaused: paused)
    }
    private func project(_ name: String) -> ProjectRecord {
        ProjectRecord(id: name, name: name, path: "/work/\(name)", createdAt: Date())
    }

    func testChatsGoUnderTheirProject() {
        let chats = [chat("1", "Corrige la MMU", "/work/GBA/"), chat("2", "Receta", "/home"), chat("3", "Otro del GBA", "/work/GBA")]
        let groups = ChatGroup.make(chats: chats, projects: [project("GBA"), project("Vacio")])
        XCTAssertEqual(groups.map(\.id), ["GBA", "Vacio", "none"])
        XCTAssertEqual(groups.map { $0.chats.map(\.id) }, [["1", "3"], [], ["2"]])
        // Accents and case do not matter, and groups without a match go away.
        let found = ChatGroup.make(chats: chats + [chat("4", "Canción", "/home")], projects: [project("GBA")], search: " cancion ")
        XCTAssertEqual(found.map { $0.chats.map(\.id) }, [["4"]])
        XCTAssertTrue(ChatGroup.make(chats: chats, projects: [project("GBA")], search: "zzz").isEmpty)
    }

    @MainActor
    func testGeneralChatLeavesTheProjectFolder() {
        let store = AgentStore()
        let before = store.workspaceURL
        store.workspaceURL = FileManager.default.temporaryDirectory.appendingPathComponent("un-proyecto")
        store.activeProjectId = "x"
        store.newGeneralChat()
        XCTAssertTrue(store.generalFolders.contains(store.workspaceURL.standardizedFileURL.path))
        XCTAssertNil(store.activeProjectId)
        XCTAssertNil(store.currentConvId)
        store.workspaceURL = before
    }

    func testShortModelName() {
        XCTAssertEqual(L10n.shortModelName("unsloth/Qwen4-35B-A3B-GGUF:UD-Q2_K_XL"), "Qwen4 35B")
        XCTAssertEqual(L10n.shortModelName("org/Inkling-2-Mini-GGUF"), "Inkling 2 Mini")
    }

    func testPauseProgress() {
        var record = PauseRecord(request: "", plan: [], planWritten: false, step: 3, maxSteps: 10, graceGranted: false,
                                 continuations: 0, hasNewWork: false, hybridGuide: nil, files: [:])
        XCTAssertNil(record.progress)
        record.plan = ["done", "skipped", "in_progress", "pending"].map { PlanStep(title: $0, status: $0) }
        XCTAssertTrue(record.progress?.hasPrefix("2 ") == true && record.progress?.hasSuffix(" 4") == true)
    }

    /// Set DM_RENDER_DIR to look at the sidebar, the model switch and the pause card in the real window.
    @MainActor
    func testRenderRedesign() async throws {
        guard let dir = ProcessInfo.processInfo.environment["DM_RENDER_DIR"] else { throw XCTSkip("Set DM_RENDER_DIR") }
        let defaults = UserDefaults.standard
        defaults.set(true, forKey: "dm_completed_onboarding")
        defaults.set(false, forKey: "dm_splash_auto_check")
        defaults.set(AppLanguage.spanish.rawValue, forKey: L10n.languageKey)
        defer {
            for key in ["dm_completed_onboarding", L10n.languageKey, ChatProviderMode.defaultsKey, "dm_sidebar_collapsed"] { defaults.removeObject(forKey: key) }
        }
        let store = AgentStore()
        store.projects = [project("SwiftGBA"), project("Tesis"), project("Vacío")]
        store.conversations = [
            chat("a", "Hey que tal", "/work/SwiftGBA", paused: true), chat("b", "Corregir el audio del emulador", "/work/SwiftGBA"),
            chat("c", "Marco teórico", "/work/Tesis"), chat("d", "Quiero preparar y publicar una app en la App Store", "/home")
        ]
        store.currentConvId = "a"
        store.selectedModel = "unsloth/Qwen4-35B-A3B-GGUF:UD-Q2_K_XL"
        store.messages = [UIMessage(role: .user, text: "Sigue el proyecto"), UIMessage(role: .assistant, text: "Ya reproduje los fallos. Empecé con los decodificadores.\n\n```swift\nlet rom = try Data(contentsOf: url)\n```")]
        store.paused = PauseRecord(
            request: "", plan: [("Verificar el estado del repo", "done"), ("Reproducir los fallos", "done"), ("Corregir decodificadores", "in_progress"),
                                ("Corregir la MMU", "pending"), ("Tests sin fallos", "pending")].map { PlanStep(title: $0.0, status: $0.1) },
            planWritten: true, step: 20, maxSteps: 40, graceGranted: false, continuations: 0, hasNewWork: false, hybridGuide: nil, files: [:])
        for (name, look, mode, width) in [("dark", NSAppearance.Name.darkAqua, ChatProviderMode.local, 1100.0), ("light", .aqua, .local, 1100), ("hybrid", .darkAqua, .hybrid, 900), ("nothing", .aqua, .local, 900)] {
            if name == "nothing" { store.projects = []; store.conversations = [] }
            defaults.set(mode.rawValue, forKey: ChatProviderMode.defaultsKey)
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
            try image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/redesign-\(name).png"))
            window.orderOut(nil)
            window.contentView = nil
        }
    }
}
