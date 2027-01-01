import Foundation

/// The files the agent changed in its latest task, as they were before and after, so they can be undone and redone.
/// Covers write_file, edit_file and delete_file. Commands run in the terminal are not covered.
struct FileCheckpoint: Codable, Equatable {
    struct Version: Codable, Equatable {
        var data: Data
        var mode: Int?

        /// nil when there is no file. Throws when the file cannot be kept.
        static func read(_ url: URL) throws -> Version? {
            let fm = FileManager.default
            guard fm.fileExists(atPath: url.path) else { return nil }
            let info = try fm.attributesOfItem(atPath: url.path)
            guard (info[.size] as? Int ?? 0) <= maxBytes else { throw CocoaError(.fileReadTooLarge) }
            return Version(data: try Data(contentsOf: url), mode: info[.posixPermissions] as? Int)
        }
    }
    struct Entry: Codable, Equatable {
        var path: String
        var before: Version?
        var after: Version?
    }

    static let maxBytes = 20 * 1024 * 1024

    var workspace: String
    var entries: [Entry] = []
    /// Changed files that were too large to keep.
    var notKept: [String] = []
    var undone = false
    /// Files left alone by the last undo or redo because they had changed since.
    var conflicts: [String] = []
    /// The model has not been told yet about the last undo or redo.
    var needsNote = false

    static func target(tool: String, args: [String: Any], workspace: URL) -> URL? {
        guard ["write_file", "edit_file", "delete_file"].contains(tool),
              let path = args["path"] as? String, !path.isEmpty else { return nil }
        return try? ToolEngine.resolveWorkspaceURL(workspace: workspace, rawPath: path)
    }

    mutating func record(_ path: String, before: Result<Version?, Error>, url: URL) {
        guard !notKept.contains(path) else { return }
        guard case .success(let old) = before, let new = try? Version.read(url) as Version?? else {
            entries.removeAll { $0.path == path }
            notKept.append(path)
            return
        }
        if let i = entries.firstIndex(where: { $0.path == path }) {
            entries[i].after = new
        } else {
            entries.append(Entry(path: path, before: old, after: new))
        }
    }

    /// Switches the files between both versions. A file that is no longer as the last switch left it is not touched.
    mutating func toggle() {
        let root = URL(fileURLWithPath: workspace)
        conflicts = []
        for entry in entries {
            let expected = undone ? entry.before : entry.after
            let wanted = undone ? entry.after : entry.before
            guard let url = try? ToolEngine.resolveWorkspaceURL(workspace: root, rawPath: entry.path),
                  let now = try? Version.read(url) as Version??,
                  now?.data == expected?.data || now?.data == wanted?.data else {
                conflicts.append(entry.path)
                continue
            }
            if now?.data == wanted?.data { continue }
            do {
                if let wanted {
                    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try wanted.data.write(to: url, options: .atomic)
                    if let mode = wanted.mode {
                        try? FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
                    }
                } else {
                    try FileManager.default.removeItem(at: url)
                }
            } catch {
                conflicts.append(entry.path)
            }
        }
        undone.toggle()
        needsNote = true
    }

    var note: String {
        let done = entries.map(\.path).filter { !conflicts.contains($0) }
        let what = undone ? "undid your last changes to" : "put back your changes to"
        return "Note: the user \(what) these files: \(done.joined(separator: ", ")). Read them again before editing them."
    }

    var summary: Summary {
        Summary(files: entries.map(\.path), undone: undone, conflicts: conflicts, notKept: notKept)
    }

    /// What the chat shows, without the file contents.
    struct Summary: Equatable {
        var files: [String]
        var undone = false
        var conflicts: [String] = []
        var notKept: [String] = []

        var title: String {
            let n = files.count
            if undone { return L10n.t("Changes undone", "Cambios deshechos") }
            return n == 1 ? L10n.t("1 file changed", "1 archivo cambiado") : L10n.t("\(n) files changed", "\(n) archivos cambiados")
        }

        var detail: String {
            func names(_ paths: [String]) -> String {
                let shown = paths.prefix(3).map { ($0 as NSString).lastPathComponent }.joined(separator: ", ")
                return paths.count > 3 ? shown + " +\(paths.count - 3)" : shown
            }
            if !conflicts.isEmpty {
                return L10n.t("Left alone, changed since then: ", "Sin tocar, cambiaron después: ") + names(conflicts)
            }
            let text = names(files)
            return notKept.isEmpty ? text : text + " · " + L10n.t("too large to undo: ", "muy grandes para deshacer: ") + names(notKept)
        }
    }

    // MARK: - Disk

    private static func file(_ id: String) -> URL {
        AgentStore.stateDir.appendingPathComponent("checkpoints/\(id).json")
    }

    static func load(_ id: String) -> FileCheckpoint? {
        (try? Data(contentsOf: file(id))).flatMap { try? JSONDecoder().decode(FileCheckpoint.self, from: $0) }
    }

    func save(_ id: String) {
        let url = Self.file(id)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? JSONEncoder().encode(self).write(to: url, options: .atomic)
    }

    static func delete(_ id: String) {
        try? FileManager.default.removeItem(at: file(id))
    }
}
