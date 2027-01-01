import SwiftUI
import XCTest
@testable import DarkMatter

final class AuditFixTests: XCTestCase {
    private let loose = """
    ## Próximos pasos

    Falta el milestone 2.

    ## ¿Cómo seguimos?

    Siguiente paso:

    (x) Corregir los tests
    ( ) Revisar el código fuente

    **También:**
    [x] Ejecutar los pasos pendientes
    """

    private func options(_ text: String) -> [OptionsBlock] {
        MarkdownBlockView.parse(text).compactMap { if case .options(let b) = $0 { return b } else { return nil } }
    }

    func testChoicesWithoutAFenceStillMakeACard() throws {
        let block = try XCTUnwrap(options(loose).first)
        XCTAssertEqual(block.title, "¿Cómo seguimos?")
        XCTAssertEqual(block.groups.map(\.title), ["Siguiente paso", "También"])
        XCTAssertEqual(block.groups.map(\.multiple), [false, true])
        XCTAssertEqual(block.reply, "Siguiente paso: Corregir los tests\nTambién: Ejecutar los pasos pendientes")
        XCTAssertEqual(MarkdownBlockView.parse(loose).count, 3, "The text before stays")
        XCTAssertEqual(options(loose + "\n\nElige una.").count, 1)
        XCTAssertFalse(AutoContinue.removingOptions(loose).contains("(x)"))
        XCTAssertTrue(AutoContinue.removingOptions(loose).contains("milestone 2"))
    }

    func testOrdinaryTextIsNotACard() {
        for text in ["- [x] Leer\n- [ ] Probar", "## Hecho\n- [x] Leer\n- [ ] Probar", "Resumen:\n- uno\n- dos", "```swift\n(x) => x\n( ) b\n```", "(a) uno\n(b) dos", "(x) => x\n(x) => y"] {
            XCTAssertTrue(options(text).isEmpty, text)
            XCTAssertEqual(AutoContinue.removingOptions(text), text)
        }
    }

    // MARK: Cloud

    @MainActor func testNothingLeavesWithoutPermission() {
        let defaults = UserDefaults(suiteName: "consent-test")!
        defaults.removePersistentDomain(forName: "consent-test")
        let consent = CloudConsent(defaults: defaults)
        var answers: [Bool] = []
        consent.resolve(consent.request("Gemini", .chat) { answers.append($0) }, false)
        XCTAssertFalse(consent.isAllowed("Gemini", .chat))
        consent.resolve(consent.request("Gemini", .chat) { answers.append($0) }, true)
        XCTAssertEqual(answers, [false, true])
        XCTAssertTrue(CloudConsent(defaults: defaults).isAllowed("Gemini", .hybridChat))
        XCTAssertFalse(consent.isAllowed("Gemini", .image))
        XCTAssertFalse(consent.isAllowed("Claude", .chat))
        consent.withdraw()
        XCTAssertFalse(CloudConsent(defaults: defaults).isAllowed("Gemini", .chat))
    }

    @MainActor func testCancelReturnsTheMessage() {
        let defaults = UserDefaults.standard
        defaults.set(ChatProviderMode.geminiDirect.rawValue, forKey: ChatProviderMode.defaultsKey)
        GeminiCloudClient.saveAPIKey("fake")
        defer { defaults.set(ChatProviderMode.local.rawValue, forKey: ChatProviderMode.defaultsKey); GeminiCloudClient.deleteAPIKey() }
        let store = AgentStore()
        store.cloudConsent.withdraw()
        store.sendPrompt("Hola")
        XCTAssertTrue(store.messages.isEmpty)
        XCTAssertFalse(store.isRunning)
        store.cloudConsent.resolve(store.cloudConsent.current!.id, false)
        XCTAssertEqual(store.returnedDraft, "Hola")
        XCTAssertTrue(store.messages.isEmpty)
    }

    @MainActor func testStoppingATaskAnswersNo() async {
        let consent = CloudConsent(defaults: UserDefaults(suiteName: "consent-stop")!)
        let task = Task { await consent.ask("OpenAI", .image) }
        while consent.current == nil { await Task.yield() }
        task.cancel()
        let answer = await task.value
        XCTAssertFalse(answer)
        XCTAssertNil(consent.current)
    }

    func testOldKeyMovesAndTheCopyGoes() {
        let defaults = UserDefaults(suiteName: "key-test")!
        let store = SecureKeyStore(account: "test", inMemory: true)
        defaults.set(" abc ", forKey: GeminiCloudClient.oldDefaultsKey)
        GeminiCloudClient.moveOldKey(from: defaults, to: store)
        XCTAssertEqual(store.load(), "abc")
        XCTAssertNil(defaults.string(forKey: GeminiCloudClient.oldDefaultsKey))
    }

    // MARK: Images

    func testImageLimits() {
        for bad in ["a nude woman on a beach", "mujer desnuda", "Niña sexy", "sexualized child", "NSFW anime"] { XCTAssertNotNil(ImageSafety.blocked(bad), bad) }
        for good in ["nude lipstick on a table", "a child playing football", "a naked mole rat", "un niño con su perro", "perfume sexy en una botella", "Essex castle"] { XCTAssertNil(ImageSafety.blocked(good), good) }
        XCTAssertEqual(ImageSafety.reportURL?.scheme, "mailto")
    }

    func testABlockedImageCreatesNothing() async {
        let folder = FileManager.default.temporaryDirectory
        let res = await ImageGenerator.generate(args: ["prompt": "hentai"], workspace: folder, splashURL: "http://127.0.0.1:1")
        XCTAssertFalse(res.ok)
        XCTAssertTrue(res.contentJSON.contains("do_not_retry"))
    }

    // MARK: CPU and memory

    func testPollingSlowsDown() {
        XCTAssertEqual(EngineManager.pollInterval(engineOn: true, appActive: true), 3.5)
        XCTAssertEqual(EngineManager.pollInterval(engineOn: false, appActive: true), 10)
        XCTAssertEqual(EngineManager.pollInterval(engineOn: false, appActive: false), 30)
        XCTAssertEqual(EngineManager.pollInterval(engineOn: true, appActive: true, saving: true), 7)
    }

    /// Requests made together share one reading, and waiting for any of them gives the finished list.
    @MainActor func testTheModelListIsReadAwayFromTheWindow() async {
        let engine = EngineManager()
        defer { engine.shutdown() }
        await engine.refreshSharedModels().value
        XCTAssertGreaterThan(engine.diskFreeGiB, 0)
        let read = engine.sharedModels
        engine.sharedModels = []
        let first = engine.refreshSharedModels()
        XCTAssertEqual(engine.refreshSharedModels(), first)
        XCTAssertTrue(engine.sharedModels.isEmpty, "Nothing is read on the spot")
        await first.value
        XCTAssertEqual(engine.sharedModels, read)
        engine.sharedModels = []
        engine.loadSharedModelsNow()
        XCTAssertEqual(engine.sharedModels, read)
    }

    @MainActor func testIdleReleaseIsPassedOnlyWhenChanged() {
        XCTAssertFalse(EngineManager.buildServeArgs(modelId: "a/b").contains("--idle-release"))
        let args = EngineManager.buildServeArgs(modelId: "a/b", idleReleaseMinutes: 2)
        XCTAssertEqual(args.firstIndex(of: "--idle-release").map { args[$0 + 1] }, "2m")
        XCTAssertFalse(EngineManager.buildServeArgs(modelId: "a/b", idleReleaseMinutes: 7).contains("--idle-release"))
    }

    func testMemoryHelpForEveryModel() {
        XCTAssertTrue(MemoryWatch.shouldOfferRelease(model: "google/gemma", running: true, neverAsk: false, snoozedUntil: .distantPast))
        XCTAssertFalse(MemoryWatch.shouldOfferRelease(model: "google/gemma", running: true, neverAsk: true, snoozedUntil: .distantPast))
        XCTAssertTrue(SaveMemoryTip.applies(model: "x/Qwen4-35B", running: true, memoryGB: 16))
        XCTAssertFalse(SaveMemoryTip.applies(model: "x/Qwen4-35B", running: true, memoryGB: 32))
        XCTAssertFalse(SaveMemoryTip.applies(model: "x/other", running: true, memoryGB: 16))
    }

    func testHashInParts() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("abc".utf8).write(to: url)
        XCTAssertEqual(try SplashUpdateManager.sha256Hex(of: url), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        let big = Data(repeating: 7, count: 9 * 1024 * 1024)
        try big.write(to: url)
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/shasum"); p.arguments = ["-a", "256", url.path]; p.standardOutput = out
        try p.run()
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        XCTAssertEqual(try SplashUpdateManager.sha256Hex(of: url), String(text.prefix(64)))
    }

    private func job(_ id: String, _ text: String, _ file: URL) -> ConversationWriter.Job {
        .init(record: ConversationRecord(chainId: nil, id: id, title: text, updatedAt: Date(), workspacePath: "/", messages: [SavedMessage(role: "user", content: text, timestamp: Date())], paused: nil, tutor: nil),
              file: file, transcript: nil)
    }

    func testTheLastSaveWins() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        func title() throws -> String {
            let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
            return try d.decode(ConversationRecord.self, from: Data(contentsOf: file)).title
        }
        let writer = ConversationWriter()
        for i in 0..<50 { writer.later(job("a", "\(i)", file)) {} }
        writer.now(job("a", "final", file))
        writer.flush()
        XCTAssertEqual(try title(), "final")
        writer.later(job("a", "last", file)) {}
        writer.flush()
        XCTAssertEqual(try title(), "last")
        try FileManager.default.removeItem(at: file)
        writer.later(job("a", "deleted", file)) {}
        writer.discard("a")
        try? FileManager.default.removeItem(at: file)
        writer.flush()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    /// With a real engine and model: DM_REAL_MODEL=<id>. Another copy of DarkMatter must not be running.
    @MainActor func testRealEngineStopsAndStartsWithoutFreezing() async throws {
        guard let model = ProcessInfo.processInfo.environment["DM_REAL_MODEL"] else { throw XCTSkip("Set DM_REAL_MODEL") }
        let engine = EngineManager()
        func connected() async throws {
            let limit = Date().addingTimeInterval(60)
            while !engine.isConnected {
                guard Date() < limit, engine.managedRunning else { return XCTFail("Not connected: \(engine.logs.suffix(5))") }
                try await Task.sleep(nanoseconds: 200_000_000)
                await engine.probe()
            }
        }
        engine.startEngine(modelId: model, preset: .m4Chat, port: 8017, contextOverride: "8K")
        try await connected()
        let released = await engine.releaseMemory()
        XCTAssertTrue(released)
        let before = Date()
        engine.stopEngine()
        engine.startEngine(modelId: model, preset: .m4Chat, port: 8017, contextOverride: "8K")
        let blocked = Date().timeIntervalSince(before)
        print("[real] main thread busy for \(Int(blocked * 1000)) ms")
        XCTAssertLessThan(blocked, 0.2)
        XCTAssertTrue(engine.managedRunning)
        try await Task.sleep(nanoseconds: 300_000_000)
        try await connected()
        XCTAssertTrue(engine.managedRunning, "The end of the old process must not mark the new one as stopped")
        engine.shutdownSync()
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof"); p.arguments = ["-tiTCP:8017", "-sTCP:LISTEN"]; p.standardOutput = Pipe()
        try p.run(); p.waitUntilExit()
        XCTAssertNotEqual(p.terminationStatus, 0, "Nothing is left on the port")
    }

    /// Searches and cloud messages must not stay on disk after the chat is deleted.
    func testNothingSentStaysInTheSystemCache() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let cache = URLCache(memoryCapacity: 1 << 20, diskCapacity: 50 << 20, directory: folder)
        func visit(_ word: String) {
            var request = URLRequest(url: URL(string: "https://example.com/?q=\(word)")!)
            request.httpBody = Data("body-\(word)".utf8)
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Cache-Control": "max-age=9999"])!
            cache.storeCachedResponse(CachedURLResponse(response: response, data: Data("answer-\(word)".utf8)), for: request)
            RunLoop.main.run(until: Date().addingTimeInterval(1))
        }
        func onDisk(_ word: String) -> Bool {
            let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
            return files.contains { (try? Data(contentsOf: $0))?.range(of: Data(word.utf8)) != nil }
        }
        visit("earlierword")
        XCTAssertTrue(onDisk("earlierword"), "The system does keep a copy by default")
        let cookies = HTTPCookieStorage.sharedCookieStorage(forGroupContainerIdentifier: "darkmatter-test-\(UUID().uuidString)")
        PrivateNetwork.keepNothingOnDisk(cache: cache, cookies: cookies)
        RunLoop.main.run(until: Date().addingTimeInterval(1))
        visit("laterword")
        XCTAssertFalse(onDisk("laterword"))
        XCTAssertFalse(onDisk("earlierword"))
    }

    /// The system empties its database but leaves large answers as loose files.
    func testLooseFilesOfTheSystemCacheAreErased() throws {
        let library = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: library) }
        let app = library.appendingPathComponent("Caches/app.test"), web = library.appendingPathComponent("HTTPStorages/app.test")
        for file in [app.appendingPathComponent("fsCachedData/A1"), app.appendingPathComponent("Cache.db-wal"), app.appendingPathComponent("com.apple.e5rt.e5bundlecache/model"),
                     web.appendingPathComponent("httpstorages.sqlite-wal"), library.appendingPathComponent("Caches/other/Cache.db")] {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("search".utf8).write(to: file)
        }
        PrivateNetwork.eraseFiles(of: "app.test", library: library)
        let left = (FileManager.default.enumerator(atPath: library.path)?.allObjects as? [String] ?? []).filter { !$0.hasSuffix("app.test") }
        XCTAssertFalse(left.contains { $0.contains("fsCachedData") || $0.contains("app.test/Cache.db") || $0.contains("httpstorages") }, "\(left)")
        XCTAssertTrue(left.contains("Caches/app.test/com.apple.e5rt.e5bundlecache/model"), "Compiled models are not private and stay")
        XCTAssertTrue(left.contains("Caches/other/Cache.db"), "Other apps are not touched")
    }

    // MARK: Renders

    @MainActor func testRenderFixes() async throws {
        guard let dir = ProcessInfo.processInfo.environment["DM_RENDER_DIR"] else { throw XCTSkip("DM_RENDER_DIR not set") }
        let d = UserDefaults.standard
        d.set(true, forKey: "dm_completed_onboarding")
        d.set("es", forKey: L10n.languageKey)
        defer { for k in ["dm_completed_onboarding", L10n.languageKey] { d.removeObject(forKey: k) } }
        func png(_ view: NSView, _ name: String) throws {
            let image = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: image)
            try image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/fix-\(name).png"))
        }
        func open<V: View>(_ view: V, _ size: NSSize, dark: Bool) -> NSWindow {
            let w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            w.contentView = NSHostingView(rootView: view)
            w.setContentSize(size)
            w.orderFrontRegardless()
            return w
        }
        func wait(_ ms: UInt64) async throws { try await Task.sleep(nanoseconds: ms * 1_000_000) }
        for dark in [true, false] {
            let look = dark ? "dark" : "light"
            let store = AgentStore()
            store.selectedModel = "mlx-community/Qwen4-35B-A3B"
            store.projects = [ProjectRecord(id: "p", name: "GBA", path: "/work/GBA", createdAt: Date())]
            store.startKind = .chat
            let w = open(ContentView(store: store), NSSize(width: 1180, height: 760), dark: dark)
            try await wait(600)
            store.conversations = [ConversationSummary(id: "u", title: "Emulador", updatedAt: Date(), workspacePath: "/work/GBA", messageCount: 2, isPaused: false,
                                                       plan: [PlanStep(title: "Leer", status: "done"), PlanStep(title: "Corregir los tests", status: "pending")])]
            try await wait(500)
            try png(w.contentView!, "chat-\(look)")
            store.startKind = .work
            for frame in 1...4 {
                try await wait(45)
                try png(w.contentView!, "switch\(frame)-\(look)")
            }
            try await wait(700)
            try png(w.contentView!, "work-\(look)")
            store.engine.managedRunning = true
            store.engine.activeManagedModel = "mlx-community/Qwen4-35B-A3B"
            store.cloudConsent.request("Gemini", .hybridChat) { _ in }
            try await wait(900)
            try png(w.contentView!, "tip-\(look)")
            if let sheet = w.attachedSheet?.contentView { try png(sheet, "notice-\(look)") } else { XCTFail("No notice") }
            store.engine.managedRunning = false
            store.cloudConsent.resolve(store.cloudConsent.current!.id, false)
            try await wait(300)
            w.orderOut(nil); w.contentView = nil

            let answer = open(MarkdownBlockView(text: loose).environment(\.sendFollowUp, { _ in }).padding(24).frame(width: 760, alignment: .topLeading).background(DMTheme.canvas), NSSize(width: 760, height: 460), dark: dark)
            try await wait(400)
            try png(answer.contentView!, "options-\(look)")
            answer.orderOut(nil); answer.contentView = nil

            let picture = FileManager.default.temporaryDirectory.appendingPathComponent("gato.png")
            let art = NSImage(size: NSSize(width: 400, height: 300), flipped: false) { NSGradient(colors: [.systemTeal, .systemIndigo])!.draw(in: $0, angle: 60); return true }
            try NSBitmapImageRep(data: art.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: picture)
            var call = ToolCallItem(id: "g", name: "generate_image", argumentsJSON: "{}")
            call.ok = true; call.summary = "gato.png"; call.imagePath = picture.path; call.expanded = true
            store.messages = [UIMessage(role: .user, text: "Dibuja un gato"), { var m = UIMessage(role: .assistant, text: "Aquí está."); m.toolCalls = [call]; m.activityExpanded = true; return m }()]
            let img = open(ContentView(store: store), NSSize(width: 1180, height: 760), dark: dark)
            try await wait(700)
            try png(img.contentView!, "image-\(look)")
            img.orderOut(nil); img.contentView = nil

            for page in ["engine", "general"] {
                store.requestedSettingsCategory = page
                let s = open(SettingsWindow(store: store), NSSize(width: 880, height: 1500), dark: dark)
                try await wait(600)
                func scrolls(_ v: NSView) -> [NSScrollView] { (v as? NSScrollView).map { [$0] } ?? v.subviews.flatMap(scrolls) }
                let scroll = try XCTUnwrap(scrolls(s.contentView!).max { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) })
                let end = scroll.documentView!.frame.height - scroll.contentView.bounds.height
                for (i, y) in (page == "engine" ? [520, 1000] : [end]).enumerated() {
                    scroll.contentView.scroll(to: NSPoint(x: 0, y: min(y, end)))
                    scroll.reflectScrolledClipView(scroll.contentView)
                    try await wait(250)
                    try png(s.contentView!, "\(page)\(i)-\(look)")
                }
                s.orderOut(nil); s.contentView = nil
            }
        }
    }
}
