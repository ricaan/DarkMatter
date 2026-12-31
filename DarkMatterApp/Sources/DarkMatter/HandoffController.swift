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
            return .pause(reason: L10n.t("Paused after \(state.stallsWithoutProgress) consecutive handoffs without verifiable file/plan progress", "En pausa tras \(state.stallsWithoutProgress) relevos sin avance en archivos ni plan"))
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

    /// Builds the bootstrap prompt for the newly opened linked chat.
    static func buildResumePrompt(previousChatId: String, workspaceURL: URL) -> String {
        let context = ProjectContext.loadSharedContext(in: workspaceURL)
        let presentFiles = ProjectContext.managedFiles.filter { context[$0] != nil }
        let filesSummary = presentFiles.isEmpty ? "none found yet" : presentFiles.joined(separator: ", ")

        return """
        \(resumePrefix) `\(previousChatId)`.

        1. Read the shared project files in this workspace (\(filesSummary)).
        2. Verify real repository state (`git status` and test suite) before making changes.
        3. Continue from the next step listed in `HANDOFF.md` and update `HANDOFF.md` after each step.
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
