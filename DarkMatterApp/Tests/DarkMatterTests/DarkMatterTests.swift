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

    func testTerminateProcessTreeKillsParentAndChild() throws {
        let childPIDFile = FileManager.default.temporaryDirectory.appendingPathComponent("dm_child_\(UUID().uuidString).pid")
        defer { try? FileManager.default.removeItem(at: childPIDFile) }

        let parent = Process()
        parent.executableURL = URL(fileURLWithPath: "/bin/zsh")
        parent.arguments = ["-c", "sleep 60 & echo $! > '\(childPIDFile.path)'; wait"]
        try parent.run()
        let parentPID = parent.processIdentifier

        var childPID: pid_t = 0
        let deadline = Date().addingTimeInterval(2.0)
        while Date() < deadline {
            if let text = try? String(contentsOf: childPIDFile, encoding: .utf8),
               let parsed = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)) {
                childPID = parsed
                break
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        XCTAssertGreaterThan(childPID, 1)
        XCTAssertTrue(EngineManager.isPIDAlive(parentPID))
        XCTAssertTrue(EngineManager.isPIDAlive(childPID))

        EngineManager.terminateProcessTree(rootPID: parentPID, graceSeconds: 1.5)
        Thread.sleep(forTimeInterval: 0.1)

        XCTAssertFalse(EngineManager.isPIDAlive(parentPID), "Parent process should be terminated")
        XCTAssertFalse(EngineManager.isPIDAlive(childPID), "Child process should be terminated")
    }

    @MainActor
    func testFreefallActionParsingAndCleanShutdown() {
        let raw = #"Sure! {"type":"click","element_index":2,"message":"Clicking Save"}"#
        let action = FreefallController.parseAction(from: raw)
        XCTAssertNotNil(action)
        XCTAssertEqual(action?.type, "click")
        XCTAssertEqual(action?.elementIndex, 2)

        let elements = [
            FreefallUIElement(index: 2, role: "Button", title: "Save", x: 100, y: 200, w: 80, h: 40)
        ]
        let pt = FreefallController.resolvePoint(for: action!, elements: elements)
        XCTAssertEqual(pt, CGPoint(x: 140, y: 220))

        // Ensure <think> blocks with braces do not corrupt JSON action parsing
        let withThink = #"<think>Considering {"draft": true}</think>{"type":"point","element_index":2,"message":"Look here"}"#
        let parsed2 = FreefallController.parseAction(from: withThink)
        XCTAssertEqual(parsed2?.type, "point")
        XCTAssertEqual(parsed2?.elementIndex, 2)

        // Lazy startup: nothing running, clean shutdown is idempotent
        let ff = FreefallController()
        XCTAssertFalse(ff.isRunning)
        XCTAssertFalse(ff.isListening)
        ff.shutdownAll()
        XCTAssertFalse(ff.isRunning)
        XCTAssertFalse(ff.isListening)
    }

    func testSidebarModelsCodableRoundTrip() throws {
        let run = PerformanceRunRecord(
            timestamp: Date(timeIntervalSince1970: 1_700_000_000),
            model: "unsloth/Inkling-2-Mini-GGUF:UD-Q2_K_XL",
            tokPerSec: 29.6,
            ttftMs: 1477,
            tokens: 120,
            reasoningEffort: "low",
            elapsedSecs: 5,
            cacheHitRate: 0.94
        )
        let rData = try JSONEncoder().encode(run)
        let rDecoded = try JSONDecoder().decode(PerformanceRunRecord.self, from: rData)
        XCTAssertEqual(rDecoded, run)

        let doc = DocumentHistoryItem(
            title: "Resumen.pdf",
            path: "/tmp/Resumen.pdf",
            relativePath: "Resumen.pdf",
            workspaceName: "anderssplash",
            kind: "pdf",
            sizeBytes: 4096,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let dData = try JSONEncoder().encode(doc)
        let dDecoded = try JSONDecoder().decode(DocumentHistoryItem.self, from: dData)
        XCTAssertEqual(dDecoded, doc)
    }

    func testClassExtractionAndSearchTools() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("dm_class_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        // Test PPTX XML slide stripping
        let xml = #"<p:sld><a:p><a:t>Mitosis</a:t><a:t> &amp; Meiosis</a:t></a:p><a:p><a:t>Cell division basics</a:t></a:p></p:sld>"#
        let clean = ClassTextExtractor.stripXML(xml, breakOn: ["</a:p>"])
        XCTAssertTrue(clean.contains("Mitosis & Meiosis"))
        XCTAssertTrue(clean.contains("Cell division basics"))

        // Test search & read tool against indexed class file
        let idxURL = tmp.appendingPathComponent("bio.pptx.txt")
        let indexed = "[Slide 1]\nIntroduction to Cells\n\n[Slide 2]\nMitochondria produce ATP energy."
        try indexed.write(to: idxURL, atomically: true, encoding: .utf8)

        let cls = ClassFolder(
            id: "bio1",
            name: "Biology 101",
            code: "BIO-101",
            colorHex: 0x34D399,
            folderPath: tmp.path,
            materials: [
                ClassMaterial(
                    filename: "bio.pptx",
                    storedPath: idxURL.path,
                    indexPath: idxURL.path,
                    kind: "pptx",
                    sizeBytes: 2048,
                    unitCount: 2,
                    charCount: indexed.count,
                    addedAt: Date()
                )
            ],
            createdAt: Date()
        )
        let searchRes = ClassToolRunner.searchMaterials(cls, args: ["query": "ATP"])
        XCTAssertTrue(searchRes.ok)
        XCTAssertTrue(searchRes.contentJSON.contains("Slide 2"))
        XCTAssertTrue(searchRes.contentJSON.contains("Mitochondria"))

        let readRes = ClassToolRunner.readMaterial(cls, args: ["file": "bio.pptx", "start": 2])
        XCTAssertTrue(readRes.ok)
        XCTAssertTrue(readRes.contentJSON.contains("Mitochondria produce ATP"))
    }

    func testSplashUpdaterVersionComparisonAndSHA() {
        XCTAssertTrue(SplashUpdateManager.isVersionNewer("1.10.0", than: "1.9.3"))
        XCTAssertTrue(SplashUpdateManager.isVersionNewer("v2.0.0", than: "1.9.3"))
        XCTAssertFalse(SplashUpdateManager.isVersionNewer("1.9.3", than: "1.9.3"))
        XCTAssertFalse(SplashUpdateManager.isVersionNewer("1.8.9", than: "1.9.3"))

        let dmg = SplashUpdateManager.pickDMGAsset(from: [
            ["name": "Splash.dmg", "browser_download_url": "https://example.com/Splash.dmg"],
            ["name": "Splash-1.9.3.dmg", "browser_download_url": "https://example.com/Splash-1.9.3.dmg"],
            ["name": "SHA256SUMS", "browser_download_url": "https://example.com/SHA256SUMS"]
        ])
        XCTAssertEqual(dmg?["name"] as? String, "Splash-1.9.3.dmg")

        let shaText = "2ab622e0f868f5448858da09a81e4aa99f0a49c8cfb112a114ad3d86fedfe3af  Splash-1.9.3.dmg\n"
        XCTAssertEqual(
            SplashUpdateManager.extractExpectedSHA256(for: "Splash-1.9.3.dmg", from: shaText),
            "2ab622e0f868f5448858da09a81e4aa99f0a49c8cfb112a114ad3d86fedfe3af"
        )
    }

    func testPreferredDefaultModelPrefersQwen4() {
        let shared = [
            SharedModelInfo(id: "unsloth/Inkling-2-Mini-GGUF:UD-Q2_K_XL", source: "Splash Ready", path: "/a", sizeBytes: 1, sizeHuman: "18G", ready: true, supportsNVFP4: false, supportsPLE: false),
            SharedModelInfo(id: "mlx-community/Qwen3-4B-4bit", source: "HF Cache", path: "/b", sizeBytes: 1, sizeHuman: "40B", ready: false, supportsNVFP4: false, supportsPLE: false),
            SharedModelInfo(id: "unsloth/Qwen4-35B-A3B-GGUF:UD-Q2_K_XL", source: "Splash Ready", path: "/c", sizeBytes: 1, sizeHuman: "53G", ready: true, supportsNVFP4: true, supportsPLE: true)
        ]
        XCTAssertEqual(
            AgentStore.preferredDefaultModel(shared: shared, live: []),
            "unsloth/Qwen4-35B-A3B-GGUF:UD-Q2_K_XL"
        )
        let live = [LiveModelInfo(id: "unsloth/Inkling-2-Mini-GGUF:UD-Q2_K_XL", maxModelLen: 49152, vision: false)]
        XCTAssertEqual(
            AgentStore.preferredDefaultModel(shared: shared, live: live),
            "unsloth/Inkling-2-Mini-GGUF:UD-Q2_K_XL"
        )
    }
}
