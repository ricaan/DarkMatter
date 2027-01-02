import Foundation

/// Constants and wire-size budgeting for DarkMatter Remote Control protocol (v1).
public enum RemoteProtocol {
    public static let currentVersion: Int = 1
    /// Hard maximum encoded size in bytes for outer JSON envelopes (256 KiB).
    public static let maxMessageBytes: Int = 256 * 1024
    /// Conservative envelope JSON + ChaChaPoly (28 B) + Base64 (4/3) overhead calculation.
    /// Plaintext <= 180 KiB encodes to <= 240 KiB Base64 + ~512 B JSON headers < 256 KiB.
    public static let maxPlaintextBytes: Int = 180 * 1024
    /// Safe plaintext budget per snapshot or approval chunk so the final outer envelope never exceeds 256 KiB.
    public static let safeChunkPlaintextBytes: Int = 140 * 1024
    /// Maximum bytes per single chat message inside a snapshot before truncation (UTF-8 encoded JSON budget).
    public static let maxMessageTextBytes: Int = 32 * 1024
    /// Default recent messages window sent in initial `getChatState` (older messages loaded on demand).
    public static let defaultRecentMessageLimit: Int = 40
    /// Default max total bytes of messages in a single `getChatState` window.
    public static let defaultRecentMessagesByteBudget: Int = 96 * 1024
    /// Maximum characters per single chat message inside a snapshot before truncation.
    public static let maxMessageTextChars: Int = 16_384
    /// Maximum streaming delta dispatches per second when a peer is actively viewing the chat.
    public static let maxDeltaRateHz: Double = 4.0
    /// Minimum interval between batched text delta flushes when actively viewed (250 ms = 4/s).
    public static let deltaBatchIntervalSeconds: TimeInterval = 0.25
    /// Slower flush interval when no remote peer is actively viewing that specific chat (2.0 s).
    public static let backgroundDeltaBatchIntervalSeconds: TimeInterval = 2.0
    /// Maximum bytes kept in the in-memory sequence replay buffer (4 MiB).
    public static let maxReplayBufferBytes: Int = 4 * 1024 * 1024

    /// Computes exact encoded outer envelope byte budget for a plaintext payload of `plaintextBytes`.
    public static func estimatedOuterEnvelopeBytes(plaintextBytes: Int, fromLength: Int = 64, toLength: Int = 64) -> Int {
        let ciphertextBytes = plaintextBytes + 28 // 12-byte nonce + 16-byte ChaChaPoly tag
        let base64Bytes = ((ciphertextBytes + 2) / 3) * 4
        let jsonOverhead = 128 + fromLength + toLength
        return base64Bytes + jsonOverhead
    }
}

// MARK: - Outer Envelope (visible to Worker)

/// The ONLY structure visible to the Cloudflare Worker and Durable Object.
/// All header fields `(v, from, to, counter)` plus `sessionID` are authenticated as AEAD AAD.
public struct RemoteEnvelope: Codable, Equatable, Sendable {
    public let v: Int
    public let from: String
    public let to: String
    public let counter: UInt64
    public let payload: String

    public init(v: Int = RemoteProtocol.currentVersion, from: String, to: String, counter: UInt64, payload: String) {
        self.v = v
        self.from = from
        self.to = to
        self.counter = counter
        self.payload = payload
    }

    public static func decodeValidated(from data: Data) throws -> RemoteEnvelope {
        guard data.count <= RemoteProtocol.maxMessageBytes else {
            throw RemoteProtocolDecodeError.messageTooLarge(data.count)
        }
        let envelope: RemoteEnvelope
        do {
            envelope = try JSONDecoder().decode(RemoteEnvelope.self, from: data)
        } catch {
            throw RemoteProtocolDecodeError.malformedMessage(error.localizedDescription)
        }
        guard envelope.v == RemoteProtocol.currentVersion else {
            throw RemoteProtocolDecodeError.unsupportedVersion(envelope.v)
        }
        guard !envelope.from.isEmpty, envelope.from.utf8.count <= 128,
              !envelope.to.isEmpty, envelope.to.utf8.count <= 128,
              !envelope.payload.isEmpty else {
            throw RemoteProtocolDecodeError.malformedMessage("Invalid envelope header or empty payload")
        }
        return envelope
    }

    public func encodeValidated() throws -> Data {
        let data = try JSONEncoder().encode(self)
        guard data.count <= RemoteProtocol.maxMessageBytes else {
            throw RemoteProtocolDecodeError.messageTooLarge(data.count)
        }
        return data
    }
}

public enum RemoteProtocolDecodeError: Error, Equatable, Sendable {
    case messageTooLarge(Int)
    case unsupportedVersion(Int)
    case malformedMessage(String)
    case invalidDecision(String)
    case unknownCommand(String)
}

// MARK: - Strict Remote Approval Decision

/// Remote controllers may ONLY send `allowOnce` or `deny`.
/// `allowTurn` and `allowAlways` MUST fail decoding and can never be represented.
public enum RemoteApprovalDecision: String, Codable, Equatable, Sendable {
    case allowOnce
    case deny

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        guard let value = RemoteApprovalDecision(rawValue: raw) else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unsupported remote approval decision '\(raw)'; only 'allowOnce' and 'deny' are allowed."
            )
        }
        self = value
    }
}

// MARK: - Client -> Mac Commands

public struct RemoteClientCommand: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Equatable, Sendable {
        case listChats
        case getChatState
        case getFileChanges
        case watchChat
        case sync
        case sendMessage
        case pause
        case resume
        case stop
        case discardPause
        case resolveApproval
    }

    public let v: Int
    public let type: Kind
    public let requestID: String
    public var chatID: String?
    public var text: String?
    public var approvalID: String?
    public var decision: RemoteApprovalDecision?
    public var lastSequence: UInt64?
    public var lastServerSessionID: String?
    public var beforeMessageIndex: Int?
    public var messageLimit: Int?

    public init(
        v: Int = RemoteProtocol.currentVersion,
        type: Kind,
        requestID: String,
        chatID: String? = nil,
        text: String? = nil,
        approvalID: String? = nil,
        decision: RemoteApprovalDecision? = nil,
        lastSequence: UInt64? = nil,
        lastServerSessionID: String? = nil,
        beforeMessageIndex: Int? = nil,
        messageLimit: Int? = nil
    ) {
        self.v = v
        self.type = type
        self.requestID = requestID
        self.chatID = chatID
        self.text = text
        self.approvalID = approvalID
        self.decision = decision
        self.lastSequence = lastSequence
        self.lastServerSessionID = lastServerSessionID
        self.beforeMessageIndex = beforeMessageIndex
        self.messageLimit = messageLimit
    }

    public static func decodeValidated(from data: Data) throws -> RemoteClientCommand {
        guard data.count <= RemoteProtocol.maxPlaintextBytes else {
            throw RemoteProtocolDecodeError.messageTooLarge(data.count)
        }
        guard let rawObj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw RemoteProtocolDecodeError.malformedMessage("Expected JSON object")
        }
        guard let version = rawObj["v"] as? Int else {
            throw RemoteProtocolDecodeError.malformedMessage("Missing protocol version 'v'")
        }
        guard version == RemoteProtocol.currentVersion else {
            throw RemoteProtocolDecodeError.unsupportedVersion(version)
        }
        guard let rawType = rawObj["type"] as? String else {
            throw RemoteProtocolDecodeError.malformedMessage("Missing command 'type'")
        }
        guard Kind(rawValue: rawType) != nil else {
            throw RemoteProtocolDecodeError.unknownCommand(rawType)
        }
        if rawType == Kind.resolveApproval.rawValue,
           let rawDecision = rawObj["decision"] as? String,
           RemoteApprovalDecision(rawValue: rawDecision) == nil {
            throw RemoteProtocolDecodeError.invalidDecision(rawDecision)
        }

        let cmd: RemoteClientCommand
        do {
            cmd = try JSONDecoder().decode(RemoteClientCommand.self, from: data)
        } catch {
            throw RemoteProtocolDecodeError.malformedMessage(error.localizedDescription)
        }
        guard !cmd.requestID.isEmpty, cmd.requestID.utf8.count <= 128 else {
            throw RemoteProtocolDecodeError.malformedMessage("Missing or invalid requestID")
        }
        return cmd
    }

    public func encodeValidated() throws -> Data {
        let data = try JSONEncoder().encode(self)
        guard data.count <= RemoteProtocol.maxPlaintextBytes else {
            throw RemoteProtocolDecodeError.messageTooLarge(data.count)
        }
        return data
    }
}

// MARK: - Mac -> Client Events & Payloads

public enum RemoteActionStatus: String, Codable, Equatable, Sendable {
    case done
    case notFound
    case folderMissing
    case stale
    case unavailable
}

public enum RemoteProtocolErrorCode: String, Codable, Equatable, Sendable {
    case unsupportedVersion
    case malformedMessage
    case messageTooLarge
    case unknownCommand
    case invalidDecision
    case channelUnavailable
    case rateLimited
    case revoked
}

public struct RemoteChatSummary: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let updatedAt: Date
    public let isRunning: Bool
    public let isPaused: Bool
    public let hasPendingApproval: Bool

    public init(id: String, title: String, updatedAt: Date, isRunning: Bool, isPaused: Bool, hasPendingApproval: Bool) {
        self.id = id
        self.title = title
        self.updatedAt = updatedAt
        self.isRunning = isRunning
        self.isPaused = isPaused
        self.hasPendingApproval = hasPendingApproval
    }
}

/// Complete approval details shown on iPhone before Face ID / passcode confirmation.
/// If `argumentsJSON` is large, it is split across `argumentsTotalParts` frames;
/// the iPhone MUST NOT enable Approve until every part (`0..<argumentsTotalParts`) is received.
public struct RemoteApprovalInfo: Codable, Equatable, Sendable, Identifiable {
    public var id: String { approvalID }
    public let approvalID: String
    public let toolName: String
    public let displayTitle: String
    public let argumentsJSON: String
    public let argumentsPartIndex: Int
    public let argumentsTotalParts: Int

    public init(
        approvalID: String,
        toolName: String,
        displayTitle: String = "",
        argumentsJSON: String,
        argumentsPartIndex: Int = 0,
        argumentsTotalParts: Int = 1
    ) {
        self.approvalID = approvalID
        self.toolName = toolName
        self.displayTitle = displayTitle.isEmpty ? toolName : displayTitle
        self.argumentsJSON = argumentsJSON
        self.argumentsPartIndex = argumentsPartIndex
        self.argumentsTotalParts = max(1, argumentsTotalParts)
    }
}

public struct RemoteMessageSnapshot: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let role: String
    public let text: String
    public let isStreaming: Bool
    public let truncated: Bool
    public let totalCharacters: Int

    public init(id: String, role: String, text: String, isStreaming: Bool, truncated: Bool, totalCharacters: Int) {
        self.id = id
        self.role = role
        self.text = text
        self.isStreaming = isStreaming
        self.truncated = truncated
        self.totalCharacters = totalCharacters
    }
}

public struct RemoteChatSnapshot: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let isRunning: Bool
    public let isQueued: Bool
    public let isPaused: Bool
    public let statusText: String
    public let pendingApproval: RemoteApprovalInfo?
    public let messages: [RemoteMessageSnapshot]
    public let hasOlderMessages: Bool?
    public let totalMessageCount: Int?
    public let prependingOlder: Bool?

    public init(
        id: String,
        title: String,
        isRunning: Bool,
        isQueued: Bool,
        isPaused: Bool,
        statusText: String,
        pendingApproval: RemoteApprovalInfo?,
        messages: [RemoteMessageSnapshot],
        hasOlderMessages: Bool? = nil,
        totalMessageCount: Int? = nil,
        prependingOlder: Bool? = nil
    ) {
        self.id = id
        self.title = title
        self.isRunning = isRunning
        self.isQueued = isQueued
        self.isPaused = isPaused
        self.statusText = statusText
        self.pendingApproval = pendingApproval
        self.messages = messages
        self.hasOlderMessages = hasOlderMessages
        self.totalMessageCount = totalMessageCount
        self.prependingOlder = prependingOlder
    }
}

/// Read-only file change record confined strictly to the chat's workspace folder.
public struct RemoteFileChangeItem: Codable, Equatable, Sendable, Identifiable {
    public var id: String { relativePath }
    public let relativePath: String
    public let kind: String // "created" | "modified" | "deleted"
    public let diff: String
    public let truncated: Bool

    public init(relativePath: String, kind: String, diff: String, truncated: Bool = false) {
        self.relativePath = relativePath
        self.kind = kind
        self.diff = diff
        self.truncated = truncated
    }
}

/// Control frame sent at `counter == 0` when the Mac drops a peer's E2E channel (e.g. after restart
/// or decryption error) so the iPhone knows to re-run `RemoteHandshake` cleanly.
/// Authenticated with the Mac's Ed25519 identity signature + timestamp so a third party cannot spam loops.
public struct RemoteRehandshakeControl: Codable, Equatable, Sendable {
    public let v: Int
    public let control: String // "rehandshakeRequired"
    public let macDeviceID: String
    public let targetDeviceID: String
    public let timestampEpoch: Int64
    public let macSignatureBase64: String

    public init(macIdentity: DeviceIdentity, targetDeviceID: String, now: Date = Date()) throws {
        self.v = RemoteProtocol.currentVersion
        self.control = "rehandshakeRequired"
        self.macDeviceID = macIdentity.deviceID
        self.targetDeviceID = targetDeviceID
        let ts = Int64(now.timeIntervalSince1970)
        self.timestampEpoch = ts
        let sig = try macIdentity.sign(Self.canonicalMessage(macDeviceID: macIdentity.deviceID, targetDeviceID: targetDeviceID, timestampEpoch: ts))
        self.macSignatureBase64 = sig.base64EncodedString()
    }

    public func verify(expectedMacDeviceID: String, expectedMacPub: Data, expectedTargetDeviceID: String, now: Date = Date()) -> Bool {
        guard v == RemoteProtocol.currentVersion,
              control == "rehandshakeRequired",
              macDeviceID == expectedMacDeviceID,
              targetDeviceID == expectedTargetDeviceID,
              abs(Int64(now.timeIntervalSince1970) - timestampEpoch) <= 60,
              let sig = Data(base64Encoded: macSignatureBase64), sig.count == 64 else {
            return false
        }
        return DeviceIdentity.verify(
            signature: sig,
            for: Self.canonicalMessage(macDeviceID: macDeviceID, targetDeviceID: targetDeviceID, timestampEpoch: timestampEpoch),
            publicKeyData: expectedMacPub
        )
    }

    private static func canonicalMessage(macDeviceID: String, targetDeviceID: String, timestampEpoch: Int64) -> Data {
        Data("darkmatter-rehandshake-v1\n\(macDeviceID)\n\(targetDeviceID)\n\(timestampEpoch)".utf8)
    }
}

public struct RemoteMacEvent: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Equatable, Sendable {
        case actionResult
        case chatList
        case chatSummaryUpdate
        case chatState
        case statusUpdate
        case approvalPart
        case approvalCleared
        case fileChanges
        case textDelta
        case protocolError
    }

    public let v: Int
    public let type: Kind
    public let sequence: UInt64
    public var serverSessionID: String?
    public var requestID: String?
    public var chatID: String?
    public var result: RemoteActionStatus?
    public var chats: [RemoteChatSummary]?
    public var chatSummary: RemoteChatSummary?
    public var state: RemoteChatSnapshot?
    public var approvalPart: RemoteApprovalInfo?
    public var fileChanges: [RemoteFileChangeItem]?
    public var isFullSync: Bool?
    public var chunkSetID: String?
    public var partIndex: Int?
    public var totalParts: Int?
    public var messageID: String?
    public var messageRole: String?
    public var delta: String?
    public var offsetUTF8: Int?
    public var replaceText: Bool?
    public var isStreaming: Bool?
    public var isRunning: Bool?
    public var isQueued: Bool?
    public var isPaused: Bool?
    public var statusText: String?
    public var errorCode: RemoteProtocolErrorCode?
    public var errorMessage: String?

    public init(
        v: Int = RemoteProtocol.currentVersion,
        type: Kind,
        sequence: UInt64,
        serverSessionID: String? = nil,
        requestID: String? = nil,
        chatID: String? = nil,
        result: RemoteActionStatus? = nil,
        chats: [RemoteChatSummary]? = nil,
        chatSummary: RemoteChatSummary? = nil,
        state: RemoteChatSnapshot? = nil,
        approvalPart: RemoteApprovalInfo? = nil,
        fileChanges: [RemoteFileChangeItem]? = nil,
        isFullSync: Bool? = nil,
        chunkSetID: String? = nil,
        partIndex: Int? = nil,
        totalParts: Int? = nil,
        messageID: String? = nil,
        messageRole: String? = nil,
        delta: String? = nil,
        offsetUTF8: Int? = nil,
        replaceText: Bool? = nil,
        isStreaming: Bool? = nil,
        isRunning: Bool? = nil,
        isQueued: Bool? = nil,
        isPaused: Bool? = nil,
        statusText: String? = nil,
        errorCode: RemoteProtocolErrorCode? = nil,
        errorMessage: String? = nil
    ) {
        self.v = v
        self.type = type
        self.sequence = sequence
        self.serverSessionID = serverSessionID
        self.requestID = requestID
        self.chatID = chatID
        self.result = result
        self.chats = chats
        self.chatSummary = chatSummary
        self.state = state
        self.approvalPart = approvalPart
        self.fileChanges = fileChanges
        self.isFullSync = isFullSync
        self.chunkSetID = chunkSetID
        self.partIndex = partIndex
        self.totalParts = totalParts
        self.messageID = messageID
        self.messageRole = messageRole
        self.delta = delta
        self.offsetUTF8 = offsetUTF8
        self.replaceText = replaceText
        self.isStreaming = isStreaming
        self.isRunning = isRunning
        self.isQueued = isQueued
        self.isPaused = isPaused
        self.statusText = statusText
        self.errorCode = errorCode
        self.errorMessage = errorMessage
    }

    public static func decodeValidated(from data: Data) throws -> RemoteMacEvent {
        guard data.count <= RemoteProtocol.maxPlaintextBytes else {
            throw RemoteProtocolDecodeError.messageTooLarge(data.count)
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let event = try decoder.decode(RemoteMacEvent.self, from: data)
        guard event.v == RemoteProtocol.currentVersion else {
            throw RemoteProtocolDecodeError.unsupportedVersion(event.v)
        }
        return event
    }

    public func encodeValidated() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(self)
        guard data.count <= RemoteProtocol.maxPlaintextBytes,
              RemoteProtocol.estimatedOuterEnvelopeBytes(plaintextBytes: data.count) <= RemoteProtocol.maxMessageBytes else {
            throw RemoteProtocolDecodeError.messageTooLarge(data.count)
        }
        return data
    }
}

// MARK: - Chunking Helpers (Exact Wire-Size Budget)

public enum RemotePayloadChunker {
    /// Slices `string` into substrings whose JSON-encoded UTF-8 byte count (including quotes and `\uXXXX` / `\"` escapes)
    /// NEVER exceeds `maxEncodedJSONBytes`. Handles multibyte CJK/emoji and heavy JSON escaping accurately (Fix #27).
    public static func splitStringByEncodedJSONBytes(_ string: String, maxEncodedJSONBytes: Int) -> [String] {
        let budget = max(64, maxEncodedJSONBytes)
        let encoder = JSONEncoder()
        if let full = try? encoder.encode(string), full.count <= budget {
            return [string]
        }
        var slices: [String] = []
        var idx = string.startIndex
        while idx < string.endIndex {
            // Fast initial upper bound: at most `budget` characters, clamped to remaining string.
            let remaining = string.distance(from: idx, to: string.endIndex)
            var lo = 1
            var hi = min(remaining, budget)
            // Expand/shrink via binary search on exact JSON-encoded byte count.
            var best = 1
            while lo <= hi {
                let mid = (lo + hi) / 2
                let end = string.index(idx, offsetBy: mid)
                let candidate = String(string[idx..<end])
                let encodedSize = (try? encoder.encode(candidate).count) ?? (candidate.utf8.count * 6)
                if encodedSize <= budget {
                    best = mid
                    lo = mid + 1
                } else {
                    hi = mid - 1
                }
            }
            let end = string.index(idx, offsetBy: best)
            slices.append(String(string[idx..<end]))
            idx = end
        }
        return slices.isEmpty ? [""] : slices
    }

    /// Truncates `string` to fit within `maxEncodedJSONBytes` when JSON-encoded.
    public static func truncateStringByEncodedJSONBytes(_ string: String, maxEncodedJSONBytes: Int) -> (text: String, truncated: Bool) {
        let budget = max(64, maxEncodedJSONBytes)
        let encoder = JSONEncoder()
        if let full = try? encoder.encode(string), full.count <= budget {
            return (string, false)
        }
        let slices = splitStringByEncodedJSONBytes(string, maxEncodedJSONBytes: budget)
        return (slices.first ?? "", true)
    }

    /// Splits large approval `argumentsJSON` by **actual JSON-encoded UTF-8 bytes** so every single part
    /// fits well under 256 KiB after encryption + Base64 + JSON envelope overhead (even for 90k+ CJK chars).
    public static func chunkApproval(
        approvalID: String,
        toolName: String,
        displayTitle: String,
        argumentsJSON: String,
        maxChunkEncodedBytes: Int = 110_000
    ) -> [RemoteApprovalInfo] {
        let headerReserve = 1024 + approvalID.utf8.count + toolName.utf8.count + displayTitle.utf8.count
        let budget = max(1024, min(maxChunkEncodedBytes, RemoteProtocol.safeChunkPlaintextBytes - headerReserve))
        let slices = splitStringByEncodedJSONBytes(argumentsJSON, maxEncodedJSONBytes: budget)
        let total = slices.count
        return slices.enumerated().map { i, slice in
            RemoteApprovalInfo(
                approvalID: approvalID,
                toolName: toolName,
                displayTitle: displayTitle,
                argumentsJSON: slice,
                argumentsPartIndex: i,
                argumentsTotalParts: total
            )
        }
    }

    /// Splits a `chatList` into chunks whose encoded JSON fits strictly under `maxPartBytes` (Fix #28).
    public static func chunkChatList(
        _ chats: [RemoteChatSummary],
        maxPartBytes: Int = RemoteProtocol.safeChunkPlaintextBytes
    ) -> [[RemoteChatSummary]] {
        guard !chats.isEmpty else { return [[]] }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var parts: [[RemoteChatSummary]] = []
        var current: [RemoteChatSummary] = []
        var bytes = 512
        for chat in chats {
            let size = (try? encoder.encode(chat).count) ?? 256
            if !current.isEmpty && bytes + size > maxPartBytes {
                parts.append(current)
                current = [chat]
                bytes = 512 + size
            } else {
                current.append(chat)
                bytes += size
            }
        }
        if !current.isEmpty { parts.append(current) }
        return parts
    }

    /// Splits a chat snapshot so EVERY resulting `RemoteMacEvent` fits strictly under `RemoteProtocol.maxPlaintextBytes`
    /// and its Base64+encrypted outer envelope fits strictly under `RemoteProtocol.maxMessageBytes` (256 KiB).
    /// Also truncates any individual oversized message by encoded JSON bytes so a single message never overflows.
    public static func chunkSnapshot(
        _ snapshot: RemoteChatSnapshot,
        maxPartBytes: Int = RemoteProtocol.safeChunkPlaintextBytes
    ) -> [RemoteChatSnapshot] {
        guard !snapshot.messages.isEmpty else { return [snapshot] }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601

        let headerOverhead = (try? encoder.encode(RemoteChatSnapshot(
            id: snapshot.id,
            title: snapshot.title,
            isRunning: snapshot.isRunning,
            isQueued: snapshot.isQueued,
            isPaused: snapshot.isPaused,
            statusText: snapshot.statusText,
            pendingApproval: snapshot.pendingApproval,
            messages: [],
            hasOlderMessages: snapshot.hasOlderMessages,
            totalMessageCount: snapshot.totalMessageCount,
            prependingOlder: snapshot.prependingOlder
        )).count) ?? 512

        let singleMsgBudget = max(2048, maxPartBytes - headerOverhead - 1024)

        var parts: [[RemoteMessageSnapshot]] = []
        var current: [RemoteMessageSnapshot] = []
        var currentBytes = headerOverhead + 256

        for rawMsg in snapshot.messages {
            var msg = rawMsg
            var msgBytes = (try? encoder.encode(msg).count) ?? (msg.text.utf8.count * 2 + 256)
            if msgBytes > singleMsgBudget {
                let (cut, wasCut) = truncateStringByEncodedJSONBytes(msg.text, maxEncodedJSONBytes: max(512, singleMsgBudget - 512))
                msg = RemoteMessageSnapshot(
                    id: msg.id,
                    role: msg.role,
                    text: cut,
                    isStreaming: msg.isStreaming,
                    truncated: msg.truncated || wasCut,
                    totalCharacters: msg.totalCharacters
                )
                msgBytes = (try? encoder.encode(msg).count) ?? singleMsgBudget
            }
            if !current.isEmpty && currentBytes + msgBytes > maxPartBytes {
                parts.append(current)
                current = [msg]
                currentBytes = headerOverhead + 256 + msgBytes
            } else {
                current.append(msg)
                currentBytes += msgBytes
            }
        }
        if !current.isEmpty { parts.append(current) }

        return parts.enumerated().map { idx, msgs in
            RemoteChatSnapshot(
                id: snapshot.id,
                title: snapshot.title,
                isRunning: snapshot.isRunning,
                isQueued: snapshot.isQueued,
                isPaused: snapshot.isPaused,
                statusText: snapshot.statusText,
                pendingApproval: idx == 0 ? snapshot.pendingApproval : nil,
                messages: msgs,
                hasOlderMessages: snapshot.hasOlderMessages,
                totalMessageCount: snapshot.totalMessageCount,
                prependingOlder: snapshot.prependingOlder
            )
        }
    }

    /// Splits read-only file changes into chunks that fit under the safe plaintext budget,
    /// truncating any single oversized diff by encoded JSON bytes (Fix #27).
    public static func chunkFileChanges(
        _ items: [RemoteFileChangeItem],
        maxPartBytes: Int = RemoteProtocol.safeChunkPlaintextBytes
    ) -> [[RemoteFileChangeItem]] {
        guard !items.isEmpty else { return [[]] }
        let encoder = JSONEncoder()
        let singleItemBudget = max(2048, maxPartBytes - 1024)
        var parts: [[RemoteFileChangeItem]] = []
        var current: [RemoteFileChangeItem] = []
        var bytes = 512
        for rawItem in items {
            var item = rawItem
            var size = (try? encoder.encode(item).count) ?? (item.diff.utf8.count * 2 + 256)
            if size > singleItemBudget {
                let (cut, wasCut) = truncateStringByEncodedJSONBytes(item.diff, maxEncodedJSONBytes: max(512, singleItemBudget - 512))
                item = RemoteFileChangeItem(
                    relativePath: item.relativePath,
                    kind: item.kind,
                    diff: cut,
                    truncated: item.truncated || wasCut
                )
                size = (try? encoder.encode(item).count) ?? singleItemBudget
            }
            if !current.isEmpty && bytes + size > maxPartBytes {
                parts.append(current)
                current = [item]
                bytes = 512 + size
            } else {
                current.append(item)
                bytes += size
            }
        }
        if !current.isEmpty { parts.append(current) }
        return parts
    }
}
