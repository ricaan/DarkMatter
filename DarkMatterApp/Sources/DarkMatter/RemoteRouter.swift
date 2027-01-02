import Combine
import DarkMatterRemoteCore
import Foundation

extension RemoteActionStatus {
    init(from result: ChatActionResult) {
        switch result {
        case .done: self = .done
        case .notFound: self = .notFound
        case .folderMissing: self = .folderMissing
        case .stale: self = .stale
        case .unavailable: self = .unavailable
        }
    }
}

extension RemoteApprovalDecision {
    var asApprovalDecision: ApprovalDecision {
        switch self {
        case .allowOnce: return .allowOnce
        case .deny: return .deny
        }
    }
}

// MARK: - Disk-Persisted Request ID Deduplication Store (No Chat Content)

/// Persists recent `requestID` outcomes per device on disk without storing any chat text,
/// paths, or payloads. Records `.inFlight` atomically BEFORE mutating actions so even a
/// crash mid-action followed by a Mac restart never executes the same `requestID` twice.
/// Fix #23: Corrupt files are preserved untouched (NEVER treated as empty) and write errors
/// throw so a mutating action is NEVER executed if `.inFlight` cannot be persisted.
final class RemoteRequestStore {
    struct Entry: Codable, Equatable {
        let requestID: String
        var status: RemoteActionStatus? // nil while in-flight (crash-safe)
        var chatID: String?
        let recordedAt: Date
    }

    private let fileURL: URL?
    private let maxEntriesPerDevice: Int
    private var entriesByDevice: [String: [Entry]] = [:]
    private(set) var storageCorruptedError: String?

    var isCorrupted: Bool { storageCorruptedError != nil }

    init(fileURL: URL? = nil, maxEntriesPerDevice: Int = 256) {
        self.fileURL = fileURL
        self.maxEntriesPerDevice = max(1, maxEntriesPerDevice)
        if let fileURL, FileManager.default.fileExists(atPath: fileURL.path) {
            do {
                let data = try Data(contentsOf: fileURL)
                self.entriesByDevice = try JSONDecoder().decode([String: [Entry]].self, from: data)
            } catch {
                self.storageCorruptedError = "Corrupt request log at \(fileURL.lastPathComponent): \(error.localizedDescription)"
            }
        }
    }

    func lookup(deviceID: String, requestID: String) -> Entry? {
        entriesByDevice[deviceID]?.first(where: { $0.requestID == requestID })
    }

    /// Marks `requestID` as in-flight on disk before execution begins.
    /// Throws if persistence fails so the caller MUST NOT execute the action (Fix #23).
    func markInFlight(deviceID: String, requestID: String, chatID: String?) throws {
        if let err = storageCorruptedError {
            throw RemoteCryptoError.storageCorrupted(err)
        }
        var candidate = entriesByDevice
        var list = candidate[deviceID] ?? []
        list.removeAll { $0.requestID == requestID }
        list.append(Entry(requestID: requestID, status: nil, chatID: chatID, recordedAt: Date()))
        if list.count > maxEntriesPerDevice {
            list.removeFirst(list.count - maxEntriesPerDevice)
        }
        candidate[deviceID] = list
        try persist(candidate)
        entriesByDevice = candidate
    }

    /// Finalizes `requestID` with its exact `RemoteActionStatus` on disk.
    func recordOutcome(deviceID: String, requestID: String, status: RemoteActionStatus, chatID: String?) {
        guard storageCorruptedError == nil else { return }
        var candidate = entriesByDevice
        var list = candidate[deviceID] ?? []
        if let idx = list.firstIndex(where: { $0.requestID == requestID }) {
            list[idx].status = status
            list[idx].chatID = chatID
        } else {
            list.append(Entry(requestID: requestID, status: status, chatID: chatID, recordedAt: Date()))
            if list.count > maxEntriesPerDevice {
                list.removeFirst(list.count - maxEntriesPerDevice)
            }
        }
        candidate[deviceID] = list
        if (try? persist(candidate)) != nil {
            entriesByDevice = candidate
        }
    }

    func removeDevice(_ deviceID: String) {
        guard storageCorruptedError == nil else { return }
        entriesByDevice.removeValue(forKey: deviceID)
        try? persist(entriesByDevice)
    }

    private func persist(_ candidate: [String: [Entry]]) throws {
        guard let fileURL else { return }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(candidate)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            throw RemoteCryptoError.storageWriteFailed(error.localizedDescription)
        }
    }
}

// MARK: - Mac Remote Router + Live AgentStore Bridge

/// Routes authenticated remote commands strictly through Phase 0 ID-addressed `AgentStore` actions
/// with `origin: .remote`.
/// Fixes #23–#30:
/// - Corrupt request store blocks execution; failed `.inFlight` persist aborts action.
/// - UTF-8 offset deltas (`offsetUTF8`, `replaceText`) seeded on live bridge start & snapshot emit (no `"Hola.Hola."` dupes).
/// - O(1) dirty-session observation via `coordinator.onSessionUpdated` (streams BOTH foreground & background chats).
/// - Per-device sequences & per-device filtered replay buffer; `sync` never leaks another device's events and always terminates with `requestID`.
/// - Byte-accurate chunking with `chunkSetID` for approvals (90k+ CJK), snapshots, fileChanges, and chatList.
/// - Lightweight updates (`statusUpdate`, `approvalPart`, `approvalCleared`, `chatSummaryUpdate`) and paged history (`beforeMessageIndex`).
@MainActor
final class RemoteRouter {
    private unowned let store: AgentStore
    let serverSessionID: String
    private let requestStore: RemoteRequestStore
    private let maxBufferedEvents: Int
    private let maxBufferBytes: Int

    private struct BufferedEvent {
        let targetDeviceID: String
        let event: RemoteMacEvent
        let bytes: Int
    }

    private var nextSequenceByDevice: [String: UInt64] = [:]
    private var eventBuffer: [BufferedEvent] = []
    private var totalBufferBytes: Int = 0

    /// Watched chat per connected device ID (4 Hz for watched chats, 0.5 Hz for unwatched).
    private var watchedChatByDevice: [String: String] = [:]

    /// Pending text deltas grouped per `(chatID, messageID)`.
    private struct PendingDelta {
        let chatID: String
        let messageID: String
        let role: String
        var offsetUTF8: Int
        var text: String
        var replaceText: Bool
        var isStreaming: Bool
    }

    private var pendingDeltas: [String: PendingDelta] = [:]
    private var deltaFlushTask: Task<Void, Never>?
    private let activeDeltaInterval: TimeInterval
    private let backgroundDeltaInterval: TimeInterval

    /// Live bridge state tracking (seeded with existing text to avoid duplicating already-sent text!).
    private var cancellables: Set<AnyCancellable> = []
    private var lastSentTextByMsgKey: [String: String] = [:]
    private var lastSentApprovalID: [String: String] = [:]
    private var lastSentSummaryByChat: [String: RemoteChatSummary] = [:]
    private var lastRunningIDs: Set<String> = []
    private var lastPausedIDs: Set<String> = []
    private var dirtyChatIDs: Set<String> = []
    private var liveBridgeEnabled: Bool = false

    /// Provides currently connected approved peer device IDs for per-device broadcast sequencing.
    /// When `nil` (e.g. unit tests attaching `onEmit` directly), uses a single `"broadcast"` lane.
    var connectedDeviceIDsProvider: (() -> [String])?

    /// Emits `(targetDeviceID?, event)`.
    var onEmit: ((String?, RemoteMacEvent) -> Void)?

    var isRequestStoreCorrupted: Bool { requestStore.isCorrupted }
    var requestStoreError: String? { requestStore.storageCorruptedError }

    init(
        store: AgentStore,
        serverSessionID: String = UUID().uuidString,
        requestStoreURL: URL? = nil,
        maxBufferedEvents: Int = 256,
        maxBufferBytes: Int = RemoteProtocol.maxReplayBufferBytes,
        activeDeltaInterval: TimeInterval = RemoteProtocol.deltaBatchIntervalSeconds,
        backgroundDeltaInterval: TimeInterval = RemoteProtocol.backgroundDeltaBatchIntervalSeconds
    ) {
        self.store = store
        self.serverSessionID = serverSessionID
        self.requestStore = RemoteRequestStore(fileURL: requestStoreURL)
        self.maxBufferedEvents = max(1, maxBufferedEvents)
        self.maxBufferBytes = max(4096, maxBufferBytes)
        self.activeDeltaInterval = activeDeltaInterval
        self.backgroundDeltaInterval = backgroundDeltaInterval
    }

    deinit {
        deltaFlushTask?.cancel()
    }

    func currentSequence(for deviceID: String = "broadcast") -> UInt64 {
        let next = nextSequenceByDevice[deviceID] ?? 1
        return next > 1 ? next - 1 : 0
    }

    var currentBufferByteCount: Int { totalBufferBytes }

    // MARK: - Live Bridge from AgentStore & ChatGenerationCoordinator (Fixes #24, #25, #28, #29)

    func startLiveBridge() {
        guard !liveBridgeEnabled else { return }
        liveBridgeEnabled = true
        lastRunningIDs = store.coordinator.runningConversationIDs
        seedExistingSessionsBaseline()

        // Fix #25: O(1) notification on ANY session mutation (foreground OR background!).
        store.coordinator.onSessionUpdated = { [weak self] chatID in
            self?.handleDirtySession(chatID)
        }

        // Observe coordinator running/approval flag sets for transitions.
        store.coordinator.$runningConversationIDs
            .combineLatest(store.coordinator.$approvalPendingIDs)
            .sink { [weak self] _, _ in
                Task { @MainActor [weak self] in
                    self?.pollLiveChanges()
                }
            }
            .store(in: &cancellables)
    }

    func stopLiveBridge() {
        liveBridgeEnabled = false
        store.coordinator.onSessionUpdated = nil
        cancellables.removeAll()
        dirtyChatIDs.removeAll()
        stopBatching()
    }

    /// Seeds `lastSentTextByMsgKey`, `lastSentApprovalID`, and `lastPausedIDs` from existing sessions
    /// so starting the live bridge NEVER re-sends already-existing message text (Fix #24).
    private func seedExistingSessionsBaseline() {
        lastSentTextByMsgKey.removeAll()
        lastSentApprovalID.removeAll()
        lastPausedIDs.removeAll()
        for id in store.coordinator.allSessionIDs {
            guard let session = store.coordinator.session(for: id) else { continue }
            if session.paused != nil { lastPausedIDs.insert(id) }
            if let approval = session.pendingApproval { lastSentApprovalID[id] = approval.id }
            for msg in session.messages {
                lastSentTextByMsgKey["\(id)::\(msg.id)"] = msg.text
            }
        }
    }

    private func handleDirtySession(_ chatID: String) {
        guard liveBridgeEnabled else { return }
        dirtyChatIDs.insert(chatID)
        processSessionDelta(chatID: chatID)
    }

    func pollLiveChanges() {
        guard liveBridgeEnabled else { return }
        let idsToCheck: Set<String>
        if dirtyChatIDs.isEmpty {
            idsToCheck = Set(store.coordinator.allSessionIDs)
        } else {
            idsToCheck = dirtyChatIDs.union(store.coordinator.runningConversationIDs).union(lastRunningIDs)
            dirtyChatIDs.removeAll()
        }

        for id in idsToCheck {
            processSessionDelta(chatID: id)
        }

        let nowRunning = store.coordinator.runningConversationIDs
        let started = nowRunning.subtracting(lastRunningIDs)
        let finished = lastRunningIDs.subtracting(nowRunning)
        lastRunningIDs = nowRunning

        for id in started {
            emitLightweightStatusAndSummary(chatID: id)
        }
        for id in finished {
            flushPendingDeltas()
            emitLightweightStatusAndSummary(chatID: id)
        }
    }

    private func processSessionDelta(chatID id: String) {
        guard let session = store.coordinator.session(for: id) else { return }

        // 1. Check ONLY the last two messages (user message written on Mac + active assistant message) in O(1)!
        let tail = session.messages.suffix(2)
        for msg in tail {
            let key = "\(id)::\(msg.id)"
            let prev = lastSentTextByMsgKey[key]
            if prev == nil {
                lastSentTextByMsgKey[key] = msg.text
                if !msg.text.isEmpty {
                    enqueueTextDelta(
                        chatID: id,
                        messageID: msg.id,
                        role: msg.role.rawValue,
                        offsetUTF8: 0,
                        delta: msg.text,
                        replaceText: false,
                        isStreaming: msg.isStreaming
                    )
                }
            } else if let prev, msg.text != prev {
                lastSentTextByMsgKey[key] = msg.text
                if msg.text.hasPrefix(prev) {
                    let suffix = String(msg.text.dropFirst(prev.count))
                    if !suffix.isEmpty {
                        enqueueTextDelta(
                            chatID: id,
                            messageID: msg.id,
                            role: msg.role.rawValue,
                            offsetUTF8: prev.utf8.count,
                            delta: suffix,
                            replaceText: false,
                            isStreaming: msg.isStreaming
                        )
                    }
                } else {
                    // Text changed without being a pure append -> send explicit replacement!
                    enqueueTextDelta(
                        chatID: id,
                        messageID: msg.id,
                        role: msg.role.rawValue,
                        offsetUTF8: 0,
                        delta: msg.text,
                        replaceText: true,
                        isStreaming: msg.isStreaming
                    )
                }
            }
        }

        // 2. Lightweight approval push/clear (Fix #29 — does NOT resend full chat history!).
        if let approval = session.pendingApproval {
            if lastSentApprovalID[id] != approval.id {
                lastSentApprovalID[id] = approval.id
                let display = MCPManager.shownName(approval.toolName, arguments: approval.argumentsJSON)
                let parts = RemotePayloadChunker.chunkApproval(
                    approvalID: approval.id,
                    toolName: approval.toolName,
                    displayTitle: display,
                    argumentsJSON: approval.argumentsJSON
                )
                for part in parts {
                    broadcastEvent { seq in
                        RemoteMacEvent(
                            type: .approvalPart,
                            sequence: seq,
                            serverSessionID: serverSessionID,
                            chatID: id,
                            approvalPart: part
                        )
                    }
                }
                emitLightweightStatusAndSummary(chatID: id)
            }
        } else if lastSentApprovalID.removeValue(forKey: id) != nil {
            broadcastEvent { seq in
                RemoteMacEvent(
                    type: .approvalCleared,
                    sequence: seq,
                    serverSessionID: serverSessionID,
                    chatID: id
                )
            }
            emitLightweightStatusAndSummary(chatID: id)
        }

        // 3. Pause transition.
        let isPaused = session.paused != nil
        if isPaused && !lastPausedIDs.contains(id) {
            lastPausedIDs.insert(id)
            flushPendingDeltas()
            emitLightweightStatusAndSummary(chatID: id)
        } else if !isPaused && lastPausedIDs.contains(id) {
            lastPausedIDs.remove(id)
            emitLightweightStatusAndSummary(chatID: id)
        }
    }

    private func emitLightweightStatusAndSummary(chatID: String) {
        guard let session = store.coordinator.session(for: chatID) else { return }
        broadcastEvent { seq in
            RemoteMacEvent(
                type: .statusUpdate,
                sequence: seq,
                serverSessionID: serverSessionID,
                chatID: chatID,
                isRunning: session.isRunning,
                isQueued: session.isQueued,
                isPaused: session.paused != nil,
                statusText: session.statusText
            )
        }
        let summary = RemoteChatSummary(
            id: session.id,
            title: session.title,
            updatedAt: Date(),
            isRunning: session.isRunning,
            isPaused: session.paused != nil,
            hasPendingApproval: session.pendingApproval != nil
        )
        if lastSentSummaryByChat[chatID]?.isRunning != summary.isRunning ||
           lastSentSummaryByChat[chatID]?.isPaused != summary.isPaused ||
           lastSentSummaryByChat[chatID]?.hasPendingApproval != summary.hasPendingApproval ||
           lastSentSummaryByChat[chatID]?.title != summary.title {
            lastSentSummaryByChat[chatID] = summary
            broadcastEvent { seq in
                RemoteMacEvent(
                    type: .chatSummaryUpdate,
                    sequence: seq,
                    serverSessionID: serverSessionID,
                    chatID: chatID,
                    chatSummary: summary
                )
            }
        }
    }

    // MARK: - Command Handling

    func handleRawPlaintext(_ data: Data, fromDeviceID: String) -> [RemoteMacEvent] {
        do {
            let cmd = try RemoteClientCommand.decodeValidated(from: data)
            return handle(cmd, fromDeviceID: fromDeviceID)
        } catch let err as RemoteProtocolDecodeError {
            let code: RemoteProtocolErrorCode
            let msg: String
            switch err {
            case .messageTooLarge(let n):
                code = .messageTooLarge
                msg = "Message size \(n) exceeds protocol limit"
            case .unsupportedVersion(let v):
                code = .unsupportedVersion
                msg = "Unsupported protocol version \(v)"
            case .unknownCommand(let t):
                code = .unknownCommand
                msg = "Unknown command '\(t)'"
            case .invalidDecision(let d):
                code = .invalidDecision
                msg = "Invalid remote approval decision '\(d)'"
            case .malformedMessage(let detail):
                code = .malformedMessage
                msg = detail
            }
            return [emitToDevice(fromDeviceID) { seq in
                RemoteMacEvent(
                    type: .protocolError,
                    sequence: seq,
                    serverSessionID: serverSessionID,
                    errorCode: code,
                    errorMessage: msg
                )
            }]
        } catch {
            return [emitToDevice(fromDeviceID) { seq in
                RemoteMacEvent(
                    type: .protocolError,
                    sequence: seq,
                    serverSessionID: serverSessionID,
                    errorCode: .malformedMessage,
                    errorMessage: error.localizedDescription
                )
            }]
        }
    }

    func handle(_ command: RemoteClientCommand, fromDeviceID: String = "default-peer") -> [RemoteMacEvent] {
        if isMutating(command.type) {
            if requestStore.isCorrupted {
                return [emitToDevice(fromDeviceID) { seq in
                    RemoteMacEvent(
                        type: .protocolError,
                        sequence: seq,
                        serverSessionID: serverSessionID,
                        requestID: command.requestID,
                        errorCode: .channelUnavailable,
                        errorMessage: "Mac request log is corrupted; refusing mutating action."
                    )
                }]
            }
            if let existing = requestStore.lookup(deviceID: fromDeviceID, requestID: command.requestID) {
                let status = existing.status ?? .stale
                return [emitToDevice(fromDeviceID) { seq in
                    RemoteMacEvent(
                        type: .actionResult,
                        sequence: seq,
                        serverSessionID: serverSessionID,
                        requestID: command.requestID,
                        chatID: existing.chatID,
                        result: status
                    )
                }]
            }
        }

        switch command.type {
        case .listChats:
            return emitChatListEvents(requestID: command.requestID, targetDeviceID: fromDeviceID, isFullSync: false)

        case .watchChat:
            if let chatID = command.chatID, !chatID.isEmpty {
                watchedChatByDevice[fromDeviceID] = store.resolveChainHead(chatID)
            } else {
                watchedChatByDevice.removeValue(forKey: fromDeviceID)
            }
            return [emitToDevice(fromDeviceID) { seq in
                RemoteMacEvent(
                    type: .actionResult,
                    sequence: seq,
                    serverSessionID: serverSessionID,
                    requestID: command.requestID,
                    chatID: watchedChatByDevice[fromDeviceID],
                    result: .done
                )
            }]

        case .getChatState:
            guard let chatID = command.chatID, !chatID.isEmpty else {
                return [missingFieldError(requestID: command.requestID, field: "chatID", targetDeviceID: fromDeviceID)]
            }
            if command.beforeMessageIndex == nil {
                watchedChatByDevice[fromDeviceID] = store.resolveChainHead(chatID)
            }
            return emitChatStateEvents(
                chatID: chatID,
                targetDeviceID: fromDeviceID,
                requestID: command.requestID,
                isFullSync: false,
                beforeMessageIndex: command.beforeMessageIndex,
                messageLimit: command.messageLimit ?? RemoteProtocol.defaultRecentMessageLimit
            )

        case .getFileChanges:
            guard let chatID = command.chatID, !chatID.isEmpty else {
                return [missingFieldError(requestID: command.requestID, field: "chatID", targetDeviceID: fromDeviceID)]
            }
            return emitFileChanges(chatID: chatID, targetDeviceID: fromDeviceID, requestID: command.requestID)

        case .sync:
            return handleSync(
                requestID: command.requestID,
                lastSequence: command.lastSequence ?? 0,
                lastServerSessionID: command.lastServerSessionID,
                targetDeviceID: fromDeviceID
            )

        case .sendMessage:
            guard let chatID = command.chatID, !chatID.isEmpty, let text = command.text else {
                return [missingFieldError(requestID: command.requestID, field: "chatID or text", targetDeviceID: fromDeviceID)]
            }
            let head = store.resolveChainHead(chatID)
            return executeMutating(command: command, head: head, fromDeviceID: fromDeviceID) {
                store.sendPrompt(text, for: head, attachments: [], origin: .remote)
            }

        case .pause:
            guard let chatID = command.chatID, !chatID.isEmpty else {
                return [missingFieldError(requestID: command.requestID, field: "chatID", targetDeviceID: fromDeviceID)]
            }
            let head = store.resolveChainHead(chatID)
            return executeMutating(command: command, head: head, fromDeviceID: fromDeviceID) {
                store.pauseGeneration(for: head)
            }

        case .resume:
            guard let chatID = command.chatID, !chatID.isEmpty else {
                return [missingFieldError(requestID: command.requestID, field: "chatID", targetDeviceID: fromDeviceID)]
            }
            let head = store.resolveChainHead(chatID)
            return executeMutating(command: command, head: head, fromDeviceID: fromDeviceID) {
                store.resumePaused(for: head, origin: .remote)
            }

        case .stop:
            guard let chatID = command.chatID, !chatID.isEmpty else {
                return [missingFieldError(requestID: command.requestID, field: "chatID", targetDeviceID: fromDeviceID)]
            }
            let head = store.resolveChainHead(chatID)
            return executeMutating(command: command, head: head, fromDeviceID: fromDeviceID) {
                store.stopGeneration(for: head)
            }

        case .discardPause:
            guard let chatID = command.chatID, !chatID.isEmpty else {
                return [missingFieldError(requestID: command.requestID, field: "chatID", targetDeviceID: fromDeviceID)]
            }
            let head = store.resolveChainHead(chatID)
            return executeMutating(command: command, head: head, fromDeviceID: fromDeviceID) {
                store.discardPause(for: head)
            }

        case .resolveApproval:
            guard let chatID = command.chatID, !chatID.isEmpty,
                  let approvalID = command.approvalID, !approvalID.isEmpty,
                  let decision = command.decision else {
                return [missingFieldError(requestID: command.requestID, field: "chatID, approvalID, or decision", targetDeviceID: fromDeviceID)]
            }
            let head = store.resolveChainHead(chatID)
            return executeMutating(command: command, head: head, fromDeviceID: fromDeviceID) {
                store.resolveApproval(decision.asApprovalDecision, for: head, approvalID: approvalID)
            }
        }
    }

    private func executeMutating(
        command: RemoteClientCommand,
        head: String,
        fromDeviceID: String,
        action: () -> ChatActionResult
    ) -> [RemoteMacEvent] {
        // Fix #23: If marking `.inFlight` on disk fails, DO NOT execute the action!
        do {
            try requestStore.markInFlight(deviceID: fromDeviceID, requestID: command.requestID, chatID: head)
        } catch {
            return [emitToDevice(fromDeviceID) { seq in
                RemoteMacEvent(
                    type: .protocolError,
                    sequence: seq,
                    serverSessionID: serverSessionID,
                    requestID: command.requestID,
                    chatID: head,
                    errorCode: .channelUnavailable,
                    errorMessage: "Could not persist action idempotency record; action was not executed."
                )
            }]
        }
        let result = action()
        let status = RemoteActionStatus(from: result)
        requestStore.recordOutcome(deviceID: fromDeviceID, requestID: command.requestID, status: status, chatID: head)
        return [emitToDevice(fromDeviceID) { seq in
            RemoteMacEvent(
                type: .actionResult,
                sequence: seq,
                serverSessionID: serverSessionID,
                requestID: command.requestID,
                chatID: head,
                result: status
            )
        }]
    }

    func forgetPeer(_ deviceID: String) {
        watchedChatByDevice.removeValue(forKey: deviceID)
        nextSequenceByDevice.removeValue(forKey: deviceID)
        eventBuffer.removeAll { $0.targetDeviceID == deviceID }
        totalBufferBytes = eventBuffer.reduce(0) { $0 + $1.bytes }
        requestStore.removeDevice(deviceID)
    }

    private func isMutating(_ kind: RemoteClientCommand.Kind) -> Bool {
        switch kind {
        case .sendMessage, .pause, .resume, .stop, .discardPause, .resolveApproval:
            return true
        case .listChats, .getChatState, .getFileChanges, .watchChat, .sync:
            return false
        }
    }

    // MARK: - Streaming Text Delta Batching (4 Hz when watched, 0.5 Hz when unwatched)

    func enqueueTextDelta(
        chatID: String,
        messageID: String,
        role: String = "assistant",
        offsetUTF8: Int = 0,
        delta: String,
        replaceText: Bool = false,
        isStreaming: Bool
    ) {
        let key = "\(chatID)::\(messageID)"
        if var existing = pendingDeltas[key] {
            if replaceText {
                existing.offsetUTF8 = 0
                existing.text = delta
                existing.replaceText = true
            } else if existing.replaceText {
                existing.text += delta
            } else if offsetUTF8 == existing.offsetUTF8 + existing.text.utf8.count {
                existing.text += delta
            } else {
                // Non-contiguous delta: flush existing first, then queue new delta.
                flushPendingDeltas()
                pendingDeltas[key] = PendingDelta(
                    chatID: chatID, messageID: messageID, role: role,
                    offsetUTF8: offsetUTF8, text: delta, replaceText: false, isStreaming: isStreaming
                )
                scheduleDeltaFlushIfNeeded(chatID: chatID, isStreaming: isStreaming)
                return
            }
            existing.isStreaming = isStreaming
            pendingDeltas[key] = existing
        } else {
            pendingDeltas[key] = PendingDelta(
                chatID: chatID, messageID: messageID, role: role,
                offsetUTF8: offsetUTF8, text: delta, replaceText: replaceText, isStreaming: isStreaming
            )
        }

        scheduleDeltaFlushIfNeeded(chatID: chatID, isStreaming: isStreaming)
    }

    private func scheduleDeltaFlushIfNeeded(chatID: String, isStreaming: Bool) {
        if !isStreaming {
            flushPendingDeltas()
            return
        }
        if deltaFlushTask == nil {
            let someoneWatching = watchedChatByDevice.values.contains(chatID)
            let interval = someoneWatching ? activeDeltaInterval : backgroundDeltaInterval
            let delayNs = UInt64(max(0.01, interval) * 1_000_000_000)
            deltaFlushTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: delayNs)
                guard !Task.isCancelled, let self else { return }
                self.deltaFlushTask = nil
                self.flushPendingDeltas()
            }
        }
    }

    func flushPendingDeltas() {
        deltaFlushTask?.cancel()
        deltaFlushTask = nil
        guard !pendingDeltas.isEmpty else { return }
        let items = pendingDeltas.values.sorted { ($0.chatID, $0.messageID) < ($1.chatID, $1.messageID) }
        pendingDeltas.removeAll()
        for item in items {
            let slices = RemotePayloadChunker.splitStringByEncodedJSONBytes(item.text, maxEncodedJSONBytes: 100_000)
            var curOffset = item.offsetUTF8
            for (idx, slice) in slices.enumerated() {
                let isReplace = item.replaceText && idx == 0
                let sliceOffset = curOffset
                curOffset += slice.utf8.count
                broadcastEvent { seq in
                    RemoteMacEvent(
                        type: .textDelta,
                        sequence: seq,
                        serverSessionID: serverSessionID,
                        chatID: item.chatID,
                        messageID: item.messageID,
                        messageRole: item.role,
                        delta: slice,
                        offsetUTF8: sliceOffset,
                        replaceText: isReplace ? true : nil,
                        isStreaming: item.isStreaming
                    )
                }
            }
        }
    }

    func stopBatching() {
        deltaFlushTask?.cancel()
        deltaFlushTask = nil
        pendingDeltas.removeAll()
    }

    // MARK: - Sync, Snapshots, Complete Approvals & Confined File Changes (Fixes #26, #27, #28, #29, #30)

    private func handleSync(
        requestID: String,
        lastSequence: UInt64,
        lastServerSessionID: String?,
        targetDeviceID: String
    ) -> [RemoteMacEvent] {
        flushPendingDeltas()

        let currentSeqForDevice = currentSequence(for: targetDeviceID)
        let sessionChanged = (lastServerSessionID != nil && lastServerSessionID != serverSessionID)
        let clientAheadOfRestartedMac = (lastSequence > currentSeqForDevice)
        if sessionChanged || clientAheadOfRestartedMac {
            return emitFullSync(requestID: requestID, targetDeviceID: targetDeviceID)
        }

        if lastSequence == currentSeqForDevice {
            return [emitToDevice(targetDeviceID) { seq in
                RemoteMacEvent(
                    type: .actionResult,
                    sequence: seq,
                    serverSessionID: serverSessionID,
                    requestID: requestID,
                    result: .done
                )
            }]
        }

        // Fix #26: Strictly filter replay buffer to events belonging ONLY to `targetDeviceID`!
        let deviceEvents = eventBuffer.filter { $0.targetDeviceID == targetDeviceID }.map(\.event)
        if let oldest = deviceEvents.first?.sequence, lastSequence + 1 >= oldest {
            var replayed = deviceEvents.filter { $0.sequence > lastSequence }
            for ev in replayed { onEmit?(targetDeviceID, ev) }
            // Fix #26: Always finish `sync` with an actionResult bound to its `requestID`!
            let doneEv = emitToDevice(targetDeviceID) { seq in
                RemoteMacEvent(
                    type: .actionResult,
                    sequence: seq,
                    serverSessionID: serverSessionID,
                    requestID: requestID,
                    result: .done
                )
            }
            replayed.append(doneEv)
            return replayed
        }

        return emitFullSync(requestID: requestID, targetDeviceID: targetDeviceID)
    }

    func emitFullSync(requestID: String, targetDeviceID: String) -> [RemoteMacEvent] {
        var full: [RemoteMacEvent] = []
        full.append(contentsOf: emitChatListEvents(requestID: nil, targetDeviceID: targetDeviceID, isFullSync: true))
        if let watched = watchedChatByDevice[targetDeviceID] {
            full.append(contentsOf: emitChatStateEvents(
                chatID: watched, targetDeviceID: targetDeviceID, requestID: nil, isFullSync: true,
                beforeMessageIndex: nil, messageLimit: RemoteProtocol.defaultRecentMessageLimit
            ))
        } else {
            for id in store.coordinator.allSessionIDs.sorted() {
                full.append(contentsOf: emitChatStateEvents(
                    chatID: id, targetDeviceID: targetDeviceID, requestID: nil, isFullSync: true,
                    beforeMessageIndex: nil, messageLimit: RemoteProtocol.defaultRecentMessageLimit
                ))
            }
        }
        full.append(emitToDevice(targetDeviceID) { seq in
            RemoteMacEvent(
                type: .actionResult,
                sequence: seq,
                serverSessionID: serverSessionID,
                requestID: requestID,
                result: .done,
                isFullSync: true
            )
        })
        return full
    }

    private func emitChatListEvents(requestID: String?, targetDeviceID: String, isFullSync: Bool) -> [RemoteMacEvent] {
        var summaries: [RemoteChatSummary] = []
        var seen: Set<String> = []
        for conv in store.conversations {
            let head = store.resolveChainHead(conv.id)
            guard seen.insert(head).inserted else { continue }
            let live = store.coordinator.session(for: head)
            summaries.append(RemoteChatSummary(
                id: head,
                title: live?.title ?? conv.title,
                updatedAt: conv.updatedAt,
                isRunning: live?.isRunning ?? false,
                isPaused: live?.paused != nil || conv.isPaused,
                hasPendingApproval: live?.pendingApproval != nil
            ))
        }
        for id in store.coordinator.allSessionIDs where seen.insert(id).inserted {
            if let live = store.coordinator.session(for: id) {
                summaries.append(RemoteChatSummary(
                    id: live.id,
                    title: live.title,
                    updatedAt: Date(),
                    isRunning: live.isRunning,
                    isPaused: live.paused != nil,
                    hasPendingApproval: live.pendingApproval != nil
                ))
            }
        }

        // Fix #28 & #30: Chunk chatList by encoded bytes with a unique `chunkSetID`.
        let chunks = RemotePayloadChunker.chunkChatList(summaries)
        let setID = UUID().uuidString
        var emitted: [RemoteMacEvent] = []
        for (idx, chunk) in chunks.enumerated() {
            emitted.append(emitToDevice(targetDeviceID) { seq in
                RemoteMacEvent(
                    type: .chatList,
                    sequence: seq,
                    serverSessionID: serverSessionID,
                    requestID: idx == chunks.count - 1 ? requestID : nil,
                    chats: chunk,
                    isFullSync: isFullSync ? true : nil,
                    chunkSetID: chunks.count > 1 ? setID : nil,
                    partIndex: idx,
                    totalParts: chunks.count
                )
            })
        }
        return emitted
    }

    private func emitChatStateEvents(
        chatID: String,
        targetDeviceID: String,
        requestID: String?,
        isFullSync: Bool,
        beforeMessageIndex: Int?,
        messageLimit: Int
    ) -> [RemoteMacEvent] {
        let head = store.resolveChainHead(chatID)
        guard let session = store.coordinator.session(for: head) ?? store.ensureSessionLoaded(head) else {
            return [emitToDevice(targetDeviceID) { seq in
                RemoteMacEvent(
                    type: .actionResult,
                    sequence: seq,
                    serverSessionID: serverSessionID,
                    requestID: requestID,
                    chatID: head,
                    result: .notFound
                )
            }]
        }

        // Fix #24: Update live-bridge baseline for all messages included in this snapshot so
        // `pollLiveChanges` will NOT duplicate them as deltas afterwards!
        for msg in session.messages {
            lastSentTextByMsgKey["\(session.id)::\(msg.id)"] = msg.text
        }
        if let approval = session.pendingApproval {
            lastSentApprovalID[session.id] = approval.id
        }

        // Fix #27: Split approval arguments by encoded JSON UTF-8 bytes (handles 90k+ CJK chars).
        let approvalParts: [RemoteApprovalInfo]
        if let pending = session.pendingApproval {
            let display = MCPManager.shownName(pending.toolName, arguments: pending.argumentsJSON)
            approvalParts = RemotePayloadChunker.chunkApproval(
                approvalID: pending.id,
                toolName: pending.toolName,
                displayTitle: display,
                argumentsJSON: pending.argumentsJSON
            )
        } else {
            approvalParts = []
        }

        // Fix #29: Window recent messages by count AND byte budget; support loading older messages on demand.
        let totalMessages = session.messages.count
        let clampedLimit = max(1, min(100, messageLimit))
        let endIdx = min(totalMessages, beforeMessageIndex ?? totalMessages)
        var startIdx = max(0, endIdx - clampedLimit)
        var byteBudget = 0
        var windowed: [UIMessage] = []
        for i in stride(from: endIdx - 1, through: startIdx, by: -1) {
            let m = session.messages[i]
            let est = min(m.text.utf8.count, RemoteProtocol.maxMessageTextBytes) + 128
            if !windowed.isEmpty && byteBudget + est > RemoteProtocol.defaultRecentMessagesByteBudget {
                startIdx = i + 1
                break
            }
            windowed.append(m)
            byteBudget += est
        }
        windowed.reverse()
        let hasOlder = startIdx > 0

        let msgSnapshots = windowed.map { msg -> RemoteMessageSnapshot in
            let (cut, wasCut) = RemotePayloadChunker.truncateStringByEncodedJSONBytes(
                msg.text,
                maxEncodedJSONBytes: RemoteProtocol.maxMessageTextBytes
            )
            return RemoteMessageSnapshot(
                id: msg.id,
                role: msg.role.rawValue,
                text: cut,
                isStreaming: msg.isStreaming,
                truncated: wasCut,
                totalCharacters: msg.text.count
            )
        }

        let fullSnapshot = RemoteChatSnapshot(
            id: session.id,
            title: session.title,
            isRunning: session.isRunning,
            isQueued: session.isQueued,
            isPaused: session.paused != nil,
            statusText: session.statusText,
            pendingApproval: approvalParts.first,
            messages: msgSnapshots,
            hasOlderMessages: hasOlder,
            totalMessageCount: totalMessages,
            prependingOlder: beforeMessageIndex != nil ? true : nil
        )
        let chunks = RemotePayloadChunker.chunkSnapshot(fullSnapshot)
        let setID = UUID().uuidString
        var emitted: [RemoteMacEvent] = []
        for (idx, chunk) in chunks.enumerated() {
            emitted.append(emitToDevice(targetDeviceID) { seq in
                RemoteMacEvent(
                    type: .chatState,
                    sequence: seq,
                    serverSessionID: serverSessionID,
                    requestID: idx == 0 ? requestID : nil,
                    chatID: session.id,
                    state: chunk,
                    isFullSync: isFullSync ? true : nil,
                    chunkSetID: chunks.count > 1 ? setID : nil,
                    partIndex: idx,
                    totalParts: chunks.count
                )
            })
        }
        for part in approvalParts.dropFirst() {
            emitted.append(emitToDevice(targetDeviceID) { seq in
                RemoteMacEvent(
                    type: .approvalPart,
                    sequence: seq,
                    serverSessionID: serverSessionID,
                    chatID: session.id,
                    approvalPart: part
                )
            })
        }
        return emitted
    }

    /// Phase 3: Read-only file changes strictly confined to `session.workspaceURL`.
    /// Rejects any path or symlink whose resolved real path escapes the chat's workspace folder.
    private func emitFileChanges(chatID: String, targetDeviceID: String, requestID: String) -> [RemoteMacEvent] {
        let head = store.resolveChainHead(chatID)
        guard let session = store.coordinator.session(for: head) ?? store.ensureSessionLoaded(head) else {
            return [emitToDevice(targetDeviceID) { seq in
                RemoteMacEvent(
                    type: .actionResult,
                    sequence: seq,
                    serverSessionID: serverSessionID,
                    requestID: requestID,
                    chatID: head,
                    result: .notFound
                )
            }]
        }
        guard !session.usesFallbackWorkspace,
              FileManager.default.fileExists(atPath: session.workspaceURL.path) else {
            return [emitToDevice(targetDeviceID) { seq in
                RemoteMacEvent(
                    type: .actionResult,
                    sequence: seq,
                    serverSessionID: serverSessionID,
                    requestID: requestID,
                    chatID: head,
                    result: .folderMissing
                )
            }]
        }

        let workspaceRoot = session.workspaceURL.resolvingSymlinksInPath().standardizedFileURL.path
        let prefix = workspaceRoot.hasSuffix("/") ? workspaceRoot : workspaceRoot + "/"

        var byPath: [String: RemoteFileChangeItem] = [:]
        for msg in session.messages {
            for tc in msg.toolCalls {
                guard let rawPath = tc.changedPath, !rawPath.isEmpty else { continue }
                let candidateURL = rawPath.hasPrefix("/")
                    ? URL(fileURLWithPath: rawPath)
                    : session.workspaceURL.appendingPathComponent(rawPath)
                let resolvedPath = candidateURL.resolvingSymlinksInPath().standardizedFileURL.path
                guard resolvedPath == workspaceRoot || resolvedPath.hasPrefix(prefix) else { continue }
                let rel = resolvedPath.hasPrefix(prefix) ? String(resolvedPath.dropFirst(prefix.count)) : candidateURL.lastPathComponent
                let (shownDiff, truncated) = RemotePayloadChunker.truncateStringByEncodedJSONBytes(
                    tc.diff ?? "",
                    maxEncodedJSONBytes: RemoteProtocol.maxMessageTextBytes
                )
                byPath[rel] = RemoteFileChangeItem(
                    relativePath: rel,
                    kind: tc.changeKind ?? "modified",
                    diff: shownDiff,
                    truncated: truncated
                )
            }
        }

        let items = byPath.values.sorted { $0.relativePath < $1.relativePath }
        let parts = RemotePayloadChunker.chunkFileChanges(items)
        let setID = UUID().uuidString
        var emitted: [RemoteMacEvent] = []
        for (idx, chunk) in parts.enumerated() {
            emitted.append(emitToDevice(targetDeviceID) { seq in
                RemoteMacEvent(
                    type: .fileChanges,
                    sequence: seq,
                    serverSessionID: serverSessionID,
                    requestID: idx == 0 ? requestID : nil,
                    chatID: session.id,
                    fileChanges: chunk,
                    chunkSetID: parts.count > 1 ? setID : nil,
                    partIndex: idx,
                    totalParts: parts.count
                )
            })
        }
        return emitted
    }

    private func missingFieldError(requestID: String, field: String, targetDeviceID: String) -> RemoteMacEvent {
        emitToDevice(targetDeviceID) { seq in
            RemoteMacEvent(
                type: .protocolError,
                sequence: seq,
                serverSessionID: serverSessionID,
                requestID: requestID,
                errorCode: .malformedMessage,
                errorMessage: "Missing required field: \(field)"
            )
        }
    }

    private func allocateSequence(for deviceID: String) -> UInt64 {
        let seq = nextSequenceByDevice[deviceID] ?? 1
        nextSequenceByDevice[deviceID] = seq + 1
        return seq
    }

    private func broadcastEvent(_ build: (UInt64) -> RemoteMacEvent) {
        if let provider = connectedDeviceIDsProvider {
            let peers = provider()
            guard !peers.isEmpty else { return }
            for peerID in peers {
                _ = emitToDevice(peerID, build)
            }
        } else {
            // Direct unit-test mode without RemoteConnection.
            let ev = build(allocateSequence(for: "broadcast"))
            recordInBuffer(ev, targetDeviceID: "broadcast", emitTarget: nil)
        }
    }

    @discardableResult
    private func emitToDevice(_ deviceID: String, _ build: (UInt64) -> RemoteMacEvent) -> RemoteMacEvent {
        let ev = build(allocateSequence(for: deviceID))
        return recordInBuffer(ev, targetDeviceID: deviceID, emitTarget: deviceID)
    }

    @discardableResult
    private func recordInBuffer(_ event: RemoteMacEvent, targetDeviceID: String, emitTarget: String?) -> RemoteMacEvent {
        let encodedBytes: Int
        do {
            encodedBytes = try event.encodeValidated().count
        } catch {
            let errEvent = RemoteMacEvent(
                type: .protocolError,
                sequence: allocateSequence(for: targetDeviceID),
                serverSessionID: serverSessionID,
                requestID: event.requestID,
                errorCode: .messageTooLarge,
                errorMessage: "Response exceeded safe wire size limit"
            )
            onEmit?(emitTarget, errEvent)
            return errEvent
        }

        eventBuffer.append(BufferedEvent(targetDeviceID: targetDeviceID, event: event, bytes: encodedBytes))
        totalBufferBytes += encodedBytes
        while eventBuffer.count > maxBufferedEvents || (totalBufferBytes > maxBufferBytes && eventBuffer.count > 1) {
            let removed = eventBuffer.removeFirst()
            totalBufferBytes -= removed.bytes
        }
        onEmit?(emitTarget, event)
        return event
    }
}
