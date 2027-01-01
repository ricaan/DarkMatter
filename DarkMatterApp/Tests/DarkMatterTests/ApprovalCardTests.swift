import SwiftUI
import XCTest
@testable import DarkMatter

final class ApprovalCardTests: XCTestCase {
    private func request(_ tool: String, _ args: [String: Any]) -> ApprovalRequest {
        ApprovalRequest(tool: tool, argumentsJSON: ToolEngine.jsonString(args))
    }

    private let photo: [String: Any] = ["edit": true, "path": "IMG_9616_con_perrito.png",
                                        "prompt": "Add a cute small dog sitting next to the woman, near her legs. Keep the woman and everything else unchanged."]

    func testItShowsWordsInsteadOfJSON() {
        let edit = request("generate_image", photo)
        XCTAssertEqual(edit.details.map(\.value), [photo["prompt"] as? String, photo["path"] as? String])
        XCTAssertNotNil(edit.note)
        XCTAssertNil(request("generate_image", ["prompt": "un gato"]).note, "A new image may be made by a cloud service")
        let command = request("run_command", ["command": "swift test", "timeout": 60])
        XCTAssertEqual(command.details.map(\.value), ["swift test", "60"])
        XCTAssertEqual(command.details.map(\.isCode), [true, false])
    }

    /// Nothing may be approved without being seen.
    func testEveryArgumentIsShown() {
        let long = String(repeating: "line\n", count: 400)
        XCTAssertEqual(request("write_file", ["path": "a.txt", "content": long, "overwrite": true]).details.map(\.value).prefix(2), ["a.txt", long])
        XCTAssertEqual(request("write_file", ["path": "a.txt", "content": "x", "overwrite": true]).details.count, 3)
        XCTAssertEqual(request("new_tool", ["b": 1, "a": ["x"]]).details.map(\.label), ["a", "b"])
        XCTAssertEqual(ApprovalRequest(tool: "run_command", argumentsJSON: "{broken").details.map(\.value), ["{broken"])
    }

    /// Set DM_RENDER_DIR to look at the cards and the image settings.
    @MainActor func testRenderCards() async throws {
        guard let dir = ProcessInfo.processInfo.environment["DM_RENDER_DIR"] else { throw XCTSkip("Set DM_RENDER_DIR") }
        let store = AgentStore()
        defer { store.engine.shutdown() }
        func card(_ tool: String, _ args: [String: Any]) -> some View {
            ApprovalCardView(item: PendingApprovalItem(id: tool, callId: tool, toolName: tool, argumentsJSON: ToolEngine.jsonString(args)), resolve: { _ in })
        }
        let cards = VStack(spacing: 18) {
            card("generate_image", photo)
            card("run_command", ["command": "swift build && swift test --filter ApprovalCardTests"])
            card("edit_file", ["path": "Sources/App.swift", "target": "let size = 10", "replacement": "let size = 12"])
        }
        .frame(width: 760).padding(24).background(DMTheme.canvas)
        let settings = ImageGenSettingsView(store: store).frame(width: 640).padding(24).frame(height: 700, alignment: .top).background(DMTheme.canvas)
        for look in [NSAppearance.Name.darkAqua, .aqua] {
            for (name, view) in [("permiso", AnyView(cards)), ("ajustes", AnyView(settings))] {
                let content = NSHostingView(rootView: view)
                let size = content.fittingSize
                let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.appearance = NSAppearance(named: look)
                window.contentView = content
                window.orderFrontRegardless()
                try await Task.sleep(nanoseconds: 500_000_000)
                let image = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: content.bounds))
                content.cacheDisplay(in: content.bounds, to: image)
                try image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(name)-\(look == .aqua ? "light" : "dark").png"))
                window.orderOut(nil)
                window.contentView = nil
            }
        }
    }
}
