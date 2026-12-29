import AppKit
import Foundation
import SwiftUI

@MainActor
final class AgentStore: ObservableObject {
    @Published var workspaceURL: URL
    @Published var fileTree: [FileNode] = []
    @Published var artifacts: [ArtifactItem] = []

    @Published var messages: [UIMessage] = []
    @Published var planSteps: [PlanStep] = []
    @Published var changes: [FileChangeRecord] = []
    @Published var changedPaths: Set<String> = []

    @Published var conversations: [ConversationSummary] = []
    @Published var currentConvId: String? = nil
    @Published var currentConvTitle: String = "New Chat"

    @Published var selectedModel: String = ""
    @Published var permissionMode: PermissionMode = .ask
    @Published var selectedPreset: EnginePreset = .m4Chat
    @Published var enableWeb: Bool = true
    @Published var enableFiles: Bool = true
    @Published var enableShell: Bool = true
    @Published var enableThinking: Bool = true
    @Published var reasoningLevel: ReasoningLevel = .low

    @Published var isRunning: Bool = false
    @Published var statusText: String = "Ready"
    @Published var latestMetrics: String = "Ready"
    @Published var pendingApproval: PendingApprovalItem? = nil

    @Published var showInspector: Bool = false
    @Published var showSettings: Bool = false
    @Published var showFreefall: Bool = false
    @Published var inspectorTab: InspectorTab = .editor
    @Published var openFilePath: String = ""
    @Published var openFileContent: String = ""
    @Published var openFileIsDirty: Bool = false
    @Published var previewMarkdown: Bool = false
    @Published var saveFlash: Bool = false

    let engine = EngineManager()
    let freefall = FreefallController()

    private var apiHistory: [SavedMessage] = []
    private var runTask: Task<Void, Never>? = nil
    private var approvalContinuation: CheckedContinuation<ApprovalDecision, Never>? = nil
    private var allowAllThisTurn: Bool = false

    static let stateDir: URL = EngineManager.splashSupportDir.appendingPathComponent("DarkMatter")
    static let convsDir: URL = stateDir.appendingPathComponent("conversations")
    static let configFile: URL = stateDir.appendingPathComponent("config.json")

    init() {
        let defaultWS = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gemini/antigravity/scratch/anderssplash")
        if FileManager.default.fileExists(atPath: defaultWS.path) {
            workspaceURL = defaultWS
        } else {
            workspaceURL = FileManager.default.homeDirectoryForCurrentUser
        }
        try? FileManager.default.createDirectory(at: Self.convsDir, withIntermediateDirectories: true)
        loadConfig()
        refreshTree()
        refreshConversations()
    }

    // MARK: - Config & persistence

    private func loadConfig() {
        guard let data = try? Data(contentsOf: Self.configFile),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        if let ws = obj["workspace"] as? String, FileManager.default.fileExists(atPath: ws) {
            workspaceURL = URL(fileURLWithPath: ws)
        }
        if let url = obj["splash_url"] as? String, !url.isEmpty {
            engine.splashURL = url
        }
        if let rawEffort = obj["reasoning_level"] as? String,
           let parsed = ReasoningLevel(rawValue: rawEffort) {
            reasoningLevel = parsed
        }
    }

    func saveConfig() {
        let obj: [String: Any] = [
            "workspace": workspaceURL.path,
            "splash_url": engine.splashURL,
            "reasoning_level": reasoningLevel.rawValue
        ]
        if let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted]) {
            try? data.write(to: Self.configFile)
        }
    }

    func pickWorkspace() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Open Workspace"
        panel.directoryURL = workspaceURL
        if panel.runModal() == .OK, let url = panel.url {
            workspaceURL = url
            saveConfig()
            refreshTree()
        }
    }

    func refreshTree() {
        let root = workspaceURL
        fileTree = Self.buildTree(at: root, root: root, depth: 1, maxDepth: 3)
        refreshArtifacts()
    }

    private static func buildTree(at dir: URL, root: URL, depth: Int, maxDepth: Int) -> [FileNode] {
        guard depth <= maxDepth,
              let kids = try? FileManager.default.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
              ) else { return [] }
        let sorted = kids.sorted { a, b in
            let ad = (try? a.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            let bd = (try? b.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if ad != bd { return ad }
            return a.lastPathComponent.lowercased() < b.lastPathComponent.lowercased()
        }
        return sorted.compactMap { url in
            if ToolEngine.skipDirs.contains(url.lastPathComponent) { return nil }
            let vals = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
            let isDir = vals?.isDirectory ?? false
            let rel = ToolEngine.relativePath(workspace: root, url: url)
            let children = isDir ? buildTree(at: url, root: root, depth: depth + 1, maxDepth: maxDepth) : nil
            return FileNode(
                name: url.lastPathComponent,
                path: rel,
                isDirectory: isDir,
                sizeBytes: Int64(vals?.fileSize ?? 0),
                children: children
            )
        }
    }

    func refreshArtifacts() {
        let dir = workspaceURL.appendingPathComponent(".darkmatter/artifacts")
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.contentModificationDateKey]
        ) else {
            artifacts = []
            return
        }
        artifacts = files.filter { $0.pathExtension.lowercased() == "md" }.compactMap { url in
            let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
            let title = url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "-", with: " ").capitalized
            return ArtifactItem(title: title, path: ToolEngine.relativePath(workspace: workspaceURL, url: url), updatedAt: date)
        }.sorted { $0.updatedAt > $1.updatedAt }
    }

    func openFile(relPath: String, renderMarkdown: Bool = false) {
        guard let target = try? ToolEngine.resolveWorkspaceURL(workspace: workspaceURL, rawPath: relPath),
              let data = try? Data(contentsOf: target),
              !data.prefix(4096).contains(0) else { return }
        openFilePath = ToolEngine.relativePath(workspace: workspaceURL, url: target)
        openFileContent = String(decoding: data.prefix(512 * 1024), as: UTF8.self)
        openFileIsDirty = false
        previewMarkdown = renderMarkdown && openFilePath.lowercased().hasSuffix(".md")
        inspectorTab = .editor
        showInspector = true
    }

    func saveOpenFile() {
        guard !openFilePath.isEmpty,
              let target = try? ToolEngine.resolveWorkspaceURL(workspace: workspaceURL, rawPath: openFilePath) else { return }
        try? FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? openFileContent.write(to: target, atomically: true, encoding: .utf8)
        openFileIsDirty = false
        saveFlash = true
        refreshTree()
        Task {
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            saveFlash = false
        }
    }

    // MARK: - Conversations

    func refreshConversations() {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: Self.convsDir,
            includingPropertiesForKeys: [.contentModificationDateKey]
        ) else {
            conversations = []
            return
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        conversations = files.filter { $0.pathExtension == "json" }.compactMap { url in
            guard let data = try? Data(contentsOf: url),
                  let rec = try? decoder.decode(ConversationRecord.self, from: data) else { return nil }
            return ConversationSummary(
                id: rec.id, title: rec.title, updatedAt: rec.updatedAt,
                workspacePath: rec.workspacePath, messageCount: rec.messages.count
            )
        }.sorted { $0.updatedAt > $1.updatedAt }
    }

    func saveCurrentConversation() {
        let id = currentConvId ?? String(UUID().uuidString.prefix(12))
        currentConvId = id
        let rec = ConversationRecord(
            id: id,
            title: currentConvTitle,
            updatedAt: Date(),
            workspacePath: workspaceURL.path,
            messages: apiHistory
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(rec) {
            try? data.write(to: Self.convsDir.appendingPathComponent("\(id).json"))
        }
        refreshConversations()
    }

    func loadConversation(_ id: String) {
        let url = Self.convsDir.appendingPathComponent("\(id).json")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: url),
              let rec = try? decoder.decode(ConversationRecord.self, from: data) else { return }
        stopGeneration()
        currentConvId = rec.id
        currentConvTitle = rec.title
        apiHistory = rec.messages
        // Group consecutive assistant/tool steps from the same turn into a single compact UIMessage.
        var grouped: [UIMessage] = []
        var activeAssistant: UIMessage? = nil
        for m in rec.messages {
            switch m.role {
            case "user":
                if let pending = activeAssistant { grouped.append(pending); activeAssistant = nil }
                grouped.append(UIMessage(role: .user, text: m.content ?? ""))
            case "assistant":
                let tcs = (m.tool_calls ?? []).map {
                    ToolCallItem(id: $0.id, name: $0.function.name, argumentsJSON: $0.function.arguments, ok: true, summary: "Done")
                }
                if var cur = activeAssistant {
                    if let rc = m.reasoning_content, !rc.isEmpty {
                        cur.reasoning = cur.reasoning.isEmpty ? rc : cur.reasoning + "\n\n" + rc
                    }
                    cur.toolCalls.append(contentsOf: tcs)
                    if let c = m.content, !c.isEmpty { cur.text = c }
                    activeAssistant = cur
                } else {
                    activeAssistant = UIMessage(role: .assistant, text: m.content ?? "", reasoning: m.reasoning_content ?? "", toolCalls: tcs)
                }
            default:
                continue
            }
        }
        if let pending = activeAssistant { grouped.append(pending) }
        messages = grouped
    }

    func deleteConversation(_ id: String) {
        try? FileManager.default.removeItem(at: Self.convsDir.appendingPathComponent("\(id).json"))
        if currentConvId == id { newChat() }
        refreshConversations()
    }

    func newChat() {
        stopGeneration()
        currentConvId = nil
        currentConvTitle = "New Chat"
        apiHistory = []
        messages = []
        planSteps = []
        latestMetrics = "Ready"
    }

    // MARK: - Approvals & Stop

    func resolveApproval(_ decision: ApprovalDecision) {
        pendingApproval = nil
        if decision == .allowTurn {
            allowAllThisTurn = true
            approvalContinuation?.resume(returning: .allowOnce)
        } else {
            approvalContinuation?.resume(returning: decision)
        }
        approvalContinuation = nil
    }

    func stopGeneration() {
        runTask?.cancel()
        runTask = nil
        if let cont = approvalContinuation {
            approvalContinuation = nil
            pendingApproval = nil
            cont.resume(returning: .deny)
        }
        ActiveSubprocessRegistry.terminateAll()
        isRunning = false
        statusText = "Stopped"
        if let idx = messages.indices.last, messages[idx].isStreaming {
            messages[idx].isStreaming = false
        }
    }

    private var didShutDown = false

    /// Complete teardown called when DarkMatter closes/quits: cancels tasks, stops Freefall/mic/overlay, kills tool subprocesses, and frees Splash port.
    func shutdownAll() {
        guard !didShutDown else { return }
        didShutDown = true
        freefall.shutdownAll()
        stopGeneration()
        engine.shutdownSync()
    }

    // MARK: - Agent Loop (Streaming OpenAI SSE to Splash)

    func sendPrompt(_ rawText: String) {
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isRunning else { return }

        if apiHistory.isEmpty {
            currentConvTitle = String(text.prefix(44)) + (text.count > 44 ? "…" : "")
        }
        apiHistory.append(SavedMessage(role: "user", content: text))
        messages.append(UIMessage(role: .user, text: text))

        allowAllThisTurn = false
        isRunning = true
        statusText = "Connecting to Splash…"

        runTask = Task { [weak self] in
            await self?.runAgentLoop()
        }
    }

    private func systemPrompt() -> String {
        var caps: [String] = []
        if enableFiles {
            caps.append(permissionMode == .readonly ? "inspect/search workspace files (read-only)" : "create, read, edit, search, and delete workspace files")
        }
        if enableShell && permissionMode != .readonly {
            caps.append("run zsh commands inside the workspace")
        }
        if enableWeb {
            caps.append("search the live internet (web_search) and fetch pages (fetch_url)")
        }
        let capText = caps.isEmpty ? "chat only" : caps.joined(separator: "; ")
        return """
        You are DarkMatter, a native macOS agentic coding & research assistant running locally on Apple Silicon.
        OS: macOS | Workspace: \(workspaceURL.path)
        Mode: \(permissionMode.rawValue) | Capabilities: \(capText)

        Guidelines:
        - For multi-step tasks, call update_plan first and update step statuses as you work.
        - Read files before editing them. Use write_file for new files and edit_file for targeted changes.
        - For current facts or documentation, call web_search and fetch_url and cite URLs.
        - Verify code changes with run_command when shell tools are enabled.
        - To generate a PDF document, ALWAYS call create_pdf in a single step instead of searching for Chrome or writing scripts.
        - Save long markdown plans or reports with save_artifact.
        - Keep responses concise and well structured.
        """
    }

    private func runAgentLoop() async {
        defer {
            isRunning = false
            pendingApproval = nil
            saveCurrentConversation()
        }

        let base = engine.splashURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let endpoint = URL(string: "\(base)/v1/chat/completions") else {
            appendError("Invalid Splash URL: \(engine.splashURL)")
            return
        }

        let tools = ToolEngine.toolSchemas(
            enableFiles: enableFiles,
            enableShell: enableShell,
            enableWeb: enableWeb,
            mode: permissionMode
        )

        var working: [[String: Any]] = [["role": "system", "content": systemPrompt()]]
        for m in apiHistory {
            var dict: [String: Any] = ["role": m.role]
            dict["content"] = m.content ?? ""
            if let rc = m.reasoning_content, !rc.isEmpty { dict["reasoning_content"] = rc }
            if let tcs = m.tool_calls, !tcs.isEmpty {
                dict["tool_calls"] = tcs.map {
                    ["id": $0.id, "type": $0.type, "function": ["name": $0.function.name, "arguments": $0.function.arguments]]
                }
            }
            if let tid = m.tool_call_id { dict["tool_call_id"] = tid }
            if let nm = m.name { dict["name"] = nm }
            working.append(dict)
        }

        // Single UIMessage shared across all steps of this turn so repeated "Thought · 1 tool call" rows collapse into ONE compact menu.
        let turnStart = Date()
        let msgIndex = messages.count
        messages.append(UIMessage(role: .assistant, isStreaming: true, startedAt: turnStart))
        var combinedReasoning = ""
        var finalVisibleText = ""

        for step in 1...16 {
            if Task.isCancelled { break }
            statusText = step == 1 ? L10n.thinking : L10n.preparingTools(messages[msgIndex].toolCalls.count)
            messages[msgIndex].isStreaming = true

            var payload: [String: Any] = [
                "messages": working,
                "stream": true,
                "stream_options": ["include_usage": true],
                "temperature": 0.2,
                "max_tokens": 8192,
                // Always send explicit reasoning effort so models like Inkling-2-Mini don't default to "high".
                "reasoning_effort": enableThinking ? reasoningLevel.apiValue : "none"
            ]
            if !selectedModel.isEmpty { payload["model"] = selectedModel }
            if !tools.isEmpty {
                // Deterministic tool order & NO frequency/presence penalty (per Splash docs/api.md).
                payload["tools"] = tools
                payload["tool_choice"] = "auto"
            }

            var req = URLRequest(url: endpoint, timeoutInterval: 300)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
            req.setValue("Bearer darkmatter-local", forHTTPHeaderField: "Authorization")
            req.httpBody = try? JSONSerialization.data(withJSONObject: payload)

            let tStart = Date()
            var tFirst: Date? = nil
            var reasoningBuf = ""
            var contentBuf = ""
            var inInlineThink = false
            var toolChunks: [Int: (id: String, name: String, args: String)] = [:]
            var completionTokens = 0
            var approxTokens = 0

            do {
                let (bytes, resp) = try await URLSession.shared.bytes(for: req)
                if let http = resp as? HTTPURLResponse, http.statusCode != 200 {
                    var errBody = ""
                    for try await line in bytes.lines { errBody += line }
                    messages[msgIndex].isStreaming = false
                    messages[msgIndex].errorText = "Splash HTTP \(http.statusCode): \(String(errBody.prefix(400)))"
                    return
                }

                for try await line in bytes.lines {
                    if Task.isCancelled { break }
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    guard trimmed.hasPrefix("data:") else { continue }
                    let dataStr = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
                    if dataStr == "[DONE]" { break }
                    guard let data = dataStr.data(using: .utf8),
                          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }

                    if let usage = obj["usage"] as? [String: Any], let ct = usage["completion_tokens"] as? Int {
                        completionTokens = ct
                    }
                    guard let choices = obj["choices"] as? [[String: Any]],
                          let delta = choices.first?["delta"] as? [String: Any] else { continue }

                    if let rc = delta["reasoning_content"] as? String, !rc.isEmpty {
                        if tFirst == nil { tFirst = Date() }
                        reasoningBuf += rc
                        approxTokens += 1
                        let sep = combinedReasoning.isEmpty ? "" : "\n\n---\n\n"
                        messages[msgIndex].reasoning = combinedReasoning + sep + reasoningBuf
                    }

                    if let txt = delta["content"] as? String, !txt.isEmpty {
                        if tFirst == nil { tFirst = Date() }
                        let split = splitInlineThink(txt, inThink: inInlineThink)
                        inInlineThink = split.inThink
                        if !split.reasoning.isEmpty {
                            reasoningBuf += split.reasoning
                            approxTokens += 1
                            let sep = combinedReasoning.isEmpty ? "" : "\n\n---\n\n"
                            messages[msgIndex].reasoning = combinedReasoning + sep + reasoningBuf
                        }
                        if !split.visible.isEmpty {
                            contentBuf += split.visible
                            approxTokens += 1
                            messages[msgIndex].text = finalVisibleText.isEmpty ? contentBuf : contentBuf
                        }
                    }

                    if let tcs = delta["tool_calls"] as? [[String: Any]] {
                        if tFirst == nil { tFirst = Date() }
                        for tc in tcs {
                            let idx = (tc["index"] as? Int) ?? 0
                            var cur = toolChunks[idx] ?? (id: "", name: "", args: "")
                            if let id = tc["id"] as? String, !id.isEmpty { cur.id = id }
                            if let fn = tc["function"] as? [String: Any] {
                                if let n = fn["name"] as? String { cur.name += n }
                                if let a = fn["arguments"] as? String { cur.args += a; approxTokens += 1 }
                            }
                            toolChunks[idx] = cur
                        }
                    }
                }
            } catch {
                if Task.isCancelled { break }
                messages[msgIndex].isStreaming = false
                messages[msgIndex].errorText = "Cannot reach Splash at \(engine.splashURL). Start Splash.app or launch a model from the Engine tab.\n(\(error.localizedDescription))"
                statusText = "Offline"
                return
            }

            let now = Date()
            messages[msgIndex].elapsedSeconds = max(1, Int(now.timeIntervalSince(turnStart)))
            if !reasoningBuf.isEmpty {
                combinedReasoning = combinedReasoning.isEmpty ? reasoningBuf : combinedReasoning + "\n\n---\n\n" + reasoningBuf
                messages[msgIndex].reasoning = combinedReasoning
            }
            if !contentBuf.isEmpty { finalVisibleText = contentBuf }
            let ttftMs = Int((tFirst ?? now).timeIntervalSince(tStart) * 1000)
            let decodeSecs = max(0.001, now.timeIntervalSince(tFirst ?? tStart))
            let tokCount = completionTokens > 0 ? completionTokens : approxTokens
            let tokS = tokCount > 0 ? (Double(tokCount) / decodeSecs) : 0
            let metric = String(format: "%.1f tok/s · TTFT %dms · %d tok", tokS, ttftMs, tokCount)
            messages[msgIndex].metricsText = metric
            latestMetrics = metric

            // Assemble tool calls
            let sortedCalls: [SavedToolCall] = toolChunks.keys.sorted().compactMap { idx in
                guard let slot = toolChunks[idx], !slot.name.isEmpty else { return nil }
                let id = slot.id.isEmpty ? "call_\(UUID().uuidString.prefix(10))" : slot.id
                return SavedToolCall(id: id, type: "function", function: .init(name: slot.name, arguments: slot.args.isEmpty ? "{}" : slot.args))
            }

            // Record assistant message preserving reasoning_content for Qwen3.8/Qwen4!
            let savedAssistant = SavedMessage(
                role: "assistant",
                content: contentBuf,
                reasoning_content: reasoningBuf.isEmpty ? nil : reasoningBuf,
                tool_calls: sortedCalls.isEmpty ? nil : sortedCalls
            )
            apiHistory.append(savedAssistant)

            var asstDict: [String: Any] = ["role": "assistant", "content": contentBuf]
            if !reasoningBuf.isEmpty { asstDict["reasoning_content"] = reasoningBuf }
            if !sortedCalls.isEmpty {
                asstDict["tool_calls"] = sortedCalls.map {
                    ["id": $0.id, "type": $0.type, "function": ["name": $0.function.name, "arguments": $0.function.arguments]]
                }
            }
            working.append(asstDict)

            if sortedCalls.isEmpty || Task.isCancelled {
                messages[msgIndex].isStreaming = false
                statusText = "Ready"
                break
            }
            // Clear intermediate pre-tool prose from the final message slot until the final answer arrives.
            if !contentBuf.isEmpty && sortedCalls.count > 0 {
                finalVisibleText = ""
            }

            // Execute tools sequentially so approvals and diffs stay ordered.
            for call in sortedCalls {
                if Task.isCancelled { break }
                let tcIndex = messages[msgIndex].toolCalls.count
                messages[msgIndex].toolCalls.append(
                    ToolCallItem(id: call.id, name: call.function.name, argumentsJSON: call.function.arguments)
                )

                guard let argsData = call.function.arguments.data(using: .utf8),
                      let argsObj = try? JSONSerialization.jsonObject(with: argsData) as? [String: Any] else {
                    let errJSON = #"{"error":"Invalid JSON arguments"}"#
                    messages[msgIndex].toolCalls[tcIndex].ok = false
                    messages[msgIndex].toolCalls[tcIndex].summary = "Invalid JSON arguments"
                    appendToolResult(call: call, content: errJSON, working: &working)
                    continue
                }

                var approved = true
                if ToolEngine.needsApproval(call.function.name, mode: permissionMode) && !allowAllThisTurn {
                    statusText = "Waiting for approval: \(call.function.name)"
                    pendingApproval = PendingApprovalItem(
                        id: UUID().uuidString,
                        callId: call.id,
                        toolName: call.function.name,
                        argumentsJSON: call.function.arguments
                    )
                    let decision = await withCheckedContinuation { cont in
                        approvalContinuation = cont
                    }
                    approved = (decision == .allowOnce)
                }

                if !approved {
                    messages[msgIndex].toolCalls[tcIndex].ok = false
                    messages[msgIndex].toolCalls[tcIndex].summary = "Denied by user"
                    appendToolResult(call: call, content: #"{"error":"User denied permission to run this tool."}"#, working: &working)
                    continue
                }

                statusText = "Running \(call.function.name)…"
                let tTool = Date()
                let res = await ToolEngine.execute(name: call.function.name, args: argsObj, workspace: workspaceURL)
                let durMs = Int(Date().timeIntervalSince(tTool) * 1000)

                messages[msgIndex].toolCalls[tcIndex].ok = res.ok
                messages[msgIndex].toolCalls[tcIndex].summary = res.summary
                messages[msgIndex].toolCalls[tcIndex].durationMs = durMs
                messages[msgIndex].toolCalls[tcIndex].diff = res.diff
                messages[msgIndex].toolCalls[tcIndex].changedPath = res.changedPath
                messages[msgIndex].toolCalls[tcIndex].changeKind = res.changeKind
                messages[msgIndex].toolCalls[tcIndex].sources = res.sources
                messages[msgIndex].toolCalls[tcIndex].command = res.command
                messages[msgIndex].toolCalls[tcIndex].stdout = res.stdout
                messages[msgIndex].toolCalls[tcIndex].stderr = res.stderr
                messages[msgIndex].toolCalls[tcIndex].exitCode = res.exitCode
                messages[msgIndex].toolCalls[tcIndex].errorText = res.errorText
                messages[msgIndex].toolCalls[tcIndex].pdfPath = res.pdfPath
                if res.diff != nil || !res.sources.isEmpty || res.command != nil || res.pdfPath != nil {
                    messages[msgIndex].toolCalls[tcIndex].expanded = (res.pdfPath != nil)
                }

                if let steps = res.planSteps { planSteps = steps }
                if let path = res.changedPath {
                    changedPaths.insert(path)
                    changes.removeAll { $0.path == path }
                    changes.insert(FileChangeRecord(id: UUID().uuidString, path: path, kind: res.changeKind ?? "modified", diff: res.diff ?? "", updatedAt: Date()), at: 0)
                    refreshTree()
                }
                if let art = res.artifact {
                    refreshArtifacts()
                    openFile(relPath: art.path, renderMarkdown: true)
                }

                appendToolResult(call: call, content: res.contentJSON, working: &working)
            }
        }
        messages[msgIndex].isStreaming = false
        messages[msgIndex].elapsedSeconds = max(1, Int(Date().timeIntervalSince(turnStart)))
    }

    private func appendToolResult(call: SavedToolCall, content: String, working: inout [[String: Any]]) {
        apiHistory.append(SavedMessage(role: "tool", content: content, tool_call_id: call.id, name: call.function.name))
        working.append(["role": "tool", "tool_call_id": call.id, "name": call.function.name, "content": content])
    }

    private func appendError(_ text: String) {
        messages.append(UIMessage(role: .assistant, errorText: text))
    }

    private func splitInlineThink(_ text: String, inThink: Bool) -> (reasoning: String, visible: String, inThink: Bool) {
        var rOut = ""
        var vOut = ""
        var state = inThink
        var remaining = text[...]
        while !remaining.isEmpty {
            if state {
                if let rng = remaining.range(of: "</think>") {
                    rOut += remaining[..<rng.lowerBound]
                    remaining = remaining[rng.upperBound...]
                    state = false
                } else {
                    rOut += remaining
                    break
                }
            } else {
                if let rng = remaining.range(of: "<think>") {
                    vOut += remaining[..<rng.lowerBound]
                    remaining = remaining[rng.upperBound...]
                    state = true
                } else {
                    vOut += remaining
                    break
                }
            }
        }
        return (rOut, vOut, state)
    }
}
