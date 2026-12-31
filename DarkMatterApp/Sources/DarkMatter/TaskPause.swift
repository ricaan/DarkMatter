import Foundation

/// What is needed to go on with a paused task, saved in the chat's file next to its messages.
struct PauseRecord: Codable, Equatable {
    var request: String
    var plan: [PlanStep]
    var planWritten: Bool
    /// Steps already used, so pausing does not reset the step limit.
    var step: Int
    var maxSteps: Int
    var graceGranted: Bool
    var continuations: Int
    var hasNewWork: Bool
    var hybridGuide: String?
    /// Modification time of each file the model read or wrote; `missing` if there was none.
    var files: [String: Double]

    static let missing: Double = -1

    var title: String { L10n.t("Paused · step \(max(1, step))", "En pausa · paso \(max(1, step))") }

    var detail: String {
        let done = plan.filter { $0.status == "done" || $0.status == "skipped" }.count
        guard !plan.isEmpty else {
            return L10n.t("The work is saved. You can close the app and continue later.", "El trabajo está guardado. Puedes cerrar la app y continuar después.")
        }
        let current = plan.first { $0.status == "in_progress" }
        let next = current ?? plan.first { $0.status == "pending" }
        let label = current == nil ? L10n.t("Next", "Sigue") : L10n.t("In progress", "En curso")
        return L10n.t("\(done) of \(plan.count) plan steps done", "\(done) de \(plan.count) pasos del plan listos")
            + (next.map { " · \(label): \($0.title)" } ?? "")
    }
}

enum PauseRequest: Equatable {
    /// Wait for the current step to finish.
    case afterStep
    /// Drop the answer being written and pause; that step runs again later.
    case now
}

enum TaskPause {
    /// Tool calls the model asked for that never ran, because the pause came first.
    static func unansweredCalls(in history: [SavedMessage]) -> [SavedToolCall] {
        guard let last = history.lastIndex(where: { $0.role != "tool" }), history[last].role == "assistant" else { return [] }
        let answered = Set(history[(last + 1)...].compactMap(\.tool_call_id))
        return (history[last].tool_calls ?? []).filter { !answered.contains($0.id) }
    }

    /// The API needs an answer for every tool call before another message.
    static func answeringPending(_ history: [SavedMessage], reason: String) -> [SavedMessage] {
        history + unansweredCalls(in: history).map {
            SavedMessage(role: "tool", content: "{\"error\":\"\(reason)\"}", tool_call_id: $0.id, name: $0.function.name)
        }
    }

    static func path(of call: SavedToolCall) -> String? {
        guard let data = call.function.arguments.data(using: .utf8),
              let args = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let path = args["path"] as? String, !path.isEmpty else { return nil }
        return path
    }

    /// Times of the files used so far. Folders are left out: they change with every file.
    static func fileTimes(in history: [SavedMessage], workspace: URL) -> [String: Double] {
        let pending = Set(unansweredCalls(in: history).map(\.id))
        let calls = history.flatMap { $0.tool_calls ?? [] }.filter { !pending.contains($0.id) }
        return Set(calls.compactMap(path(of:))).reduce(into: [:]) { times, path in
            if let time = modified(path, workspace: workspace) { times[path] = time }
        }
    }

    static func changedFiles(since files: [String: Double], workspace: URL) -> [String] {
        files.filter { path, time in
            guard let now = modified(path, workspace: workspace) else { return false }
            return abs(now - time) > 0.001
        }.keys.sorted()
    }

    /// nil for a folder.
    private static func modified(_ path: String, workspace: URL) -> Double? {
        let full = path.hasPrefix("/") ? path : workspace.appendingPathComponent(path).path
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: full) else { return PauseRecord.missing }
        if attributes[.type] as? FileAttributeType == .typeDirectory { return nil }
        return (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? PauseRecord.missing
    }

    /// Tells the model where it is. It is sent with the request, not shown in the chat.
    static func note(changed: [String], hasNewMessage: Bool) -> String {
        var text = hasNewMessage
            ? "The user paused the task and wrote the message above before resuming. Follow it, and go on with the paused task unless it says otherwise."
            : "The user paused the task and has now resumed it. Go on from where you stopped."
        text += " Do not repeat finished work."
        if !changed.isEmpty {
            text += " These files changed during the pause, so read them again before using or editing them: \(changed.joined(separator: ", "))."
        }
        return text
    }
}
