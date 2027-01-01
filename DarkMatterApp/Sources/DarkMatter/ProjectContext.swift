import Foundation

struct HandoffEntry: Equatable {
    var objective: String
    var completed: String
    var nextStep: String
    var decisions: String
    var touchedFiles: [String]
    var errors: String
    var tests: String
    var timestamp: Date = Date()
}

enum ProjectContext {
    static let managedFiles = ["AGENTS.md", "PLAN.md", "PROGRESS.md", "HANDOFF.md"]

    /// Creates missing project markdown files without ever overwriting existing ones.
    @discardableResult
    static func ensureProjectFiles(in workspace: URL) -> [String] {
        let fm = FileManager.default
        var created: [String] = []
        let defaults: [String: String] = [
            "AGENTS.md": "# AGENTS.md\n\nProject instructions shared across chats.\n",
            "PLAN.md": "# PLAN.md\n\n- Define project phases and milestones.\n",
            "PROGRESS.md": "# PROGRESS.md\n\n- [ ] Initial setup\n",
            "HANDOFF.md": "# HANDOFF.md\n\n- **Objective:**\n- **Done:**\n- **Next step:**\n- **Decisions:**\n- **Touched files:**\n- **Errors:**\n- **Tests:**\n"
        ]

        for name in managedFiles {
            let url = workspace.appendingPathComponent(name)
            if fm.fileExists(atPath: url.path) { continue }
            if let body = defaults[name] {
                do {
                    try body.write(to: url, atomically: true, encoding: .utf8)
                    created.append(name)
                } catch {
                    // Non-fatal; caller can inspect returned list.
                }
            }
        }
        return created
    }

    /// Updates HANDOFF.md after a completed step.
    static func writeHandoff(in workspace: URL, entry: HandoffEntry) throws {
        ensureProjectFiles(in: workspace)
        let formatter = ISO8601DateFormatter()
        let filesList = entry.touchedFiles.isEmpty ? "None" : entry.touchedFiles.joined(separator: ", ")
        let content = """
        # HANDOFF.md

        - **Updated:** \(formatter.string(from: entry.timestamp))
        - **Objective:** \(entry.objective)
        - **Done:** \(entry.completed)
        - **Next step:** \(entry.nextStep)
        - **Decisions:** \(entry.decisions)
        - **Touched files:** \(filesList)
        - **Errors:** \(entry.errors)
        - **Tests:** \(entry.tests)
        """
        let url = workspace.appendingPathComponent("HANDOFF.md")
        try content.write(to: url, atomically: true, encoding: .utf8)
    }

    static let historyFile = "HANDOFF-history.md"
    private static let autoStart = "<!-- darkmatter:handoff -->"
    private static let autoEnd = "<!-- /darkmatter:handoff -->"

    /// Keeps one automatic note in HANDOFF.md, the latest. Adding one per chat made the file grow until
    /// reading it filled the next chat. What the user or the model wrote outside the note stays.
    static func replaceAutoNote(_ note: String, in workspace: URL, date: Date = Date()) {
        ensureProjectFiles(in: workspace)
        let url = workspace.appendingPathComponent("HANDOFF.md")
        guard let old = try? String(contentsOf: url, encoding: .utf8) else { return }
        var text = old
        if let start = text.range(of: autoStart), let end = text.range(of: autoEnd, range: start.upperBound..<text.endIndex) {
            text.removeSubrange(start.lowerBound..<end.upperBound)
        }
        // Notes piled up by earlier versions: kept whole in another file before taking them out.
        let piled = text.replacingOccurrences(of: #"(?ms)^## Auto-handoff \d{4}-.*?(?=^#{1,2} |\z)"#, with: "", options: .regularExpression)
        if piled != text {
            let history = workspace.appendingPathComponent(historyFile)
            let before = (try? String(contentsOf: history, encoding: .utf8)).map { $0 + "\n\n" } ?? ""
            guard (try? (before + old).write(to: history, atomically: true, encoding: .utf8)) != nil else { return }
            text = piled
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        try? (text + "\n\n\(autoStart)\n## Auto-handoff \(date)\n\n\(note)\n\(autoEnd)\n").write(to: url, atomically: true, encoding: .utf8)
    }

    /// The rules the user wrote for this project, for every chat. Only changes when the files do.
    static func instructions(in workspace: URL, limit: Int = 6000) -> String {
        var texts: [String] = []
        for name in ["AGENTS.md", "CLAUDE.md"] {
            guard let raw = try? String(contentsOf: workspace.appendingPathComponent(name), encoding: .utf8) else { continue }
            let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let isTemplate = text == "# AGENTS.md\n\nProject instructions shared across chats."
            if text.isEmpty || isTemplate || text.hasPrefix("{\\rtf") || texts.contains(where: { $0.hasSuffix(text) }) { continue }
            texts.append("### \(name)\n" + text)
        }
        guard !texts.isEmpty else { return "" }
        var all = texts.joined(separator: "\n\n")
        if all.count > limit { all = String(all.prefix(limit)) + "\n… (cut: read the file for the rest)" }
        return "\n\nProject instructions written by the user:\n" + all
    }

    /// Reads the shared project markdown files for prompt injection / handoff.
    static func loadSharedContext(in workspace: URL) -> [String: String] {
        var result: [String: String] = [:]
        for name in managedFiles {
            let url = workspace.appendingPathComponent(name)
            if let text = try? String(contentsOf: url, encoding: .utf8) {
                result[name] = text
            }
        }
        return result
    }
}
