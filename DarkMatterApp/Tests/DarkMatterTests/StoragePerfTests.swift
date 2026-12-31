import XCTest
@testable import DarkMatter

final class StoragePerfTests: XCTestCase {
    func testStateLivesInTemporaryFolderDuringTests() {
        XCTAssertTrue(AgentStore.isRunningTests)
        XCTAssertTrue(AgentStore.convsDir.path.hasPrefix(FileManager.default.temporaryDirectory.path))
    }

    @MainActor
    func testConversationListSeesChangesNewAndDeletedFiles() throws {
        let store = AgentStore()
        let msg = SavedMessage(role: "user", content: "hi")
        let a = "cache-a-\(UUID().uuidString)", b = "cache-b-\(UUID().uuidString)"
        store.saveConversationSnapshot(id: a, title: "one", workspacePath: "/x", messages: [msg])
        store.saveConversationSnapshot(id: b, title: "two", workspacePath: "/x", messages: [msg])
        XCTAssertEqual(store.conversations.first { $0.id == a }?.title, "one")
        store.saveConversationSnapshot(id: a, title: "uno", workspacePath: "/x", messages: [msg, msg])
        XCTAssertEqual(store.conversations.first { $0.id == a }?.title, "uno")
        XCTAssertEqual(store.conversations.first { $0.id == a }?.messageCount, 2)
        try FileManager.default.removeItem(at: AgentStore.convsDir.appendingPathComponent("\(b).json"))
        store.refreshConversations()
        XCTAssertNil(store.conversations.first { $0.id == b })
        store.deleteConversation(a)
        XCTAssertNil(store.conversations.first { $0.id == a })
    }

    func testFileTreeOrderPathsAndLinks() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("tree-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root.appendingPathComponent("zdir/inner/deep/deeper"), withIntermediateDirectories: true)
        for f in ["b.txt", "A.txt", "zdir/c.txt", "zdir/inner/d.txt"] {
            try Data("x".utf8).write(to: root.appendingPathComponent(f))
        }
        try fm.createSymbolicLink(at: root.appendingPathComponent("link.txt"), withDestinationURL: root.appendingPathComponent("b.txt"))
        let tree = AgentStore.buildTree(at: root, root: root, depth: 1, maxDepth: 3)
        XCTAssertEqual(tree.map(\.name), ["zdir", "A.txt", "b.txt", "link.txt"])
        XCTAssertEqual(tree.last?.path, "b.txt")
        XCTAssertEqual(tree[0].children?.map(\.path), ["zdir/inner", "zdir/c.txt"])
        XCTAssertEqual(tree[0].children?[0].children?.map(\.path), ["zdir/inner/deep", "zdir/inner/d.txt"])
        XCTAssertEqual(tree[0].children?[0].children?[0].children?.count, 0)
    }

    func testMarkdownBlocks() {
        let blocks = MarkdownBlockView.parse("# T #\n\n***\n- a\n  - b\n2. c\n> q\n**bold** line\n\n| h | i |\n|---|---|\n| 1 | 2 |")
        XCTAssertEqual(blocks, [
            .heading(1, "T"), .divider, .bullet(0, "a"), .bullet(1, "b"), .numbered(0, "2", "c"),
            .quote("q"), .paragraph("**bold** line"), .table(["h", "i"], [["1", "2"]])
        ])
    }
}
