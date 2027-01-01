import Foundation

enum HandoffDecision: Equatable {
    case continueNormally
    case triggerHandoff(reason: String)
    case pause(reason: String)
}

struct HandoffState: Equatable {
    var handoffCount: Int = 0
    var stallsWithoutProgress: Int = 0
    var maxHandoffs: Int = 20
    var maxStalls: Int = 2
    var isPaused: Bool = false
    var lastChangedFilesCount: Int = 0
    var lastCompletedPlanSteps: Int = 0
    var thresholdRatio: Double = HandoffController.defaultThresholdRatio

    /// Call only when the user starts a brand-new task.
    mutating func resetForNewTask() {
        handoffCount = 0
        stallsWithoutProgress = 0
        isPaused = false
        lastChangedFilesCount = 0
        lastCompletedPlanSteps = 0
    }

    /// Verifiable progress based on changed files or completed plan steps (not model claims).
    mutating func recordAndCheckVerifiableProgress(changedFilesCount: Int, completedPlanSteps: Int) -> Bool {
        let progressed = (changedFilesCount > lastChangedFilesCount) || (completedPlanSteps > lastCompletedPlanSteps)
        lastChangedFilesCount = max(lastChangedFilesCount, changedFilesCount)
        lastCompletedPlanSteps = max(lastCompletedPlanSteps, completedPlanSteps)
        return progressed
    }
}

enum HandoffController {
    /// Default handoff threshold (75%). In DEBUG builds, can be overridden via
    /// UserDefaults key `dm.handoffThreshold` (e.g. 0.10 for 10% testing).
    static var defaultThresholdRatio: Double {
        #if DEBUG
        let override = UserDefaults.standard.double(forKey: "dm.handoffThreshold")
        if override > 0.01 && override <= 1.0 { return override }
        #endif
        return 0.75
    }
    /// Evaluates whether the agent should continue, hand off to a new chat, or pause.
    static func evaluate(
        usedTokens: Int,
        maxTokens: Int,
        isMidTool: Bool,
        isStoppedByUser: Bool,
        isDestructiveNext: Bool,
        hasProgressThisStep: Bool,
        state: inout HandoffState
    ) -> HandoffDecision {
        if isStoppedByUser {
            state.isPaused = true
            return .pause(reason: L10n.t("Stopped by user — handoff chain cancelled", "Detenido por ti: se canceló el relevo"))
        }
        if state.isPaused {
            return .pause(reason: "Handoff chain is paused")
        }
        if isDestructiveNext {
            state.isPaused = true
            return .pause(reason: L10n.t("Confirmation required before destructive action", "Hace falta confirmar antes de una acción destructiva"))
        }
        // Never hand off in the middle of a tool execution.
        if isMidTool {
            return .continueNormally
        }
        guard maxTokens > 0 else {
            return .continueNormally
        }

        let ratio = Double(usedTokens) / Double(maxTokens)
        guard ratio >= state.thresholdRatio else {
            return .continueNormally
        }

        if state.handoffCount >= state.maxHandoffs {
            state.isPaused = true
            return .pause(reason: L10n.t("Reached handoff limit (\(state.maxHandoffs))", "Límite de relevos alcanzado (\(state.maxHandoffs))"))
        }

        if hasProgressThisStep {
            state.stallsWithoutProgress = 0
        } else {
            state.stallsWithoutProgress += 1
        }

        if state.stallsWithoutProgress >= state.maxStalls {
            state.isPaused = true
            return .pause(reason: L10n.t("Paused after \(state.stallsWithoutProgress) chats in a row without changing any file", "En pausa tras \(state.stallsWithoutProgress) chats seguidos sin cambiar ningún archivo"))
        }

        state.handoffCount += 1
        let pct = Int((ratio * 100).rounded())
        return .triggerHandoff(reason: L10n.t("Context at \(pct)% (\(usedTokens)/\(maxTokens)) — handoff #\(state.handoffCount)", "Contexto al \(pct)% (\(usedTokens)/\(maxTokens)): relevo #\(state.handoffCount)"))
    }

    static let resumePrefix = "Automatic handoff from previous chat"

    /// Request carried to the next chat. A later message in the same chain is added, never lost.
    static func goal(previous: String?, latest: String) -> String {
        guard let previous, !previous.isEmpty else { return latest }
        if latest.isEmpty || latest.hasPrefix(resumePrefix) || previous.hasSuffix(latest) { return previous }
        return previous + "\n\nLatest message from the user:\n" + latest
    }

    /// Files the agent writes about its own work: changing them is not progress on the task.
    static func isProgress(_ path: String) -> Bool {
        let name = URL(fileURLWithPath: path).lastPathComponent
        return !ProjectContext.managedFiles.contains(name) && name != ProjectContext.historyFile
    }

    /// Asked to the model before its context is left behind, so the next chat does not investigate again.
    static func notesQuestion(words: Int = 350) -> String { """
    Your context is almost full and another chat will continue this task without seeing this one. \
    Write the notes it needs, in under \(words) words and with exact paths, line numbers and names:
    FOUND: causes already confirmed and facts already checked (test results with numbers).
    CHANGED: what you edited and why.
    DISCARDED: what you tried or read that is not worth repeating.
    NEXT: the exact next edit, with the file, the function and what to change.
    Write only the notes. Do not call tools.
    """ }

    /// Builds the bootstrap prompt for the newly opened linked chat.
    static func buildResumePrompt(previousChatId: String, notes: String? = nil, madeProgress: Bool = true) -> String {
        let known = notes.map { "\n\nNotes from the previous chat. They are already checked:\n\($0)" } ?? ""
        let start = madeProgress
            ? "Start with the next pending step."
            : "The previous chat read a lot and changed no project file. Do not do that again: if the task needs a change, read at most the file you are going to edit and make the edit; if it only needs an answer, write it now with the notes."
        return """
        \(resumePrefix) `\(previousChatId)`.

        - Everything you need is below. Do not read HANDOFF.md, PLAN.md or PROGRESS.md, and do not repeat checks or test runs whose results are in the notes.
        - \(start)
        - Run the tests after changing something, not before.
        - Write to the user in the language of the original request.\(known)
        """
    }

    /// Lists project files that would be sent to Gemini in Hybrid mode.
    static func filesForGeminiHybrid(in workspaceURL: URL) -> [String] {
        let ctx = ProjectContext.loadSharedContext(in: workspaceURL)
        return ProjectContext.managedFiles.filter { ctx[$0] != nil }
    }

    /// Resumes a paused handoff chain with optional extra handoff budget.
    static func resumeChain(_ state: inout HandoffState, extraHandoffs: Int = 5) {
        state.isPaused = false
        state.stallsWithoutProgress = 0
        if state.handoffCount >= state.maxHandoffs {
            state.maxHandoffs += max(1, extraHandoffs)
        }
    }
}
