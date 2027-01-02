import Foundation

/// Per-conversation runtime state owned by `ChatGenerationCoordinator` so generation
/// continues uninterrupted regardless of which conversation is currently displayed.
struct ConversationSessionState {
    enum TaskKind: Equatable, Sendable {
        case none
        case local
        case cloud
    }

    let id: String
    var title: String
    var workspaceURL: URL
    /// Original workspace path persisted on disk; preserved even if the window falls back to another folder.
    var originalWorkspacePath: String = ""
    /// True when the original workspace folder was missing and the window fell back to its own folder.
    var usesFallbackWorkspace: Bool = false
    var workspaceBeforeTemp: URL? = nil
    var activeClassId: String? = nil
    var activeClassSubfolder: String = ""
    /// Guides with questions instead of answering.
    var tutor: Bool = false
    /// Permissions of a scheduled or remote task, instead of the ones chosen in the window.
    var ownMode: PermissionMode? = nil
    /// Origin of the active/latest turn so remote tasks always respect stricter window permissions (e.g. `.readonly`).
    var actionOrigin: ChatActionOrigin = .window
    /// Whether the currently running task is local (Splash agent loop) or cloud.
    var taskKind: TaskKind = .none
    /// Files changed since the project's checks last passed.
    var needsChecks: Bool = false

    var messages: [UIMessage] = []
    var apiHistory: [SavedMessage] = []
    var planSteps: [PlanStep] = []
    var modelAlert: ModelAlert? = nil
    var statusText: String = L10n.t("Ready", "Listo")
    var latestMetrics: String = "Ready"

    var isRunning: Bool = false
    var isQueued: Bool = false
    var isGeneratingImage: Bool = false
    var imageGenProgress: Double = 0.0
    var imageGenStage: String = ""
    var imageGenStartedAt: Date? = nil
    var imageGenETASeconds: Int? = nil
    var currentTurnStartedAt: Date? = nil
    var lastModelActivityAt: Date = Date()
    var pendingApproval: PendingApprovalItem? = nil
    var allowAllThisTurn: Bool = false

    /// Only the local agent can pause: cloud answers and image generation cannot be continued.
    var canPause: Bool = false
    var pauseRequest: PauseRequest? = nil
    var isRunningTool: Bool = false
    var paused: PauseRecord? = nil
    var checkpoint: FileCheckpoint? = nil
    /// Sent while the agent works and not read yet.
    var followUps: [FollowUp] = []
    /// Follow-ups recovered from disk on reload: never auto-sent or read by the agent;
    /// returned to the user's composer box only when the chat is opened in the window.
    var recoveredFollowUps: [SavedFollowUp] = []

    /// Per-session handoff and stall-recovery tracking so concurrent/background chats never reset each other.
    var handoffState: HandoffState = HandoffState()
    var stallCount: Int = 0
    var stallRecoveryState: StallRecoveryState = .generating

    var approvalContinuation: CheckedContinuation<ApprovalDecision, Never>? = nil
    var runTask: Task<Void, Never>? = nil
    var watchdogTask: Task<Void, Never>? = nil
}

/// Application-level coordinator keyed by `conversationID`.
/// - Keeps streamed chunks, plans, alerts, approvals, and tasks bound to their conversation.
/// - Serializes inference requests against Splash (`--max-concurrent-requests 1`) via a FIFO queue
///   so switching chats never cancels active generation and concurrent sends never collide.
@MainActor
final class ChatGenerationCoordinator: ObservableObject {
    @Published private(set) var runningConversationIDs: Set<String> = []
    @Published private(set) var queuedConversationIDs: Set<String> = []
    @Published private(set) var approvalPendingIDs: Set<String> = []

    private var sessions: [String: ConversationSessionState] = [:]
    private var activeSlotOwnerID: String? = nil
    private var inferenceQueue: [String] = []
    private var slotWaiters: [String: CheckedContinuation<Bool, Never>] = [:]

    func session(for id: String) -> ConversationSessionState? {
        sessions[id]
    }

    func hasSession(_ id: String) -> Bool {
        sessions[id] != nil
    }

    func isRunning(_ id: String) -> Bool {
        runningConversationIDs.contains(id)
    }

    func isQueued(_ id: String) -> Bool {
        queuedConversationIDs.contains(id)
    }

    func hasPendingApproval(_ id: String) -> Bool {
        approvalPendingIDs.contains(id)
    }

    func isActiveSlot(_ id: String) -> Bool {
        activeSlotOwnerID == id
    }

    var anyRunning: Bool {
        !runningConversationIDs.isEmpty
    }

    var activeSessionCount: Int {
        runningConversationIDs.count
    }

    var allSessionIDs: [String] {
        Array(sessions.keys)
    }

    var hasAnyPausedSession: Bool {
        sessions.values.contains { $0.paused != nil }
    }

    @discardableResult
    func ensureSession(
        id: String,
        title: String,
        workspaceURL: URL,
        workspaceBeforeTemp: URL? = nil,
        activeClassId: String? = nil,
        activeClassSubfolder: String = ""
    ) -> ConversationSessionState {
        if let existing = sessions[id] {
            return existing
        }
        let created = ConversationSessionState(
            id: id,
            title: title,
            workspaceURL: workspaceURL,
            originalWorkspacePath: workspaceURL.path,
            workspaceBeforeTemp: workspaceBeforeTemp,
            activeClassId: activeClassId,
            activeClassSubfolder: activeClassSubfolder
        )
        sessions[id] = created
        return created
    }

    func updateSession(_ id: String, mutate: (inout ConversationSessionState) -> Void) {
        guard var state = sessions[id] else { return }
        mutate(&state)
        sessions[id] = state
        syncPublishedFlags(for: id, state: state)
        onSessionUpdated?(id)
    }

    /// Called whenever running, queued, or approval-pending sets change.
    var onStateChanged: (() -> Void)?
    /// Called when any session (foreground or background) is mutated; nil when remote control is off.
    var onSessionUpdated: ((String) -> Void)?

    func removeSession(_ id: String) {
        cancel(id)
        sessions.removeValue(forKey: id)
        runningConversationIDs.remove(id)
        queuedConversationIDs.remove(id)
        approvalPendingIDs.remove(id)
        onStateChanged?()
    }

    /// Which task each chat is on, so a finished one does not clean up after the one that replaced it
    /// (hybrid mode starts the local agent from inside the cloud task).
    private var currentTask: [String: UUID] = [:]
    /// Called when a chat has really finished, not when the cloud hands its task to the local agent.
    var onTaskEnd: ((String) -> Void)?

    /// Registers a generation task for `id`. Returns `false` if `id` already has a running task
    /// (preventing duplicate concurrent generations for the same conversation).
    func beginTask(
        id: String,
        kind: ConversationSessionState.TaskKind = .none,
        operation: @escaping @MainActor () async -> Void
    ) -> Bool {
        if sessions[id]?.isRunning == true {
            return false
        }
        updateSession(id) { state in
            state.isRunning = true
            state.taskKind = kind
            state.allowAllThisTurn = false
            state.modelAlert = nil
            state.pauseRequest = nil
            state.isRunningTool = false
            state.paused = nil
            state.lastModelActivityAt = Date()
            state.currentTurnStartedAt = Date()
        }
        let token = UUID()
        currentTask[id] = token
        let task = Task { @MainActor [weak self] in
            await operation()
            guard let self, self.currentTask[id] == token else { return }
            self.currentTask[id] = nil
            self.finishTaskCleanup(id: id)
            self.onTaskEnd?(id)
        }
        updateSession(id) { state in
            state.runTask = task
        }
        return true
    }

    /// Acquires the single Splash inference slot (FIFO). Returns `false` if cancelled while waiting.
    func acquireInferenceSlot(for id: String) async -> Bool {
        if Task.isCancelled { return false }
        if activeSlotOwnerID == nil || activeSlotOwnerID == id {
            activeSlotOwnerID = id
            updateSession(id) { state in
                state.isQueued = false
            }
            return !Task.isCancelled
        }

        if !inferenceQueue.contains(id) {
            inferenceQueue.append(id)
        }
        updateSession(id) { state in
            state.isQueued = true
            state.statusText = L10n.t("Queued — waiting for active reply…", "En cola — esperando respuesta activa…")
        }

        return await withCheckedContinuation { cont in
            slotWaiters[id] = cont
        }
    }

    /// Releases the inference slot held by `id` and hands it to the next queued conversation.
    func releaseInferenceSlot(for id: String) {
        guard activeSlotOwnerID == id else {
            removeFromQueue(id, resumeCancelled: false)
            return
        }
        activeSlotOwnerID = nil
        promoteNextInQueue()
    }

    /// Cancels ONLY conversation `id`'s task (queued or active). Other conversations keep running.
    @discardableResult
    func cancel(_ id: String) -> Bool {
        guard var state = sessions[id] else { return false }
        let wasActiveSlot = (activeSlotOwnerID == id)
        state.watchdogTask?.cancel()
        state.watchdogTask = nil
        state.runTask?.cancel()
        state.runTask = nil

        if let cont = state.approvalContinuation {
            state.approvalContinuation = nil
            state.pendingApproval = nil
            cont.resume(returning: .deny)
        }

        removeFromQueue(id, resumeCancelled: true)
        if wasActiveSlot {
            activeSlotOwnerID = nil
            promoteNextInQueue()
        }

        state.isRunning = false
        state.isQueued = false
        state.taskKind = .none
        state.isGeneratingImage = false
        state.imageGenProgress = 0.0
        state.imageGenStage = ""
        state.imageGenStartedAt = nil
        state.imageGenETASeconds = nil
        state.currentTurnStartedAt = nil
        state.planSteps = []
        state.canPause = false
        state.pauseRequest = nil
        state.isRunningTool = false
        state.statusText = L10n.t("Stopped", "Detenido")
        if let idx = state.messages.indices.last, state.messages[idx].isStreaming {
            state.messages[idx].isStreaming = false
            state.messages[idx].endedAt = Date()
        }
        sessions[id] = state
        syncPublishedFlags(for: id, state: state)
        return wasActiveSlot
    }

    /// Asks conversation `id` to pause at a safe point. A second request while the model writes pauses at once;
    /// a running tool always finishes, so no file or command is left half done.
    func requestPause(_ id: String) {
        guard var state = sessions[id], state.isRunning, state.canPause, !state.isGeneratingImage else { return }
        let wantsNow = state.pauseRequest != nil
        state.pauseRequest = wantsNow && !state.isRunningTool ? .now : (state.pauseRequest ?? .afterStep)
        let approval = state.approvalContinuation
        state.approvalContinuation = nil
        if approval != nil { state.pendingApproval = nil }
        sessions[id] = state
        syncPublishedFlags(for: id, state: state)
        approval?.resume(returning: .deny)
        if slotWaiters[id] != nil {
            // Still waiting for its turn: nothing to finish.
            removeFromQueue(id, resumeCancelled: true)
        } else if state.pauseRequest == .now {
            state.runTask?.cancel()
        }
    }

    func cancelAll() {
        let allIDs = Array(sessions.keys)
        for id in allIDs {
            _ = cancel(id)
        }
        inferenceQueue.removeAll()
        for (_, cont) in slotWaiters {
            cont.resume(returning: false)
        }
        slotWaiters.removeAll()
        activeSlotOwnerID = nil
    }

    func resolveApproval(for id: String, decision: ApprovalDecision) {
        guard var state = sessions[id] else { return }
        let cont = state.approvalContinuation
        state.approvalContinuation = nil
        state.pendingApproval = nil
        if decision == .allowTurn {
            state.allowAllThisTurn = true
        }
        sessions[id] = state
        syncPublishedFlags(for: id, state: state)
        cont?.resume(returning: decision == .allowTurn ? .allowOnce : decision)
    }

    private func finishTaskCleanup(id: String) {
        releaseInferenceSlot(for: id)
        updateSession(id) { state in
            state.watchdogTask?.cancel()
            state.watchdogTask = nil
            state.runTask = nil
            state.isRunning = false
            state.isQueued = false
            state.taskKind = .none
            state.currentTurnStartedAt = nil
            state.pendingApproval = nil
            state.canPause = false
            state.pauseRequest = nil
            state.isRunningTool = false
            if state.paused == nil { state.planSteps = [] }
        }
    }

    private func removeFromQueue(_ id: String, resumeCancelled: Bool) {
        inferenceQueue.removeAll { $0 == id }
        if let waiter = slotWaiters.removeValue(forKey: id) {
            if resumeCancelled {
                waiter.resume(returning: false)
            }
        }
    }

    private func promoteNextInQueue() {
        while activeSlotOwnerID == nil && !inferenceQueue.isEmpty {
            let nextID = inferenceQueue.removeFirst()
            guard let state = sessions[nextID], state.isRunning else {
                if let waiter = slotWaiters.removeValue(forKey: nextID) {
                    waiter.resume(returning: false)
                }
                continue
            }
            activeSlotOwnerID = nextID
            updateSession(nextID) { s in
                s.isQueued = false
                s.lastModelActivityAt = Date()
            }
            if let waiter = slotWaiters.removeValue(forKey: nextID) {
                waiter.resume(returning: true)
            }
        }
    }

    private func syncPublishedFlags(for id: String, state: ConversationSessionState) {
        if state.isRunning {
            runningConversationIDs.insert(id)
        } else {
            runningConversationIDs.remove(id)
        }
        if state.isQueued {
            queuedConversationIDs.insert(id)
        } else {
            queuedConversationIDs.remove(id)
        }
        if state.pendingApproval != nil {
            approvalPendingIDs.insert(id)
        } else {
            approvalPendingIDs.remove(id)
        }
        onStateChanged?()
    }
}
