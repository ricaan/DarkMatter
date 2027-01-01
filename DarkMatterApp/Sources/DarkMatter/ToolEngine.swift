import Foundation

struct ToolExecutionResult {
    var ok: Bool
    var contentJSON: String
    var summary: String
    var diff: String? = nil
    var changedPath: String? = nil
    var changeKind: String? = nil
    var sources: [WebSource] = []
    var command: String? = nil
    var stdout: String? = nil
    var stderr: String? = nil
    var exitCode: Int? = nil
    var planSteps: [PlanStep]? = nil
    var artifact: ArtifactItem? = nil
    var pdfPath: String? = nil
    var imagePath: String? = nil
    var errorText: String? = nil
}

enum ActiveSubprocessRegistry {
    private static let lock = NSLock()
    /// Who started a process, so stopping a chat never kills a download and vice versa.
    enum Owner: Equatable {
        case agent
        case download(String)
        case other
    }

    private static var active: [ObjectIdentifier: (proc: Process, owner: Owner)] = [:]

    static func register(_ proc: Process, owner: Owner = .other) {
        lock.lock()
        active[ObjectIdentifier(proc)] = (proc, owner)
        lock.unlock()
    }

    static func unregister(_ proc: Process) {
        lock.lock()
        active.removeValue(forKey: ObjectIdentifier(proc))
        lock.unlock()
    }

    static func terminateAll() {
        lock.lock()
        let procs = active.values.map(\.proc)
        active.removeAll()
        lock.unlock()
        for proc in procs where proc.isRunning {
            EngineManager.terminateProcessTree(rootPID: proc.processIdentifier, graceSeconds: 0.5)
        }
    }

    /// Terminates one owner's subprocesses off the main thread so cancel buttons never freeze the UI.
    static func terminateAsync(owner: Owner) {
        lock.lock()
        let procs = active.values.filter { $0.owner == owner }.map(\.proc)
        for proc in procs { active.removeValue(forKey: ObjectIdentifier(proc)) }
        lock.unlock()
        guard !procs.isEmpty else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            for proc in procs where proc.isRunning {
                EngineManager.terminateProcessTree(rootPID: proc.processIdentifier, graceSeconds: 0.4)
            }
        }
    }
}

final class SafeRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        let host = request.url?.host ?? ""
        completionHandler(ToolEngine.isDisallowedHost(host) ? nil : request)
    }
}

enum ToolEngine {
    static let skipDirs: Set<String> = [
        ".git", ".hg", ".svn", "node_modules", "__pycache__", ".pytest_cache",
        ".build", ".swiftpm", ".venv", "venv", "dist", "build", ".next", ".DS_Store"
    ]

    static func classify(_ name: String) -> String {
        switch name {
        case "update_plan": return "plan"
        case "list_dir", "read_file", "search_files", "inspect_image", "list_skills", "read_skill": return "files_read"
        case "list_class_materials", "search_class_materials", "read_class_material": return "class_read"
        case "write_file", "edit_file", "delete_file", "save_artifact", "create_pdf", "create_swift_project": return "files_write"
        case "generate_image": return "image_gen"
        case "run_command": return "shell"
        case "web_search", "fetch_url": return "web"
        case "save_flashcards": return "class_write"
        case "remember": return "memory"
        case "search_chats": return "chats_read"
        case "propose_skill": return "skill_write"
        case "delegate": return "helper"
        case MCPManager.findTool, MCPManager.useTool: return "connected"
        default: return "shell"
        }
    }

    static func needsApproval(_ name: String, mode: PermissionMode) -> Bool {
        if mode != .ask { return false }
        let group = classify(name)
        return group == "files_write" || group == "shell" || group == "image_gen" || group == "memory"
    }

    /// What a skill says is followed in every later chat, so the user reads it first in any mode.
    static func alwaysAsks(_ name: String) -> Bool { classify(name) == "skill_write" }

    /// Models sometimes call tools they were not given: read mode and the switches in Settings hold anyway.
    static func isAllowed(_ name: String, mode: PermissionMode, files: Bool, shell: Bool, web: Bool) -> Bool {
        let changes = mode != .readonly
        switch classify(name) {
        case "files_read": return files
        case "files_write": return files && changes
        case "shell": return shell && changes
        case "web": return web
        case "image_gen", "class_write", "memory", "skill_write": return changes
        default: return true
        }
    }

    static func toolSchemas(
        enableFiles: Bool,
        enableShell: Bool,
        enableWeb: Bool,
        mode: PermissionMode,
        hasActiveClass: Bool = false,
        includeImageGen: Bool = false,
        hasMemory: Bool = false
    ) -> [[String: Any]] {
        let all: [[String: Any]] = [
            spec("list_dir", "List workspace files/dirs.", [
                "path": ["type": "string", "description": "Relative dir ('.')."],
                "max_depth": ["type": "integer", "description": "Depth 1-4 (2)."]
            ], required: []),
            spec("read_file", "Read text file with line numbers.", [
                "path": ["type": "string"],
                "start_line": ["type": "integer"],
                "end_line": ["type": "integer"]
            ], required: ["path"]),
            spec("inspect_image", "OCR-only text extraction on a workspace image file. Do NOT use on chat-attached images for visual questions.", [
                "path": ["type": "string"]
            ], required: ["path"]),
            spec("search_files", "Search text/regex in workspace.", [
                "query": ["type": "string"],
                "path": ["type": "string"],
                "file_pattern": ["type": "string"]
            ], required: ["query"]),
            spec("write_file", "Create or overwrite a workspace file.", [
                "path": ["type": "string"],
                "content": ["type": "string"],
                "overwrite": ["type": "boolean"]
            ], required: ["path", "content"]),
            spec("edit_file", "Replace one unique snippet in a file.", [
                "path": ["type": "string"],
                "target": ["type": "string"],
                "replacement": ["type": "string"]
            ], required: ["path", "target", "replacement"]),
            spec("delete_file", "Delete a workspace file.", [
                "path": ["type": "string"]
            ], required: ["path"]),
            spec("run_command", "Run zsh command in workspace. Sandboxed: no network, writes only inside workspace. Use swift build/test --disable-sandbox.", [
                "command": ["type": "string"],
                "timeout": ["type": "integer"]
            ], required: ["command"]),
            spec("web_search", "Search the web (returns titles, URLs, snippets).", [
                "query": ["type": "string"],
                "max_results": ["type": "integer"]
            ], required: ["query"]),
            spec("fetch_url", "Fetch readable text from HTTP/HTTPS URL.", [
                "url": ["type": "string"],
                "max_chars": ["type": "integer"]
            ], required: ["url"]),
            spec("update_plan", "Update checklist for 3+ step tasks.", [
                "steps": [
                    "type": "array",
                    "items": [
                        "type": "object",
                        "properties": [
                            "title": ["type": "string"],
                            "status": ["type": "string", "enum": ["pending", "in_progress", "done", "failed", "skipped"]]
                        ],
                        "required": ["title", "status"],
                        "additionalProperties": false
                    ]
                ]
            ], required: ["steps"]),
            spec("save_artifact", "Save markdown artifact to .darkmatter/artifacts/.", [
                "title": ["type": "string"],
                "filename": ["type": "string"],
                "content": ["type": "string"]
            ], required: ["title", "filename", "content"]),
            spec("create_pdf", "Generate a PDF directly from Markdown/HTML (1 call).", [
                "path": ["type": "string"],
                "title": ["type": "string"],
                "content": ["type": "string"],
                "subtitle": ["type": "string"],
                "page_size": ["type": "string", "enum": ["A4", "Letter"]],
                "theme": ["type": "string", "enum": ["light", "dark"]]
            ], required: ["path", "title", "content"]),
            spec("create_swift_project", "Scaffold Xcode-ready SwiftUI/Swift package.", [
                "name": ["type": "string"],
                "path": ["type": "string"],
                "template": ["type": "string", "enum": ["macos_swiftui", "ios_swiftui", "swift_cli"]],
                "bundle_id": ["type": "string"],
                "open_in_xcode": ["type": "boolean"]
            ], required: ["name"]),
            spec("list_skills", "List installed skills.", [:], required: []),
            spec("read_skill", "Read a skill's instructions, or one of its files.", [
                "name": ["type": "string"],
                "file": ["type": "string", "description": "Relative path of a file of the skill. Leave out to read the instructions."],
                "start": ["type": "integer", "description": "First character, to continue a long text."]
            ], required: ["name"]),
            spec("list_class_materials", "List active class PDF/PPTX/DOCX files.", [:], required: []),
            spec("search_class_materials", "Search active class materials with citations.", [
                "query": ["type": "string"],
                "folder": ["type": "string"],
                "file": ["type": "string"]
            ], required: ["query"]),
            spec("read_class_material", "Read extracted text from a class file.", [
                "file": ["type": "string"],
                "start": ["type": "integer"],
                "max_chars": ["type": "integer"]
            ], required: ["file"]),
            spec("save_flashcards", "Save study cards for the active class. The app checks that each quote is on that page and rejects the card otherwise.", [
                "cards": [
                    "type": "array",
                    "items": [
                        "type": "object",
                        "properties": [
                            "question": ["type": "string"],
                            "answer": ["type": "string", "description": "Short."],
                            "wrong_options": ["type": "array", "items": ["type": "string"], "description": "3 believable wrong answers."],
                            "file": ["type": "string"],
                            "page": ["type": "integer", "description": "Page or slide of the quote. 0 if the file has none."],
                            "quote": ["type": "string", "description": "Exact words of that page that support the answer."]
                        ],
                        "required": ["question", "answer", "file", "page", "quote"],
                        "additionalProperties": false
                    ]
                ]
            ], required: ["cards"]),
            spec("remember", "Save a short lasting fact for later chats.", [
                "about": ["type": "string", "enum": ["user", "project"]],
                "fact": ["type": "string", "description": "One sentence."],
                "replaces": ["type": "string", "description": "An old line of the memory to take out, exactly as written."]
            ], required: ["about", "fact"]),
            spec("search_chats", "Search what was said in earlier chats.", [
                "query": ["type": "string"]
            ], required: ["query"]),
            spec("propose_skill", "Propose a reusable skill after solving something the user will need again. The user reads it and decides.", [
                "name": ["type": "string", "description": "lowercase-with-hyphens"],
                "description": ["type": "string", "description": "What it does and when to use it."],
                "instructions": ["type": "string", "description": "The steps, in Markdown."]
            ], required: ["name", "description", "instructions"]),
            spec("delegate", "Give a helper a read-only investigation that needs many files or pages. It starts without this chat's context and returns only a summary.", [
                "task": ["type": "string", "description": "Complete instructions: what to find, where, and what to report."]
            ], required: ["task"]),
            spec("generate_image", "Generate a local/cloud raster PNG/JPG on demand (0 MB idle). Call ONLY when user asks to create/draw a photo or raster image (prefer SVG for logos). With edit=true it changes a photo the user attached or a picture created here.", [
                "prompt": ["type": "string", "description": "What to draw. With edit=true, only what to change."],
                "edit": ["type": "boolean", "description": "True to change the last picture of this chat. It is found for you, and the original file is kept."],
                "path": ["type": "string"],
                "width": ["type": "integer", "description": "Leave out: the user's setting applies. Only when the user asks for a size."],
                "height": ["type": "integer", "description": "Leave out: the user's setting applies. Only when the user asks for a size."],
                "steps": ["type": "integer", "description": "Leave out: the user's setting applies. Only when the user asks for a step count."],
                "model": ["type": "string", "description": "Leave out: the user's setting applies. Only when the user asks for a model.", "enum": ["flux2-klein-4b", "z-image-turbo", "schnell"]]
            ], required: ["prompt"])
        ]

        return all.filter { schema in
            guard let fn = schema["function"] as? [String: Any],
                  let name = fn["name"] as? String else { return false }
            guard isAllowed(name, mode: mode, files: enableFiles, shell: enableShell, web: enableWeb) else { return false }
            switch classify(name) {
            case "class_read", "class_write": return hasActiveClass
            case "image_gen": return includeImageGen
            case "memory", "chats_read": return hasMemory
            case "helper": return enableFiles || enableWeb
            case "connected": return false
            default: return true
            }
        }
    }

    static func spec(_ name: String, _ description: String, _ properties: [String: Any], required: [String]) -> [String: Any] {
        [
            "type": "function",
            "function": [
                "name": name,
                "description": description,
                "parameters": [
                    "type": "object",
                    "properties": properties,
                    "required": required,
                    "additionalProperties": false
                ]
            ]
        ]
    }

    static func resolveWorkspaceURL(workspace: URL, rawPath: String) throws -> URL {
        let root = workspace.resolvingSymlinksInPath().standardizedFileURL
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let target: URL
        if trimmed.isEmpty || trimmed == "." {
            return root
        } else if trimmed.hasPrefix("~") {
            let expanded = (trimmed as NSString).expandingTildeInPath
            target = URL(fileURLWithPath: expanded)
        } else if trimmed.hasPrefix("/") {
            target = URL(fileURLWithPath: trimmed)
        } else {
            target = root.appendingPathComponent(trimmed)
        }
        let resolved = target.resolvingSymlinksInPath().standardizedFileURL
        let rootPath = root.path.hasSuffix("/") ? root.path : root.path + "/"
        if resolved.path != root.path && !resolved.path.hasPrefix(rootPath) {
            throw NSError(domain: "DarkMatter", code: 1, userInfo: [NSLocalizedDescriptionKey: "Path '\(rawPath)' escapes workspace '\(root.path)'."])
        }
        return resolved
    }

    static func relativePath(workspace: URL, url: URL) -> String {
        let root = workspace.resolvingSymlinksInPath().standardizedFileURL.path
        let full = url.resolvingSymlinksInPath().standardizedFileURL.path
        if full == root { return "." }
        let prefix = root.hasSuffix("/") ? root : root + "/"
        if full.hasPrefix(prefix) {
            return String(full.dropFirst(prefix.count))
        }
        return full
    }

    static func execute(
        name: String,
        args: [String: Any],
        workspace: URL,
        activeClass: ClassFolder? = nil,
        activeSubfolder: String = "",
        skills: [DarkMatterSkill] = [],
        splashURL: String = "http://127.0.0.1:8000",
        imageGenConfig: ImageGenConfig = .default,
        onImageProgress: (@Sendable (ImageGenProgressUpdate) -> Void)? = nil
    ) async -> ToolExecutionResult {
        do {
            switch name {
            case "list_dir": return try listDir(args, workspace: workspace)
            case "read_file": return try readFile(args, workspace: workspace)
            case "inspect_image": return try inspectImage(args, workspace: workspace)
            case "search_files": return try searchFiles(args, workspace: workspace)
            case "write_file": return try writeFile(args, workspace: workspace)
            case "edit_file": return try editFile(args, workspace: workspace)
            case "delete_file": return try deleteFile(args, workspace: workspace)
            case "run_command": return await runCommand(args, workspace: workspace)
            case "web_search": return await webSearch(args)
            case "fetch_url": return await fetchURL(args)
            case "update_plan": return updatePlan(args)
            case "save_artifact": return try saveArtifact(args, workspace: workspace)
            case "create_pdf": return await createPDF(args, workspace: workspace)
            case "generate_image": return await ImageGenerator.generate(args: args, workspace: workspace, splashURL: splashURL, config: imageGenConfig, onProgress: onImageProgress)
            case "create_swift_project": return try createSwiftProject(args, workspace: workspace)
            case "list_skills":
                let rows = skills.map { ["id": $0.id, "name": $0.name, "description": $0.description, "source": $0.source, "dir": $0.directoryPath] }
                return ToolExecutionResult(ok: true, contentJSON: jsonString(["skills": rows]), summary: L10n.t("\(rows.count) skill(s) available", "\(rows.count) skills disponibles"))
            case "read_skill":
                let target = ((args["name"] as? String) ?? "").lowercased()
                guard let sk = skills.first(where: { $0.id.lowercased() == target || $0.name.lowercased() == target }) else {
                    return err("Skill not found: \(target)")
                }
                let file = ((args["file"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let isMain = file.isEmpty || file == "SKILL.md"
                let text = isMain ? sk.body : try SkillManager.read(file, of: sk)
                let start = min(max(0, (args["start"] as? Int) ?? 0), text.count)
                let part = String(text.dropFirst(start).prefix(16_000))
                var payload: [String: Any] = ["name": sk.name, isMain ? "instructions" : "content": part]
                if start + part.count < text.count { payload["next_start"] = start + part.count }
                if isMain, !sk.directoryPath.isEmpty {
                    payload["directory"] = sk.directoryPath
                    payload["files"] = SkillManager.files(of: sk)
                    payload["note"] = "Read files with read_skill and `file`. Run scripts with run_command and their full path."
                }
                return ToolExecutionResult(ok: true, contentJSON: jsonString(payload), summary: isMain
                    ? L10n.t("Loaded skill '\(sk.name)'", "Skill '\(sk.name)' cargada") : "\(sk.name) · \(file)")
            case "list_class_materials":
                guard let cls = activeClass else { return err("No active class attached to this chat.") }
                return ClassToolRunner.listMaterials(cls, defaultSubfolder: activeSubfolder)
            case "search_class_materials":
                guard let cls = activeClass else { return err("No active class attached to this chat.") }
                return ClassToolRunner.searchMaterials(cls, args: args, defaultSubfolder: activeSubfolder)
            case "read_class_material":
                guard let cls = activeClass else { return err("No active class attached to this chat.") }
                return ClassToolRunner.readMaterial(cls, args: args)
            default:
                return err("Unknown tool: \(name)")
            }
        } catch {
            return err(error.localizedDescription)
        }
    }

    // MARK: - File tools

    private static func createSwiftProject(_ args: [String: Any], workspace: URL) throws -> ToolExecutionResult {
        let rawName = ((args["name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let safeName = rawName.replacingOccurrences(of: "[^A-Za-z0-9_]", with: "", options: .regularExpression)
        guard !safeName.isEmpty else {
            return err("Project name must contain alphanumeric characters.")
        }
        let template = ((args["template"] as? String) ?? "macos_swiftui").lowercased()
        let rawPath = ((args["path"] as? String) ?? safeName).trimmingCharacters(in: .whitespacesAndNewlines)
        let projDir = try resolveWorkspaceURL(workspace: workspace, rawPath: rawPath)
        let bundleId = ((args["bundle_id"] as? String) ?? "com.darkmatter.\(safeName.lowercased())")
        let openInXcode = (args["open_in_xcode"] as? Bool) ?? false

        let fm = FileManager.default
        let srcDir = projDir.appendingPathComponent("Sources/\(safeName)")
        let testDir = projDir.appendingPathComponent("Tests/\(safeName)Tests")
        try fm.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: testDir, withIntermediateDirectories: true)

        var createdFiles: [String] = []
        func emit(_ url: URL, _ content: String) throws {
            try content.write(to: url, atomically: true, encoding: .utf8)
            createdFiles.append(relativePath(workspace: workspace, url: url))
        }

        if template == "swift_cli" {
            try emit(projDir.appendingPathComponent("Package.swift"), """
            // swift-tools-version: 6.0
            import PackageDescription

            let package = Package(
                name: "\(safeName)",
                platforms: [.macOS(.v15)],
                products: [.executable(name: "\(safeName)", targets: ["\(safeName)"])],
                targets: [
                    .executableTarget(name: "\(safeName)", path: "Sources/\(safeName)"),
                    .testTarget(name: "\(safeName)Tests", dependencies: ["\(safeName)"], path: "Tests/\(safeName)Tests")
                ]
            )
            """)
            try emit(srcDir.appendingPathComponent("main.swift"), """
            import Foundation

            print("Hello from \(safeName)!")
            """)
        } else {
            let platformDecl = template == "ios_swiftui" ? ".iOS(.v17), .macOS(.v15)" : ".macOS(.v15)"
            try emit(projDir.appendingPathComponent("Package.swift"), """
            // swift-tools-version: 6.0
            import PackageDescription

            let package = Package(
                name: "\(safeName)",
                platforms: [\(platformDecl)],
                products: [.executable(name: "\(safeName)", targets: ["\(safeName)"])],
                targets: [
                    .executableTarget(
                        name: "\(safeName)",
                        path: "Sources/\(safeName)",
                        swiftSettings: [.swiftLanguageMode(.v5)]
                    ),
                    .testTarget(
                        name: "\(safeName)Tests",
                        dependencies: ["\(safeName)"],
                        path: "Tests/\(safeName)Tests",
                        swiftSettings: [.swiftLanguageMode(.v5)]
                    )
                ]
            )
            """)
            try emit(srcDir.appendingPathComponent("\(safeName)App.swift"), """
            import SwiftUI

            @main
            struct \(safeName)App: App {
                var body: some Scene {
                    WindowGroup {
                        ContentView()
                    }
                }
            }
            """)
            try emit(srcDir.appendingPathComponent("ContentView.swift"), """
            import SwiftUI

            struct ContentView: View {
                @State private var count = 0

                var body: some View {
                    VStack(spacing: 16) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 38))
                            .foregroundStyle(.tint)
                        Text("\(safeName)")
                            .font(.title.bold())
                        Button("Count: \\(count)") {
                            count += 1
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding(32)
                    .frame(minWidth: 380, minHeight: 280)
                }
            }
            """)
            let platformName = template == "ios_swiftui" ? "iOS" : "macOS"
            let deployTarget = template == "ios_swiftui" ? "17.0" : "15.0"
            try emit(projDir.appendingPathComponent("project.yml"), """
            name: \(safeName)
            options:
              bundleIdPrefix: \(bundleId)
            targets:
              \(safeName):
                type: application
                platform: \(platformName)
                deploymentTarget: "\(deployTarget)"
                sources: [Sources/\(safeName)]
                settings:
                  PRODUCT_BUNDLE_IDENTIFIER: \(bundleId)
            """)
        }

        try emit(testDir.appendingPathComponent("\(safeName)Tests.swift"), """
        import XCTest
        @testable import \(safeName)

        final class \(safeName)Tests: XCTestCase {
            func testExample() {
                XCTAssertTrue(true)
            }
        }
        """)

        // If XcodeGen is installed, generate a real .xcodeproj automatically
        var xcodeprojPath: String? = nil
        let xcodegenCandidates = ["/opt/homebrew/bin/xcodegen", "/usr/local/bin/xcodegen"]
        if template != "swift_cli", let xg = xcodegenCandidates.first(where: { fm.isExecutableFile(atPath: $0) }) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: xg)
            p.arguments = ["generate"]
            p.currentDirectoryURL = projDir
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            ActiveSubprocessRegistry.register(p, owner: .agent)
            defer { ActiveSubprocessRegistry.unregister(p) }
            try? p.run()
            p.waitUntilExit()
            let xp = projDir.appendingPathComponent("\(safeName).xcodeproj")
            if fm.fileExists(atPath: xp.path) {
                xcodeprojPath = relativePath(workspace: workspace, url: xp)
            }
        }

        if openInXcode {
            let openTarget = xcodeprojPath.map { projDir.deletingLastPathComponent().appendingPathComponent($0) }
                ?? projDir.appendingPathComponent("Package.swift")
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            p.arguments = ["-a", "Xcode", openTarget.path]
            try? p.run()
        }

        let payload: [String: Any] = [
            "project": safeName,
            "template": template,
            "directory": relativePath(workspace: workspace, url: projDir),
            "files": createdFiles,
            "xcodeproj": xcodeprojPath ?? NSNull(),
            "next_step": "Run 'swift build' in \(relativePath(workspace: workspace, url: projDir)) or open Package.swift in Xcode."
        ]
        return ToolExecutionResult(
            ok: true,
            contentJSON: jsonString(payload),
            summary: L10n.t("Created \(template) project '\(safeName)' (\(createdFiles.count) files)", "Proyecto \(template) '\(safeName)' creado (\(createdFiles.count) archivos)"),
            changedPath: createdFiles.first,
            changeKind: "created"
        )
    }

    private static func inspectImage(_ args: [String: Any], workspace: URL) throws -> ToolExecutionResult {
        guard let rawPath = args["path"] as? String, !rawPath.isEmpty else {
            return err("Missing path parameter.")
        }
        let target = try resolveWorkspaceURL(workspace: workspace, rawPath: rawPath)
        guard FileManager.default.fileExists(atPath: target.path) else {
            return err("Image file not found: \(rawPath)")
        }
        guard let info = ImageInspector.inspect(url: target, accurateOCR: false) else {
            return err("Could not decode image: \(rawPath)")
        }
        let payload: [String: Any] = [
            "path": relativePath(workspace: workspace, url: target),
            "format": info.format,
            "width": info.width,
            "height": info.height,
            "ocr_text": info.ocrText,
            "has_text": !info.ocrText.isEmpty,
            "note": "OCR only. For visual content (objects, food, colors, charts), inspect the attached image directly with vision."
        ]
        let summary = info.ocrText.isEmpty
            ? "Inspected \(target.lastPathComponent) (\(info.width)×\(info.height), no text detected)"
            : "Extracted \(info.ocrText.count) chars from \(target.lastPathComponent) (\(info.width)×\(info.height))"
        return ToolExecutionResult(ok: true, contentJSON: jsonString(payload), summary: summary)
    }

    private static func listDir(_ args: [String: Any], workspace: URL) throws -> ToolExecutionResult {
        let target = try resolveWorkspaceURL(workspace: workspace, rawPath: (args["path"] as? String) ?? ".")
        let maxDepth = max(1, min(4, (args["max_depth"] as? Int) ?? 2))
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: target.path, isDirectory: &isDir), isDir.boolValue else {
            return err("Directory not found: \(relativePath(workspace: workspace, url: target))")
        }
        var entries: [[String: Any]] = []
        let cap = 250

        func walk(_ cur: URL, depth: Int) {
            if entries.count >= cap { return }
            guard let kids = try? FileManager.default.contentsOfDirectory(
                at: cur,
                includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
            ) else { return }
            let sorted = kids.sorted { a, b in
                let ad = (try? a.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                let bd = (try? b.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                if ad != bd { return ad }
                return a.lastPathComponent.lowercased() < b.lastPathComponent.lowercased()
            }
            for child in sorted {
                if entries.count >= cap { break }
                if skipDirs.contains(child.lastPathComponent) { continue }
                let vals = try? child.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
                let childIsDir = vals?.isDirectory ?? false
                var item: [String: Any] = [
                    "path": relativePath(workspace: workspace, url: child),
                    "type": childIsDir ? "dir" : "file"
                ]
                if !childIsDir, let sz = vals?.fileSize { item["size"] = sz }
                entries.append(item)
                if childIsDir && depth < maxDepth { walk(child, depth: depth + 1) }
            }
        }
        walk(target, depth: 1)
        let rel = relativePath(workspace: workspace, url: target)
        return ok(["directory": rel, "entries": entries, "truncated": entries.count >= cap], summary: L10n.t("Listed \(entries.count) items in \(rel)", "\(entries.count) elementos en \(rel)"))
    }

    private static func readFile(_ args: [String: Any], workspace: URL) throws -> ToolExecutionResult {
        guard let rawPath = args["path"] as? String, !rawPath.isEmpty else { return err("'path' is required.") }
        let target = try resolveWorkspaceURL(workspace: workspace, rawPath: rawPath)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: target.path, isDirectory: &isDir), !isDir.boolValue else {
            return err("File not found: \(rawPath)")
        }
        let data = try Data(contentsOf: target)
        if data.prefix(4096).contains(0) { return err("Binary file cannot be read as text: \(rawPath)") }
        let text = String(decoding: data, as: UTF8.self)
        let lines = text.components(separatedBy: "\n")
        let total = lines.count
        let start = max(1, (args["start_line"] as? Int) ?? 1)
        let end = min(total, (args["end_line"] as? Int) ?? (start + 249))
        let slice = (start <= end && total > 0) ? Array(lines[(start - 1)..<end]) : []
        let numbered = slice.enumerated().map { "\(start + $0.offset): \($0.element)" }.joined(separator: "\n")
        let rel = relativePath(workspace: workspace, url: target)
        return ok(
            ["path": rel, "start_line": start, "end_line": end, "total_lines": total, "content": truncate(numbered, 20000, workspaceURL: workspace)],
            summary: L10n.t("Read \(rel) (L\(start)–\(end) of \(total))", "\(rel) leído (L\(start)–\(end) de \(total))")
        )
    }

    private static func searchFiles(_ args: [String: Any], workspace: URL) throws -> ToolExecutionResult {
        guard let query = args["query"] as? String, !query.isEmpty else { return err("'query' is required.") }
        let root = try resolveWorkspaceURL(workspace: workspace, rawPath: (args["path"] as? String) ?? ".")
        let pattern = ((args["file_pattern"] as? String) ?? "").lowercased()
        let needle = query.lowercased()
        var matches: [[String: Any]] = []
        let fm = FileManager.default
        guard let en = fm.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey]) else {
            return err("Cannot enumerate \(root.path)")
        }
        while let url = en.nextObject() as? URL {
            if matches.count >= 80 { break }
            if skipDirs.contains(url.lastPathComponent) {
                en.skipDescendants()
                continue
            }
            let vals = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
            if vals?.isDirectory == true { continue }
            if let sz = vals?.fileSize, sz > 512 * 1024 { continue }
            if !pattern.isEmpty && pattern != "*" {
                let cleanPat = pattern.replacingOccurrences(of: "*", with: "")
                if !url.lastPathComponent.lowercased().contains(cleanPat) { continue }
            }
            guard let data = try? Data(contentsOf: url), !data.prefix(2048).contains(0) else { continue }
            let lines = String(decoding: data, as: UTF8.self).components(separatedBy: "\n")
            let rel = relativePath(workspace: workspace, url: url)
            for (idx, line) in lines.enumerated() {
                if line.lowercased().contains(needle) {
                    matches.append(["path": rel, "line": idx + 1, "text": String(line.prefix(220))])
                    if matches.count >= 80 { break }
                }
            }
        }
        return ok(["query": query, "matches": matches, "truncated": matches.count >= 80], summary: L10n.t("Found \(matches.count) matches for '\(query)'", "\(matches.count) coincidencias de '\(query)'"))
    }

    private static func writeFile(_ args: [String: Any], workspace: URL) throws -> ToolExecutionResult {
        guard let rawPath = args["path"] as? String, !rawPath.isEmpty else { return err("'path' is required.") }
        let content = (args["content"] as? String) ?? ""
        let overwrite = (args["overwrite"] as? Bool) ?? true
        let target = try resolveWorkspaceURL(workspace: workspace, rawPath: rawPath)
        if target.path == workspace.resolvingSymlinksInPath().standardizedFileURL.path {
            return err("Cannot overwrite workspace root.")
        }
        var isDir: ObjCBool = false
        let existed = FileManager.default.fileExists(atPath: target.path, isDirectory: &isDir)
        if existed && isDir.boolValue { return err("Path is a directory: \(rawPath)") }
        if existed && !overwrite { return err("File already exists and overwrite=false: \(rawPath)") }
        let oldContent = existed ? (try? String(contentsOf: target, encoding: .utf8)) ?? "" : ""
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try content.write(to: target, atomically: true, encoding: .utf8)
        let rel = relativePath(workspace: workspace, url: target)
        let diff = makeUnifiedDiff(relPath: rel, oldText: oldContent, newText: content)
        let lines = content.components(separatedBy: "\n").count
        var res = ok(
            ["path": rel, "created": !existed, "bytes": content.utf8.count, "lines": lines],
            summary: (existed ? L10n.t("Updated", "Actualizado:") : L10n.t("Created", "Creado:")) + " \(rel) (\(lines) " + L10n.t("lines", "líneas") + ")"
        )
        res.diff = diff
        res.changedPath = rel
        res.changeKind = existed ? "modified" : "created"
        return res
    }

    private static func editFile(_ args: [String: Any], workspace: URL) throws -> ToolExecutionResult {
        guard let rawPath = args["path"] as? String, !rawPath.isEmpty,
              let targetText = args["target"] as? String, !targetText.isEmpty else {
            return err("'path' and 'target' are required.")
        }
        let replacement = (args["replacement"] as? String) ?? ""
        let target = try resolveWorkspaceURL(workspace: workspace, rawPath: rawPath)
        guard let oldContent = try? String(contentsOf: target, encoding: .utf8) else {
            return err("File not found: \(rawPath)")
        }
        let occurrences = oldContent.components(separatedBy: targetText).count - 1
        if occurrences == 0 {
            return err("Target snippet not found in \(rawPath). Read the file first to match exact text.")
        }
        if occurrences > 1 {
            return err("Target snippet matched \(occurrences) times in \(rawPath). Include more surrounding context.")
        }
        let newContent = oldContent.replacingOccurrences(of: targetText, with: replacement)
        try newContent.write(to: target, atomically: true, encoding: .utf8)
        let rel = relativePath(workspace: workspace, url: target)
        let diff = makeUnifiedDiff(relPath: rel, oldText: oldContent, newText: newContent)
        var res = ok(["path": rel, "edited": true], summary: L10n.t("Edited \(rel)", "\(rel) editado"))
        res.diff = diff
        res.changedPath = rel
        res.changeKind = "modified"
        return res
    }

    private static func deleteFile(_ args: [String: Any], workspace: URL) throws -> ToolExecutionResult {
        guard let rawPath = args["path"] as? String, !rawPath.isEmpty else { return err("'path' is required.") }
        let target = try resolveWorkspaceURL(workspace: workspace, rawPath: rawPath)
        let root = workspace.resolvingSymlinksInPath().standardizedFileURL
        if target.path == root.path { return err("Cannot delete workspace root.") }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: target.path, isDirectory: &isDir), !isDir.boolValue else {
            return err("File not found or is a directory: \(rawPath)")
        }
        let rel = relativePath(workspace: workspace, url: target)
        try FileManager.default.removeItem(at: target)
        var res = ok(["path": rel, "deleted": true], summary: L10n.t("Deleted \(rel)", "\(rel) eliminado"))
        res.changedPath = rel
        res.changeKind = "deleted"
        return res
    }

    // MARK: - Shell

    private static func runCommand(_ args: [String: Any], workspace: URL) async -> ToolExecutionResult {
        guard let command = (args["command"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !command.isEmpty else {
            return err("'command' is required.")
        }
        let timeout = max(1, min(300, (args["timeout"] as? Int) ?? 60))
        return await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.qualityOfService = .userInitiated
                let realWS = realpath(workspace.path, nil).map { ptr -> String in
                    defer { free(ptr) }
                    return String(cString: ptr)
                } ?? workspace.path
                let home = NSHomeDirectory()
                let profile = """
                (version 1)
                (allow default)
                (deny network*)
                (deny file-write*)
                (allow file-write*
                    (subpath (param "WS"))
                    (subpath "/private/tmp")
                    (subpath "/private/var/folders")
                    (subpath "/dev")
                    (subpath (param "PMCACHE"))
                    (subpath (param "SWIFTPM"))
                    (subpath (param "CLANG")))
                """
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
                proc.arguments = [
                    "-D", "WS=\(realWS)",
                    "-D", "PMCACHE=\(home)/Library/Caches/org.swift.pm",
                    "-D", "SWIFTPM=\(home)/Library/org.swift.swiftpm",
                    "-D", "CLANG=\(home)/.cache/clang",
                    "-p", profile, "/bin/zsh", "-c", command
                ]
                proc.currentDirectoryURL = workspace
                let tmp = FileManager.default.temporaryDirectory
                let outURL = tmp.appendingPathComponent(UUID().uuidString)
                let errURL = tmp.appendingPathComponent(UUID().uuidString)
                FileManager.default.createFile(atPath: outURL.path, contents: nil)
                FileManager.default.createFile(atPath: errURL.path, contents: nil)
                defer {
                    try? FileManager.default.removeItem(at: outURL)
                    try? FileManager.default.removeItem(at: errURL)
                }
                proc.standardOutput = try? FileHandle(forWritingTo: outURL)
                proc.standardError = try? FileHandle(forWritingTo: errURL)
                let sem = DispatchSemaphore(value: 0)
                proc.terminationHandler = { _ in sem.signal() }

                let start = Date()
                do {
                    try proc.run()
                    ActiveSubprocessRegistry.register(proc, owner: .agent)
                } catch {
                    cont.resume(returning: err("Failed to start command: \(error.localizedDescription)"))
                    return
                }

                if sem.wait(timeout: .now() + .seconds(timeout)) == .timedOut {
                    EngineManager.terminateProcessTree(rootPID: proc.processIdentifier, graceSeconds: 0.5)
                    ActiveSubprocessRegistry.unregister(proc)
                    cont.resume(returning: err("Command timed out after \(timeout)s: \(command)"))
                    return
                }
                ActiveSubprocessRegistry.unregister(proc)

                let outData = (try? Data(contentsOf: outURL)) ?? Data()
                let errData = (try? Data(contentsOf: errURL)) ?? Data()
                let stdout = truncate(String(decoding: outData, as: UTF8.self), 14000, workspaceURL: workspace)
                let stderr = truncate(String(decoding: errData, as: UTF8.self), 6000, workspaceURL: workspace)
                let code = Int(proc.terminationStatus)
                let ms = Int(Date().timeIntervalSince(start) * 1000)
                var res = ToolExecutionResult(
                    ok: code == 0,
                    contentJSON: jsonString([
                        "command": command,
                        "exit_code": code,
                        "stdout": stdout,
                        "stderr": stderr,
                        "duration_ms": ms
                    ]),
                    summary: L10n.t("Exit \(code) (\(ms) ms): \(command.prefix(60))", "Código \(code) (\(ms) ms): \(command.prefix(60))")
                )
                res.command = command
                res.stdout = stdout
                res.stderr = stderr
                res.exitCode = code
                cont.resume(returning: res)
            }
        }
    }

    // MARK: - Live Internet Access (no API key, never bypasses CAPTCHAs)

    private static func webSearch(_ args: [String: Any]) async -> ToolExecutionResult {
        guard let query = (args["query"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !query.isEmpty else {
            return err("'query' is required.")
        }
        let maxResults = max(1, min(10, (args["max_results"] as? Int) ?? 6))
        guard let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://html.duckduckgo.com/html/?q=\(encoded)") else {
            return err("Invalid search query.")
        }
        do {
            let body = try await httpGetText(url: url, accept: "text/html")
            let lower = body.lowercased()
            if (lower.contains("anomaly-modal") || lower.contains("verify you are human")) && !lower.contains("result__a") {
                // Never bypass CAPTCHAs: fall back cleanly to Wikipedia's public API or tell the model not to retry DuckDuckGo.
                let wiki = (try? await wikipediaFallback(query: query, limit: min(maxResults, 5))) ?? []
                if !wiki.isEmpty {
                    let payload = wiki.map { ["title": $0.title, "url": $0.url, "snippet": $0.snippet] }
                    var res = ok(["query": query, "results": payload, "count": wiki.count, "source": "wikipedia_api"], summary: L10n.t("Searched Wikipedia for '\(query)' (\(wiki.count) results)", "Búsqueda en Wikipedia de '\(query)' (\(wiki.count) resultados)"))
                    res.sources = wiki
                    return res
                }
                return err("Web search hit human verification (CAPTCHA). Do NOT retry web_search for this query; answer from your knowledge or fetch a known public URL directly.")
            }
            var sources = parseDuckDuckGoHTML(body, limit: maxResults)
            if sources.isEmpty {
                sources = (try? await wikipediaFallback(query: query, limit: min(maxResults, 5))) ?? []
            }
            let payload = sources.map { ["title": $0.title, "url": $0.url, "snippet": $0.snippet] }
            var res = ok(["query": query, "results": payload, "count": sources.count], summary: L10n.t("Searched '\(query)' (\(sources.count) results)", "Búsqueda de '\(query)' (\(sources.count) resultados)"))
            res.sources = sources
            return res
        } catch {
            return err("Web search failed: \(error.localizedDescription)")
        }
    }

    private static func fetchURL(_ args: [String: Any]) async -> ToolExecutionResult {
        guard let rawURL = (args["url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let url = URL(string: rawURL),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host?.lowercased() else {
            return err("Only valid http:// and https:// URLs are allowed.")
        }
        if isDisallowedHost(host) {
            return err("Refusing to fetch loopback or private host '\(host)'.")
        }
        let maxChars = max(1000, min(16000, (args["max_chars"] as? Int) ?? 6000))
        do {
            let body = try await httpGetText(url: url, accept: "text/html,application/json,text/plain;q=0.9,*/*;q=0.5")
            let cleaned = stripHTML(body)
            let out = truncate(cleaned, maxChars)
            return ok(["url": rawURL, "content": out, "truncated": cleaned.count > maxChars], summary: L10n.t("Fetched \(host) (\(out.count) chars)", "\(host) leído (\(out.count) caracteres)"))
        } catch {
            return err("Failed to fetch URL: \(error.localizedDescription)")
        }
    }

    private static func httpGetText(url: URL, accept: String) async throws -> String {
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        req.setValue(accept, forHTTPHeaderField: "Accept")
        let (data, resp) = try await PrivateNetwork.web.data(for: req, delegate: SafeRedirect())
        if let http = resp as? HTTPURLResponse, http.statusCode >= 400 {
            throw NSError(domain: "HTTP", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode)"])
        }
        return String(decoding: data.prefix(2 * 1024 * 1024), as: UTF8.self)
    }

    static func parseDuckDuckGoHTML(_ html: String, limit: Int) -> [WebSource] {
        var results: [WebSource] = []
        let linkRegex = try? NSRegularExpression(pattern: #"<a[^>]*class="[^"]*result__a[^"]*"[^>]*href="([^"]+)"[^>]*>([\s\S]*?)</a>"#, options: .caseInsensitive)
        let snipRegex = try? NSRegularExpression(pattern: #"class="[^"]*result__snippet[^"]*"[^>]*>([\s\S]*?)</(?:a|div|span)>"#, options: .caseInsensitive)
        guard let linkRegex else { return [] }
        let ns = html as NSString
        let links = linkRegex.matches(in: html, range: NSRange(location: 0, length: ns.length))
        let snips = snipRegex?.matches(in: html, range: NSRange(location: 0, length: ns.length)) ?? []

        for (i, m) in links.prefix(limit).enumerated() {
            var href = decodeHTMLEntities(ns.substring(with: m.range(at: 1)))
            if href.hasPrefix("//") { href = "https:" + href }
            if let comps = URLComponents(string: href),
               comps.host?.contains("duckduckgo.com") == true,
               let uddg = comps.queryItems?.first(where: { $0.name == "uddg" })?.value {
                href = uddg
            }
            let title = cleanInline(ns.substring(with: m.range(at: 2)))
            var snippet = ""
            if i < snips.count {
                snippet = cleanInline(ns.substring(with: snips[i].range(at: 1)))
            }
            if !title.isEmpty && !href.isEmpty {
                results.append(WebSource(title: title, url: href, snippet: snippet))
            }
        }
        return results
    }

    private static func wikipediaFallback(query: String, limit: Int) async throws -> [WebSource] {
        guard let enc = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://en.wikipedia.org/w/api.php?action=query&list=search&format=json&srlimit=\(limit)&srsearch=\(enc)") else { return [] }
        let body = try await httpGetText(url: url, accept: "application/json")
        guard let obj = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any],
              let q = obj["query"] as? [String: Any],
              let items = q["search"] as? [[String: Any]] else { return [] }
        return items.compactMap { item in
            guard let title = item["title"] as? String else { return nil }
            let snip = cleanInline((item["snippet"] as? String) ?? "")
            let slug = title.replacingOccurrences(of: " ", with: "_").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? title
            return WebSource(title: title, url: "https://en.wikipedia.org/wiki/\(slug)", snippet: snip)
        }
    }

    static func isDisallowedHost(_ host: String) -> Bool {
        let h = host.lowercased()
        if h == "localhost" || h == "127.0.0.1" || h == "::1" || h == "0.0.0.0" || h.hasSuffix(".local") {
            return true
        }
        let parts = h.split(separator: ".").compactMap { Int($0) }
        if parts.count == 4 {
            if parts[0] == 10 || parts[0] == 127 { return true }
            if parts[0] == 192 && parts[1] == 168 { return true }
            if parts[0] == 172 && (16...31).contains(parts[1]) { return true }
            if parts[0] == 169 && parts[1] == 254 { return true }
        }
        return false
    }

    static func stripHTML(_ html: String) -> String {
        var s = html
        for tag in ["script", "style", "noscript", "svg", "head", "nav", "footer", "aside", "form"] {
            s = s.replacingOccurrences(of: "<\(tag)[^>]*>[\\s\\S]*?</\(tag)>", with: " ", options: [.regularExpression, .caseInsensitive])
        }
        s = s.replacingOccurrences(of: "<(br|p|div|li|tr|h[1-6]|section|article)[^>]*>", with: "\n", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        s = decodeHTMLEntities(s)
        s = s.replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: "\\n{3,}", with: "\n\n", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func cleanInline(_ raw: String) -> String {
        let noTags = raw.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        return decodeHTMLEntities(noTags)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func decodeHTMLEntities(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&#x27;", with: "'")
            .replacingOccurrences(of: "&nbsp;", with: " ")
    }

    // MARK: - Plan & Artifacts

    private static func updatePlan(_ args: [String: Any]) -> ToolExecutionResult {
        guard let rawSteps = args["steps"] as? [[String: Any]] else { return err("'steps' must be an array.") }
        let allowed: Set<String> = ["pending", "in_progress", "done", "failed", "skipped"]
        let steps: [PlanStep] = rawSteps.prefix(20).compactMap { s in
            guard let title = s["title"] as? String, !title.isEmpty else { return nil }
            let st = (s["status"] as? String) ?? "pending"
            return PlanStep(title: title, status: allowed.contains(st) ? st : "pending")
        }
        let done = steps.filter { $0.status == "done" }.count
        var res = ok(["completed": done, "total": steps.count], summary: L10n.t("Updated plan (\(done)/\(steps.count) done)", "Plan actualizado (\(done)/\(steps.count))"))
        res.planSteps = steps
        return res
    }

    private static func saveArtifact(_ args: [String: Any], workspace: URL) throws -> ToolExecutionResult {
        let title = ((args["title"] as? String) ?? "Artifact").trimmingCharacters(in: .whitespacesAndNewlines)
        var name = ((args["filename"] as? String) ?? "artifact.md").components(separatedBy: "/").last ?? "artifact.md"
        name = name.replacingOccurrences(of: "[^a-zA-Z0-9._-]+", with: "-", options: .regularExpression)
        if !name.lowercased().hasSuffix(".md") { name += ".md" }
        let content = (args["content"] as? String) ?? ""
        let rel = ".darkmatter/artifacts/\(name)"
        let target = try resolveWorkspaceURL(workspace: workspace, rawPath: rel)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try content.write(to: target, atomically: true, encoding: .utf8)
        var res = ok(["title": title, "path": rel, "bytes": content.utf8.count], summary: L10n.t("Saved artifact: \(title)", "Artefacto guardado: \(title)"))
        res.artifact = ArtifactItem(title: title, path: rel, updatedAt: Date())
        res.changedPath = rel
        res.changeKind = "created"
        res.diff = makeUnifiedDiff(relPath: rel, oldText: "", newText: content)
        return res
    }

    // MARK: - Native PDF Generation (1-call HTML/Markdown -> styled PDF)

    private static func createPDF(_ args: [String: Any], workspace: URL) async -> ToolExecutionResult {
        var rawPath = ((args["path"] as? String) ?? "document.pdf").trimmingCharacters(in: .whitespacesAndNewlines)
        if !rawPath.lowercased().hasSuffix(".pdf") { rawPath += ".pdf" }
        let title = ((args["title"] as? String) ?? "Document").trimmingCharacters(in: .whitespacesAndNewlines)
        let subtitle = ((args["subtitle"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let content = (args["content"] as? String) ?? ""
        let pageSize = ((args["page_size"] as? String) ?? "A4") == "Letter" ? "Letter" : "A4"
        let isDark = ((args["theme"] as? String) ?? "light").lowercased() == "dark"

        let target: URL
        do {
            target = try resolveWorkspaceURL(workspace: workspace, rawPath: rawPath)
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        } catch {
            return err(error.localizedDescription)
        }

        let bodyHTML = renderPDFBodyHTML(content)
        let bg = isDark ? "#0b0d14" : "#ffffff"
        let fg = isDark ? "#e5e7eb" : "#111827"
        let muted = isDark ? "#94a3b8" : "#64748b"
        let accent = "#ff6b2c"
        let accent2 = "#2563eb"
        let border = isDark ? "rgba(255,255,255,0.12)" : "#e5e7eb"
        let codeBg = isDark ? "#131722" : "#f3f4f6"

        let escTitle = escapeHTML(title)
        let escSub = escapeHTML(subtitle)
        let subHTML = subtitle.isEmpty ? "" : "<p class=\"subtitle\">\(escSub)</p>"

        let html = """
        <!DOCTYPE html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <title>\(escTitle)</title>
        <style>
          @page { size: \(pageSize); margin: 18mm 16mm; }
          * { box-sizing: border-box; }
          body {
            font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "Helvetica Neue", Arial, sans-serif;
            background: \(bg);
            color: \(fg);
            font-size: 10.5pt;
            line-height: 1.55;
            margin: 0;
          }
          header {
            border-bottom: 2px solid \(accent);
            padding-bottom: 10pt;
            margin-bottom: 18pt;
          }
          h1.doc-title {
            font-size: 22pt;
            line-height: 1.15;
            margin: 0 0 4pt 0;
            letter-spacing: -0.02em;
            color: \(fg);
          }
          .subtitle {
            margin: 0;
            font-size: 10pt;
            color: \(muted);
          }
          h1 { font-size: 16pt; margin: 16pt 0 6pt; color: \(accent2); }
          h2 { font-size: 13pt; margin: 14pt 0 5pt; color: \(fg); border-bottom: 1px solid \(border); padding-bottom: 3pt; }
          h3 { font-size: 11pt; margin: 11pt 0 4pt; color: \(fg); }
          p { margin: 0 0 8pt 0; }
          ul, ol { margin: 4pt 0 10pt 18pt; padding: 0; }
          li { margin-bottom: 4pt; }
          code { font-family: "SF Mono", Menlo, monospace; background: \(codeBg); padding: 1pt 4pt; border-radius: 3pt; font-size: 9pt; }
          pre { background: \(codeBg); border: 1px solid \(border); border-radius: 6pt; padding: 10pt; overflow-x: auto; font-size: 9pt; }
          pre code { background: none; padding: 0; }
          table { width: 100%; border-collapse: collapse; margin: 10pt 0; font-size: 9.5pt; }
          th, td { border: 1px solid \(border); padding: 6pt 8pt; text-align: left; }
          th { background: \(codeBg); font-weight: 600; }
          blockquote { border-left: 3pt solid \(accent); margin: 8pt 0; padding: 4pt 12pt; color: \(muted); }
        </style>
        </head>
        <body>
          <header>
            <h1 class="doc-title">\(escTitle)</h1>
            \(subHTML)
          </header>
          <main>\(bodyHTML)</main>
        </body>
        </html>
        """

        let tmpHTML = FileManager.default.temporaryDirectory.appendingPathComponent("dm_pdf_\(UUID().uuidString).html")
        defer { try? FileManager.default.removeItem(at: tmpHTML) }
        do {
            try html.write(to: tmpHTML, atomically: true, encoding: .utf8)
        } catch {
            return err("Failed to write temporary HTML: \(error.localizedDescription)")
        }

        // Prefer headless Chrome/Brave/Chromium for pixel-perfect styled PDF rendering.
        let browserCandidates = [
            "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
            "/Applications/Chromium.app/Contents/MacOS/Chromium",
            "/Applications/Brave Browser.app/Contents/MacOS/Brave Browser",
            "/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge"
        ]
        if let browser = browserCandidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) {
            let okRender = await runProcess(
                executable: browser,
                args: [
                    "--headless=new",
                    "--disable-gpu",
                    "--no-pdf-header-footer",
                    "--print-to-pdf=\(target.path)",
                    tmpHTML.absoluteString
                ],
                timeout: 45
            )
            if okRender && FileManager.default.fileExists(atPath: target.path) {
                let sz = (try? FileManager.default.attributesOfItem(atPath: target.path)[.size] as? Int64) ?? 0
                let rel = relativePath(workspace: workspace, url: target)
                var res = ok(
                    ["path": rel, "absolute_path": target.path, "title": title, "page_size": pageSize, "bytes": sz, "renderer": URL(fileURLWithPath: browser).lastPathComponent],
                    summary: L10n.t("Created PDF \(rel) (\(EngineManager.humanBytes(sz)))", "PDF creado: \(rel) (\(EngineManager.humanBytes(sz)))")
                )
                res.changedPath = rel
                res.changeKind = "created"
                res.pdfPath = target.path
                return res
            }
        }

        // Fallback: built-in macOS cupsfilter (plain HTML/text -> PDF)
        let okCups = await runProcess(
            executable: "/usr/sbin/cupsfilter",
            args: ["-m", "application/pdf", tmpHTML.path],
            stdoutFile: target,
            timeout: 30
        )
        if okCups && FileManager.default.fileExists(atPath: target.path) {
            let sz = (try? FileManager.default.attributesOfItem(atPath: target.path)[.size] as? Int64) ?? 0
            let rel = relativePath(workspace: workspace, url: target)
            var res = ok(
                ["path": rel, "absolute_path": target.path, "title": title, "page_size": pageSize, "bytes": sz, "renderer": "cupsfilter"],
                summary: L10n.t("Created PDF \(rel) (\(EngineManager.humanBytes(sz)))", "PDF creado: \(rel) (\(EngineManager.humanBytes(sz)))")
            )
            res.changedPath = rel
            res.changeKind = "created"
            res.pdfPath = target.path
            return res
        }

        return err("Could not render PDF (Chrome not found and cupsfilter failed).")
    }

    private static func runProcess(executable: String, args: [String], stdoutFile: URL? = nil, timeout: Int = 30) async -> Bool {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.qualityOfService = .userInitiated
                proc.executableURL = URL(fileURLWithPath: executable)
                proc.arguments = args
                var handle: FileHandle? = nil
                if let outURL = stdoutFile {
                    FileManager.default.createFile(atPath: outURL.path, contents: nil)
                    handle = try? FileHandle(forWritingTo: outURL)
                    proc.standardOutput = handle
                } else {
                    proc.standardOutput = Pipe()
                }
                proc.standardError = Pipe()
                do {
                    try proc.run()
                    ActiveSubprocessRegistry.register(proc, owner: .agent)
                } catch {
                    try? handle?.close()
                    cont.resume(returning: false)
                    return
                }
                let sem = DispatchSemaphore(value: 0)
                proc.terminationHandler = { _ in sem.signal() }
                if sem.wait(timeout: .now() + .seconds(timeout)) == .timedOut {
                    EngineManager.terminateProcessTree(rootPID: proc.processIdentifier, graceSeconds: 0.5)
                    ActiveSubprocessRegistry.unregister(proc)
                    try? handle?.close()
                    cont.resume(returning: false)
                    return
                }
                ActiveSubprocessRegistry.unregister(proc)
                try? handle?.close()
                cont.resume(returning: proc.terminationStatus == 0)
            }
        }
    }

    private static func escapeHTML(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func renderPDFBodyHTML(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.contains("<p>") || trimmed.contains("<h1>") || trimmed.contains("<h2>") || trimmed.contains("<ul>") || trimmed.contains("<div") {
            return trimmed
        }
        // Lightweight Markdown -> HTML converter for clean PDF output
        var out: [String] = []
        var inList = false
        var inOrdered = false
        var inCode = false
        var codeBuf: [String] = []

        func closeLists() {
            if inList { out.append("</ul>"); inList = false }
            if inOrdered { out.append("</ol>"); inOrdered = false }
        }
        func inlineMD(_ s: String) -> String {
            var x = escapeHTML(s)
            x = x.replacingOccurrences(of: #"\*\*([^*]+)\*\*"#, with: "<strong>$1</strong>", options: .regularExpression)
            x = x.replacingOccurrences(of: #"\*([^*]+)\*"#, with: "<em>$1</em>", options: .regularExpression)
            x = x.replacingOccurrences(of: #"`([^`]+)`"#, with: "<code>$1</code>", options: .regularExpression)
            return x
        }

        for line in raw.components(separatedBy: "\n") {
            if line.hasPrefix("```") {
                closeLists()
                if inCode {
                    out.append("<pre><code>\(escapeHTML(codeBuf.joined(separator: "\n")))</code></pre>")
                    codeBuf = []
                    inCode = false
                } else {
                    inCode = true
                }
                continue
            }
            if inCode { codeBuf.append(line); continue }
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.isEmpty { closeLists(); continue }
            if t.hasPrefix("### ") { closeLists(); out.append("<h3>\(inlineMD(String(t.dropFirst(4))))</h3>") }
            else if t.hasPrefix("## ") { closeLists(); out.append("<h2>\(inlineMD(String(t.dropFirst(3))))</h2>") }
            else if t.hasPrefix("# ") { closeLists(); out.append("<h1>\(inlineMD(String(t.dropFirst(2))))</h1>") }
            else if t.hasPrefix("> ") { closeLists(); out.append("<blockquote>\(inlineMD(String(t.dropFirst(2))))</blockquote>") }
            else if t.hasPrefix("- ") || t.hasPrefix("* ") {
                if inOrdered { out.append("</ol>"); inOrdered = false }
                if !inList { out.append("<ul>"); inList = true }
                out.append("<li>\(inlineMD(String(t.dropFirst(2))))</li>")
            } else if let m = t.range(of: #"^\d+\.\s+"#, options: .regularExpression) {
                if inList { out.append("</ul>"); inList = false }
                if !inOrdered { out.append("<ol>"); inOrdered = true }
                out.append("<li>\(inlineMD(String(t[m.upperBound...])))</li>")
            } else {
                closeLists()
                out.append("<p>\(inlineMD(t))</p>")
            }
        }
        closeLists()
        if inCode { out.append("<pre><code>\(escapeHTML(codeBuf.joined(separator: "\n")))</code></pre>") }
        return out.joined(separator: "\n")
    }

    // MARK: - Unified diff helper

    static func makeUnifiedDiff(relPath: String, oldText: String, newText: String, maxLines: Int = 160) -> String {
        let oldLines = oldText.isEmpty ? [] : oldText.components(separatedBy: "\n")
        let newLines = newText.isEmpty ? [] : newText.components(separatedBy: "\n")
        let diff = newLines.difference(from: oldLines)
        var out = ["--- a/\(relPath)", "+++ b/\(relPath)", "@@ -\(oldLines.count) +\(newLines.count) @@"]
        if oldLines.isEmpty {
            for line in newLines { out.append("+\(line)") }
        } else {
            var removed = Set<Int>()
            var inserted: [Int: String] = [:]
            for ch in diff {
                switch ch {
                case .remove(let off, _, _): removed.insert(off)
                case .insert(let off, let el, _): inserted[off] = el
                }
            }
            let maxCount = max(oldLines.count, newLines.count)
            var i = 0, j = 0
            while i < oldLines.count || j < newLines.count {
                if removed.contains(i) {
                    out.append("-\(oldLines[i])")
                    i += 1
                } else if let ins = inserted[j] {
                    out.append("+\(ins)")
                    j += 1
                } else if i < oldLines.count && j < newLines.count {
                    out.append(" \(oldLines[i])")
                    i += 1; j += 1
                } else if i < oldLines.count {
                    out.append("-\(oldLines[i])")
                    i += 1
                } else if j < newLines.count {
                    out.append("+\(newLines[j])")
                    j += 1
                }
                if out.count > maxCount * 3 + 20 || out.count >= maxLines { break }
            }
        }
        if out.count > maxLines {
            out = Array(out.prefix(maxLines)) + ["... (\(out.count - maxLines) more lines)"]
        }
        return out.joined(separator: "\n")
    }

    // MARK: - Helpers

    static func truncate(_ text: String, _ limit: Int, workspaceURL: URL? = nil) -> String {
        if text.count <= limit { return text }
        let half = limit / 2
        if let ws = workspaceURL {
            let dir = ws.appendingPathComponent(".darkmatter/tool_outputs", isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let filename = "\(UUID().uuidString.prefix(12)).txt"
                let fileURL = dir.appendingPathComponent(filename)
                try text.write(to: fileURL, atomically: true, encoding: .utf8)
                let relPath = ".darkmatter/tool_outputs/\(filename)"
                return String(text.prefix(half))
                    + "\n... [truncated \(text.count - limit) chars — full output saved to \(relPath); use read_file with start_line/end_line to inspect] ...\n"
                    + String(text.suffix(limit - half))
            } catch {
                // fall through to inline truncation
            }
        }
        return String(text.prefix(half)) + "\n... [truncated \(text.count - limit) chars] ...\n" + String(text.suffix(limit - half))
    }

    private static func ok(_ obj: [String: Any], summary: String) -> ToolExecutionResult {
        ToolExecutionResult(ok: true, contentJSON: jsonString(obj), summary: summary)
    }

    private static func err(_ message: String) -> ToolExecutionResult {
        var r = ToolExecutionResult(ok: false, contentJSON: jsonString(["error": message]), summary: String(message.prefix(120)))
        r.errorText = message
        return r
    }

    static func jsonString(_ obj: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys, .withoutEscapingSlashes]) else {
            return "{}"
        }
        return String(decoding: data, as: UTF8.self)
    }
}
