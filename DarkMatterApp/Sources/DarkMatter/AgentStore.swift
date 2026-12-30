import AppKit
import Foundation
import SwiftUI

struct ChatAttachment: Identifiable, Equatable {
    let id = UUID()
    let name: String
    let path: String
    let kind: String
    let extractedText: String
    let charCount: Int
}

@MainActor
final class AgentStore: ObservableObject {
    @Published var workspaceURL: URL
    @Published var recentWorkspaces: [URL] = []
    @Published var classes: [ClassFolder] = []
    @Published var selectedClassId: String? = nil
    @Published var selectedClassSubfolder: String = ""
    @Published var activeClassId: String? = nil
    @Published var activeClassSubfolder: String = ""
    @Published var attachedFiles: [ChatAttachment] = []
    @Published var showNewClassSheet: Bool = false
    @Published var showDriveSetupSheet: Bool = false
    @Published var fileTree: [FileNode] = []
    @Published var artifacts: [ArtifactItem] = []
    @Published var documentHistory: [DocumentHistoryItem] = []
    @Published var performanceRuns: [PerformanceRunRecord] = []
    @Published var lastTokPerSec: Double = 0
    @Published var lastTTFTMs: Int = 0
    @Published var lastTokens: Int = 0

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

    @Published var sidebarSection: SidebarSection = .chat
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
    let splashUpdater = SplashUpdateManager()

    private var apiHistory: [SavedMessage] = []
    private var runTask: Task<Void, Never>? = nil
    private var approvalContinuation: CheckedContinuation<ApprovalDecision, Never>? = nil
    private var allowAllThisTurn: Bool = false

    static let stateDir: URL = EngineManager.splashSupportDir.appendingPathComponent("DarkMatter")
    static let convsDir: URL = stateDir.appendingPathComponent("conversations")
    static let classesRootDir: URL = stateDir.appendingPathComponent("classes")
    static let classesFile: URL = stateDir.appendingPathComponent("classes.json")
    static let configFile: URL = stateDir.appendingPathComponent("config.json")
    static let perfFile: URL = stateDir.appendingPathComponent("performance.json")
    static let docsFile: URL = stateDir.appendingPathComponent("documents.json")

    var activeClass: ClassFolder? {
        guard let id = activeClassId else { return nil }
        return classes.first { $0.id == id }
    }

    var selectedClass: ClassFolder? {
        guard let id = selectedClassId else { return classes.first }
        return classes.first { $0.id == id }
    }

    init() {
        let defaultWS = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gemini/antigravity/scratch/anderssplash")
        if FileManager.default.fileExists(atPath: defaultWS.path) {
            workspaceURL = defaultWS
        } else {
            workspaceURL = FileManager.default.homeDirectoryForCurrentUser
        }
        try? FileManager.default.createDirectory(at: Self.convsDir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: Self.classesRootDir, withIntermediateDirectories: true)
        loadConfig()
        ensureRecentWorkspace(workspaceURL)
        loadClasses()
        loadPerformanceRuns()
        loadDocumentHistory()
        refreshTree()
        scanWorkspaceDocuments()
        refreshConversations()
        if selectedModel.isEmpty {
            let preferred = Self.preferredDefaultModel(shared: engine.sharedModels, live: engine.liveModels)
            if !preferred.isEmpty {
                selectedModel = preferred
            }
        }
        if splashUpdater.autoCheck {
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                await self?.splashUpdater.checkForUpdates(silent: true) {
                    Task { @MainActor in
                        await self?.splashUpdater.installLatestUpdate {
                            self?.engine.stopEngine()
                        }
                    }
                }
            }
        }
    }

    // MARK: - Class Folders (dedicated folder + local PDF/PPTX/DOCX indexing)

    private func loadClasses() {
        guard let data = try? Data(contentsOf: Self.classesFile),
              let decoded = try? JSONDecoder().decode([ClassFolder].self, from: data) else { return }
        classes = decoded
        if selectedClassId == nil { selectedClassId = classes.first?.id }
    }

    private func saveClasses() {
        if let data = try? JSONEncoder().encode(classes) {
            try? data.write(to: Self.classesFile)
        }
    }

    @discardableResult
    func createClass(name: String, code: String = "", colorHex: UInt32 = 0xFF8A3D) -> ClassFolder? {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else { return nil }
        let slugBase = cleanName.lowercased()
            .replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let id = UUID().uuidString.prefix(8).lowercased()
        let folderName = (slugBase.isEmpty ? "class" : slugBase) + "-" + id
        let classDir = Self.classesRootDir.appendingPathComponent(folderName)
        let materialsDir = classDir.appendingPathComponent("materials")
        let indexDir = classDir.appendingPathComponent("index")
        try? FileManager.default.createDirectory(at: materialsDir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: indexDir, withIntermediateDirectories: true)

        let cls = ClassFolder(
            id: String(id),
            name: cleanName,
            code: code.trimmingCharacters(in: .whitespacesAndNewlines),
            colorHex: colorHex,
            folderPath: classDir.path,
            materials: [],
            createdAt: Date()
        )
        classes.append(cls)
        selectedClassId = cls.id
        sidebarSection = .classes
        saveClasses()
        return cls
    }

    func deleteClass(_ cls: ClassFolder) {
        classes.removeAll { $0.id == cls.id }
        try? FileManager.default.removeItem(atPath: cls.folderPath)
        if activeClassId == cls.id { activeClassId = nil }
        if selectedClassId == cls.id {
            selectedClassId = classes.first?.id
            if selectedClassId == nil && sidebarSection == .classes {
                sidebarSection = .chat
            }
        }
        saveClasses()
    }

    func createSubfolder(name: String, parent: String, in classId: String) -> String? {
        guard let idx = classes.firstIndex(where: { $0.id == classId }) else { return nil }
        let sanitized = name
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: "..", with: "")
        guard !sanitized.isEmpty else { return nil }
        let relPath = parent.isEmpty ? sanitized : "\(parent)/\(sanitized)"

        let classDir = URL(fileURLWithPath: classes[idx].folderPath)
        try? FileManager.default.createDirectory(at: classDir.appendingPathComponent("materials").appendingPathComponent(relPath), withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: classDir.appendingPathComponent("index").appendingPathComponent(relPath), withIntermediateDirectories: true)

        if !classes[idx].subfolders.contains(relPath) {
            classes[idx].subfolders.append(relPath)
            classes[idx].subfolders.sort { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        }
        saveClasses()
        return relPath
    }

    func deleteSubfolder(_ subfolder: String, in classId: String) {
        guard let idx = classes.firstIndex(where: { $0.id == classId }), !subfolder.isEmpty else { return }
        let prefix = subfolder + "/"
        let classDir = URL(fileURLWithPath: classes[idx].folderPath)
        try? FileManager.default.removeItem(at: classDir.appendingPathComponent("materials").appendingPathComponent(subfolder))
        try? FileManager.default.removeItem(at: classDir.appendingPathComponent("index").appendingPathComponent(subfolder))
        classes[idx].subfolders.removeAll { $0 == subfolder || $0.hasPrefix(prefix) }
        classes[idx].materials.removeAll { $0.subfolder == subfolder || $0.subfolder.hasPrefix(prefix) }
        if selectedClassSubfolder == subfolder || selectedClassSubfolder.hasPrefix(prefix) {
            selectedClassSubfolder = URL(fileURLWithPath: subfolder).deletingLastPathComponent().path
            if selectedClassSubfolder == "." || selectedClassSubfolder == "/" {
                selectedClassSubfolder = ""
            }
        }
        saveClasses()
    }

    func revealClassFolder(_ cls: ClassFolder, subfolder: String = "") {
        var matDir = URL(fileURLWithPath: cls.folderPath).appendingPathComponent("materials")
        if !subfolder.isEmpty {
            matDir = matDir.appendingPathComponent(subfolder)
        }
        NSWorkspace.shared.open(FileManager.default.fileExists(atPath: matDir.path) ? matDir : URL(fileURLWithPath: cls.folderPath))
    }

    func startChatWithClass(_ cls: ClassFolder, subfolder: String = "") {
        activeClassId = cls.id
        activeClassSubfolder = subfolder
        sidebarSection = .chat
        newChat()
    }

    func setSkillReference(classId: String?, subfolder: String = "") {
        activeClassId = classId
        activeClassSubfolder = classId == nil ? "" : subfolder
    }

    func pickFilesForClass(_ classId: String, subfolder: String = "") {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.prompt = L10n.t("Add to Class", "Agregar a clase")
        if panel.runModal() == .OK, !panel.urls.isEmpty {
            addFilesToClass(panel.urls, classId: classId, subfolder: subfolder)
        }
    }

    func addFilesToClass(_ urls: [URL], classId: String, subfolder: String = "") {
        guard let idx = classes.firstIndex(where: { $0.id == classId }) else { return }
        let cleanSub = subfolder.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let classDir = URL(fileURLWithPath: classes[idx].folderPath)
        var materialsDir = classDir.appendingPathComponent("materials")
        var indexDir = classDir.appendingPathComponent("index")
        if !cleanSub.isEmpty {
            materialsDir = materialsDir.appendingPathComponent(cleanSub)
            indexDir = indexDir.appendingPathComponent(cleanSub)
            if !classes[idx].subfolders.contains(cleanSub) {
                classes[idx].subfolders.append(cleanSub)
                classes[idx].subfolders.sort { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
            }
        }
        try? FileManager.default.createDirectory(at: materialsDir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: indexDir, withIntermediateDirectories: true)

        for src in urls {
            let ext = src.pathExtension.lowercased()
            guard ClassTextExtractor.supportedExtensions.contains(ext) else { continue }
            let accessed = src.startAccessingSecurityScopedResource()
            defer { if accessed { src.stopAccessingSecurityScopedResource() } }

            let filename = src.lastPathComponent
            let destURL = materialsDir.appendingPathComponent(filename)
            try? FileManager.default.removeItem(at: destURL)
            do {
                try FileManager.default.copyItem(at: src, to: destURL)
            } catch {
                continue
            }

            let extracted = ClassTextExtractor.extract(from: destURL)
            let indexURL = indexDir.appendingPathComponent("\(filename).txt")
            try? extracted.text.write(to: indexURL, atomically: true, encoding: .utf8)

            let size = ((try? FileManager.default.attributesOfItem(atPath: destURL.path))?[.size] as? Int64) ?? 0
            let mat = ClassMaterial(
                filename: filename,
                subfolder: cleanSub,
                storedPath: destURL.path,
                indexPath: indexURL.path,
                kind: extracted.kind,
                sizeBytes: size,
                unitCount: extracted.unitCount,
                charCount: extracted.text.count,
                addedAt: Date()
            )
            classes[idx].materials.removeAll { $0.filename == filename && $0.subfolder == cleanSub }
            classes[idx].materials.insert(mat, at: 0)
            recordDocument(absPath: destURL.path, kind: mat.kind == "pdf" ? "pdf" : "file", title: mat.displayPath)
        }
        saveClasses()
    }

    func removeMaterial(_ mat: ClassMaterial, from classId: String) {
        guard let idx = classes.firstIndex(where: { $0.id == classId }) else { return }
        classes[idx].materials.removeAll { $0.id == mat.id }
        try? FileManager.default.removeItem(atPath: mat.storedPath)
        try? FileManager.default.removeItem(atPath: mat.indexPath)
        saveClasses()
    }

    // MARK: - Config & persistence

    private func loadConfig() {
        guard let data = try? Data(contentsOf: Self.configFile),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        if let ws = obj["workspace"] as? String, FileManager.default.fileExists(atPath: ws) {
            workspaceURL = URL(fileURLWithPath: ws)
        }
        if let recents = obj["recent_workspaces"] as? [String] {
            var seen = Set<String>()
            recentWorkspaces = recents.compactMap { path in
                let std = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
                guard FileManager.default.fileExists(atPath: std), seen.insert(std).inserted else { return nil }
                return URL(fileURLWithPath: std)
            }
        }
        if let url = obj["splash_url"] as? String, !url.isEmpty {
            engine.splashURL = url
        }
        if let rawEffort = obj["reasoning_level"] as? String,
           let parsed = ReasoningLevel(rawValue: rawEffort) {
            reasoningLevel = parsed
        }
        if let savedModel = obj["selected_model"] as? String, !savedModel.isEmpty {
            selectedModel = savedModel
        }
    }

    func saveConfig() {
        let obj: [String: Any] = [
            "workspace": workspaceURL.path,
            "recent_workspaces": recentWorkspaces.map(\.path),
            "splash_url": engine.splashURL,
            "reasoning_level": reasoningLevel.rawValue,
            "selected_model": selectedModel
        ]
        if let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted]) {
            try? data.write(to: Self.configFile)
        }
    }

    /// Selects Qwen4 -> any Qwen -> first ready model automatically when no model is explicitly selected.
    nonisolated static func preferredDefaultModel(shared: [SharedModelInfo], live: [LiveModelInfo]) -> String {
        if let qwen4Live = live.first(where: { $0.id.lowercased().contains("qwen4") }) {
            return qwen4Live.id
        }
        if let qwenLive = live.first(where: { $0.id.lowercased().contains("qwen") }) {
            return qwenLive.id
        }
        if let firstLive = live.first {
            return firstLive.id
        }
        let ready = shared.filter(\.ready)
        if let qwen4 = ready.first(where: { $0.id.lowercased().contains("qwen4") }) {
            return qwen4.id
        }
        if let qwen = ready.first(where: { $0.id.lowercased().contains("qwen") }) {
            return qwen.id
        }
        return ready.first?.id ?? ""
    }

    private func ensureRecentWorkspace(_ url: URL) {
        let resolved = url.resolvingSymlinksInPath()
        recentWorkspaces.removeAll { $0.resolvingSymlinksInPath().path == resolved.path }
        recentWorkspaces.insert(resolved, at: 0)
        if recentWorkspaces.count > 10 {
            recentWorkspaces = Array(recentWorkspaces.prefix(10))
        }
    }

    func switchWorkspace(to url: URL, openBrowser: Bool = true) {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        workspaceURL = url.resolvingSymlinksInPath()
        ensureRecentWorkspace(workspaceURL)
        saveConfig()
        refreshTree()
        scanWorkspaceDocuments()
        if openBrowser {
            sidebarSection = .workspace
        }
    }

    func removeRecentWorkspace(_ url: URL) {
        let target = url.resolvingSymlinksInPath().path
        recentWorkspaces.removeAll { $0.resolvingSymlinksInPath().path == target }
        saveConfig()
    }

    func revealWorkspace(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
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
            switchWorkspace(to: url)
        }
    }

    // MARK: - Performance & Document History Persistence

    private func loadPerformanceRuns() {
        guard let data = try? Data(contentsOf: Self.perfFile),
              let decoded = try? JSONDecoder().decode([PerformanceRunRecord].self, from: data) else { return }
        performanceRuns = decoded
        if let latest = decoded.first {
            lastTokPerSec = latest.tokPerSec
            lastTTFTMs = latest.ttftMs
            lastTokens = latest.tokens
        }
    }

    private func savePerformanceRuns() {
        if let data = try? JSONEncoder().encode(performanceRuns) {
            try? data.write(to: Self.perfFile)
        }
    }

    func recordPerformanceRun(model: String, tokPerSec: Double, ttftMs: Int, tokens: Int, elapsedSecs: Int) {
        lastTokPerSec = tokPerSec
        lastTTFTMs = ttftMs
        lastTokens = tokens
        let rec = PerformanceRunRecord(
            timestamp: Date(),
            model: model,
            tokPerSec: tokPerSec,
            ttftMs: ttftMs,
            tokens: tokens,
            reasoningEffort: reasoningLevel.rawValue,
            elapsedSecs: elapsedSecs,
            cacheHitRate: engine.cacheHitRate
        )
        performanceRuns.insert(rec, at: 0)
        if performanceRuns.count > 60 {
            performanceRuns = Array(performanceRuns.prefix(60))
        }
        savePerformanceRuns()
    }

    func clearPerformanceRuns() {
        performanceRuns = []
        lastTokPerSec = 0
        lastTTFTMs = 0
        lastTokens = 0
        savePerformanceRuns()
    }

    private func loadDocumentHistory() {
        guard let data = try? Data(contentsOf: Self.docsFile),
              let decoded = try? JSONDecoder().decode([DocumentHistoryItem].self, from: data) else { return }
        documentHistory = decoded
    }

    private func saveDocumentHistory() {
        if let data = try? JSONEncoder().encode(documentHistory) {
            try? data.write(to: Self.docsFile)
        }
    }

    func recordDocument(absPath: String, kind: String, title: String? = nil) {
        let url = URL(fileURLWithPath: absPath)
        let attrs = try? FileManager.default.attributesOfItem(atPath: absPath)
        let size = (attrs?[.size] as? Int64) ?? 0
        let modDate = (attrs?[.modificationDate] as? Date) ?? Date()
        let wsPath = workspaceURL.resolvingSymlinksInPath().path
        let stdPath = url.resolvingSymlinksInPath().path
        let rel = stdPath.hasPrefix(wsPath + "/") ? String(stdPath.dropFirst(wsPath.count + 1)) : url.lastPathComponent
        let item = DocumentHistoryItem(
            title: title ?? url.lastPathComponent,
            path: stdPath,
            relativePath: rel,
            workspaceName: workspaceURL.lastPathComponent,
            kind: kind,
            sizeBytes: size,
            createdAt: modDate
        )
        documentHistory.removeAll { $0.path == stdPath }
        documentHistory.insert(item, at: 0)
        if documentHistory.count > 120 {
            documentHistory = Array(documentHistory.prefix(120))
        }
        saveDocumentHistory()
    }

    /// Scans the active workspace for PDFs (depth 2) and .darkmatter/artifacts so history is populated immediately.
    func scanWorkspaceDocuments() {
        let fm = FileManager.default
        let ws = workspaceURL.resolvingSymlinksInPath()
        let existingPaths = Set(documentHistory.map(\.path))
        var discovered: [DocumentHistoryItem] = []

        // 1. Scan .darkmatter/artifacts
        let artDir = ws.appendingPathComponent(".darkmatter/artifacts")
        if let files = try? fm.contentsOfDirectory(at: artDir, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey], options: [.skipsHiddenFiles]) {
            for f in files where f.pathExtension.lowercased() == "md" {
                let std = f.resolvingSymlinksInPath().path
                if !existingPaths.contains(std) {
                    let vals = try? f.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                    let rel = ".darkmatter/artifacts/\(f.lastPathComponent)"
                    discovered.append(DocumentHistoryItem(
                        title: f.deletingPathExtension().lastPathComponent,
                        path: std,
                        relativePath: rel,
                        workspaceName: ws.lastPathComponent,
                        kind: "artifact",
                        sizeBytes: Int64(vals?.fileSize ?? 0),
                        createdAt: vals?.contentModificationDate ?? Date()
                    ))
                }
            }
        }

        // 2. Scan top-level & 1-level-deep PDFs in workspace
        if let topItems = try? fm.contentsOfDirectory(at: ws, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey], options: [.skipsHiddenFiles]) {
            for url in topItems {
                if url.pathExtension.lowercased() == "pdf" {
                    let std = url.resolvingSymlinksInPath().path
                    if !existingPaths.contains(std) {
                        let vals = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                        discovered.append(DocumentHistoryItem(
                            title: url.lastPathComponent,
                            path: std,
                            relativePath: url.lastPathComponent,
                            workspaceName: ws.lastPathComponent,
                            kind: "pdf",
                            sizeBytes: Int64(vals?.fileSize ?? 0),
                            createdAt: vals?.contentModificationDate ?? Date()
                        ))
                    }
                }
            }
        }

        if !discovered.isEmpty {
            discovered.sort { $0.createdAt > $1.createdAt }
            documentHistory.append(contentsOf: discovered)
            documentHistory.sort { $0.createdAt > $1.createdAt }
            if documentHistory.count > 120 {
                documentHistory = Array(documentHistory.prefix(120))
            }
            saveDocumentHistory()
        }
    }

    func openDocumentInApp(_ item: DocumentHistoryItem) {
        NSWorkspace.shared.open(URL(fileURLWithPath: item.path))
    }

    func revealDocument(_ item: DocumentHistoryItem) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
    }

    func openDocumentInEditor(_ item: DocumentHistoryItem) {
        openFile(relPath: item.relativePath, renderMarkdown: item.path.lowercased().hasSuffix(".md"))
        sidebarSection = .chat
        withAnimation(.easeInOut(duration: 0.16)) { showInspector = true }
    }

    func removeDocumentEntry(_ item: DocumentHistoryItem) {
        documentHistory.removeAll { $0.id == item.id }
        saveDocumentHistory()
    }

    func clearDocumentHistory() {
        documentHistory = []
        saveDocumentHistory()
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

    func pickChatAttachments() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.prompt = L10n.t("Attach", "Adjuntar")
        if panel.runModal() == .OK, !panel.urls.isEmpty {
            for url in panel.urls {
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                let extracted = ClassTextExtractor.extract(from: url)
                let text = extracted.text.trimmingCharacters(in: .whitespacesAndNewlines)
                let item = ChatAttachment(
                    name: url.lastPathComponent,
                    path: url.path,
                    kind: extracted.kind,
                    extractedText: text,
                    charCount: text.count
                )
                attachedFiles.removeAll { $0.path == url.path }
                attachedFiles.append(item)
            }
        }
    }

    func removeAttachment(_ id: UUID) {
        attachedFiles.removeAll { $0.id == id }
    }

    func detectedLocalDriveFolders() -> [(label: String, url: URL)] {
        var found: [(String, URL)] = []
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let cloudStorage = home.appendingPathComponent("Library/CloudStorage")
        if let items = try? fm.contentsOfDirectory(at: cloudStorage, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for u in items where u.lastPathComponent.lowercased().contains("googledrive") || u.lastPathComponent.lowercased().contains("drive") {
                found.append((u.lastPathComponent, u))
            }
        }
        let iCloud = home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")
        if fm.fileExists(atPath: iCloud.path) {
            found.append(("iCloud Drive", iCloud))
        }
        return found
    }

    func isDriveLinked() -> Bool {
        let detected = Set(detectedLocalDriveFolders().map { $0.url.resolvingSymlinksInPath().path })
        return recentWorkspaces.contains { detected.contains($0.resolvingSymlinksInPath().path) }
    }

    // MARK: - Agent Loop (Streaming OpenAI SSE to Splash)

    func sendPrompt(_ rawText: String) {
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (!text.isEmpty || !attachedFiles.isEmpty), !isRunning else { return }

        let attachments = attachedFiles
        attachedFiles = []

        let displayPrompt: String
        if attachments.isEmpty {
            displayPrompt = text
        } else {
            let names = attachments.map { "📎 \($0.name)" }.joined(separator: "  ")
            displayPrompt = text.isEmpty ? names : "\(names)\n\n\(text)"
        }

        let modelPrompt: String
        if attachments.isEmpty {
            modelPrompt = text
        } else {
            var blocks: [String] = []
            for att in attachments {
                let snippet = att.extractedText.isEmpty
                    ? "(No extractable text found in \(att.name))"
                    : String(att.extractedText.prefix(12_000))
                blocks.append("--- Attached file: \(att.name) (\(att.kind.uppercased())) ---\n\(snippet)\n--- End of \(att.name) ---")
            }
            let header = blocks.joined(separator: "\n\n")
            modelPrompt = text.isEmpty ? header : "\(header)\n\nUser request:\n\(text)"
        }

        if apiHistory.isEmpty {
            let titleSrc = text.isEmpty ? (attachments.first?.name ?? "Chat") : text
            currentConvTitle = String(titleSrc.prefix(44)) + (titleSrc.count > 44 ? "…" : "")
        }
        apiHistory.append(SavedMessage(role: "user", content: modelPrompt))
        messages.append(UIMessage(role: .user, text: displayPrompt))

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
        var classBlock = ""
        if let cls = activeClass {
            let scopedSub = activeClassSubfolder.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let relevantMaterials: [ClassMaterial]
            if scopedSub.isEmpty {
                relevantMaterials = cls.materials
            } else {
                let prefix = scopedSub + "/"
                relevantMaterials = cls.materials.filter { $0.subfolder == scopedSub || $0.subfolder.hasPrefix(prefix) }
            }
            let listing = relevantMaterials.isEmpty
                ? "(no documents uploaded yet in this scope)"
                : relevantMaterials.map { "- \($0.displayPath) (\($0.kind.uppercased()), \($0.unitCount) \($0.kind == "pptx" ? "slides" : ($0.kind == "pdf" ? "pages" : "lines")))" }.joined(separator: "\n")
            let scopeLine = scopedSub.isEmpty
                ? "Scope: Entire '\(cls.name)' folder"
                : "Pinned Subfolder Skill: Focus directly on '\(cls.name)/\(scopedSub)' (only pull from other subfolders if explicitly asked)."
            classBlock = """

            Active Class Context: \(cls.name)\(cls.code.isEmpty ? "" : " (\(cls.code))")
            \(scopeLine)
            Dedicated folder: \(cls.folderPath)
            Uploaded materials in scope:
            \(listing)
            When answering questions about this class/folder, ALWAYS call search_class_materials or read_class_material first and cite exact filenames and page/slide numbers.
            """
        }

        return """
        You are DarkMatter, a native macOS agentic coding & research assistant running locally on Apple Silicon.
        OS: macOS | Workspace: \(workspaceURL.path)
        Mode: \(permissionMode.rawValue) | Capabilities: \(capText)
        \(classBlock)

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

        // Auto-select Qwen (or first ready model) and auto-start Splash if offline on send
        await engine.probe()
        if selectedModel.isEmpty {
            let pick = Self.preferredDefaultModel(shared: engine.sharedModels, live: engine.liveModels)
            if !pick.isEmpty {
                selectedModel = pick
                saveConfig()
            }
        }
        if !engine.isConnected {
            engine.refreshSharedModels()
            let targetModel = selectedModel.isEmpty
                ? Self.preferredDefaultModel(shared: engine.sharedModels, live: engine.liveModels)
                : selectedModel
            if !targetModel.isEmpty && engine.runtimeAvailable {
                selectedModel = targetModel
                saveConfig()
                let shortName = L10n.compactModelName(targetModel)
                if !engine.managedRunning {
                    statusText = L10n.t("Starting \(shortName)…", "Iniciando \(shortName)…")
                    engine.startEngine(modelId: targetModel, preset: selectedPreset)
                } else {
                    statusText = L10n.t("Waiting for \(shortName)…", "Esperando a \(shortName)…")
                }
                let deadline = Date().addingTimeInterval(90)
                while !engine.isConnected && Date() < deadline && !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    await engine.probe()
                }
            }
        }
        if Task.isCancelled { return }
        if !engine.isConnected {
            appendError(L10n.t(
                "Could not connect to Splash at \(engine.splashURL). Install Splash.app or start a model from Settings.",
                "No se pudo conectar con Splash en \(engine.splashURL). Instala Splash.app o inicia un modelo desde Ajustes."
            ))
            statusText = "Offline"
            return
        }
        if let firstLive = engine.liveModels.first,
           selectedModel.isEmpty || !engine.liveModels.contains(where: { $0.id == selectedModel }) {
            selectedModel = firstLive.id
        }

        let tools = ToolEngine.toolSchemas(
            enableFiles: enableFiles,
            enableShell: enableShell,
            enableWeb: enableWeb,
            mode: permissionMode,
            hasActiveClass: activeClass != nil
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
            if tokCount > 0 {
                let modelUsed = selectedModel.isEmpty ? (engine.liveModels.first?.id ?? "local") : selectedModel
                recordPerformanceRun(
                    model: modelUsed,
                    tokPerSec: tokS,
                    ttftMs: ttftMs,
                    tokens: tokCount,
                    elapsedSecs: max(1, Int(now.timeIntervalSince(turnStart)))
                )
            }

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
                let res = await ToolEngine.execute(
                    name: call.function.name,
                    args: argsObj,
                    workspace: workspaceURL,
                    activeClass: activeClass,
                    activeSubfolder: activeClassSubfolder
                )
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
                if let pdf = res.pdfPath, !pdf.isEmpty {
                    recordDocument(absPath: pdf, kind: "pdf")
                }
                if let path = res.changedPath {
                    changedPaths.insert(path)
                    changes.removeAll { $0.path == path }
                    changes.insert(FileChangeRecord(id: UUID().uuidString, path: path, kind: res.changeKind ?? "modified", diff: res.diff ?? "", updatedAt: Date()), at: 0)
                    let abs = workspaceURL.appendingPathComponent(path).path
                    if res.pdfPath == nil && (res.changeKind == "created" || res.changeKind == "modified") {
                        let isPDF = path.lowercased().hasSuffix(".pdf")
                        recordDocument(absPath: abs, kind: isPDF ? "pdf" : "file")
                    }
                    refreshTree()
                }
                if let art = res.artifact {
                    let abs = workspaceURL.appendingPathComponent(art.path).path
                    recordDocument(absPath: abs, kind: "artifact", title: art.title)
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
