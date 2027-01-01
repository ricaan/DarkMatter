import Combine
import SwiftUI
import XCTest
@testable import DarkMatter

/// An engine that answers the two status requests with whatever the test sets.
private final class FakeStatus: URLProtocol {
    static let host = "status.invalid"
    nonisolated(unsafe) static var online = true
    nonisolated(unsafe) static var pressure = "nominal"

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == host }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard Self.online else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
            return
        }
        let body = request.url!.path.hasSuffix("/models")
            ? #"{"data":[{"id":"m","max_model_len":32768}]}"#
            : #"{"memory_pressure":"\#(Self.pressure)","cache":{"token_hit_rate":0.5}}"#
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

final class IdleWorkTests: XCTestCase {
    @MainActor func testTheSameStatusDoesNotRedrawTheWindow() async {
        URLProtocol.registerClass(FakeStatus.self)
        defer { URLProtocol.unregisterClass(FakeStatus.self) }
        FakeStatus.online = true
        FakeStatus.pressure = "nominal"
        let engine = EngineManager()
        engine.shutdown()
        // The check made on creation goes to another address; let it end.
        try? await Task.sleep(nanoseconds: 300_000_000)
        engine.splashURL = "http://\(FakeStatus.host)"
        await engine.probe()
        XCTAssertTrue(engine.isConnected)
        XCTAssertEqual(engine.liveModels.map(\.id), ["m"])
        XCTAssertEqual(engine.cacheHitRate, 0.5)

        var changes = 0
        let watch = engine.objectWillChange.sink { changes += 1 }
        defer { watch.cancel() }
        for _ in 0..<3 { await engine.probe() }
        XCTAssertEqual(changes, 0, "Nothing changed")

        FakeStatus.pressure = "warning"
        await engine.probe()
        XCTAssertEqual(engine.memoryPressure, "warning")
        XCTAssertEqual(changes, 1, "Only what changed")

        FakeStatus.online = false
        await engine.probe()
        XCTAssertFalse(engine.isConnected)
        XCTAssertTrue(engine.liveModels.isEmpty)
        XCTAssertEqual(changes, 3)
        await engine.probe()
        XCTAssertEqual(changes, 3, "Still off")
    }

    /// The clock must move while the answer is being written, and show the final time after.
    @MainActor func testTheClockRunsOnlyDuringTheAnswer() async throws {
        final class Box: ObservableObject { @Published var msg = UIMessage(role: .assistant, text: "Hola") }
        struct Host: View {
            @ObservedObject var box: Box
            var body: some View { CompactActivityView(msg: $box.msg).padding().frame(width: 360, height: 60) }
        }
        let box = Box()
        box.msg.isStreaming = true
        box.msg.startedAt = Date()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 60), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Host(box: box))
        window.orderFrontRegardless()
        defer { window.orderOut(nil); window.contentView = nil }
        func picture(after ms: UInt64) async throws -> Data? {
            try await Task.sleep(nanoseconds: ms * 1_000_000)
            let view = try XCTUnwrap(window.contentView)
            let image = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: image)
            return image.tiffRepresentation
        }
        let first = try await picture(after: 500)
        let later = try await picture(after: 2_200)
        XCTAssertNotEqual(first, later, "It counts while writing")
        box.msg.isStreaming = false
        box.msg.elapsedSeconds = 47
        let done = try await picture(after: 400)
        XCTAssertNotEqual(later, done, "It shows the final time")
        let still = try await picture(after: 1_500)
        XCTAssertEqual(done, still)
    }

    /// Every chat starts with the same text, so the engine reads it once and not again for each new chat or project.
    @MainActor func testNewChatsReuseWhatTheEngineRead() async throws {
        let help = PauseTests()
        let engine = try ScriptedEngine([.init(text: "Uno."), .init(text: "Dos.")])
        var sent: [[String]] = []
        for name in ["Uno", "Dos"] {
            let folder = try help.folder().appendingPathComponent(name)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try "Escribe siempre \(name)".write(to: folder.appendingPathComponent("AGENTS.md"), atomically: true, encoding: .utf8)
            let store = help.store(engine, workspace: folder)
            defer { store.engine.shutdown() }
            store.sendPrompt("Hola")
            try await help.wait(name) { engine.requests.count == sent.count + 1 && !store.coordinator.anyRunning }
            sent.append(engine.requests.last!.map { $0["content"] as? String ?? "" })
        }
        XCTAssertEqual(sent[0][0], sent[1][0], "The same in two projects")
        for (i, name) in ["Uno", "Dos"].enumerated() {
            XCTAssertTrue(sent[i][1].contains("/\(name)"), "The model still knows the folder")
            XCTAssertTrue(sent[i][1].contains("Escribe siempre \(name)"), "and the project's instructions")
            XCTAssertEqual(sent[i].last, "Hola")
        }
    }

    func testTheModelLoadsFromTheThirdLetterUnlessItMayBeAPicture() {
        for text in ["Hol", "Hola", "Explica qué es", "What is"] { XCTAssertTrue(AgentStore.surelyNeedsModel(text, images: true), text) }
        for text in ["", "Ho", "Haz", "Crea una", "Draw a cat", "Hazme una imagen de la playa de Cancún"] { XCTAssertFalse(AgentStore.surelyNeedsModel(text, images: true), text) }
        XCTAssertTrue(AgentStore.surelyNeedsModel("Create a function that adds two numbers", images: true))
        XCTAssertTrue(AgentStore.surelyNeedsModel("Crea", images: false))
    }

    @MainActor func testAnInstalledModelOpensWithoutTheNetwork() {
        XCTAssertTrue(EngineManager.buildServeArgs(modelId: "a/b", offline: true).contains("--offline"))
        XCTAssertFalse(EngineManager.buildServeArgs(modelId: "a/b").contains("--offline"))
    }

    /// Swift changes the order of a dictionary in each process, so this compares with text written here.
    @MainActor func testTheRequestIsWrittenInTheSameOrderEveryTimeTheAppOpens() throws {
        let body = try XCTUnwrap(AgentStore.requestBody(["tools": [["type": "function", "function": ["name": "a", "description": "b"]]], "model": "m", "messages": [["role": "user", "content": "c"]]]))
        XCTAssertEqual(String(decoding: body, as: UTF8.self), #"{"messages":[{"content":"c","role":"user"}],"model":"m","tools":[{"function":{"description":"b","name":"a"},"type":"function"}]}"#)
    }
}
