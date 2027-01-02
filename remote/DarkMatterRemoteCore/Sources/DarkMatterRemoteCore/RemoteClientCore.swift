import CryptoKit
import Foundation

/// Assembles chunked approval arguments on the iPhone side.
/// `isComplete` is `true` ONLY when every part `0..<totalParts` has arrived,
/// and rejects out-of-range indices or mismatched `totalParts`, `toolName`, or `displayTitle` (Fix #30).
public struct ApprovalAssembler: Equatable, Sendable {
    public let approvalID: String
    public let toolName: String
    public let displayTitle: String
    public let totalParts: Int
    private var parts: [Int: String] = [:]

    public init?(firstPart: RemoteApprovalInfo) {
        guard firstPart.argumentsTotalParts >= 1,
              firstPart.argumentsPartIndex >= 0,
              firstPart.argumentsPartIndex < firstPart.argumentsTotalParts else {
            return nil
        }
        self.approvalID = firstPart.approvalID
        self.toolName = firstPart.toolName
        self.displayTitle = firstPart.displayTitle
        self.totalParts = firstPart.argumentsTotalParts
        self.parts[firstPart.argumentsPartIndex] = firstPart.argumentsJSON
    }

    @discardableResult
    public mutating func addPart(_ part: RemoteApprovalInfo) -> Bool {
        guard part.approvalID == approvalID,
              part.argumentsTotalParts == totalParts,
              part.toolName == toolName,
              part.displayTitle == displayTitle,
              part.argumentsPartIndex >= 0,
              part.argumentsPartIndex < totalParts else {
            return false
        }
        parts[part.argumentsPartIndex] = part.argumentsJSON
        return true
    }

    public var isComplete: Bool {
        parts.count == totalParts && (0..<totalParts).allSatisfy { parts[$0] != nil }
    }

    public var fullArgumentsJSON: String? {
        guard isComplete else { return nil }
        return (0..<totalParts).compactMap { parts[$0] }.joined()
    }

    /// Cryptographic fingerprint binding Face ID confirmation to the exact approvalID,
    /// tool, title, and complete assembled arguments shown to the user (Fix #32).
    public var contentFingerprint: String? {
        guard let args = fullArgumentsJSON else { return nil }
        var data = Data("darkmatter-approval-bind-v1:".utf8)
        RemoteIdentifiers.appendLengthPrefixed(Data(approvalID.utf8), to: &data)
        RemoteIdentifiers.appendLengthPrefixed(Data(toolName.utf8), to: &data)
        RemoteIdentifiers.appendLengthPrefixed(Data(displayTitle.utf8), to: &data)
        RemoteIdentifiers.appendLengthPrefixed(Data(args.utf8), to: &data)
        return Data(SHA256.hash(data: data)).map { String(format: "%02x", $0) }.joined()
    }
}

/// Shared iPhone client state machine (used by `remote/ios/` SwiftUI app AND macOS/E2E tests).
/// - Keeps chat state in memory only (no unprotected disk cache on iPhone).
/// - Never marks an outgoing message as sent until the Mac confirms `actionResult(.done)`.
/// - Tracks per-device `lastSequence` and `lastServerSessionID` and detects sequence gaps.
/// - Handles UTF-8 offset deltas without duplication, chunkSetID isolation, and complete approvals.
@MainActor
public final class RemoteClientStore: ObservableObject {
    public enum ConnectionBannerState: Equatable, Sendable {
        case unpaired
        case pairing
        case connecting
        case connected
        case offline
        case macOfflineOrAsleep
        case revoked
    }

    public struct OutgoingPendingMessage: Identifiable, Equatable, Sendable {
        public let id: String // requestID
        public let chatID: String
        public let text: String
        public var status: RemoteActionStatus?
        public var failedReason: String?
    }

    @Published public var connectionState: ConnectionBannerState = .unpaired
    @Published public var chats: [RemoteChatSummary] = []
    @Published public var selectedChatID: String?
    @Published public var snapshotsByChat: [String: RemoteChatSnapshot] = [:]
    @Published public var fileChangesByChat: [String: [RemoteFileChangeItem]] = [:]
    @Published public var approvalAssemblers: [String: ApprovalAssembler] = [:]
    @Published public var unconfirmedMessages: [OutgoingPendingMessage] = []
    @Published public var lastActionBanner: RemoteActionStatus?
    @Published public var lastErrorMessage: String?

    public private(set) var lastSequence: UInt64 = 0
    public private(set) var lastServerSessionID: String?

    /// Set when a sequence gap is detected so the controller triggers `sync`.
    public var onNeedsResync: (() -> Void)?
    /// Set when a textDelta offset gap is detected so the controller requests `getChatState`.
    public var onNeedsChatRefresh: ((String) -> Void)?
    /// Set when a specific requestID receives an `actionResult` (e.g. awaiting Face ID approval confirmation).
    public var onActionResult: ((String, RemoteActionStatus) -> Void)?

    private struct ChunkBuffer<T> {
        let setID: String
        let total: Int
        var parts: [Int: T] = [:]
    }

    private var chatListBuffer: ChunkBuffer<[RemoteChatSummary]>?
    private var snapshotBuffers: [String: ChunkBuffer<RemoteChatSnapshot>] = [:]
    private var fileChangeBuffers: [String: ChunkBuffer<[RemoteFileChangeItem]>] = [:]

    public init() {}

    /// Builds a `sync` command for reconnecting without losing or duplicating events.
    public func makeReconnectSyncCommand(requestID: String = UUID().uuidString) -> RemoteClientCommand {
        RemoteClientCommand(
            type: .sync,
            requestID: requestID,
            lastSequence: lastSequence,
            lastServerSessionID: lastServerSessionID
        )
    }

    /// Registers an outgoing message as unconfirmed until the Mac responds `.done`.
    public func prepareSendMessage(chatID: String, text: String, requestID: String = UUID().uuidString) -> RemoteClientCommand {
        unconfirmedMessages.append(OutgoingPendingMessage(id: requestID, chatID: chatID, text: text, status: nil, failedReason: nil))
        return RemoteClientCommand(type: .sendMessage, requestID: requestID, chatID: chatID, text: text)
    }

    /// Marks an unconfirmed message as failed locally (e.g. send failed while offline) so the user can retry or discard it.
    public func markUnconfirmedFailed(requestID: String, reason: String) {
        if let idx = unconfirmedMessages.firstIndex(where: { $0.id == requestID }) {
            unconfirmedMessages[idx].failedReason = reason
        }
    }

    /// Returns retryable unconfirmed messages (preserving their original `requestID` for Mac idempotency).
    public func commandsForPendingUnconfirmedMessages() -> [RemoteClientCommand] {
        unconfirmedMessages.filter { $0.status == nil }.map {
            RemoteClientCommand(type: .sendMessage, requestID: $0.id, chatID: $0.chatID, text: $0.text)
        }
    }

    /// The Mac remembers the answer to every `requestID`. A message it refused did not run, so trying again needs
    /// a new one. Without an answer, or after `.stale`, it may have run: the same ID keeps it from running twice.
    public func retryCommand(requestID: String) -> RemoteClientCommand? {
        guard let idx = unconfirmedMessages.firstIndex(where: { $0.id == requestID }) else { return nil }
        let old = unconfirmedMessages[idx]
        let refused = old.status != nil && old.status != .stale
        let id = refused ? UUID().uuidString : old.id
        unconfirmedMessages[idx] = OutgoingPendingMessage(id: id, chatID: old.chatID, text: old.text, status: nil, failedReason: nil)
        return RemoteClientCommand(type: .sendMessage, requestID: id, chatID: old.chatID, text: old.text)
    }

    public func discardUnconfirmedMessage(requestID: String) {
        unconfirmedMessages.removeAll { $0.id == requestID }
    }

    public func clearErrorBanner() {
        lastErrorMessage = nil
        lastActionBanner = nil
    }

    /// Returns whether the user can tap Approve for `chatID` (requires ALL argument chunks received).
    public func canApprove(chatID: String) -> Bool {
        guard let assembler = approvalAssemblers[chatID] else { return false }
        return assembler.isComplete
    }

    /// Returns the first chat ID that currently has a pending approval (accessible from the chat list, Fix #37).
    public var chatsWithPendingApproval: [String] {
        var ids = Set(approvalAssemblers.keys)
        for c in chats where c.hasPendingApproval { ids.insert(c.id) }
        return Array(ids).sorted()
    }

    /// Applies an authenticated event received from the Mac.
    public func apply(_ event: RemoteMacEvent) {
        var sessionReset = false
        if let sid = event.serverSessionID {
            if let prev = lastServerSessionID, prev != sid {
                // Mac restarted: reset sequence baseline and discard incomplete chunk buffers.
                lastSequence = 0
                chatListBuffer = nil
                snapshotBuffers.removeAll()
                fileChangeBuffers.removeAll()
                sessionReset = true
            }
            lastServerSessionID = sid
        }

        // Fix #26: Per-device sequence gap detection.
        if event.sequence > 0 {
            if !sessionReset && event.isFullSync != true && lastSequence > 0 && event.sequence > lastSequence + 1 {
                onNeedsResync?()
            }
            if event.sequence > lastSequence {
                lastSequence = event.sequence
            }
        }

        switch event.type {
        case .chatList:
            guard let list = event.chats else { return }
            let partIdx = event.partIndex ?? 0
            let total = max(1, event.totalParts ?? 1)
            guard partIdx >= 0, partIdx < total else { return }
            if total == 1 {
                chatListBuffer = nil
                self.chats = list
            } else {
                let setID = event.chunkSetID ?? "chatList-default"
                if chatListBuffer?.setID != setID || chatListBuffer?.total != total {
                    chatListBuffer = ChunkBuffer(setID: setID, total: total)
                }
                chatListBuffer?.parts[partIdx] = list
                if let buf = chatListBuffer, buf.parts.count == buf.total {
                    self.chats = (0..<buf.total).compactMap { buf.parts[$0] }.flatMap { $0 }
                    chatListBuffer = nil
                }
            }
            if chatListBuffer == nil {
                // Approvals answered or removed on the Mac while this iPhone was away.
                let pending = Set(chats.filter(\.hasPendingApproval).map(\.id))
                for id in approvalAssemblers.keys where !pending.contains(id) {
                    approvalAssemblers.removeValue(forKey: id)
                }
            }

        case .chatSummaryUpdate:
            guard let summary = event.chatSummary else { return }
            if let idx = chats.firstIndex(where: { $0.id == summary.id }) {
                chats[idx] = summary
            } else {
                chats.insert(summary, at: 0)
            }
            chats.sort { $0.updatedAt > $1.updatedAt }

        case .statusUpdate:
            guard let chatID = event.chatID else { return }
            if let snap = snapshotsByChat[chatID] {
                snapshotsByChat[chatID] = RemoteChatSnapshot(
                    id: snap.id,
                    title: snap.title,
                    isRunning: event.isRunning ?? snap.isRunning,
                    isQueued: event.isQueued ?? snap.isQueued,
                    isPaused: event.isPaused ?? snap.isPaused,
                    statusText: event.statusText ?? snap.statusText,
                    pendingApproval: snap.pendingApproval,
                    messages: snap.messages,
                    hasOlderMessages: snap.hasOlderMessages,
                    totalMessageCount: snap.totalMessageCount
                )
            }

        case .approvalCleared:
            if let chatID = event.chatID {
                approvalAssemblers.removeValue(forKey: chatID)
                if let snap = snapshotsByChat[chatID] {
                    snapshotsByChat[chatID] = RemoteChatSnapshot(
                        id: snap.id,
                        title: snap.title,
                        isRunning: snap.isRunning,
                        isQueued: snap.isQueued,
                        isPaused: snap.isPaused,
                        statusText: snap.statusText,
                        pendingApproval: nil,
                        messages: snap.messages,
                        hasOlderMessages: snap.hasOlderMessages,
                        totalMessageCount: snap.totalMessageCount
                    )
                }
            }

        case .chatState:
            guard let snap = event.state else { return }
            let partIdx = event.partIndex ?? 0
            let total = max(1, event.totalParts ?? 1)
            guard partIdx >= 0, partIdx < total else { return }
            if total == 1 {
                snapshotBuffers.removeValue(forKey: snap.id)
                commitSnapshot(snap)
            } else {
                let setID = event.chunkSetID ?? "snap-\(snap.id)-default"
                if snapshotBuffers[snap.id]?.setID != setID || snapshotBuffers[snap.id]?.total != total {
                    snapshotBuffers[snap.id] = ChunkBuffer(setID: setID, total: total)
                }
                snapshotBuffers[snap.id]?.parts[partIdx] = snap
                if let buf = snapshotBuffers[snap.id], buf.parts.count == buf.total {
                    let ordered = (0..<buf.total).compactMap { buf.parts[$0] }
                    let mergedMessages = ordered.flatMap(\.messages)
                    let base = ordered[0]
                    let merged = RemoteChatSnapshot(
                        id: base.id,
                        title: base.title,
                        isRunning: base.isRunning,
                        isQueued: base.isQueued,
                        isPaused: base.isPaused,
                        statusText: base.statusText,
                        pendingApproval: base.pendingApproval,
                        messages: mergedMessages,
                        hasOlderMessages: base.hasOlderMessages,
                        totalMessageCount: base.totalMessageCount,
                        prependingOlder: base.prependingOlder
                    )
                    snapshotBuffers.removeValue(forKey: snap.id)
                    commitSnapshot(merged)
                }
            }

        case .approvalPart:
            if let chatID = event.chatID, let part = event.approvalPart {
                ingestApprovalPart(chatID: chatID, part: part)
            }

        case .fileChanges:
            guard let chatID = event.chatID, let items = event.fileChanges else { return }
            let partIdx = event.partIndex ?? 0
            let total = max(1, event.totalParts ?? 1)
            guard partIdx >= 0, partIdx < total else { return }
            if total == 1 {
                fileChangeBuffers.removeValue(forKey: chatID)
                fileChangesByChat[chatID] = items
            } else {
                let setID = event.chunkSetID ?? "fc-\(chatID)-default"
                if fileChangeBuffers[chatID]?.setID != setID || fileChangeBuffers[chatID]?.total != total {
                    fileChangeBuffers[chatID] = ChunkBuffer(setID: setID, total: total)
                }
                fileChangeBuffers[chatID]?.parts[partIdx] = items
                if let buf = fileChangeBuffers[chatID], buf.parts.count == buf.total {
                    fileChangesByChat[chatID] = (0..<buf.total).compactMap { buf.parts[$0] }.flatMap { $0 }
                    fileChangeBuffers.removeValue(forKey: chatID)
                }
            }

        case .textDelta:
            guard let chatID = event.chatID, let msgID = event.messageID, let delta = event.delta else { return }
            let streaming = event.isStreaming ?? true
            let role = event.messageRole ?? "assistant"
            if let snap = snapshotsByChat[chatID] {
                var msgs = snap.messages
                var total = snap.totalMessageCount
                if let idx = msgs.firstIndex(where: { $0.id == msgID }) {
                    let old = msgs[idx]
                    let updatedText: String
                    if event.replaceText == true {
                        updatedText = delta
                    } else if old.truncated {
                        // Only the start of this message fits. What follows can never be joined to it, and
                        // asking for the chat again would bring the same cut text on every update.
                        updatedText = old.text
                    } else if let offset = event.offsetUTF8 {
                        let currentUTF8Len = old.text.utf8.count
                        if offset == currentUTF8Len {
                            updatedText = old.text + delta
                        } else if offset < currentUTF8Len {
                            // Overlapping/duplicate delta: only append any suffix strictly beyond `currentUTF8Len`.
                            let overlap = currentUTF8Len - offset
                            if overlap >= delta.utf8.count {
                                updatedText = old.text
                            } else if let cutIdx = delta.utf8.index(delta.utf8.startIndex, offsetBy: overlap, limitedBy: delta.utf8.endIndex),
                                      let strIdx = cutIdx.samePosition(in: delta) {
                                updatedText = old.text + String(delta[strIdx...])
                            } else {
                                onNeedsChatRefresh?(chatID)
                                return
                            }
                        } else {
                            // Gap detected: request fresh chatState instead of corrupting text.
                            onNeedsChatRefresh?(chatID)
                            return
                        }
                    } else {
                        updatedText = old.text + delta
                    }
                    msgs[idx] = RemoteMessageSnapshot(
                        id: old.id,
                        role: old.role,
                        text: updatedText,
                        isStreaming: streaming,
                        truncated: event.replaceText == true ? false : old.truncated,
                        totalCharacters: old.truncated && event.replaceText != true ? old.totalCharacters : updatedText.count
                    )
                } else {
                    if let offset = event.offsetUTF8, offset > 0, event.replaceText != true {
                        onNeedsChatRefresh?(chatID)
                        return
                    }
                    msgs.append(RemoteMessageSnapshot(
                        id: msgID,
                        role: role,
                        text: delta,
                        isStreaming: streaming,
                        truncated: false,
                        totalCharacters: delta.count
                    ))
                    // Older messages are asked for by index: total minus shown.
                    total = total.map { $0 + 1 }
                }
                snapshotsByChat[chatID] = RemoteChatSnapshot(
                    id: snap.id,
                    title: snap.title,
                    // A finished message does not end the work (tools may follow); `statusUpdate` does.
                    isRunning: (role == "assistant" && streaming) || snap.isRunning,
                    isQueued: snap.isQueued,
                    isPaused: snap.isPaused,
                    statusText: snap.statusText,
                    pendingApproval: snap.pendingApproval,
                    messages: msgs,
                    hasOlderMessages: snap.hasOlderMessages,
                    totalMessageCount: total
                )
            }

        case .actionResult:
            if let status = event.result {
                if status != .done {
                    lastActionBanner = status
                }
                if let reqID = event.requestID {
                    onActionResult?(reqID, status)
                    if let idx = unconfirmedMessages.firstIndex(where: { $0.id == reqID }) {
                        if status == .done {
                            unconfirmedMessages.remove(at: idx)
                        } else {
                            unconfirmedMessages[idx].status = status
                        }
                    }
                }
            }

        case .protocolError:
            if event.errorCode == .revoked {
                connectionState = .revoked
            }
            lastErrorMessage = event.errorMessage ?? event.errorCode?.rawValue
        }
    }

    private func commitSnapshot(_ snap: RemoteChatSnapshot) {
        if snap.prependingOlder == true, let existing = snapshotsByChat[snap.id] {
            let existingIDs = Set(existing.messages.map(\.id))
            let olderUnique = snap.messages.filter { !existingIDs.contains($0.id) }
            snapshotsByChat[snap.id] = RemoteChatSnapshot(
                id: existing.id,
                title: snap.title,
                isRunning: snap.isRunning,
                isQueued: snap.isQueued,
                isPaused: snap.isPaused,
                statusText: snap.statusText,
                pendingApproval: snap.pendingApproval ?? existing.pendingApproval,
                messages: olderUnique + existing.messages,
                hasOlderMessages: snap.hasOlderMessages,
                totalMessageCount: snap.totalMessageCount
            )
        } else {
            snapshotsByChat[snap.id] = snap
        }
        if let approval = snap.pendingApproval {
            ingestApprovalPart(chatID: snap.id, part: approval)
        } else if snap.prependingOlder != true {
            approvalAssemblers.removeValue(forKey: snap.id)
        }
    }

    private func ingestApprovalPart(chatID: String, part: RemoteApprovalInfo) {
        if var existing = approvalAssemblers[chatID], existing.approvalID == part.approvalID {
            _ = existing.addPart(part)
            approvalAssemblers[chatID] = existing
        } else if let created = ApprovalAssembler(firstPart: part) {
            approvalAssemblers[chatID] = created
        }
    }

    /// Clears all in-memory chat data (e.g. on revocation or unpair).
    public func wipeAllInMemoryState() {
        chats = []
        selectedChatID = nil
        snapshotsByChat = [:]
        fileChangesByChat = [:]
        approvalAssemblers = [:]
        unconfirmedMessages = []
        chatListBuffer = nil
        snapshotBuffers = [:]
        fileChangeBuffers = [:]
        lastSequence = 0
        lastServerSessionID = nil
    }
}
