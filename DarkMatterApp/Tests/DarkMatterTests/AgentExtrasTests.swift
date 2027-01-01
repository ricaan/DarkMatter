import XCTest
import SwiftUI
@testable import DarkMatter

final class AgentExtrasTests: XCTestCase {
    private typealias Reply = ScriptedEngine.Reply
    private let help = PauseTests()

    private func content(_ messages: [[String: Any]]) -> String { messages.compactMap { $0["content"] as? String }.joined(separator: "\n") }

    // MARK: Checks

    @MainActor
    func testAFailedCheckGoesBackToTheModelUntilItPasses() async throws {
        let ws = try help.folder()
        let engine = try ScriptedEngine([
            Reply(text: "Creo.", calls: [("write_file", ["path": "a.txt", "content": "mal"])]),
            Reply(text: "Listo."),
            Reply(text: "Corrijo.", calls: [("write_file", ["path": "a.txt", "content": "bien", "overwrite": true])]),
            Reply(text: "Ahora sí."),
            Reply(text: "Solo respondo.")
        ])
        let store = help.store(engine, workspace: ws)
        store.projectChecks.set(["grep bien a.txt", " "], for: ws)
        XCTAssertEqual(store.checks, ["grep bien a.txt"])
        store.sendPrompt("Crea a.txt")
        try await help.wait("fixed") { engine.requests.count == 4 && !store.isRunning }
        XCTAssertTrue(content(engine.requests[2]).contains("`grep bien a.txt` failed"))
        XCTAssertTrue(store.messages.last?.text.contains("grep bien a.txt") ?? false)
        XCTAssertEqual(store.messages.last?.toolCalls.filter { $0.id.hasPrefix("check-") }.map(\.ok), [false, true])
        // Nothing changed afterwards, so nothing runs.
        store.sendPrompt("¿Qué hiciste?")
        try await help.wait("answer") { engine.requests.count == 5 && !store.isRunning }
        XCTAssertTrue(store.messages.last?.toolCalls.isEmpty ?? false)
    }

    @MainActor
    func testChecksGiveUpAfterThreeRoundsAndSaySo() async throws {
        let ws = try help.folder()
        let engine = try ScriptedEngine([
            Reply(text: "Creo.", calls: [("write_file", ["path": "a.txt", "content": "x"])]),
            Reply(text: "Uno."), Reply(text: "Dos."), Reply(text: "Tres.")
        ])
        let store = help.store(engine, workspace: ws)
        store.projectChecks.set(["false"], for: ws)
        store.sendPrompt("Crea")
        try await help.wait("done") { engine.requests.count >= 4 && !store.isRunning }
        XCTAssertEqual(engine.requests.count, 4)
        XCTAssertEqual(store.messages.last?.toolCalls.filter { $0.id.hasPrefix("check-") }.count, 3)
        let text = store.messages.last?.text ?? ""
        XCTAssertTrue(text.contains("sigue fallando") || text.contains("still fails"), text)
    }

    // MARK: Helper

    @MainActor
    func testTheHelperReadsAndOnlyItsReportComesBack() async throws {
        let ws = try help.folder()
        try "secreto del archivo".write(to: ws.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        let engine = try ScriptedEngine([
            Reply(text: "Delego.", calls: [("delegate", ["task": "Lee a.txt"])]),
            Reply(calls: [("read_file", ["path": "a.txt"]), ("write_file", ["path": "b.txt", "content": "no"])]),
            Reply(text: "INFORME: una línea."),
            Reply(text: "Terminado.")
        ])
        let store = help.store(engine, workspace: ws)
        store.sendPrompt("Averigua")
        try await help.wait("done") { engine.requests.count == 4 && !store.isRunning }
        XCTAssertFalse(content(engine.requests[1]).contains("Averigua"), "Its own context")
        XCTAssertTrue(content(engine.requests[2]).contains("secreto del archivo"))
        XCTAssertTrue(content(engine.requests[3]).contains("INFORME"))
        XCTAssertFalse(content(engine.requests[3]).contains("secreto del archivo"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: ws.appendingPathComponent("b.txt").path))
    }

    // MARK: Memory

    @MainActor
    func testMemoryIsBoundedAndReachesLaterChats() async throws {
        let ws = try help.folder()
        let engine = try ScriptedEngine([
            Reply(text: "Lo guardo.", calls: [("remember", ["about": "project", "fact": "Usa tabuladores."])]), Reply(text: "Guardado."), Reply(text: "Hola.")
        ])
        let store = help.store(engine, workspace: ws)
        store.sendPrompt("En este proyecto usa tabuladores")
        try await help.wait("saved") { engine.requests.count == 2 && !store.isRunning }
        store.newChat()
        store.sendPrompt("Hola")
        try await help.wait("second chat") { engine.requests.count == 3 && !store.isRunning }
        XCTAssertTrue((engine.requests[2].first?["content"] as? String ?? "").contains("Usa tabuladores."))
        XCTAssertFalse(store.memory.prompt(for: URL(fileURLWithPath: "/otro")).contains("tabuladores"))

        let m = store.memory
        XCTAssertTrue(m.remember(["about": "project", "fact": "Usa espacios.", "replaces": "Usa tabuladores."], project: ws).ok)
        XCTAssertEqual(m.project(ws), "Usa espacios.")
        XCTAssertFalse(m.remember(["about": "user", "fact": String(repeating: "x", count: 1_400)], project: ws).ok)
        XCTAssertEqual(m.user, "")
    }

    @MainActor
    func testSearchFindsEarlierChats() async throws {
        let ws = try help.folder()
        let engine = try ScriptedEngine([Reply(text: "Masa madre con 20 g de sal.")])
        let store = help.store(engine, workspace: ws)
        store.sendPrompt("Receta de pan de centeno")
        try await help.wait("done") { engine.requests.count == 1 && !store.isRunning }
        let id = try XCTUnwrap(store.currentConvId)
        let found = await ChatSearch.run(["query": "centeno"], folder: AgentStore.convsDir, excluding: "")
        XCTAssertTrue(found.contentJSON.contains("Receta de pan"))
        let own = await ChatSearch.run(["query": "centeno"], folder: AgentStore.convsDir, excluding: id)
        XCTAssertFalse(own.contentJSON.contains("Receta de pan"))
    }

    // MARK: Skills

    @MainActor
    func testAProposedSkillAsksEvenInAutoMode() async throws {
        let ws = try help.folder()
        let name = "informe-\(UUID().uuidString.prefix(6).lowercased())"
        let skill: [String: Any] = ["name": name, "description": "Hace \"informes\"", "instructions": "1. Lee.\n2. Resume."]
        let engine = try ScriptedEngine([
            Reply(text: "Propongo.", calls: [("propose_skill", ["name": "Mal Nombre", "description": "x", "instructions": "y"])]),
            Reply(text: "Otra vez.", calls: [("propose_skill", skill)]), Reply(text: "Hecho.")
        ])
        let store = help.store(engine, workspace: ws)
        store.sendPrompt("Guarda esto como skill")
        try await help.wait("asks") { store.pendingApproval != nil }
        XCTAssertEqual(engine.requests.count, 2, "The bad name never reached the user")
        XCTAssertNil(store.skillManager.skill(named: name))
        store.resolveApproval(.allowOnce)
        try await help.wait("done") { engine.requests.count == 3 && !store.isRunning }
        let saved = try XCTUnwrap(store.skillManager.skill(named: name))
        XCTAssertEqual(saved.description, "Hace \"informes\"")
        XCTAssertEqual(saved.body.trimmingCharacters(in: .whitespacesAndNewlines), "1. Lee.\n2. Resume.")
    }

    // MARK: Scheduled tasks

    @MainActor
    func testAScheduledTaskOnlyReadsAndLeavesTheScreenAlone() async throws {
        let ws = try help.folder(), other = try help.folder()
        let engine = try ScriptedEngine([
            Reply(text: "Escribo.", calls: [("write_file", ["path": "no.txt", "content": "x"]), ("run_command", ["command": "touch no2.txt"])]), Reply(text: "Resumen.")
        ])
        let store = help.store(engine, workspace: ws, mode: .auto)
        store.activeClassId = "clase"
        store.schedule.tasks = [ScheduledTask(prompt: "Resume los cambios", folder: other.path, hour: 0, minute: 0, createdAt: .distantPast)]
        store.schedule.runDue(store)
        store.schedule.runDue(store)
        try await help.wait("ran") { engine.requests.count == 2 && !store.coordinator.anyRunning }
        XCTAssertNil(store.currentConvId)
        XCTAssertTrue(store.messages.isEmpty)
        XCTAssertEqual(store.workspaceURL, ws)
        XCTAssertEqual(store.activeClassId, "clase")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: other.path).filter { $0.hasPrefix("no") }, [])
        XCTAssertNotNil(store.schedule.tasks[0].lastRun)
        let chat = try XCTUnwrap(store.conversations.first { $0.title == "Resume los cambios" })
        store.loadConversation(chat.id)
        XCTAssertEqual(store.messages.last?.text, "Resumen.")
        store.schedule.tasks = []
    }

    // MARK: Tutor

    @MainActor
    func testTutorModeBelongsToTheChat() async throws {
        let ws = try help.folder()
        let engine = try ScriptedEngine([Reply(text: "¿Qué sabes ya?"), Reply(text: "Hola.")])
        let store = help.store(engine, workspace: ws)
        store.tutorMode = true
        store.sendPrompt("Ayúdame con límites")
        try await help.wait("one") { engine.requests.count == 1 && !store.isRunning }
        let id = try XCTUnwrap(store.currentConvId)
        store.newChat()
        XCTAssertFalse(store.tutorMode)
        store.sendPrompt("Hola")
        try await help.wait("two") { engine.requests.count == 2 && !store.isRunning }
        XCTAssertTrue(content(engine.requests[0]).contains("Tutor mode is ON"))
        XCTAssertFalse(content(engine.requests[1]).contains("Tutor mode is ON"))
        let again = help.store(engine, workspace: ws)
        again.loadConversation(id)
        XCTAssertTrue(again.tutorMode)
    }

    @MainActor
    func testEssayAndRubricReachTheModel() async throws {
        let ws = try help.folder()
        let engine = try ScriptedEngine([Reply(text: "¿Cuál es tu tesis?")])
        let store = help.store(engine, workspace: ws)
        let cls = try XCTUnwrap(store.createClass(name: "Historia"))
        let essay = ws.appendingPathComponent("ensayo.txt")
        try "La revolución empezó por el pan.".write(to: essay, atomically: true, encoding: .utf8)
        store.startStudyChat(cls, prompt: StudyPrompts.essay(rubric: "Tesis clara: 5 puntos"), files: [essay])
        try await help.wait("reviewed") { engine.requests.count == 1 && !store.isRunning }
        let sent = content(engine.requests[0])
        XCTAssertTrue(sent.contains("La revolución empezó por el pan."))
        XCTAssertTrue(sent.contains("Tesis clara: 5 puntos"))
        XCTAssertEqual(store.activeClassId, cls.id)
        XCTAssertTrue(store.attachedFiles.isEmpty)
    }

    // MARK: Deleting

    @MainActor
    func testDeletedThingsComeBack() async throws {
        let ws = try help.folder()
        let engine = try ScriptedEngine([Reply(text: "Hola.")])
        let store = help.store(engine, workspace: ws)
        let undo = UndoManager()
        undo.groupsByEvent = false
        store.deletions.undoManager = undo
        store.sendPrompt("Chat que se borra")
        try await help.wait("one") { engine.requests.count == 1 && !store.isRunning }
        let id = try XCTUnwrap(store.currentConvId)
        undo.beginUndoGrouping()
        store.deleteConversation(id)
        undo.endUndoGrouping()
        XCTAssertFalse(store.conversations.contains { $0.id == id })
        undo.undo()
        XCTAssertTrue(store.conversations.contains { $0.id == id })
        store.loadConversation(id)
        XCTAssertEqual(store.messages.count, 2)
        store.saveCurrentConversation()
        XCTAssertTrue(FileManager.default.fileExists(atPath: AgentStore.convsDir.appendingPathComponent("\(id).json").path))

        undo.groupsByEvent = true
        let cls = try XCTUnwrap(store.createClass(name: "Química"))
        let doc = ws.appendingPathComponent("notas.txt")
        try "La sal es cloruro de sodio".write(to: doc, atomically: true, encoding: .utf8)
        store.addFilesToClass([doc], classId: cls.id)
        try await help.wait("indexed") { store.classes.first { $0.id == cls.id }?.materials.count == 1 }
        let full = try XCTUnwrap(store.classes.first { $0.id == cls.id }), mat = full.materials[0]
        store.removeMaterial(mat, from: cls.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: mat.storedPath))
        store.deletions.undo(try XCTUnwrap(store.deletions.latest))
        XCTAssertEqual(store.classes.first { $0.id == cls.id }?.materials.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: mat.storedPath))

        store.requestDeleteClass(full)
        XCTAssertNotNil(store.classToDelete, "With documents it asks first")
        XCTAssertTrue(store.classes.contains { $0.id == cls.id })
        store.deleteClass(full)
        XCTAssertFalse(FileManager.default.fileExists(atPath: full.folderPath))
        store.deletions.undo(try XCTUnwrap(store.deletions.latest))
        XCTAssertTrue(store.classes.contains { $0.id == cls.id })
        XCTAssertTrue(FileManager.default.fileExists(atPath: mat.indexPath))
    }

    @MainActor
    func testRemovingAProjectKeepsItsFolder() async throws {
        let ws = try help.folder()
        try "print(1)".write(to: ws.appendingPathComponent("main.swift"), atomically: true, encoding: .utf8)
        let engine = try ScriptedEngine([Reply(text: "Hola.")])
        let store = help.store(engine, workspace: ws)
        let before = store.projects
        defer { store.projects = before; ProjectRecord.saveAll(before); store.switchWorkspace(to: ws, openBrowser: false) }
        let path = store.workspaceURL.path
        let project = ProjectRecord(id: "quitar", name: "Quitar", path: path, createdAt: Date())
        store.projects = [project]
        store.sendPrompt("Chat del proyecto")
        try await help.wait("one") { engine.requests.count == 1 && !store.isRunning }
        let id = try XCTUnwrap(store.currentConvId)
        func group(_ list: [ChatGroup]) -> String? { list.first { $0.chats.contains { $0.id == id } }?.id }
        func groups() -> [ChatGroup] { ChatGroup.make(chats: store.conversations, projects: store.projects, general: store.generalFolders.union(store.removedFolders)) }
        XCTAssertEqual(group(groups()), "quitar")

        store.removeProject(project)
        XCTAssertTrue(store.projects.isEmpty)
        XCTAssertEqual(group(groups()), "none", "Its chats go to Chats, not to a group with the same folder")
        XCTAssertEqual(AgentStore().removedFolders, store.removedFolders, "Kept when the app restarts")
        store.deletions.undo(try XCTUnwrap(store.deletions.latest))
        XCTAssertEqual(store.projects, [project])
        XCTAssertEqual(group(groups()), "quitar")

        // A folder that is listed only because of its chats can be removed too, and comes back when chosen again.
        store.projects = []
        XCTAssertEqual(group(groups()), "folder:" + path)
        store.removeProject(.folder(path))
        XCTAssertEqual(group(groups()), "none")
        store.switchWorkspace(to: ws, openBrowser: false)
        XCTAssertEqual(group(groups()), "folder:" + path)

        store.projects = [project]
        store.removeProject(project, deletingChats: true)
        XCTAssertFalse(store.conversations.contains { $0.id == id })
        XCTAssertTrue(FileManager.default.fileExists(atPath: ws.appendingPathComponent("main.swift").path), "The user's files are never touched")
        store.deletions.undo(try XCTUnwrap(store.deletions.latest))
        XCTAssertEqual(group(groups()), "quitar")
    }

    // MARK: Renders

    @MainActor
    func testRenderNewScreens() async throws {
        guard let dir = ProcessInfo.processInfo.environment["DM_RENDER_DIR"] else { throw XCTSkip("Set DM_RENDER_DIR") }
        let d = UserDefaults.standard
        d.set(AppLanguage.spanish.rawValue, forKey: L10n.languageKey)
        d.set(true, forKey: "dm_completed_onboarding")
        d.set(ChatProviderMode.local.rawValue, forKey: ChatProviderMode.defaultsKey)
        defer { for k in [L10n.languageKey, "dm_completed_onboarding", ChatProviderMode.defaultsKey, WindowLayout.sidebarHiddenKey, "dm_settings_page"] { d.removeObject(forKey: k) } }
        let store = AgentStore()
        store.selectedModel = "unsloth/Qwen4-35B-A3B-GGUF:UD-Q2_K_XL"
        let cls = try XCTUnwrap(store.createClass(name: "Biología", colorHex: 0x34D399))
        let doc = store.workspaceURL.appendingPathComponent("Célula.txt")
        try String(repeating: "La mitocondria produce la mayor parte del ATP de la célula.\n", count: 900).write(to: doc, atomically: true, encoding: .utf8)
        store.addFilesToClass([doc], classId: cls.id)
        try await help.wait("indexed") { store.classes.first { $0.id == cls.id }?.materials.count == 1 }
        let full = try XCTUnwrap(store.classes.first { $0.id == cls.id })

        func shot<V: View>(_ name: String, _ view: V, _ w: CGFloat, _ h: CGFloat, _ look: NSAppearance.Name = .aqua) async throws {
            let size = NSSize(width: w, height: h)
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.appearance = NSAppearance(named: look)
            window.contentView = NSHostingView(rootView: view)
            window.setContentSize(size)
            window.orderFrontRegardless()
            try await Task.sleep(nanoseconds: 700_000_000)
            let v = try XCTUnwrap(window.contentView?.superview)
            let image = try XCTUnwrap(v.bitmapImageRepForCachingDisplay(in: v.bounds))
            v.cacheDisplay(in: v.bounds, to: image)
            try image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/new-\(name).png"))
            window.orderOut(nil)
            window.contentView = nil
        }
        store.sidebarSection = .chat
        try await shot("empty", ContentView(store: store), 1120, 760)
        try await shot("narrow", ContentView(store: store), 680, 620, .darkAqua)
        d.set(true, forKey: WindowLayout.sidebarHiddenKey)
        try await shot("hidden", ContentView(store: store), 1000, 700)
        d.set(false, forKey: WindowLayout.sidebarHiddenKey)
        store.study.update(full) { s in
            s.cards = (0..<5).map { StudyCard(question: "¿Qué produce la mitocondria? (\($0))", answer: "La mayor parte del ATP \($0)", wrong: ["El ADN", "Las proteínas", "El agua"], file: "Célula.txt", page: 0, quote: "La mitocondria produce la mayor parte del ATP", due: Date()) }
            s.plan = StudyPlanner.make(materials: full.materials, exam: Date().addingTimeInterval(86_400 * 6), minutesPerDay: 45)
        }
        store.sidebarSection = .classes
        store.selectedClassId = cls.id
        try await shot("class", ContentView(store: store), 1120, 760)
        try await shot("class-dark", ContentView(store: store), 1120, 760, .darkAqua)
        try await shot("cards", CardReviewSheet(study: store.study, cls: full, showsAnswer: true), 560, 460)
        try await shot("quiz", QuizSheet(study: store.study, cls: full), 560, 460, .darkAqua)
        try await shot("plan", StudyPlanSheet(study: store.study, cls: full), 560, 460)
        store.schedule.tasks = [ScheduledTask(prompt: "Resume qué cambió en el proyecto", folder: store.workspaceURL.path, hour: 9, minute: 0, days: .weekdays)]
        store.memory.user = "Prefiere respuestas cortas."
        for page in ["general", "memory", "schedule", "engine", "imageGen"] {
            store.requestedSettingsCategory = page
            try await shot("set-\(page)", SettingsWindow(store: store), 880, 640, page == "memory" ? .darkAqua : .aqua)
        }
        store.schedule.tasks = []
        store.sidebarSection = .chat
        store.messages = [UIMessage(role: .user, text: "Guárdalo como skill")]
        store.tutorMode = true
        store.activeClassId = cls.id
        store.pendingApproval = PendingApprovalItem(id: "1", callId: "1", toolName: "propose_skill", argumentsJSON: ToolEngine.jsonString(["name": "informe-semanal", "description": "Resume la semana", "instructions": "1. Lee el registro.\n2. Resume."]))
        store.isRunning = true
        try await shot("approval", ContentView(store: store), 1120, 760)
        store.pendingApproval = PendingApprovalItem(id: "2", callId: "2", toolName: "run_command", argumentsJSON: "{\"command\":\"swift test\"}")
        try await shot("approval-dark", ContentView(store: store), 1120, 760, .darkAqua)
        store.isRunning = false
        store.pendingApproval = nil
        try await shot("checks", ChecksSheet(store: store), 480, 360)
        store.deleteClass(full)
        store.deletions.undo(try XCTUnwrap(store.deletions.latest))
        store.deleteClass(full)
        try await shot("undo", ContentView(store: store), 1120, 760)
    }
}
