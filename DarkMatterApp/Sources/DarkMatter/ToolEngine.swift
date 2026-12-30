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
    var errorText: String? = nil
}

enum ActiveSubprocessRegistry {
    private static let lock = NSLock()
    private static var active: [ObjectIdentifier: Process] = [:]

    static func register(_ proc: Process) {
        lock.lock()
        active[ObjectIdentifier(proc)] = proc
        lock.unlock()
    }

    static func unregister(_ proc: Process) {
        lock.lock()
        active.removeValue(forKey: ObjectIdentifier(proc))
        lock.unlock()
    }

    static func terminateAll() {
        lock.lock()
        let procs = Array(active.values)
        active.removeAll()
        lock.unlock()
        for proc in procs where proc.isRunning {
            EngineManager.terminateProcessTree(rootPID: proc.processIdentifier, graceSeconds: 0.5)
        }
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
        case "list_dir", "read_file", "search_files": return "files_read"
        case "list_class_materials", "search_class_materials", "read_class_material": return "class_read"
        case "write_file", "edit_file", "delete_file", "save_artifact", "create_pdf": return "files_write"
        case "run_command": return "shell"
        case "web_search", "fetch_url": return "web"
        default: return "shell"
        }
    }

    static func needsApproval(_ name: String, mode: PermissionMode) -> Bool {
        if mode != .ask { return false }
        let group = classify(name)
        return group == "files_write" || group == "shell"
    }

    static func toolSchemas(
        enableFiles: Bool,
        enableShell: Bool,
        enableWeb: Bool,
        mode: PermissionMode,
        hasActiveClass: Bool = false
    ) -> [[String: Any]] {
        let readonly = (mode == .readonly)
        let all: [[String: Any]] = [
            spec("list_dir", "List files and subdirectories inside the active workspace.", [
                "path": ["type": "string", "description": "Relative path within workspace (default '.')."],
                "max_depth": ["type": "integer", "description": "Recursion depth (1-4, default 2)."]
            ], required: []),
            spec("read_file", "Read a text file from the workspace with line numbers.", [
                "path": ["type": "string", "description": "Relative file path within workspace."],
                "start_line": ["type": "integer", "description": "1-based start line (default 1)."],
                "end_line": ["type": "integer", "description": "1-based inclusive end line (default 250)."]
            ], required: ["path"]),
            spec("search_files", "Search for text or regex across workspace files.", [
                "query": ["type": "string", "description": "Text or regex to search for."],
                "path": ["type": "string", "description": "Relative directory to search (default '.')."],
                "file_pattern": ["type": "string", "description": "Optional filename substring or extension like '.swift' or '.py'."]
            ], required: ["query"]),
            spec("write_file", "Create a new file or overwrite an existing file in the workspace. Parent folders are created automatically.", [
                "path": ["type": "string", "description": "Relative file path within workspace."],
                "content": ["type": "string", "description": "Full text content to write."],
                "overwrite": ["type": "boolean", "description": "Allow replacing existing file (default true)."]
            ], required: ["path", "content"]),
            spec("edit_file", "Edit an existing workspace file by replacing an exact unique snippet.", [
                "path": ["type": "string", "description": "Relative file path within workspace."],
                "target": ["type": "string", "description": "Exact existing text to replace (must match once)."],
                "replacement": ["type": "string", "description": "New replacement text."]
            ], required: ["path", "target", "replacement"]),
            spec("delete_file", "Delete a file inside the workspace.", [
                "path": ["type": "string", "description": "Relative file path within workspace."]
            ], required: ["path"]),
            spec("run_command", "Run a zsh shell command inside the active workspace directory.", [
                "command": ["type": "string", "description": "Shell command to run."],
                "timeout": ["type": "integer", "description": "Timeout in seconds (1-120, default 30)."]
            ], required: ["command"]),
            spec("web_search", "Search the live internet and return titles, URLs, and snippets.", [
                "query": ["type": "string", "description": "Search query."],
                "max_results": ["type": "integer", "description": "Maximum results (1-10, default 6)."]
            ], required: ["query"]),
            spec("fetch_url", "Fetch a public HTTP/HTTPS URL and return clean readable text.", [
                "url": ["type": "string", "description": "Full http:// or https:// URL."],
                "max_chars": ["type": "integer", "description": "Max chars to return (default 6000, max 16000)."]
            ], required: ["url"]),
            spec("update_plan", "Update the visible task checklist in DarkMatter for multi-step tasks.", [
                "steps": [
                    "type": "array",
                    "description": "Ordered list of steps.",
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
            spec("save_artifact", "Save a markdown artifact (plan, report, summary) into .darkmatter/artifacts/ and display it in the Editor pane.", [
                "title": ["type": "string", "description": "Artifact title."],
                "filename": ["type": "string", "description": "Filename ending in .md."],
                "content": ["type": "string", "description": "Markdown content."]
            ], required: ["title", "filename", "content"]),
            spec("create_pdf", "Generate a polished, styled PDF document directly in one step from Markdown or HTML content (saves inside the workspace). Use this instead of scripting Chrome or bash.", [
                "path": ["type": "string", "description": "Output PDF path relative to workspace (e.g. 'report.pdf')."],
                "title": ["type": "string", "description": "Document title."],
                "content": ["type": "string", "description": "Document body in Markdown (recommended) or HTML."],
                "subtitle": ["type": "string", "description": "Optional subtitle or metadata line."],
                "page_size": ["type": "string", "enum": ["A4", "Letter"], "description": "Page size (default A4)."],
                "theme": ["type": "string", "enum": ["light", "dark"], "description": "Visual theme (default light)."]
            ], required: ["path", "title", "content"]),
            spec("list_class_materials", "List all PDF, PowerPoint (PPTX), Word (DOCX), and note files inside the active class folder.", [:], required: []),
            spec("search_class_materials", "Search inside all extracted slides, PDF pages, and Word documents of the active class folder (or pinned subfolder). Returns exact file + page/slide citations.", [
                "query": ["type": "string", "description": "Keywords or phrase to search for."],
                "folder": ["type": "string", "description": "Optional subfolder path to restrict search."],
                "file": ["type": "string", "description": "Optional filename filter."]
            ], required: ["query"]),
            spec("read_class_material", "Read extracted text from a specific class document (PDF pages, PPTX slides, Word text, or notes).", [
                "file": ["type": "string", "description": "Filename (or substring) from list_class_materials."],
                "start": ["type": "integer", "description": "1-based starting page or slide number (default 1)."],
                "max_chars": ["type": "integer", "description": "Max chars to return (default 7000, max 14000)."]
            ], required: ["file"])
        ]

        return all.filter { schema in
            guard let fn = schema["function"] as? [String: Any],
                  let name = fn["name"] as? String else { return false }
            switch classify(name) {
            case "plan": return true
            case "class_read": return hasActiveClass
            case "files_read": return enableFiles
            case "files_write": return enableFiles && !readonly
            case "shell": return enableShell && !readonly
            case "web": return enableWeb
            default: return false
            }
        }
    }

    private static func spec(_ name: String, _ description: String, _ properties: [String: Any], required: [String]) -> [String: Any] {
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
        activeSubfolder: String = ""
    ) async -> ToolExecutionResult {
        do {
            switch name {
            case "list_dir": return try listDir(args, workspace: workspace)
            case "read_file": return try readFile(args, workspace: workspace)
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
        return ok(["directory": rel, "entries": entries, "truncated": entries.count >= cap], summary: "Listed \(entries.count) items in \(rel)")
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
            ["path": rel, "start_line": start, "end_line": end, "total_lines": total, "content": truncate(numbered, 20000)],
            summary: "Read \(rel) (L\(start)–\(end) of \(total))"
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
        return ok(["query": query, "matches": matches, "truncated": matches.count >= 80], summary: "Found \(matches.count) matches for '\(query)'")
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
            summary: "\(existed ? "Updated" : "Created") \(rel) (\(lines) lines)"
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
        var res = ok(["path": rel, "edited": true], summary: "Edited \(rel)")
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
        var res = ok(["path": rel, "deleted": true], summary: "Deleted \(rel)")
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
        let timeout = max(1, min(120, (args["timeout"] as? Int) ?? 30))
        return await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/bin/zsh")
                proc.arguments = ["-c", command]
                proc.currentDirectoryURL = workspace
                let outPipe = Pipe()
                let errPipe = Pipe()
                proc.standardOutput = outPipe
                proc.standardError = errPipe

                let start = Date()
                do {
                    try proc.run()
                    ActiveSubprocessRegistry.register(proc)
                } catch {
                    cont.resume(returning: err("Failed to start command: \(error.localizedDescription)"))
                    return
                }

                let sem = DispatchSemaphore(value: 0)
                proc.terminationHandler = { _ in sem.signal() }
                if sem.wait(timeout: .now() + .seconds(timeout)) == .timedOut {
                    EngineManager.terminateProcessTree(rootPID: proc.processIdentifier, graceSeconds: 0.5)
                    ActiveSubprocessRegistry.unregister(proc)
                    cont.resume(returning: err("Command timed out after \(timeout)s: \(command)"))
                    return
                }
                ActiveSubprocessRegistry.unregister(proc)

                let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                let stdout = truncate(String(decoding: outData, as: UTF8.self), 14000)
                let stderr = truncate(String(decoding: errData, as: UTF8.self), 6000)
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
                    summary: "Exit \(code) (\(ms) ms): \(command.prefix(60))"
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
                    var res = ok(["query": query, "results": payload, "count": wiki.count, "source": "wikipedia_api"], summary: "Searched Wikipedia for '\(query)' (\(wiki.count) results)")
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
            var res = ok(["query": query, "results": payload, "count": sources.count], summary: "Searched '\(query)' (\(sources.count) results)")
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
            return ok(["url": rawURL, "content": out, "truncated": cleaned.count > maxChars], summary: "Fetched \(host) (\(out.count) chars)")
        } catch {
            return err("Failed to fetch URL: \(error.localizedDescription)")
        }
    }

    private static func httpGetText(url: URL, accept: String) async throws -> String {
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        req.setValue(accept, forHTTPHeaderField: "Accept")
        let (data, resp) = try await URLSession.shared.data(for: req)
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
        var res = ok(["completed": done, "total": steps.count], summary: "Updated plan (\(done)/\(steps.count) done)")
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
        var res = ok(["title": title, "path": rel, "bytes": content.utf8.count], summary: "Saved artifact: \(title)")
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
                    summary: "Created PDF \(rel) (\(EngineManager.humanBytes(sz)))"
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
                summary: "Created PDF \(rel) (\(EngineManager.humanBytes(sz)))"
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
                    ActiveSubprocessRegistry.register(proc)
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

    private static func truncate(_ text: String, _ limit: Int) -> String {
        if text.count <= limit { return text }
        return String(text.prefix(limit)) + "\n... [truncated \(text.count - limit) chars]"
    }

    private static func ok(_ obj: [String: Any], summary: String) -> ToolExecutionResult {
        ToolExecutionResult(ok: true, contentJSON: jsonString(obj), summary: summary)
    }

    private static func err(_ message: String) -> ToolExecutionResult {
        var r = ToolExecutionResult(ok: false, contentJSON: jsonString(["error": message]), summary: String(message.prefix(120)))
        r.errorText = message
        return r
    }

    private static func jsonString(_ obj: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys, .withoutEscapingSlashes]) else {
            return "{}"
        }
        return String(decoding: data, as: UTF8.self)
    }
}
