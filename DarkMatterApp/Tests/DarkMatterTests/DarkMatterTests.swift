import AppKit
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
        XCTAssertFalse(q4.contains("--language-only"))
        XCTAssertTrue(q4.contains("32K"))
        XCTAssertTrue(q4.contains("--max-image-pixels"))
        XCTAssertTrue(q4.contains("786432"))
        XCTAssertTrue(q4.contains("--max-cache-disk"))
        XCTAssertTrue(q4.contains("nvfp4"))
        XCTAssertTrue(q4.contains("64M"))
        XCTAssertFalse(q4.contains("--reasoning-effort"))

        let vis = EngineManager.buildServeArgs(modelId: "unsloth/Qwen4-35B-A3B-GGUF:UD-Q2_K_XL", preset: .m4Vision)
        XCTAssertFalse(vis.contains("--language-only"))
        XCTAssertTrue(vis.contains("32K"))
        XCTAssertTrue(vis.contains("1048576"))
        XCTAssertTrue(vis.contains("--max-cache-disk"))
        XCTAssertTrue(vis.contains("nvfp4"))

        let fast = EngineManager.buildServeArgs(modelId: "unsloth/Qwen4-35B-A3B-GGUF:UD-Q2_K_XL", preset: .m4Fast)
        XCTAssertTrue(fast.contains("--language-only"))
        XCTAssertTrue(fast.contains("24K"))
        XCTAssertTrue(fast.contains("--reasoning-effort"))

        let ink = EngineManager.buildServeArgs(modelId: "unsloth/Inkling-2-Mini-GGUF:UD-Q2_K_XL", preset: .m4Quiet)
        XCTAssertFalse(ink.contains("--language-only"))
        XCTAssertTrue(ink.contains("--gpu-share"))
        XCTAssertTrue(ink.contains("786432"))
        XCTAssertFalse(ink.contains("nvfp4"))

        XCTAssertTrue(EngineManager.sharedModelsDir.path.contains("Library/Application Support/Splash/models"))
        XCTAssertTrue(EngineManager.hfCacheDir.path.contains(".cache/huggingface/hub"))
        XCTAssertTrue(EngineManager.isNonLLMModelId("image-gen/flux2-klein-4b-q4"))
        XCTAssertTrue(EngineManager.isNonLLMModelId("Runpod/FLUX.2-klein-4B-mflux-4bit"))
        XCTAssertTrue(EngineManager.isNonLLMModelId("mflux-community/z-image-turbo-mflux-q4"))
        XCTAssertTrue(EngineManager.isNonLLMModelId("incoai/Qwen4-35B-A3B-DFlash2"))
        XCTAssertFalse(EngineManager.isNonLLMModelId("unsloth/Qwen4-35B-A3B-GGUF:UD-Q2_K_XL"))
        XCTAssertFalse(EngineManager.isNonLLMModelId("unsloth/Inkling-2-Mini-GGUF:UD-Q2_K_XL"))
    }

    @MainActor
    func testNormalizePlanStepsAdvancesSingleActiveStep() {
        // When all steps are pending, first becomes in_progress
        let allPending = [
            PlanStep(title: "Step 1", status: "pending"),
            PlanStep(title: "Step 2", status: "pending")
        ]
        let n1 = AgentStore.normalizePlanSteps(allPending)
        XCTAssertEqual(n1.map(\.status), ["in_progress", "pending"])

        // When step 1 is done and rest pending, step 2 becomes active in_progress
        let oneDone = [
            PlanStep(title: "Step 1", status: "done"),
            PlanStep(title: "Step 2", status: "pending"),
            PlanStep(title: "Step 3", status: "pending")
        ]
        let n2 = AgentStore.normalizePlanSteps(oneDone)
        XCTAssertEqual(n2.map(\.status), ["done", "in_progress", "pending"])

        // Only ONE step stays in_progress even if the model sends multiple
        let multiActive = [
            PlanStep(title: "Step 1", status: "done"),
            PlanStep(title: "Step 2", status: "in_progress"),
            PlanStep(title: "Step 3", status: "in_progress")
        ]
        let n3 = AgentStore.normalizePlanSteps(multiActive)
        XCTAssertEqual(n3.map(\.status), ["done", "in_progress", "pending"])

        // When all are done, none stays in_progress
        let allDone = [
            PlanStep(title: "Step 1", status: "done"),
            PlanStep(title: "Step 2", status: "done")
        ]
        let n4 = AgentStore.normalizePlanSteps(allDone)
        XCTAssertEqual(n4.map(\.status), ["done", "done"])

        // Stall watchdog alert thresholds
        XCTAssertNil(AgentStore.evaluateStallAlert(silentSeconds: 20))
        XCTAssertEqual(AgentStore.evaluateStallAlert(silentSeconds: 50)?.severity, .warning)
        XCTAssertEqual(AgentStore.evaluateStallAlert(silentSeconds: 95)?.severity, .critical)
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

    func testImageInspectorEncodesAndRunsOCR() throws {
        let img = NSImage(size: NSSize(width: 420, height: 120))
        img.lockFocus()
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: 420, height: 120).fill()
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.boldSystemFont(ofSize: 42),
            .foregroundColor: NSColor.black
        ]
        ("HELLO 123" as NSString).draw(at: NSPoint(x: 36, y: 36), withAttributes: attrs)
        img.unlockFocus()

        guard let tiff = img.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            XCTFail("Failed to synthesize test PNG")
            return
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("dm_ocr_\(UUID().uuidString).png")
        try png.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let result = ImageInspector.inspect(url: url)
        XCTAssertNotNil(result)
        XCTAssertTrue(result?.jpegDataURL?.hasPrefix("data:image/jpeg;base64,") ?? false)
        XCTAssertNotNil(result?.thumbnailData)
        XCTAssertTrue(result?.ocrText.uppercased().contains("HELLO") ?? false, "Expected OCR text, got: \(result?.ocrText ?? "")")
    }

    func testCreateSwiftProjectAndSkillManager() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("dm_swiftproj_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let res = await ToolEngine.execute(
            name: "create_swift_project",
            args: ["name": "DemoApp", "template": "macos_swiftui"],
            workspace: tmp
        )
        XCTAssertTrue(res.ok, res.errorText ?? "create_swift_project failed")
        XCTAssertTrue(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("DemoApp/Package.swift").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("DemoApp/Sources/DemoApp/DemoAppApp.swift").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("DemoApp/Sources/DemoApp/ContentView.swift").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("DemoApp/Tests/DemoAppTests/DemoAppTests.swift").path))

        let parsed = SkillManager.parseSkillMarkdown(
            "---\nname: logo-design\ndescription: Professional SVG brand marks\n---\n# Guide\nBuild crisp SVGs.",
            fallbackName: "fallback"
        )
        XCTAssertEqual(parsed.name, "logo-design")
        XCTAssertEqual(parsed.description, "Professional SVG brand marks")
        XCTAssertTrue(parsed.body.contains("Build crisp SVGs."))
    }

    @MainActor
    func testDynamicThinkingTiersAndContextCompaction() {
        // Verify monotonic scaling across tiers
        XCTAssertEqual(ReasoningLevel.off.thinkingBudget, 0)
        // Every tier must stay capped with generous headroom for tool calls & answers
        for tier in ReasoningLevel.allCases {
            XCTAssertNotNil(tier.thinkingBudget)
            XCTAssertLessThanOrEqual(tier.thinkingBudget ?? 0, tier.maxOutputTokens - 2048)
        }
        // Long numbered SwiftUI build spec should stay on .high (3K cap), not uncapped .xhigh
        let longSpec = "Crea una app SwiftUI.\n1. Core\n2. UI\n3. Tests\n4. Reporte\n" + String(repeating: "Detalle técnico de implementación. ", count: 35)
        XCTAssertEqual(AgentStore.recommendThinkingLevel(prompt: longSpec, hasImages: false, hasAttachments: false, hasActiveClass: false, historyCount: 0, recentToolCalls: 0, hasToolError: false).level, .high)
        XCTAssertLessThan(ReasoningLevel.minimal.maxOutputTokens, ReasoningLevel.xhigh.maxOutputTokens)
        XCTAssertLessThan(ReasoningLevel.low.serverContextTokens, ReasoningLevel.high.serverContextTokens)
        XCTAssertLessThan(ReasoningLevel.high.serverContextTokens, ReasoningLevel.xhigh.serverContextTokens)
        XCTAssertFalse(ReasoningLevel.low.preserveThinking)
        XCTAssertTrue(ReasoningLevel.high.preserveThinking)
        XCTAssertEqual(ReasoningLevel.fromStepIndex(-5), .off)
        XCTAssertEqual(ReasoningLevel.fromStepIndex(99), .xhigh)

        let args64 = EngineManager.buildServeArgs(
            modelId: "unsloth/Qwen4-35B-A3B-GGUF:UD-Q2_K_XL",
            preset: .m4Chat,
            contextOverride: ReasoningLevel.high.serverContextLabel
        )
        XCTAssertTrue(args64.contains("64K"))
        XCTAssertTrue(args64.contains("786432"))

        // Verify compaction strips old reasoning & bulky tool outputs while preserving system + goal + recent pair
        let bulky = String(repeating: "x", count: 4000)
        let messages: [[String: Any]] = [
            ["role": "system", "content": "sys"],
            ["role": "user", "content": "Build GlassCalc"],
            ["role": "assistant", "content": "working", "reasoning_content": bulky, "tool_calls": [["id": "1", "type": "function", "function": ["name": "read_file", "arguments": "{}"]]]],
            ["role": "tool", "tool_call_id": "1", "name": "read_file", "content": bulky],
            ["role": "assistant", "content": "step2", "reasoning_content": bulky, "tool_calls": [["id": "2", "type": "function", "function": ["name": "write_file", "arguments": "{}"]]]],
            ["role": "tool", "tool_call_id": "2", "name": "write_file", "content": bulky],
            ["role": "assistant", "content": "step3", "tool_calls": [["id": "3", "type": "function", "function": ["name": "swift_test", "arguments": "{}"]]]],
            ["role": "tool", "tool_call_id": "3", "name": "swift_test", "content": "recent ok"],
            ["role": "user", "content": "continue"]
        ]
        let before = AgentStore.estimateTokens(messages)
        let compacted = AgentStore.compactMessagesForContext(messages, targetTokens: 800, aggressive: true)
        let after = AgentStore.estimateTokens(compacted)
        XCTAssertLessThan(after, before)
        XCTAssertEqual(compacted.first?["role"] as? String, "system")
        XCTAssertEqual(compacted.last?["content"] as? String, "continue")

        // Verify adaptive Auto-Thinking escalation & post-turn cooldown
        XCTAssertEqual(AgentStore.recommendThinkingLevel(prompt: "Hola", hasImages: false, hasAttachments: false, hasActiveClass: false, historyCount: 0, recentToolCalls: 0, hasToolError: false).level, .off)
        XCTAssertEqual(AgentStore.recommendThinkingLevel(prompt: "Que hora es?", hasImages: false, hasAttachments: false, hasActiveClass: false, historyCount: 0, recentToolCalls: 0, hasToolError: false).level, .minimal)
        XCTAssertEqual(AgentStore.recommendThinkingLevel(prompt: "Dame calorias", hasImages: true, hasAttachments: false, hasActiveClass: false, historyCount: 0, recentToolCalls: 0, hasToolError: false).level, .low)
        XCTAssertEqual(AgentStore.recommendThinkingLevel(prompt: "Resume el PDF de la clase", hasImages: false, hasAttachments: true, hasActiveClass: false, historyCount: 0, recentToolCalls: 0, hasToolError: false).level, .medium)
        XCTAssertEqual(AgentStore.recommendThinkingLevel(prompt: "Crea una app SwiftUI nativa con Package.swift y tests", hasImages: false, hasAttachments: false, hasActiveClass: false, historyCount: 0, recentToolCalls: 0, hasToolError: false).level, .high)
        XCTAssertEqual(AgentStore.recommendThinkingLevel(prompt: "Haz un benchmark completo y arquitectura completa", hasImages: false, hasAttachments: false, hasActiveClass: false, historyCount: 0, recentToolCalls: 0, hasToolError: false).level, .xhigh)
        XCTAssertEqual(AgentStore.recommendThinkingLevel(prompt: "ok", hasImages: false, hasAttachments: false, hasActiveClass: false, historyCount: 0, recentToolCalls: 12, hasToolError: false).level, .high)
        XCTAssertEqual(AgentStore.recommendThinkingLevel(prompt: "ok", hasImages: false, hasAttachments: false, hasActiveClass: false, historyCount: 0, recentToolCalls: 2, hasToolError: true).level, .high)

        XCTAssertEqual(AgentStore.cooldownThinkingLevel(hadError: false, totalToolCalls: 0, hasOngoingContext: false).level, .minimal)
        XCTAssertEqual(AgentStore.cooldownThinkingLevel(hadError: false, totalToolCalls: 12, hasOngoingContext: true).level, .low)
        XCTAssertEqual(AgentStore.cooldownThinkingLevel(hadError: true, totalToolCalls: 5, hasOngoingContext: true).level, .medium)
    }

    func testLazyImageGeneratorAndIntentDetection() {
        XCTAssertTrue(AgentStore.promptRequestsImageGen("Genera una imagen de un gato astronauta"))
        XCTAssertTrue(AgentStore.promptRequestsImageGen("Draw a sunset photo over the ocean"))
        XCTAssertFalse(AgentStore.promptRequestsImageGen("Hola"))
        XCTAssertFalse(AgentStore.promptRequestsImageGen("De que es esta imagen?"))
        XCTAssertFalse(AgentStore.promptRequestsImageGen("Crea un logo SVG minimalista"))

        let leanSchemas = ToolEngine.toolSchemas(enableFiles: true, enableShell: true, enableWeb: true, mode: .auto, includeImageGen: false)
        let imgSchemas = ToolEngine.toolSchemas(enableFiles: true, enableShell: true, enableWeb: true, mode: .auto, includeImageGen: true)
        XCTAssertFalse(leanSchemas.contains { (($0["function"] as? [String: Any])?["name"] as? String) == "generate_image" })
        XCTAssertTrue(imgSchemas.contains { (($0["function"] as? [String: Any])?["name"] as? String) == "generate_image" })

        let args = ImageGenerator.buildMfluxArgs(prompt: "cyberpunk cat", outputPath: "/tmp/out.png", width: 515, height: 1400, steps: 20, model: "flux2-klein-4b", seed: 42)
        XCTAssertTrue(args.contains("--quantize"))
        XCTAssertTrue(args.contains("4"))
        XCTAssertTrue(args.contains("512"))
        XCTAssertTrue(args.contains("1024"))
        XCTAssertTrue(args.contains("8"))
        XCTAssertTrue(args.contains("--low-ram"))
        XCTAssertFalse(args.contains("--vae-tiling"))
        XCTAssertTrue(args.contains("--seed"))

        XCTAssertTrue(ImageGenerator.splashModelsImageDir.path.contains("Library/Application Support/Splash/models/image-gen"))

        // Verify cloud API response parsers (OpenAI b64_json + Gemini inlineData)
        let sample = Data("PNGDATA".utf8).base64EncodedString()
        let oaiJSON = Data(#"{"data":[{"b64_json":"\#(sample)"}]}"#.utf8)
        XCTAssertEqual(ImageGenerator.parseOpenAIImageData(from: oaiJSON), Data("PNGDATA".utf8))
        let gemJSON = Data(#"{"candidates":[{"content":{"parts":[{"inlineData":{"mimeType":"image/png","data":"\#(sample)"}}]}}]}"#.utf8)
        XCTAssertEqual(ImageGenerator.parseGeminiImageData(from: gemJSON), Data("PNGDATA".utf8))

        // Verify ImageGenConfig Codable round-trip
        var cfg = ImageGenConfig.default
        cfg.provider = .gemini
        cfg.localModel = .zImageTurbo
        cfg.defaultSize = 768
        let encoded = try! JSONEncoder().encode(cfg)
        let decoded = try! JSONDecoder().decode(ImageGenConfig.self, from: encoded)
        XCTAssertEqual(decoded, cfg)

        // Verify download progress parser (tqdm %, quantizing phase, plain lines)
        let p1 = DownloadManager.parseProgress(from: "Fetching 4 files:  50%|█████     | 2/4 [00:12<00:12, 6.00s/it]")
        XCTAssertEqual(p1.fraction ?? -1, 0.50, accuracy: 0.01)
        XCTAssertTrue(p1.label.contains("50%"))

        let p2 = DownloadManager.parseProgress(from: "Quantizing transformer weights...")
        XCTAssertNil(p2.fraction)
        XCTAssertTrue(p2.label.lowercased().contains("quantiz"))

        // Structured live byte telemetry (DM_PROG|done|total|pct|speed)
        let p3 = DownloadManager.parseProgress(from: "DM_PROG|1073741824|4617089843|0.2325|26214400")
        XCTAssertEqual(p3.downloadedBytes, 1073741824)
        XCTAssertEqual(p3.totalBytes, 4617089843)
        XCTAssertEqual(p3.fraction ?? -1, 0.2325, accuracy: 0.001)
        XCTAssertTrue(p3.label.contains("1.0 GiB"))
        XCTAssertTrue(p3.label.contains("/s"))

        // Harmless HF unauthenticated warning should be filtered out cleanly
        let p4 = DownloadManager.parseProgress(from: "Warning: You are sending unauthenticated requests to the HF Hub.")
        XCTAssertEqual(p4.label, "")

        // Verify Splash official suggested-models.tsv parsing & best-per-RAM selection
        let tsv = """
        # comment
        unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_M\tQwen4-35B-A3B\t24\t37\tNewest, 1M-token context
        unsloth/Qwen4-35B-A3B-GGUF:UD-Q2_K_XL\tQwen4-35B-A3B\t16\t29\tNewest, 1M-token context
        unsloth/Inkling-2-Mini-GGUF:UD-Q2_K_XL\tInkling-2-Mini\t16\t11\tAgentic all-rounder
        """
        let entries = SplashCatalog.parseTSV(tsv)
        XCTAssertEqual(entries.count, 3)
        let best16 = SplashCatalog.bestVariantPerModel(entries: entries, memoryGB: 16)
        XCTAssertEqual(best16.count, 2)
        XCTAssertEqual(best16.first?.modelId, "unsloth/Qwen4-35B-A3B-GGUF:UD-Q2_K_XL")
        let best32 = SplashCatalog.bestVariantPerModel(entries: entries, memoryGB: 32)
        XCTAssertEqual(best32.first?.modelId, "unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_M")

        // Verify live image generation step/progress parser ignores warnings & Fetching lines
        XCTAssertNil(ImageGenerator.parseGenerationProgress(from: "UserWarning: --vae-tiling and --vae-tile-size change only the encode..."))
        XCTAssertNil(ImageGenerator.parseGenerationProgress(from: "Fetching 12 files:  42%|████      | 5/12 [00:17<00:24, 4.29s/it]"))
        let s1 = ImageGenerator.parseGenerationProgress(from: "Generating: 2/4 [00:08<00:12]")
        XCTAssertNotNil(s1)
        XCTAssertGreaterThan(s1?.fraction ?? 0, 0.4)
        XCTAssertTrue(s1?.stage.contains("2 / 4") ?? false)
        XCTAssertEqual(s1?.etaSeconds, 12)
        let s2 = ImageGenerator.parseGenerationProgress(from: "Decoding image latents...")
        XCTAssertEqual(s2?.fraction ?? 0, 0.92, accuracy: 0.01)

        // Verify partial/incomplete directory is rejected by isModelDirectoryComplete
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("dm_img_check_\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        try? Data("hi".utf8).write(to: tmpDir.appendingPathComponent("0.safetensors.part"))
        XCTAssertFalse(ImageGenerator.isModelDirectoryComplete(tmpDir, expectedBytes: 1000))
        try? FileManager.default.removeItem(at: tmpDir)

        // Verify automatic cleanup deletes incomplete/stub folders while preserving complete, protected & dflash repos
        let sandbox = FileManager.default.temporaryDirectory.appendingPathComponent("dm_cleanup_\(UUID().uuidString)")
        let imgRoot = sandbox.appendingPathComponent("image-gen")
        let hfRoot = sandbox.appendingPathComponent("hf")
        let splashRoot = sandbox.appendingPathComponent("splash-models")
        let partialImg = imgRoot.appendingPathComponent("flux2-klein-4b-q4")
        let activeImg = imgRoot.appendingPathComponent("z-image-turbo-q4")
        let partialHF = hfRoot.appendingPathComponent("models--mflux-community--flux2-klein-4b-mflux-q4/blobs")
        let stubHF = hfRoot.appendingPathComponent("models--mlx-community--Qwen3-4B-4bit")
        let dflashHF = hfRoot.appendingPathComponent("models--incoai--Qwen4-35B-A3B-DFlash2/snapshots/abc")
        let protectedHF = hfRoot.appendingPathComponent("models--unsloth--Inkling-2-Mini-GGUF/snapshots/abc")
        let splashEntry = splashRoot.appendingPathComponent("unsloth/Inkling-2-Mini-GGUF:UD-Q2_K_XL")
        let fm = FileManager.default
        for d in [partialImg, activeImg, partialHF, stubHF, dflashHF, protectedHF, splashEntry] {
            try? fm.createDirectory(at: d, withIntermediateDirectories: true)
        }
        try? Data("partial".utf8).write(to: partialImg.appendingPathComponent("0.safetensors.part"))
        try? Data("active".utf8).write(to: activeImg.appendingPathComponent("0.safetensors.part"))
        try? Data("inc".utf8).write(to: partialHF.appendingPathComponent("blob.incomplete"))
        try? Data("ref".utf8).write(to: stubHF.appendingPathComponent("main"))
        try? Data("draft".utf8).write(to: dflashHF.appendingPathComponent("model.safetensors"))
        try? Data("gguf".utf8).write(to: protectedHF.appendingPathComponent("model.gguf"))

        _ = ImageGenerator.cleanupIncompleteModels(
            imageModelsDir: imgRoot,
            hfCacheDir: hfRoot,
            splashModelsDir: splashRoot,
            activeImageModelFolders: ["z-image-turbo-q4"],
            skipHFCache: false
        )
        XCTAssertFalse(fm.fileExists(atPath: partialImg.path))
        XCTAssertTrue(fm.fileExists(atPath: activeImg.path))
        // HF cleanup skipped when activeImageModelFolders is non-empty
        XCTAssertTrue(fm.fileExists(atPath: hfRoot.appendingPathComponent("models--mflux-community--flux2-klein-4b-mflux-q4").path))

        // Now run with no active downloads: partial & empty stub removed; protected & dflash kept
        _ = ImageGenerator.cleanupIncompleteModels(
            imageModelsDir: imgRoot,
            hfCacheDir: hfRoot,
            splashModelsDir: splashRoot,
            activeImageModelFolders: [],
            skipHFCache: false
        )
        XCTAssertFalse(fm.fileExists(atPath: hfRoot.appendingPathComponent("models--mflux-community--flux2-klein-4b-mflux-q4").path))
        XCTAssertFalse(fm.fileExists(atPath: stubHF.path))
        XCTAssertTrue(fm.fileExists(atPath: dflashHF.path))
        XCTAssertTrue(fm.fileExists(atPath: protectedHF.path))
        try? fm.removeItem(at: sandbox)
    }

    @MainActor
    func testChatGenerationCoordinatorBackgroundAndQueueIsolation() async {
        let coord = ChatGenerationCoordinator()
        let wsA = URL(fileURLWithPath: "/tmp/wsA")
        let wsB = URL(fileURLWithPath: "/tmp/wsB")

        coord.ensureSession(id: "A", title: "Chat A", workspaceURL: wsA)
        coord.ensureSession(id: "B", title: "Chat B", workspaceURL: wsB)

        // Acquire slot for A
        let gotA = await coord.acquireInferenceSlot(for: "A")
        XCTAssertTrue(gotA)
        XCTAssertTrue(coord.isActiveSlot("A"))

        // Prevent duplicate task while A is running
        let startedA = coord.beginTask(id: "A") {
            coord.updateSession("A") { s in
                s.messages.append(UIMessage(role: .assistant, text: "Partial A", isStreaming: true))
            }
            try? await Task.sleep(nanoseconds: 150_000_000)
            coord.updateSession("A") { s in
                s.messages[0].text = "Complete A"
                s.messages[0].isStreaming = false
            }
        }
        XCTAssertTrue(startedA)
        XCTAssertFalse(coord.beginTask(id: "A") {})

        // Queue B behind A — B must wait while A keeps running
        var bFinished = false
        let startedB = coord.beginTask(id: "B") {
            let gotB = await coord.acquireInferenceSlot(for: "B")
            if gotB {
                coord.updateSession("B") { s in
                    s.messages.append(UIMessage(role: .assistant, text: "Complete B", isStreaming: false))
                }
                bFinished = true
                coord.releaseInferenceSlot(for: "B")
            }
        }
        XCTAssertTrue(startedB)
        try? await Task.sleep(nanoseconds: 40_000_000)
        XCTAssertTrue(coord.isQueued("B"))
        XCTAssertTrue(coord.isRunning("A"))
        XCTAssertFalse(bFinished)

        // Wait for A to finish -> B should automatically promote and complete
        try? await Task.sleep(nanoseconds: 250_000_000)
        XCTAssertFalse(coord.isRunning("A"))
        XCTAssertEqual(coord.session(for: "A")?.messages.first?.text, "Complete A")
        XCTAssertTrue(bFinished)
        XCTAssertEqual(coord.session(for: "B")?.messages.first?.text, "Complete B")

        // Cancelling queued C must NOT cancel active A
        let gotA2 = await coord.acquireInferenceSlot(for: "A")
        XCTAssertTrue(gotA2)
        coord.ensureSession(id: "C", title: "Chat C", workspaceURL: wsA)
        _ = coord.beginTask(id: "A") { try? await Task.sleep(nanoseconds: 300_000_000) }
        _ = coord.beginTask(id: "C") {
            let ok = await coord.acquireInferenceSlot(for: "C")
            if ok { coord.releaseInferenceSlot(for: "C") }
        }
        try? await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertTrue(coord.isQueued("C"))
        let cWasActive = coord.cancel("C")
        XCTAssertFalse(cWasActive)
        XCTAssertFalse(coord.isRunning("C"))
        XCTAssertTrue(coord.isRunning("A"))
        XCTAssertTrue(coord.isActiveSlot("A"))
        coord.cancelAll()
    }

    @MainActor
    func testAgentStoreSwitchingConversationsPreservesRunningState() {
        let store = AgentStore()
        store.newChat(saveCurrent: false)
        let idA = "test-bg-A-\(UUID().uuidString.prefix(6))"
        let idB = "test-bg-B-\(UUID().uuidString.prefix(6))"
        store.coordinator.ensureSession(id: idA, title: "A", workspaceURL: store.workspaceURL)
        store.coordinator.ensureSession(id: idB, title: "B", workspaceURL: store.workspaceURL)
        store.coordinator.updateSession(idA) { s in
            s.messages = [UIMessage(role: .user, text: "Hi A"), UIMessage(role: .assistant, text: "Streaming A…", isStreaming: true)]
            s.apiHistory = [SavedMessage(role: "user", content: "Hi A")]
            s.isRunning = true
        }
        store.coordinator.updateSession(idB) { s in
            s.messages = [UIMessage(role: .user, text: "Hi B")]
            s.apiHistory = [SavedMessage(role: "user", content: "Hi B")]
            s.isRunning = false
        }
        store.loadConversation(idA)
        XCTAssertEqual(store.currentConvId, idA)
        XCTAssertTrue(store.isRunning)

        // Switching to B must NOT cancel A
        store.loadConversation(idB)
        XCTAssertEqual(store.currentConvId, idB)
        XCTAssertFalse(store.isRunning)
        XCTAssertTrue(store.coordinator.isRunning(idA))
        XCTAssertEqual(store.messages.first?.text, "Hi B")

        // Background chunk written to A must appear in A without polluting B
        store.coordinator.updateSession(idA) { s in
            s.messages[1].text = "Streaming A… updated"
        }
        XCTAssertEqual(store.messages.count, 1)
        store.loadConversation(idA)
        XCTAssertEqual(store.messages.last?.text, "Streaming A… updated")
        XCTAssertTrue(store.isRunning)

        // Cleanup without touching real conversations on disk
        store.coordinator.removeSession(idA)
        store.coordinator.removeSession(idB)
    }

    func testHybridUserBubbleExactColorAndContrast() {
        XCTAssertEqual(DMTheme.userBubbleLightHex, 0xEAF3FD)
        let nsColor = NSColor(DMTheme.userBubble)
        var lightRGB = (r: 0.0, g: 0.0, b: 0.0)
        if let aqua = NSAppearance(named: .aqua) {
            aqua.performAsCurrentDrawingAppearance {
                if let c = nsColor.usingColorSpace(.sRGB) {
                    lightRGB = (Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent))
                }
            }
        }
        XCTAssertEqual(lightRGB.r, 234.0 / 255.0, accuracy: 0.005)
        XCTAssertEqual(lightRGB.g, 243.0 / 255.0, accuracy: 0.005)
        XCTAssertEqual(lightRGB.b, 253.0 / 255.0, accuracy: 0.005)

        var darkRGB = (r: 0.0, g: 0.0, b: 0.0)
        if let dark = NSAppearance(named: .darkAqua) {
            dark.performAsCurrentDrawingAppearance {
                if let c = nsColor.usingColorSpace(.sRGB) {
                    darkRGB = (Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent))
                }
            }
        }
        XCTAssertGreaterThan(darkRGB.b, darkRGB.r) // recognizable blue identity in Dark Mode
        XCTAssertLessThan(darkRGB.r, 0.25)
    }
}
