import Foundation

/// A skill in the open Agent Skills format (agentskills.io): a folder with SKILL.md and optional files.
struct DarkMatterSkill: Identifiable, Equatable {
    enum Origin: String { case project, darkMatter, personal, builtIn }

    let id: String
    let name: String
    let description: String
    let origin: Origin
    let directoryPath: String
    let skillFilePath: String
    let body: String
    /// The author asked that only the user starts it.
    var onlyByUser = false
    /// Why the model is not offered this skill, when something in the file is wrong.
    var problem: String? = nil

    var source: String {
        switch origin {
        case .project: L10n.t("Project", "Proyecto")
        case .darkMatter: "DarkMatter"
        case .personal: L10n.t("Personal", "Personal")
        case .builtIn: L10n.t("Included", "Incluida")
        }
    }
}

/// Finds, installs and describes skills. The model first sees only names and descriptions,
/// reads the instructions when one fits, and its other files only when they are needed.
@MainActor
final class SkillManager: ObservableObject {
    nonisolated static let disabledKey = "dm_skills_disabled"
    nonisolated static let trustedKey = "dm_skills_trusted_projects"
    nonisolated static let projectFolders = [".darkmatter/skills", ".agents/skills", ".claude/skills"]

    /// Where DarkMatter installs skills.
    nonisolated static var localSkillsDir: URL { AgentStore.stateDir.appendingPathComponent("skills") }
    /// Shared with other agents on this Mac.
    nonisolated static let personalDirs: [URL] = {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [".agents/skills", ".claude/skills", ".gemini/config/skills"].map { home.appendingPathComponent($0) }
    }()

    @Published private(set) var skills: [DarkMatterSkill] = []
    /// Found in the open project, but not used until the user trusts it.
    @Published private(set) var untrusted: [DarkMatterSkill] = []
    @Published private(set) var disabled: Set<String>
    private var workspace: URL?
    private let personal: [URL]
    private let local: URL

    init(local: URL = SkillManager.localSkillsDir, personal: [URL] = AgentStore.isRunningTests ? [] : SkillManager.personalDirs) {
        self.local = local
        self.personal = personal
        disabled = Set(UserDefaults.standard.stringArray(forKey: Self.disabledKey) ?? [])
        try? FileManager.default.createDirectory(at: local, withIntermediateDirectories: true)
        reloadSkills()
    }

    func setWorkspace(_ url: URL) {
        guard workspace != url else { return }
        workspace = url
        reloadSkills()
    }

    func reloadSkills() {
        var found: [DarkMatterSkill] = []
        var seen = Set<String>()
        func add(_ list: [DarkMatterSkill]) { for s in list where seen.insert(s.id).inserted { found.append(s) } }

        let project = workspace.map { ws in
            Self.projectFolders.flatMap { Self.scan(ws.appendingPathComponent($0), origin: .project) }
        } ?? []
        // A downloaded project could bring its own orders for the agent, so it needs permission.
        let trusted = workspace.map { Self.trustedProjects.contains($0.standardizedFileURL.path) } ?? false
        if trusted { add(project) }
        add(Self.scan(local, origin: .darkMatter))
        for dir in personal { add(Self.scan(dir, origin: .personal)) }
        add(Self.builtInSkills)
        skills = found.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        untrusted = trusted ? [] : project
    }

    nonisolated private static var trustedProjects: [String] { UserDefaults.standard.stringArray(forKey: trustedKey) ?? [] }

    func trustProject() {
        guard let path = workspace?.standardizedFileURL.path else { return }
        UserDefaults.standard.set(Array(Set(Self.trustedProjects + [path])).sorted(), forKey: Self.trustedKey)
        reloadSkills()
    }

    // MARK: Use

    var enabled: [DarkMatterSkill] { skills.filter { !disabled.contains($0.id) } }

    func setEnabled(_ id: String, _ on: Bool) {
        if on { disabled.remove(id) } else { disabled.insert(id) }
        UserDefaults.standard.set(disabled.sorted(), forKey: Self.disabledKey)
    }

    func skill(named id: String) -> DarkMatterSkill? {
        let low = id.lowercased()
        return enabled.first { $0.id == low || $0.name.lowercased() == low }
    }

    /// Names and descriptions for the system prompt. Only changes when the skills do, so the engine keeps its cache.
    func catalog(limit: Int = 4000) -> String {
        let usable = enabled.filter { !$0.onlyByUser && $0.problem == nil }
        guard !usable.isEmpty else { return "" }
        var lines: [String] = []
        var size = 0
        for s in usable {
            let about = s.description.count > 220 ? s.description.prefix(219) + "…" : Substring(s.description)
            let full = "- \(s.name): \(about)"
            // Past the limit, the name alone still lets the model ask for it.
            let line = size + full.count <= limit ? full : "- \(s.name)"
            size += line.count
            lines.append(line)
        }
        return "\n\nAvailable skills. When a task matches one, call read_skill with its name BEFORE starting and follow it:\n" + lines.joined(separator: "\n")
    }

    /// "/name rest" → the skill and the rest of the message.
    func command(in text: String) -> (skill: DarkMatterSkill, arguments: String)? {
        guard text.hasPrefix("/") else { return nil }
        let parts = text.dropFirst().split(maxSplits: 1, whereSeparator: \.isWhitespace)
        guard let name = parts.first, let found = skill(named: String(name)) else { return nil }
        return (found, parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespacesAndNewlines) : "")
    }

    /// What the model receives for "/name rest"; the chat shows only what the user wrote.
    func expanding(_ text: String) -> String {
        guard let (skill, arguments) = command(in: text) else { return text }
        let hasSlot = skill.body.contains("$ARGUMENTS")
        let body = skill.body.replacingOccurrences(of: "$ARGUMENTS", with: arguments)
        return "The user started the skill \"\(skill.name)\". Follow these instructions.\n\n<skill name=\"\(skill.name)\" directory=\"\(skill.directoryPath)\">\n\(body)\n</skill>\(Self.filesNote(skill))"
            + (arguments.isEmpty || hasSlot ? "" : "\n\nRequest: \(arguments)")
    }

    nonisolated static func filesNote(_ skill: DarkMatterSkill) -> String {
        let list = files(of: skill)
        guard !list.isEmpty else { return "" }
        return "\nFiles in this skill (read with read_skill and `file`; run scripts with run_command and their full path):\n" + list.map { "- \($0)" }.joined(separator: "\n")
    }

    /// Relative paths of the files that come with a skill.
    nonisolated static func files(of skill: DarkMatterSkill, limit: Int = 60) -> [String] {
        guard !skill.directoryPath.isEmpty else { return [] }
        let root = URL(fileURLWithPath: skill.directoryPath).resolvingSymlinksInPath()
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else { return [] }
        var out: [String] = []
        for case let url as URL in walker where out.count < limit {
            if walker.level > 4 { walker.skipDescendants(); continue }
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true, url.lastPathComponent != "SKILL.md" else { continue }
            out.append(String(url.resolvingSymlinksInPath().path.dropFirst(root.path.count + 1)))
        }
        return out.sorted()
    }

    /// Text of a file that comes with the skill. Never leaves its folder.
    nonisolated static func read(_ file: String, of skill: DarkMatterSkill) throws -> String {
        func fail(_ text: String) -> Error { NSError(domain: "DarkMatter", code: 2, userInfo: [NSLocalizedDescriptionKey: text]) }
        guard !skill.directoryPath.isEmpty else { throw fail("This skill has no files.") }
        let root = URL(fileURLWithPath: skill.directoryPath).resolvingSymlinksInPath().standardizedFileURL
        let target = root.appendingPathComponent(file).resolvingSymlinksInPath().standardizedFileURL
        guard target.path.hasPrefix(root.path + "/") else { throw fail("'\(file)' is outside the skill folder.") }
        guard let data = try? Data(contentsOf: target) else { throw fail("File not found in the skill: \(file)") }
        guard let text = String(data: data, encoding: .utf8) else { throw fail("'\(file)' is not text. Full path: \(target.path)") }
        return text
    }

    // MARK: Install

    enum InstallError: LocalizedError, Equatable {
        case noSkill, badName(String), exists(String), unsafe, failed(String)
        var errorDescription: String? {
            switch self {
            case .noSkill: L10n.t("There is no SKILL.md inside.", "No hay un SKILL.md dentro.")
            case .badName(let n): L10n.t("“\(n)” is not a valid name: use lowercase letters, numbers and hyphens.", "«\(n)» no es un nombre válido: usa minúsculas, números y guiones.")
            case .exists(let n): L10n.t("There is already a skill called “\(n)”. Delete it first to replace it.", "Ya hay una skill llamada «\(n)». Elimínala primero para reemplazarla.")
            case .unsafe: L10n.t("It contains links to other folders, so it was not installed.", "Contiene enlaces a otras carpetas, así que no se instaló.")
            case .failed(let text): text
            }
        }
    }

    nonisolated static func isValidName(_ name: String) -> Bool {
        name.count <= 64 && name.range(of: "^[a-z0-9]+(-[a-z0-9]+)*$", options: .regularExpression) != nil
    }

    nonisolated private static func isArchive(_ url: URL) -> Bool { ["zip", "skill"].contains(url.pathExtension.lowercased()) }

    nonisolated private static func unzip(_ source: URL) throws -> URL {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("skill-\(UUID().uuidString)")
        do {
            try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
            let unzip = Process()
            unzip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            unzip.arguments = ["-x", "-k", source.path, tmp.path]
            unzip.standardError = FileHandle.nullDevice
            try unzip.run()
            unzip.waitUntilExit()
            guard unzip.terminationStatus == 0 else {
                throw InstallError.failed(L10n.t("The file could not be opened.", "No se pudo abrir el archivo."))
            }
            return tmp
        } catch {
            try? FileManager.default.removeItem(at: tmp)
            throw error
        }
    }

    /// The same, opening the .zip away from the interface.
    @discardableResult
    func installInBackground(from source: URL) async throws -> [String] {
        guard Self.isArchive(source) else { return try install(from: source) }
        let tmp = try await Task.detached(priority: .userInitiated) { try Self.unzip(source) }.value
        defer { try? FileManager.default.removeItem(at: tmp) }
        return try install(from: tmp)
    }

    /// Installs every skill in a folder, .zip or .skill. Nothing in it runs.
    @discardableResult
    func install(from source: URL) throws -> [String] {
        if Self.isArchive(source) {
            let tmp = try Self.unzip(source)
            defer { try? FileManager.default.removeItem(at: tmp) }
            return try install(from: tmp)
        }
        let fm = FileManager.default
        let folder = source.resolvingSymlinksInPath()
        let roots = Self.skillFolders(in: folder)
        guard !roots.isEmpty else { throw InstallError.noSkill }
        // Everything is checked before anything is copied.
        var plan: [(from: URL, name: String)] = []
        for root in roots {
            guard let raw = try? String(contentsOf: root.appendingPathComponent("SKILL.md"), encoding: .utf8) else { throw InstallError.noSkill }
            let name = Self.parse(raw, folder: root.lastPathComponent).name
            guard Self.isValidName(name) else { throw InstallError.badName(name) }
            guard !fm.fileExists(atPath: local.appendingPathComponent(name).path), !plan.contains(where: { $0.name == name }) else { throw InstallError.exists(name) }
            if let walker = fm.enumerator(at: root, includingPropertiesForKeys: [.isSymbolicLinkKey]) {
                for case let url as URL in walker where (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true {
                    throw InstallError.unsafe
                }
            }
            plan.append((root, name))
        }
        for item in plan { try fm.copyItem(at: item.from, to: local.appendingPathComponent(item.name)) }
        reloadSkills()
        return plan.map(\.name)
    }

    nonisolated private static func skillFolders(in folder: URL, depth: Int = 0) -> [URL] {
        let fm = FileManager.default
        if fm.fileExists(atPath: folder.appendingPathComponent("SKILL.md").path) { return [folder] }
        guard depth < 4, let entries = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles]) else { return [] }
        return entries.sorted { $0.path < $1.path }.filter {
            let v = try? $0.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            return v?.isDirectory == true && v?.isSymbolicLink != true && $0.lastPathComponent != "__MACOSX"
        }.flatMap { skillFolders(in: $0, depth: depth + 1) }
    }

    /// Writes a starting SKILL.md and returns it, to open it in the editor.
    func create(name: String, description: String, instructions: String? = nil) throws -> URL {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isValidName(name) else { throw InstallError.badName(name) }
        let dir = local.appendingPathComponent(name)
        guard !FileManager.default.fileExists(atPath: dir.path) else { throw InstallError.exists(name) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let about = description.components(separatedBy: .newlines).joined(separator: " ").replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let file = dir.appendingPathComponent("SKILL.md")
        try """
        ---
        name: \(name)
        description: "\(about)"
        ---

        \(instructions ?? "# \(name)\n\n1. " + L10n.t("Write here the steps the agent has to follow.", "Escribe aquí los pasos que debe seguir el agente."))

        """.write(to: file, atomically: true, encoding: .utf8)
        reloadSkills()
        return file
    }

    /// Why a skill proposed by the agent cannot be created, before asking the user about it.
    func problem(_ args: [String: Any]) -> String? {
        let name = (args["name"] as? String) ?? ""
        guard Self.isValidName(name) else { return InstallError.badName(name).localizedDescription }
        if FileManager.default.fileExists(atPath: local.appendingPathComponent(name).path) { return InstallError.exists(name).localizedDescription }
        for key in ["description", "instructions"] where ((args[key] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "'\(key)' is required." }
        return nil
    }

    /// Only skills installed by DarkMatter; they go to the Trash.
    func delete(_ skill: DarkMatterSkill) {
        guard skill.origin == .darkMatter else { return }
        try? FileManager.default.trashItem(at: URL(fileURLWithPath: skill.directoryPath), resultingItemURL: nil)
        reloadSkills()
    }

    // MARK: Read

    nonisolated static func scan(_ dir: URL, origin: DarkMatterSkill.Origin) -> [DarkMatterSkill] {
        guard let entries = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return [] }
        return entries.sorted { $0.path < $1.path }.compactMap { entry in
            let file = entry.appendingPathComponent("SKILL.md")
            guard let raw = try? String(contentsOf: file, encoding: .utf8) else { return nil }
            let p = parse(raw, folder: entry.lastPathComponent)
            return DarkMatterSkill(
                id: p.name.lowercased(), name: p.name, description: p.description, origin: origin,
                directoryPath: entry.path, skillFilePath: file.path, body: p.body, onlyByUser: p.onlyByUser,
                problem: p.description.isEmpty ? L10n.t("It has no description, so the model does not know when to use it.", "No tiene descripción, así que el modelo no sabe cuándo usarla.") : nil
            )
        }
    }

    /// The part of YAML that skills use: one-line values, quotes, and `>` or `|` blocks.
    nonisolated static func parse(_ raw: String, folder: String) -> (name: String, description: String, body: String, onlyByUser: Bool) {
        let lines = raw.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---",
              let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) else {
            return (folder, "", raw.trimmingCharacters(in: .whitespacesAndNewlines), false)
        }
        var fields: [String: String] = [:]
        var i = 1
        while i < end {
            let line = lines[i]
            i += 1
            // Indented lines belong to the field above.
            guard let first = line.first, !first.isWhitespace, first != "#", let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces)
            var value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            var more: [String] = []
            while i < end, lines[i].isEmpty || lines[i].first?.isWhitespace == true {
                more.append(lines[i].trimmingCharacters(in: .whitespaces))
                i += 1
            }
            if value.hasPrefix("|") {
                value = more.joined(separator: "\n")
            } else if value.hasPrefix(">") {
                value = more.joined(separator: " ")
            } else if !value.isEmpty {
                value = ([value] + more).joined(separator: " ")
            }
            fields[key] = unquoted(value.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        let name = fields["name"] ?? ""
        return (name.isEmpty ? folder : name, fields["description"] ?? "",
                lines[(end + 1)...].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines),
                fields["disable-model-invocation"]?.lowercased() == "true")
    }

    nonisolated private static func unquoted(_ value: String) -> String {
        guard value.count >= 2, let q = value.first, q == "\"" || q == "'", value.last == q else { return value }
        let inner = String(value.dropFirst().dropLast())
        return q == "'" ? inner.replacingOccurrences(of: "''", with: "'")
            : inner.replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\\\", with: "\\")
    }

    nonisolated private static let builtInSkills: [DarkMatterSkill] = [
        DarkMatterSkill(
            id: "swiftui-xcode", name: "swiftui-xcode",
            description: "Create, build, test, and open native macOS / iOS SwiftUI & Xcode projects. Use when the user asks for a Mac or iPhone app.",
            origin: .builtIn, directoryPath: "", skillFilePath: "",
            body: """
            # SwiftUI & Xcode Project Skill
            When the user asks to create a macOS app, iOS app, SwiftUI UI, or Xcode project:
            1. Call `update_plan` first with clear steps (Scaffold -> Implement views -> Build & test -> Summarize).
            2. Call `create_swift_project` with `template: "macos_swiftui"` (or `"ios_swiftui"` / `"swift_cli"`).
            3. Add or refine views with `write_file` / `edit_file` using clean SwiftUI (`@StateObject`, `@ObservedObject`, adaptive Light/Dark colors, SF Symbols).
            4. Verify with `run_command` (`cd <project> && swift build && swift test`).
            5. Fix any compiler errors immediately and explain how to open `Package.swift` in Xcode (or pass `open_in_xcode: true`).
            """
        ),
        DarkMatterSkill(
            id: "study-assistant", name: "study-assistant",
            description: "Summaries, flashcards, practice quizzes and cited study guides from class PDF/PPTX/Word documents. Use when the user wants to study.",
            origin: .builtIn, directoryPath: "", skillFilePath: "",
            body: """
            # Study Assistant Skill
            1. Use `search_class_materials` and `read_class_material` when a class/subfolder is pinned.
            2. Always cite exact filenames and `[Page N]` / `[Slide N]` references.
            3. Offer clean structured study formats: executive summary, key definitions, flashcards (Q/A), and short practice quiz.
            4. Use `create_pdf` when the user wants a printable study guide PDF.
            """
        )
    ]
}
