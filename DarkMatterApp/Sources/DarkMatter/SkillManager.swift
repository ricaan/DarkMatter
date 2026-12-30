import Foundation

struct DarkMatterSkill: Identifiable, Equatable {
    let id: String
    let name: String
    let description: String
    let source: String       // "Global" | "DarkMatter" | "Built-in"
    let directoryPath: String
    let skillFilePath: String
    let body: String
    let triggerKeywords: [String]
}

/// Discovers local SKILL.md packs from ~/.gemini/config/skills/ (e.g. logo-design!)
/// and ~/Library/Application Support/Splash/DarkMatter/skills/, plus built-in skills.
@MainActor
final class SkillManager: ObservableObject {
    static let globalSkillsDir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".gemini/config/skills")
    static let localSkillsDir = EngineManager.splashSupportDir
        .appendingPathComponent("DarkMatter/skills")

    @Published var skills: [DarkMatterSkill] = []

    init() {
        try? FileManager.default.createDirectory(at: Self.localSkillsDir, withIntermediateDirectories: true)
        reloadSkills()
    }

    func reloadSkills() {
        var loaded: [DarkMatterSkill] = []
        var seen = Set<String>()

        // 1. User-installed global skills (~/.gemini/config/skills/<name>/SKILL.md) — includes logo-design!
        for skill in Self.scanDirectory(Self.globalSkillsDir, source: "Global") {
            if seen.insert(skill.id).inserted { loaded.append(skill) }
        }

        // 2. DarkMatter-specific custom skills
        for skill in Self.scanDirectory(Self.localSkillsDir, source: "DarkMatter") {
            if seen.insert(skill.id).inserted { loaded.append(skill) }
        }

        // 3. Built-in skills (if not already overridden on disk)
        for builtIn in Self.builtInSkills() where seen.insert(builtIn.id).inserted {
            loaded.append(builtIn)
        }

        skills = loaded.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func skill(named id: String) -> DarkMatterSkill? {
        let low = id.lowercased()
        return skills.first { $0.id.lowercased() == low || $0.name.lowercased() == low }
    }

    /// Returns skills explicitly pinned by the user OR auto-matched by prompt keywords.
    func activeSkills(pinnedIds: Set<String>, prompt: String) -> [DarkMatterSkill] {
        let lower = prompt.lowercased()
        return skills.filter { skill in
            if pinnedIds.contains(skill.id) { return true }
            return skill.triggerKeywords.contains { kw in lower.contains(kw) }
        }
    }

    nonisolated static func scanDirectory(_ dir: URL, source: String) -> [DarkMatterSkill] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else {
            return []
        }
        var out: [DarkMatterSkill] = []
        for entry in entries {
            let skillMD = entry.appendingPathComponent("SKILL.md")
            guard fm.fileExists(atPath: skillMD.path),
                  let raw = try? String(contentsOf: skillMD, encoding: .utf8) else { continue }
            let parsed = parseSkillMarkdown(raw, fallbackName: entry.lastPathComponent)
            let keywords = inferKeywords(for: parsed.name)
            out.append(DarkMatterSkill(
                id: parsed.name.lowercased(),
                name: parsed.name,
                description: parsed.description,
                source: source,
                directoryPath: entry.path,
                skillFilePath: skillMD.path,
                body: parsed.body,
                triggerKeywords: keywords
            ))
        }
        return out
    }

    nonisolated static func parseSkillMarkdown(_ raw: String, fallbackName: String) -> (name: String, description: String, body: String) {
        var name = fallbackName
        var desc = ""
        var body = raw

        if raw.hasPrefix("---\n") || raw.hasPrefix("---\r\n") {
            let parts = raw.components(separatedBy: "\n---")
            if parts.count >= 2 {
                let header = parts[0].replacingOccurrences(of: "---", with: "")
                body = parts.dropFirst().joined(separator: "\n---").trimmingCharacters(in: .whitespacesAndNewlines)
                for line in header.components(separatedBy: .newlines) {
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    if trimmed.hasPrefix("name:") {
                        name = trimmed.dropFirst(5).trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                    } else if trimmed.hasPrefix("description:") {
                        desc = trimmed.dropFirst(12).trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                    }
                }
            }
        }
        return (name, desc, body)
    }

    private nonisolated static func inferKeywords(for name: String) -> [String] {
        let low = name.lowercased()
        if low.contains("logo") { return ["logo", "logotype", "wordmark", "monogram", "brand mark", "app icon", "favicon", "isotipo", "svg logo"] }
        if low.contains("swift") || low.contains("xcode") { return ["xcode", "swiftui", "swift package", "macos app", "ios app", "proyecto xcode"] }
        if low.contains("study") { return ["flashcard", "examen", "quiz", "estudiar", "parcial", "repaso"] }
        return []
    }

    private nonisolated static func builtInSkills() -> [DarkMatterSkill] {
        [
            DarkMatterSkill(
                id: "swiftui-xcode",
                name: "swiftui-xcode",
                description: "Create, build, test, and open native macOS / iOS SwiftUI & Xcode projects cleanly using create_swift_project.",
                source: "Built-in",
                directoryPath: "",
                skillFilePath: "",
                body: """
                # SwiftUI & Xcode Project Skill
                When the user asks to create a macOS app, iOS app, SwiftUI UI, or Xcode project:
                1. Call `update_plan` first with clear steps (Scaffold -> Implement views -> Build & test -> Summarize).
                2. Call `create_swift_project` with `template: "macos_swiftui"` (or `"ios_swiftui"` / `"swift_cli"`).
                3. Add or refine views with `write_file` / `edit_file` using clean SwiftUI (`@StateObject`, `@ObservedObject`, adaptive Light/Dark colors, SF Symbols).
                4. Verify with `run_command` (`cd <project> && swift build && swift test`).
                5. Fix any compiler errors immediately and explain how to open `Package.swift` in Xcode (or pass `open_in_xcode: true`).
                """,
                triggerKeywords: ["xcode", "swiftui", "swift package", "macos app", "ios app", "proyecto de xcode", "proyecto xcode", "app de mac"]
            ),
            DarkMatterSkill(
                id: "study-assistant",
                name: "study-assistant",
                description: "Generate structured summaries, flashcards, practice quizzes, and cited study guides from class PDF/PPTX/Word documents.",
                source: "Built-in",
                directoryPath: "",
                skillFilePath: "",
                body: """
                # Study Assistant Skill
                1. Use `search_class_materials` and `read_class_material` when a class/subfolder is pinned.
                2. Always cite exact filenames and `[Page N]` / `[Slide N]` references.
                3. Offer clean structured study formats: executive summary, key definitions, flashcards (Q/A), and short practice quiz.
                4. Use `create_pdf` when the user wants a printable study guide PDF.
                """,
                triggerKeywords: ["flashcard", "examen", "quiz", "estudiar", "parcial", "guía de estudio", "study guide"]
            )
        ]
    }
}
