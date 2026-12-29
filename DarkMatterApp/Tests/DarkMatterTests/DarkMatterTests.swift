import XCTest
@testable import DarkMatter

final class DarkMatterTests: XCTestCase {
    func testWorkspaceConfinementBlocksEscape() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        XCTAssertThrowsError(try ToolEngine.resolveWorkspaceURL(workspace: tmp, rawPath: "../escape.txt"))
        XCTAssertThrowsError(try ToolEngine.resolveWorkspaceURL(workspace: tmp, rawPath: "/etc/passwd"))
        let ok = try ToolEngine.resolveWorkspaceURL(workspace: tmp, rawPath: "nested/file.txt")
        XCTAssertTrue(ok.path.hasPrefix(tmp.resolvingSymlinksInPath().path))
    }

    func testFileToolsAndUnifiedDiff() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let wr = await ToolEngine.execute(name: "write_file", args: ["path": "src/main.swift", "content": "let x = 1\nlet y = 2\n"], workspace: tmp)
        XCTAssertTrue(wr.ok)
        XCTAssertEqual(wr.changeKind, "created")
        XCTAssertTrue(wr.diff?.contains("+let x = 1") ?? false)

        let ed = await ToolEngine.execute(name: "edit_file", args: ["path": "src/main.swift", "target": "let x = 1", "replacement": "let x = 42"], workspace: tmp)
        XCTAssertTrue(ed.ok)
        XCTAssertTrue(ed.diff?.contains("-let x = 1") ?? false)
        XCTAssertTrue(ed.diff?.contains("+let x = 42") ?? false)

        let sr = await ToolEngine.execute(name: "search_files", args: ["query": "42"], workspace: tmp)
        XCTAssertTrue(sr.ok)
        XCTAssertTrue(sr.contentJSON.contains("src/main.swift"))

        let cmd = await ToolEngine.execute(name: "run_command", args: ["command": "echo dm_ok"], workspace: tmp)
        XCTAssertTrue(cmd.ok)
        XCTAssertTrue(cmd.stdout?.contains("dm_ok") ?? false)
    }

    func testHTMLAndDDGParsingAndSSRFGuard() {
        let cleaned = ToolEngine.stripHTML("<html><head><title>T</title></head><body><script>bad()</script><p>Hello <b>DarkMatter</b></p></body></html>")
        XCTAssertTrue(cleaned.contains("Hello DarkMatter"))
        XCTAssertFalse(cleaned.contains("bad()"))

        let html = #"<a class="result__a" href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fexample.com%2Fdm">DarkMatter Docs</a><a class="result__snippet">Fast local engine.</a>"#
        let parsed = ToolEngine.parseDuckDuckGoHTML(html, limit: 3)
        XCTAssertEqual(parsed.count, 1)
        XCTAssertEqual(parsed[0].url, "https://example.com/dm")

        XCTAssertTrue(ToolEngine.isDisallowedHost("127.0.0.1"))
        XCTAssertTrue(ToolEngine.isDisallowedHost("localhost"))
        XCTAssertTrue(ToolEngine.isDisallowedHost("192.168.1.5"))
        XCTAssertFalse(ToolEngine.isDisallowedHost("github.com"))
    }

    @MainActor
    func testM4PresetFlagsAndSharedDirs() {
        let q4 = EngineManager.buildServeArgs(modelId: "unsloth/Qwen4-35B-A3B-GGUF:UD-Q2_K_XL", preset: .m4Chat)
        XCTAssertTrue(q4.contains("--max-cache-disk"))
        XCTAssertTrue(q4.contains("nvfp4"))
        XCTAssertTrue(q4.contains("64M"))
        XCTAssertFalse(q4.contains("--reasoning-effort"))

        let fast = EngineManager.buildServeArgs(modelId: "unsloth/Qwen4-35B-A3B-GGUF:UD-Q2_K_XL", preset: .m4Fast)
        XCTAssertTrue(fast.contains("--reasoning-effort"))

        let ink = EngineManager.buildServeArgs(modelId: "unsloth/Inkling-2-Mini-GGUF:UD-Q2_K_XL", preset: .m4Quiet)
        XCTAssertTrue(ink.contains("--gpu-share"))
        XCTAssertFalse(ink.contains("nvfp4"))

        XCTAssertTrue(EngineManager.sharedModelsDir.path.contains("Library/Application Support/Splash/models"))
        XCTAssertTrue(EngineManager.hfCacheDir.path.contains(".cache/huggingface/hub"))
    }

    func testCreatePDFProducesValidPDF() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let res = await ToolEngine.execute(
            name: "create_pdf",
            args: [
                "path": "test-doc.pdf",
                "title": "DarkMatter PDF Test",
                "subtitle": "Native 1-call PDF generation",
                "content": "# Summary\n\n- Fast\n- Clean\n- Local\n\nGenerated with **DarkMatter**."
            ],
            workspace: tmp
        )
        XCTAssertTrue(res.ok, res.errorText ?? "create_pdf failed")
        XCTAssertNotNil(res.pdfPath)
        let pdfURL = tmp.appendingPathComponent("test-doc.pdf")
        let data = try Data(contentsOf: pdfURL)
        XCTAssertGreaterThan(data.count, 500)
        XCTAssertEqual(String(decoding: data.prefix(5), as: UTF8.self), "%PDF-")
    }
}
