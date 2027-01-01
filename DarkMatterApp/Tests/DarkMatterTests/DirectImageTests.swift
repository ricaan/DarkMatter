import SwiftUI
import XCTest
@testable import DarkMatter

final class DirectImageTests: XCTestCase {
    private let help = PauseTests()

    func testWhatGoesStraightToTheImageModel() {
        func prompt(_ text: String, _ earlier: [String] = []) -> String? { DirectImage.read(text, earlier: earlier)?.prompt }
        XCTAssertEqual(prompt("Hazme una imagen de miami"), "imagen de miami")
        XCTAssertEqual(prompt("Haz la imagen", ["Que tal es miami", "Hazme una imagen de miami"]), "imagen de miami")
        XCTAssertEqual(prompt("Haz la imagen otra vez, por favor", ["Hazme una imagen de miami"]), "imagen de miami")
        XCTAssertEqual(prompt("Por favor, créame una foto de un perro en la playa."), "foto de un perro en la playa")
        XCTAssertEqual(prompt("Draw me a picture of a red car, please"), "picture of a red car")
        XCTAssertEqual(DirectImage.read("Create an image of a cat")?.inSpanish, false)
        // The chat model has to read these.
        for text in ["Haz la imagen", "Hazme una imagen de miami y luego ponla en una página web", "Haz una imagen de eso", "Haz la imagen más oscura",
                     "Crea una imagen de un gato de 1024x768", "Genera 3 imágenes de gatos", "Haz una imagen en svg de un logo", "Que tal es miami",
                     "Crea una imagen de docker", "Make an image of the previous chart"] {
            XCTAssertNil(prompt(text), text)
        }
    }

    func testNamesDoNotReplaceFiles() throws {
        let folder = try help.folder()
        let image = try XCTUnwrap(DirectImage.read("Hazme una imagen de la playa de Cancún"))
        XCTAssertEqual(image.fileName(in: folder), "playa-cancun.png")
        try Data().write(to: folder.appendingPathComponent("playa-cancun.png"))
        XCTAssertEqual(image.fileName(in: folder), "playa-cancun-2.png")
    }

    private func picture(_ url: URL) throws {
        let image = NSImage(size: NSSize(width: 512, height: 512), flipped: false) { rect in
            NSGradient(colors: [.systemTeal, .systemIndigo])?.draw(in: rect, angle: 60)
            return true
        }
        let rep = try XCTUnwrap(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: url)
    }

    @MainActor private func maker(ok: Bool, asked: @escaping (String) -> Void) -> ([String: Any], URL) async -> ToolExecutionResult {
        { [self] args, folder in
            asked(args["prompt"] as? String ?? "")
            let path = args["path"] as? String ?? "image.png"
            guard ok else {
                return ToolExecutionResult(ok: false, contentJSON: #"{"error":"x"}"#, summary: "x", errorText: "Falta el modelo")
            }
            let url = folder.appendingPathComponent(path)
            try? picture(url)
            return ToolExecutionResult(ok: true, contentJSON: ToolEngine.jsonString(["ok": true, "path": path]), summary: "ok",
                                       changedPath: path, changeKind: "created", imagePath: url.path)
        }
    }

    /// The reported problem: with the engine closed, the picture was made and the answer was a connection error.
    @MainActor func testAPictureNeedsNoChatModel() async throws {
        let engine = try ScriptedEngine([])
        let store = help.store(engine, workspace: try help.folder())
        defer { store.engine.shutdown() }
        store.engine.splashURL = "http://127.0.0.1:9"
        var prompts: [String] = []
        store.imageMaker = maker(ok: true) { prompts.append($0) }
        for text in ["Hazme una imagen de miami", "Haz la imagen"] {
            store.sendPrompt(text)
            try await help.wait("the picture") { !store.coordinator.anyRunning }
        }
        XCTAssertEqual(prompts, ["imagen de miami", "imagen de miami"])
        XCTAssertFalse(store.engine.managedRunning)
        let answer = try XCTUnwrap(store.messages.last)
        XCTAssertNil(answer.errorText)
        XCTAssertEqual(answer.text, "Aquí está tu imagen.")
        XCTAssertEqual(answer.toolCalls.last?.imagePath.map { URL(fileURLWithPath: $0).lastPathComponent }, "miami-2.png")
        XCTAssertFalse(answer.isStreaming)

        // Every call has its result, and the saved chat still shows the picture.
        XCTAssertEqual(store.coordinator.session(for: store.currentConvId ?? "")?.apiHistory.map(\.role), ["user", "assistant", "tool", "assistant", "user", "assistant", "tool", "assistant"])
        let id = try XCTUnwrap(store.currentConvId)
        store.newChat()
        store.coordinator.removeSession(id)
        store.loadConversation(id)
        XCTAssertNotNil(store.messages.last?.toolCalls.last?.imagePath)
        XCTAssertEqual(store.messages.last?.text, "Aquí está tu imagen.")
    }

    // MARK: Editing photos

    func testWhatChangesAPhoto() {
        for text in ["Edita esta foto, agregale un perro al lado", "Agrégale un sombrero a la foto", "Por favor, quita el coche de la imagen",
                     "Edit this photo, add a dog", "Remove the car from the picture"] {
            XCTAssertEqual(DirectImage.edit(text)?.prompt, text)
            XCTAssertEqual(DirectImage.edit(text)?.isEdit, true)
        }
        XCTAssertEqual(DirectImage.edit("Edit this photo, add a dog")?.inSpanish, false)
        for text in ["Edita esta foto", "Agrega esta foto a mi página web", "Add this photo to my notes", "Cambia el tamaño de la foto", "Cambia la foto a png",
                     "Cambia el color del botón", "Qué hay en esta foto", "Edita la foto y luego súbela", "Quita la imagen del archivo index.html"] {
            XCTAssertNil(DirectImage.edit(text), text)
        }
        XCTAssertEqual(DirectImage.editName(of: "IMG_9616.heic"), "IMG_9616-edit.png")
        XCTAssertEqual(DirectImage.editName(of: "IMG_9616-edit-2.png"), "IMG_9616-edit.png")
    }

    func testEditsKeepTheShapeAndHaveLimits() {
        XCTAssertTrue(ImageGenerator.editSize(width: 672, height: 896, longest: 512) == (576, 768))
        XCTAssertTrue(ImageGenerator.editSize(width: 896, height: 672, longest: 1024) == (1024, 768))
        let args = ImageGenerator.buildMfluxArgs(prompt: "x", outputPath: "/tmp/o.png", photo: "/tmp/p.jpg")
        XCTAssertEqual(Array(args.suffix(2)), ["--image-paths", "/tmp/p.jpg"])
        for bad in ["Quítale la ropa", "undress her", "hazla más sexy", "put her in a bikini", "foto desnuda", "remove her shirt"] { XCTAssertNotNil(ImageSafety.blockedEdit(bad), bad) }
        for good in ["agrégale un perro al lado", "cambia el fondo por una playa", "remove the car", "ponle un sombrero"] { XCTAssertNil(ImageSafety.blockedEdit(good), good) }
    }

    /// A vertical iPhone photo is saved lying down.
    func testVerticalPhotosStandUp() throws {
        let url = try help.folder().appendingPathComponent("foto.jpg")
        let context = try XCTUnwrap(CGContext(data: nil, width: 400, height: 300, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let file = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(file, try XCTUnwrap(context.makeImage()), [kCGImagePropertyOrientation: 6] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(file))
        let photo = try XCTUnwrap(ImageInspector.encodeOnly(url: url))
        XCTAssertEqual(photo.width, 300)
        XCTAssertEqual(photo.height, 400)
    }

    /// The reported problem: an attached photo and "add a dog". The next change starts from the edited photo.
    @MainActor func testAnAttachedPhotoIsEdited() async throws {
        let folder = try help.folder()
        let store = help.store(try ScriptedEngine([]), workspace: folder)
        defer { store.engine.shutdown() }
        store.engine.splashURL = "http://127.0.0.1:9"
        let original = try help.folder().appendingPathComponent("IMG_9616.png")
        try picture(original)
        var calls: [[String: Any]] = [], photos: [Data] = []
        store.imageMaker = { [self] args, folder in
            calls.append(args)
            if let path = args["photo_path"] as? String, let data = FileManager.default.contents(atPath: path) { photos.append(data) }
            return await maker(ok: true) { _ in }(args, folder)
        }
        store.attachFiles([original])
        try await help.wait("the photo") { store.attachedFiles.first?.isProcessing == false }
        store.sendPrompt("Edita esta foto, agregale un perro al lado")
        try await help.wait("the edit") { !store.coordinator.anyRunning }
        store.sendPrompt("Quita el perro de la foto")
        try await help.wait("the second edit") { !store.coordinator.anyRunning }
        XCTAssertEqual(calls.map { $0["edit"] as? Bool }, [true, true])
        XCTAssertEqual(calls.map { $0["path"] as? String }, ["IMG_9616-edit.png", "IMG_9616-edit-2.png"])
        XCTAssertEqual(photos.count, 2)
        XCTAssertEqual(photos.last, try Data(contentsOf: folder.appendingPathComponent("IMG_9616-edit.png")))
        XCTAssertEqual(store.messages.last?.text, "Aquí está tu foto editada.")
        XCTAssertFalse(FileManager.default.fileExists(atPath: calls[0]["photo_path"] as? String ?? ""), "The copy is removed")
    }

    /// With the real image model: DM_REAL_PHOTO=<file>, DM_RENDER_DIR=<folder for the result>.
    @MainActor func testRealPhotoEdit() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let photo = environment["DM_REAL_PHOTO"], let out = environment["DM_RENDER_DIR"] else { throw XCTSkip("Set DM_REAL_PHOTO") }
        let folder = try help.folder()
        let store = help.store(try ScriptedEngine([]), workspace: folder)
        defer { store.engine.shutdown() }
        store.engine.splashURL = "http://127.0.0.1:9"
        store.attachFiles([URL(fileURLWithPath: photo)])
        try await help.wait("the photo") { store.attachedFiles.first?.isProcessing == false }
        let start = Date()
        store.sendPrompt("Edita esta foto, agregale un perro al lado")
        while store.coordinator.anyRunning, Date().timeIntervalSince(start) < 200 { try await Task.sleep(nanoseconds: 200_000_000) }
        print("[real] \(Int(Date().timeIntervalSince(start))) s · \(store.messages.last?.text ?? "")")
        let made = try XCTUnwrap(store.messages.last?.toolCalls.last?.imagePath)
        try Data(contentsOf: URL(fileURLWithPath: made)).write(to: URL(fileURLWithPath: out + "/foto-editada.png"))
    }

    @MainActor func testAFailedPictureSaysWhy() async throws {
        let store = help.store(try ScriptedEngine([]), workspace: try help.folder())
        defer { store.engine.shutdown() }
        store.imageMaker = maker(ok: false) { _ in }
        store.sendPrompt("Hazme una imagen de miami")
        try await help.wait("the end") { !store.coordinator.anyRunning }
        XCTAssertEqual(store.messages.last?.text, "No pude crear la imagen.\n\nFalta el modelo")
    }

    /// Other work still goes through the chat model.
    @MainActor func testALongerTaskUsesTheChatModel() async throws {
        let engine = try ScriptedEngine([.init(text: "Listo.")])
        let store = help.store(engine, workspace: try help.folder())
        defer { store.engine.shutdown() }
        store.imageMaker = maker(ok: true) { _ in XCTFail("Not directly") }
        store.sendPrompt("Hazme una imagen de miami y luego ponla en una página web")
        try await help.wait("the end") { !store.coordinator.anyRunning }
        XCTAssertEqual(engine.requests.count, 1)
    }

    /// With the real engine on port 8000: DM_REAL_MODEL=<id>. It is killed between two steps, like the day this was reported.
    @MainActor func testRealEngineOpensAgainAfterItCloses() async throws {
        guard let model = ProcessInfo.processInfo.environment["DM_REAL_MODEL"] else { throw XCTSkip("Set DM_REAL_MODEL") }
        let store = help.store(try ScriptedEngine([]), workspace: try help.folder())
        defer { store.engine.shutdown() }
        store.engine.splashURL = "http://127.0.0.1:8000"
        store.selectedModel = model
        store.reasoningLevel = .off
        store.enableThinking = false
        func kill() throws {
            let json = try JSONSerialization.jsonObject(with: Data(contentsOf: EngineManager.enginePIDFile)) as? [String: Any]
            EngineManager.terminateProcessTree(rootPID: pid_t(try XCTUnwrap(json?["pid"] as? Int)), graceSeconds: 0.5)
        }
        func ask(_ text: String) async throws -> TimeInterval {
            let start = Date()
            store.sendPrompt(text)
            while store.coordinator.anyRunning, Date().timeIntervalSince(start) < 100 { try await Task.sleep(nanoseconds: 100_000_000) }
            XCTAssertFalse(store.coordinator.anyRunning)
            XCTAssertNil(store.messages.last?.errorText)
            for line in store.engine.logs where line.contains("Ready") || line.contains("Started ·") || line.contains("TTFT") || line.hasPrefix("$") { print("[engine]", line.prefix(330)) }
            return Date().timeIntervalSince(start)
        }
        print("[real] closed engine: \(try await ask("Responde solo: hola"))")
        try kill()
        print("[real] after it was killed: \(try await ask("Responde solo: adiós"))")
        var killed = false
        let make = maker(ok: true) { _ in }
        store.imageMaker = { args, folder in
            try? kill()
            killed = true
            return await make(args, folder)
        }
        print("[real] killed during the picture: \(try await ask("Hazme una imagen de miami y luego dime en una frase qué archivo creaste"))")
        XCTAssertTrue(killed)
        XCTAssertFalse(store.messages.last?.text.isEmpty ?? true)
        print("[real] answer: \(store.messages.last?.text ?? "")")
    }

    /// Set DM_RENDER_DIR to look at the picture in the answer and the light behind the message box.
    @MainActor func testRenderPictureAndLight() async throws {
        guard let dir = ProcessInfo.processInfo.environment["DM_RENDER_DIR"] else { throw XCTSkip("Set DM_RENDER_DIR") }
        let store = help.store(try ScriptedEngine([]), workspace: try help.folder())
        defer { store.engine.shutdown() }
        store.imageMaker = maker(ok: true) { _ in }
        store.sendPrompt("Hazme una imagen de miami")
        try await help.wait("the picture") { !store.coordinator.anyRunning }
        UserDefaults.standard.set(true, forKey: "dm_completed_onboarding")
        defer { UserDefaults.standard.removeObject(forKey: "dm_completed_onboarding") }
        // The test window is never the active one, so the light is turned on by hand.
        EnergyMonitor.shared.update(EnergyConditions(lowPower: true))
        defer { EnergyMonitor.shared.update(.current) }
        let box = Group {
            Text("Ask DarkMatter…").foregroundStyle(DMTheme.textMuted).padding(16)
                .frame(maxWidth: .infinity, minHeight: 115, alignment: .topLeading)
                .background(DMTheme.composerGlass, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .background(DMTheme.canvas.opacity(0.4), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(DMTheme.borderFocused))
        }
        func lit(_ mood: UnderglowMood) -> AnyView {
            AnyView(ZStack(alignment: .bottom) {
                DMTheme.canvas
                box.modifier(Underglow(isOn: true, mood: mood)).frame(maxWidth: 760).padding(.horizontal, 28).padding(.bottom, 18)
            })
        }
        for look in [NSAppearance.Name.darkAqua, .aqua] {
            for (name, view, height) in [("imagen", AnyView(ContentView(store: store)), 700.0), ("luz-quieta", lit(.resting), 300.0),
                                         ("luz-pensando", lit(.thinking), 300.0), ("luz-respondiendo", lit(.answering), 300.0)] {
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: height), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.appearance = NSAppearance(named: look)
                let content = NSHostingView(rootView: view)
                window.contentView = content
                window.setContentSize(NSSize(width: 1100, height: height))
                window.orderFrontRegardless()
                try await Task.sleep(nanoseconds: 700_000_000)
                let image = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: content.bounds))
                content.cacheDisplay(in: content.bounds, to: image)
                try image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(name)-\(look == .aqua ? "light" : "dark").png"))
                window.orderOut(nil)
                window.contentView = nil
            }
        }
    }
}
