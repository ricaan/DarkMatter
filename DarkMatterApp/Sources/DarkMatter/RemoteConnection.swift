import AppKit
import DarkMatterRemoteCore
import Foundation
import Network

/// Exponential backoff with jitter for WebSocket reconnections.
struct RemoteReconnectBackoff: Sendable {
    let baseSeconds: TimeInterval
    let maxSeconds: TimeInterval

    init(baseSeconds: TimeInterval = 1.0, maxSeconds: TimeInterval = 60.0) {
        self.baseSeconds = baseSeconds
        self.maxSeconds = maxSeconds
    }

    func delay(attempt: Int, jitterUnit: Double = Double.random(in: 0...1)) -> TimeInterval {
        let exp = min(maxSeconds, baseSeconds * pow(2.0, Double(max(0, attempt))))
        let clampedJitter = min(1.0, max(0.0, jitterUnit))
        return exp * (0.5 + 0.5 * clampedJitter)
    }
}

/// Manages the Mac's outbound WebSocket connection to the Cloudflare Worker relay.
/// - OFF by default (`isEnabled == false`) with zero open sockets, timers, or Keychain calls.
/// - Separates `.relayConnected` (connected to Worker) from `connectedPeerIDs` (active iPhones, Fix #18).
/// - Resets backoff only after relay connection stays stable >= 5 s or completes a handshake (Fix #18).
/// - Handles Worker presence (`online`/`offline`/`snapshot`) so badge clears immediately when iPhone leaves (Fix #19).
/// - Uses ping/pong auto-response keepalive + `NWPathMonitor` + `NSWorkspace.didWakeNotification` (Fix #17).
/// - Preserves ordered delivery with per-peer bounded send queue & rate limiting; forces resync on overflow (Fix #20).
/// - Sends signed `RemoteRehandshakeControl` on missing channel / decryption failure (Fix #21).
/// - Opens/closes 5-minute Worker pairing window, registers approved devices, sends HMAC-authenticated `PairingResult`,
///   persists pending Worker revocations across reconnects, and always disables on `deleteAllWorkerData()` (Fixes #1, #10, #11, #22, #23).
@MainActor
final class RemoteConnection: ObservableObject {
    static let enabledKey = "dm_remote_control_enabled"
    static let relayURLKey = "dm_remote_relay_url"
    /// There is no public relay yet; a development build sets its own in Settings.
    static let defaultRelayURLString = "https://relay.example.com"

    enum State: Equatable, Sendable {
        case disabled
        case missingIdentity
        case storageCorrupted
        case connecting
        case relayConnected
        case reconnecting(attempt: Int)
    }

    @Published private(set) var state: State = .disabled
    @Published private(set) var isEnabled: Bool = false
    @Published private(set) var connectedPeerIDs: Set<String> = []
    @Published private(set) var lastRelayError: String?
    @Published private(set) var activePairingSession: RemotePairing.MacPairingSession?
    @Published private(set) var pendingPairingRequest: PairingRequest?
    @Published private(set) var pendingPairingSAS: String?
    @Published private(set) var pairingErrorMessage: String?
    @Published private(set) var deleteRetryNeeded: Bool = false

    let router: RemoteRouter
    let registry: PairedDeviceRegistry
    private let backoff: RemoteReconnectBackoff
    private let session: URLSession
    private let pingIntervalSeconds: TimeInterval
    private let pingTimeoutSeconds: TimeInterval
    private let stableResetSeconds: TimeInterval

    private var macIdentity: DeviceIdentity?
    private var relayBaseURL: URL?

    private var channelsByPeer: [String: any SecureChannel] = [:]
    private var handshakesByPeer: [String: RemoteHandshake.ServerDriver] = [:]
    private var onlinePeersByPresence: Set<String> = []

    /// Fix #20: Ordered per-peer outbound queue + last sent event for ordered retry on `rateLimited`.
    private var sendQueueByPeer: [String: [RemoteMacEvent]] = [:]
    private var lastSentByPeer: [String: RemoteMacEvent] = [:]
    private let maxSendQueuePerPeer = 128
    private var peersInFullSync: Set<String> = []
    private var rateLimitPauseUntil: Date = .distantPast
    private var drainTask: Task<Void, Never>?

    private var webSocketTask: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var pingTask: Task<Void, Never>?
    private var stableResetTask: Task<Void, Never>?
    private var pathMonitor: NWPathMonitor?
    private var wakeObserver: NSObjectProtocol?
    private var connectionGeneration: UInt64 = 0
    private var lastPongAt: Date = Date()
    private var awaitingPong: Bool = false
    private(set) var reconnectAttempt: Int = 0

    init(
        router: RemoteRouter,
        registry: PairedDeviceRegistry = PairedDeviceRegistry(
            fileURL: AgentStore.stateDir.appendingPathComponent("remote-devices.json")
        ),
        macIdentity: DeviceIdentity? = nil,
        backoff: RemoteReconnectBackoff = RemoteReconnectBackoff(),
        pingIntervalSeconds: TimeInterval = 45.0,
        pingTimeoutSeconds: TimeInterval = 12.0,
        stableResetSeconds: TimeInterval = 5.0
    ) {
        self.router = router
        self.registry = registry
        self.macIdentity = macIdentity
        self.backoff = backoff
        self.pingIntervalSeconds = pingIntervalSeconds
        self.pingTimeoutSeconds = pingTimeoutSeconds
        self.stableResetSeconds = stableResetSeconds
        let cfg = URLSessionConfiguration.ephemeral
        cfg.waitsForConnectivity = false
        self.session = URLSession(configuration: cfg)

        self.router.connectedDeviceIDsProvider = { [weak self] in
            guard let self else { return [] }
            return Array(self.channelsByPeer.keys).sorted()
        }
        self.router.onEmit = { [weak self] targetPeerID, event in
            self?.dispatchEvent(event, to: targetPeerID)
        }
    }

    deinit {
        receiveTask?.cancel()
        reconnectTask?.cancel()
        drainTask?.cancel()
        pingTask?.cancel()
        stableResetTask?.cancel()
        pathMonitor?.cancel()
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
        webSocketTask?.cancel(with: .goingAway, reason: nil)
    }

    var hasActiveSocketOrTimer: Bool {
        webSocketTask != nil || receiveTask != nil || reconnectTask != nil || drainTask != nil || pingTask != nil || stableResetTask != nil
    }

    var accountID: String? {
        macIdentity.map { DeviceIdentity.accountID(fromMacPublicKey: $0.publicKeyData) }
    }

    var connectedDeviceCount: Int { connectedPeerIDs.count }

    func configure(relayBaseURL: URL, macIdentity: DeviceIdentity?) {
        self.relayBaseURL = relayBaseURL
        self.macIdentity = macIdentity
    }

    func setIdentityOnly(_ identity: DeviceIdentity) {
        self.macIdentity = identity
    }

    func reportSetupError(_ message: String) {
        lastRelayError = message
        isEnabled = false
        state = macIdentity == nil ? .missingIdentity : .disabled
        teardownSocketAndTimers()
    }

    /// Registers an already-established `SecureChannel` for an approved, non-revoked peer.
    func attachAuthenticatedChannel(_ channel: any SecureChannel, for peerID: String) throws {
        guard !registry.isStorageCorrupted else {
            throw RemoteCryptoError.storageCorrupted(registry.storageErrorMessage ?? "Storage corrupted")
        }
        guard registry.device(for: peerID) != nil, !registry.isRevoked(deviceID: peerID) else {
            throw RemoteCryptoError.deviceRevoked
        }
        channelsByPeer[peerID] = channel
        connectedPeerIDs.insert(peerID)
        onlinePeersByPresence.insert(peerID)
        registry.recordLastConnected(deviceID: peerID)
        reconnectAttempt = 0
        if isEnabled {
            state = .relayConnected
        }
    }

    @discardableResult
    func enable() -> Bool {
        // Fix #23: Refuse to connect if paired-devices or request-log file is corrupted.
        if registry.isStorageCorrupted || router.isRequestStoreCorrupted {
            isEnabled = false
            state = .storageCorrupted
            lastRelayError = registry.storageErrorMessage ?? router.requestStoreError
            teardownSocketAndTimers()
            return false
        }
        guard macIdentity != nil else {
            isEnabled = false
            state = .missingIdentity
            teardownSocketAndTimers()
            return false
        }
        guard relayBaseURL != nil else {
            isEnabled = false
            state = .disabled
            teardownSocketAndTimers()
            return false
        }
        isEnabled = true
        lastRelayError = nil
        deleteRetryNeeded = false
        startEnvironmentMonitors()
        router.startLiveBridge()
        openSocket()
        return true
    }

    func disable() {
        isEnabled = false
        state = .disabled
        stopEnvironmentMonitors()
        teardownSocketAndTimers()
        channelsByPeer.removeAll()
        handshakesByPeer.removeAll()
        connectedPeerIDs.removeAll()
        onlinePeersByPresence.removeAll()
        sendQueueByPeer.removeAll()
        lastSentByPeer.removeAll()
        router.stopLiveBridge()
    }

    // MARK: - Pairing & Revocation (Fixes #1, #3, #8, #10, #11)

    func startPairing() -> RemotePairing.MacPairingSession? {
        pairingErrorMessage = nil
        guard let macIdentity, let base = relayBaseURL else {
            pairingErrorMessage = L10n.t("Remote control is not configured.", "El control remoto no está configurado.")
            return nil
        }
        guard let wsURL = try? RemoteRelayURL.webSocketURL(fromHTTPBase: base) else {
            pairingErrorMessage = L10n.t("Invalid relay URL.", "URL del intermediario inválida.")
            return nil
        }
        let pairing = RemotePairing.MacPairingSession(relayURL: wsURL.absoluteString, macIdentity: macIdentity)
        activePairingSession = pairing
        pendingPairingRequest = nil
        pendingPairingSAS = nil
        Task { [weak self] in
            let ok = await self?.notifyWorkerOpenPairingWindow(tokenHash: pairing.relayPairingTokenHash) ?? false
            if !ok, self?.activePairingSession === pairing {
                self?.pairingErrorMessage = L10n.t(
                    "Could not open pairing window on the relay server.",
                    "No se pudo abrir la ventana de emparejamiento en el servidor."
                )
            }
        }
        return pairing
    }

    func rejectPendingPairing() {
        if let pairing = activePairingSession,
           let req = pairing.pendingRequest,
           let macIdentity,
           let res = pairing.makeAuthenticatedResult(approved: false, reason: "Rejected on Mac"),
           let data = try? JSONEncoder().encode(res) {
            let env = RemoteEnvelope(from: macIdentity.deviceID, to: req.iosDeviceID, counter: 0, payload: data.base64EncodedString())
            sendRawEnvelope(env)
        }
        cancelPairing()
    }

    func cancelPairing() {
        if let pairing = activePairingSession,
           let req = pairing.pendingRequest,
           let macIdentity,
           !pairing.isConsumed,
           let res = pairing.makeAuthenticatedResult(approved: false, reason: "Cancelled on Mac"),
           let data = try? JSONEncoder().encode(res) {
            let env = RemoteEnvelope(from: macIdentity.deviceID, to: req.iosDeviceID, counter: 0, payload: data.base64EncodedString())
            sendRawEnvelope(env)
        }
        activePairingSession?.cancel()
        activePairingSession = nil
        pendingPairingRequest = nil
        pendingPairingSAS = nil
        Task { [weak self] in await self?.notifyWorkerClosePairingWindow() }
    }

    /// Explicitly approves the exact pending iPhone shown to the user (Fix #1, #3, #8, #10):
    /// 1. Verifies `(expectedDeviceID, expectedIdentityPubBase64, expectedSAS)` match the pending request.
    /// 2. Persists in `PairedDeviceRegistry` (throws if conflict or disk error).
    /// 3. Registers `(deviceId, publicKeyBase64)` on the Worker DO via `POST /device/register`.
    /// 4. Sends HMAC-authenticated `PairingResult(approved: true)` to the iPhone so it starts the handshake automatically.
    func approvePendingPairing(
        expectedDeviceID: String? = nil,
        expectedIdentityPubBase64: String? = nil,
        expectedSAS: String? = nil
    ) async throws -> PairedDevice {
        pairingErrorMessage = nil
        guard let session = activePairingSession, let macIdentity else {
            throw RemoteCryptoError.invalidPairingProof
        }
        // Build authenticated result BEFORE `approveExplicitly` consumes the session.
        let resultPayload = session.makeAuthenticatedResult(approved: true, reason: nil)
        let device = try session.approveExplicitly(
            expectedDeviceID: expectedDeviceID,
            expectedIdentityPubBase64: expectedIdentityPubBase64,
            expectedSAS: expectedSAS
        )
        try registry.approve(device)

        // Register the approved iPhone on the Worker DO (Fix #9/#10) BEFORE sending approval to iPhone!
        let registered = await notifyWorkerRegisterDevice(deviceID: device.id, publicKeyBase64: device.identityPublicKeyBase64)
        if !registered {
            pairingErrorMessage = L10n.t(
                "Approved locally, but could not register device on relay server.",
                "Aprobado en la Mac, pero no se pudo registrar el dispositivo en el servidor."
            )
        }

        // Send HMAC-authenticated PairingResult so iPhone transitions automatically to handshake (Fix #1).
        if let resultPayload, let data = try? JSONEncoder().encode(resultPayload) {
            let env = RemoteEnvelope(
                from: macIdentity.deviceID,
                to: device.id,
                counter: 0,
                payload: data.base64EncodedString()
            )
            sendRawEnvelope(env)
        }

        activePairingSession = nil
        pendingPairingRequest = nil
        pendingPairingSAS = nil
        return device
    }

    /// Revokes an iPhone immediately on the Mac and persists a pending Worker revocation
    /// so if the Worker is unreachable, it will be retried on reconnect (Fix #11).
    @discardableResult
    func revokeDevice(_ deviceID: String) -> Bool {
        let saved = registry.revoke(deviceID: deviceID, markWorkerPending: true)
        channelsByPeer.removeValue(forKey: deviceID)
        handshakesByPeer.removeValue(forKey: deviceID)
        connectedPeerIDs.remove(deviceID)
        onlinePeersByPresence.remove(deviceID)
        sendQueueByPeer.removeValue(forKey: deviceID)
        lastSentByPeer.removeValue(forKey: deviceID)
        router.forgetPeer(deviceID)
        if !saved {
            lastRelayError = L10n.t(
                "Revoked in memory, but failed to save revocation to disk. Retry save.",
                "Revocado en memoria, pero falló guardar la revocación en disco. Reintenta guardar."
            )
        }
        Task { [weak self] in
            guard let self else { return }
            if await self.notifyWorkerRevoke(targetDeviceID: deviceID) {
                self.registry.clearWorkerRevocationPending(deviceID)
            }
        }
        return saved
    }

    /// Phase 6 (Fix #22): Deletes all persisted data for this Mac's account on the Worker.
    /// ALWAYS disables remote control locally even if the Worker is unreachable, and flags `deleteRetryNeeded` on failure.
    func deleteAllWorkerData() async -> Bool {
        guard let base = relayBaseURL, let macIdentity else {
            disable()
            deleteRetryNeeded = true
            return false
        }
        let accID = DeviceIdentity.accountID(fromMacPublicKey: macIdentity.publicKeyData)
        var succeeded = false
        if let authHeaders = await fetchSignedAuthHeaders(baseURL: base, accountID: accID, identity: macIdentity) {
            var req = URLRequest(url: base.appendingPathComponent("account/delete"))
            req.httpMethod = "POST"
            for (k, v) in authHeaders { req.setValue(v, forHTTPHeaderField: k) }
            if let (_, response) = try? await session.data(for: req),
               let http = response as? HTTPURLResponse, http.statusCode == 200 {
                succeeded = true
            }
        }
        // Fix #22: Always turn off remote control locally, even if server could not be reached.
        disable()
        deleteRetryNeeded = !succeeded
        return succeeded
    }

    // MARK: - Network & Wake Monitors (Fix #17)

    private func startEnvironmentMonitors() {
        guard pathMonitor == nil else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor [weak self] in
                guard let self, self.isEnabled else { return }
                if path.status == .satisfied && self.webSocketTask == nil {
                    self.reconnectAttempt = 0
                    self.openSocket()
                }
            }
        }
        monitor.start(queue: DispatchQueue(label: "darkmatter.remote.mac.net"))
        pathMonitor = monitor

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isEnabled else { return }
                self.reconnectAttempt = 0
                self.openSocket()
            }
        }
    }

    private func stopEnvironmentMonitors() {
        pathMonitor?.cancel()
        pathMonitor = nil
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
    }

    // MARK: - WebSocket Lifecycle & Ed25519 Worker Auth

    private func teardownSocketAndTimers() {
        connectionGeneration &+= 1
        reconnectTask?.cancel()
        reconnectTask = nil
        receiveTask?.cancel()
        receiveTask = nil
        drainTask?.cancel()
        drainTask = nil
        pingTask?.cancel()
        pingTask = nil
        stableResetTask?.cancel()
        stableResetTask = nil
        awaitingPong = false
        webSocketTask?.cancel(with: .normalClosure, reason: nil)
        webSocketTask = nil
    }

    private func openSocket() {
        guard isEnabled, let base = relayBaseURL, let macIdentity else {
            teardownSocketAndTimers()
            return
        }
        teardownSocketAndTimers()
        let gen = connectionGeneration
        state = .connecting

        receiveTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let accID = DeviceIdentity.accountID(fromMacPublicKey: macIdentity.publicKeyData)
            guard let authHeaders = await self.fetchSignedAuthHeaders(baseURL: base, accountID: accID, identity: macIdentity) else {
                if self.isEnabled && self.connectionGeneration == gen { self.scheduleReconnect() }
                return
            }
            guard !Task.isCancelled, self.isEnabled, self.connectionGeneration == gen else { return }

            guard let wsURL = try? RemoteRelayURL.webSocketURL(fromHTTPBase: base) else { return }

            var request = URLRequest(url: wsURL)
            for (k, v) in authHeaders { request.setValue(v, forHTTPHeaderField: k) }
            let task = self.session.webSocketTask(with: request)
            task.maximumMessageSize = RemoteProtocol.maxMessageBytes
            self.webSocketTask = task
            task.resume()

            // Fix #11: Flush any pending Worker revocations that failed while offline.
            Task { [weak self] in
                await self?.flushPendingWorkerRevocations()
                await self?.registerApprovedDevices()
            }

            await self.receiveLoop(task: task, generation: gen)
        }
    }

    private func markRelayConnected(generation: UInt64, task: URLSessionWebSocketTask) {
        guard isEnabled, connectionGeneration == generation, webSocketTask === task else { return }
        if state != .relayConnected {
            state = .relayConnected
        }
        startPingLoop(task: task, generation: generation)
        if stableResetTask == nil {
            stableResetTask = Task { @MainActor [weak self] in
                guard let self else { return }
                try? await Task.sleep(nanoseconds: UInt64(self.stableResetSeconds * 1_000_000_000))
                guard !Task.isCancelled, self.connectionGeneration == generation, self.state == .relayConnected else { return }
                self.reconnectAttempt = 0
            }
        }
    }

    private func startPingLoop(task: URLSessionWebSocketTask, generation: UInt64) {
        guard pingTask == nil else { return }
        lastPongAt = Date()
        awaitingPong = false
        pingTask = Task { @MainActor [weak self] in
            guard let self else { return }
            while !Task.isCancelled && self.connectionGeneration == generation && self.webSocketTask === task {
                try? await Task.sleep(nanoseconds: UInt64(self.pingIntervalSeconds * 1_000_000_000))
                guard !Task.isCancelled, self.connectionGeneration == generation, self.webSocketTask === task else { return }
                self.awaitingPong = true
                do {
                    try await task.send(.string("ping"))
                } catch {
                    if self.connectionGeneration == generation && self.isEnabled { self.scheduleReconnect() }
                    return
                }
                let sentAt = Date()
                try? await Task.sleep(nanoseconds: UInt64(self.pingTimeoutSeconds * 1_000_000_000))
                guard !Task.isCancelled, self.connectionGeneration == generation, self.webSocketTask === task else { return }
                if self.awaitingPong && self.lastPongAt < sentAt {
                    if self.isEnabled { self.scheduleReconnect() }
                    return
                }
            }
        }
    }

    private func flushPendingWorkerRevocations() async {
        let pending = registry.pendingWorkerRevocations
        for devID in pending {
            if await notifyWorkerRevoke(targetDeviceID: devID) {
                registry.clearWorkerRevocationPending(devID)
            }
        }
    }

    /// The relay may not know an approved iPhone: it was unreachable during approval, or its data was deleted.
    /// Registering again changes nothing when it already does.
    private func registerApprovedDevices() async {
        let generation = connectionGeneration
        for device in registry.approvedDevices {
            guard isEnabled, connectionGeneration == generation else { return }
            _ = await notifyWorkerRegisterDevice(deviceID: device.id, publicKeyBase64: device.identityPublicKeyBase64)
        }
    }

    private func fetchSignedAuthHeaders(
        baseURL: URL,
        accountID: String,
        identity: DeviceIdentity
    ) async -> [String: String]? {
        var chReq = URLRequest(url: baseURL.appendingPathComponent("auth/challenge"))
        chReq.httpMethod = "POST"
        chReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let bodyObj = ["accountId": accountID, "deviceId": identity.deviceID]
        guard let bodyData = try? JSONSerialization.data(withJSONObject: bodyObj) else { return nil }
        chReq.httpBody = bodyData

        guard let (data, resp) = try? await session.data(for: chReq),
              let http = resp as? HTTPURLResponse, http.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let nonce = json["nonce"] as? String else {
            return nil
        }

        let ts = Int64(Date().timeIntervalSince1970)
        let msg = DeviceIdentity.workerAuthMessage(
            accountID: accountID,
            deviceID: identity.deviceID,
            role: "mac",
            nonce: nonce,
            timestamp: ts
        )
        guard let sig = try? identity.sign(msg) else { return nil }
        return [
            "X-DM-Account": accountID,
            "X-DM-Device": identity.deviceID,
            "X-DM-Role": "mac",
            "X-DM-PubKey": identity.publicKeyBase64,
            "X-DM-Nonce": nonce,
            "X-DM-Timestamp": String(ts),
            "X-DM-Signature": sig.base64EncodedString()
        ]
    }

    private func notifyWorkerOpenPairingWindow(tokenHash: String) async -> Bool {
        guard let base = relayBaseURL, let macIdentity else { return false }
        let accID = DeviceIdentity.accountID(fromMacPublicKey: macIdentity.publicKeyData)
        guard let authHeaders = await fetchSignedAuthHeaders(baseURL: base, accountID: accID, identity: macIdentity) else { return false }
        var req = URLRequest(url: base.appendingPathComponent("pairing/open"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (k, v) in authHeaders { req.setValue(v, forHTTPHeaderField: k) }
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["tokenHash": tokenHash, "ttlMs": 300_000])
        guard let (_, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse else { return false }
        return http.statusCode == 200
    }

    private func notifyWorkerClosePairingWindow() async {
        guard let base = relayBaseURL, let macIdentity else { return }
        let accID = DeviceIdentity.accountID(fromMacPublicKey: macIdentity.publicKeyData)
        guard let authHeaders = await fetchSignedAuthHeaders(baseURL: base, accountID: accID, identity: macIdentity) else { return }
        var req = URLRequest(url: base.appendingPathComponent("pairing/close"))
        req.httpMethod = "POST"
        for (k, v) in authHeaders { req.setValue(v, forHTTPHeaderField: k) }
        _ = try? await session.data(for: req)
    }

    private func notifyWorkerRegisterDevice(deviceID: String, publicKeyBase64: String) async -> Bool {
        guard let base = relayBaseURL, let macIdentity else { return false }
        let accID = DeviceIdentity.accountID(fromMacPublicKey: macIdentity.publicKeyData)
        guard let authHeaders = await fetchSignedAuthHeaders(baseURL: base, accountID: accID, identity: macIdentity) else { return false }
        var req = URLRequest(url: base.appendingPathComponent("device/register"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (k, v) in authHeaders { req.setValue(v, forHTTPHeaderField: k) }
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["deviceId": deviceID, "publicKeyBase64": publicKeyBase64])
        guard let (_, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse else { return false }
        return http.statusCode == 200
    }

    private func notifyWorkerRevoke(targetDeviceID: String) async -> Bool {
        guard let base = relayBaseURL, let macIdentity else { return false }
        let accID = DeviceIdentity.accountID(fromMacPublicKey: macIdentity.publicKeyData)
        guard let authHeaders = await fetchSignedAuthHeaders(baseURL: base, accountID: accID, identity: macIdentity) else { return false }
        var req = URLRequest(url: base.appendingPathComponent("device/revoke"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (k, v) in authHeaders { req.setValue(v, forHTTPHeaderField: k) }
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["targetDeviceId": targetDeviceID])
        guard let (_, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse else { return false }
        return http.statusCode == 200
    }

    private func receiveLoop(task: URLSessionWebSocketTask, generation: UInt64) async {
        while !Task.isCancelled && isEnabled && connectionGeneration == generation && webSocketTask === task {
            do {
                let message = try await task.receive()
                guard connectionGeneration == generation else { return }
                markRelayConnected(generation: generation, task: task)
                let rawString: String?
                let rawData: Data
                switch message {
                case .string(let s):
                    rawString = s
                    rawData = Data(s.utf8)
                case .data(let d):
                    rawString = String(data: d, encoding: .utf8)
                    rawData = d
                @unknown default: continue
                }
                if rawString == "pong" {
                    lastPongAt = Date()
                    awaitingPong = false
                    continue
                }
                handleIncomingRawFrame(rawData)
            } catch {
                if !Task.isCancelled && isEnabled && connectionGeneration == generation && webSocketTask === task {
                    channelsByPeer.removeAll()
                    connectedPeerIDs.removeAll()
                    scheduleReconnect()
                }
                return
            }
        }
    }

    /// Processes an incoming frame: Worker `relayPresence` / `relayError`, handshake/pairing control frame,
    /// or an authenticated `RemoteEnvelope` from an approved device.
    func handleIncomingRawFrame(_ data: Data) {
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let presence = obj["relayPresence"] as? String {
                handlePresence(presence, info: obj)
                return
            }
            if let relayErr = obj["relayError"] as? String {
                handleRelayError(code: relayErr, info: obj)
                return
            }
        }

        guard let envelope = try? RemoteEnvelope.decodeValidated(from: data) else {
            return
        }

        // Pairing request (only accepted if user explicitly started a MacPairingSession).
        if let pairing = activePairingSession,
           envelope.counter == 0,
           let payloadData = Data(base64Encoded: envelope.payload),
           let pairReq = try? JSONDecoder().decode(PairingRequest.self, from: payloadData),
           pairReq.iosDeviceID == envelope.from {
            do {
                let sas = try pairing.receiveRequest(pairReq)
                pendingPairingRequest = pairReq
                pendingPairingSAS = sas
                pairingErrorMessage = nil
            } catch RemoteCryptoError.pairingExpired {
                pairingErrorMessage = L10n.t("QR code expired. Generate a new code.", "El código QR caducó. Genera otro código.")
            } catch {
                // Ignore invalid or competing pairing requests without replacing the first one (Fix #3).
            }
            return
        }

        // Reject ANY device that is not approved in `PairedDeviceRegistry` or was revoked!
        guard !registry.isStorageCorrupted,
              let approvedDevice = registry.device(for: envelope.from),
              !registry.isRevoked(deviceID: envelope.from, publicKeyBase64: approvedDevice.identityPublicKeyBase64),
              let peerPub = approvedDevice.identityPublicKeyData,
              let macIdentity else {
            return
        }

        // Handshake control frames (`counter == 0`).
        if envelope.counter == 0, let payloadData = Data(base64Encoded: envelope.payload) {
            handleHandshakeFrame(payloadData, fromDevice: approvedDevice, peerPub: peerPub, macIdentity: macIdentity)
            return
        }

        // Authenticated E2E envelope over established `CryptoKitSecureChannel`.
        guard let channel = channelsByPeer[envelope.from] else {
            // Fix #21: Mac restarted or dropped channel — send authenticated rehandshake request so iPhone recovers!
            sendRehandshakeControl(to: envelope.from, macIdentity: macIdentity)
            return
        }
        do {
            let plaintext = try channel.openEnvelope(envelope)
            registry.recordLastConnected(deviceID: envelope.from)
            connectedPeerIDs.insert(envelope.from)
            _ = router.handleRawPlaintext(plaintext, fromDeviceID: envelope.from)
        } catch {
            // Close channel immediately and request a fresh handshake from the approved peer (Fix #21).
            channelsByPeer.removeValue(forKey: envelope.from)
            connectedPeerIDs.remove(envelope.from)
            sendQueueByPeer.removeValue(forKey: envelope.from)
            sendRehandshakeControl(to: envelope.from, macIdentity: macIdentity)
        }
    }

    private func sendRehandshakeControl(to peerID: String, macIdentity: DeviceIdentity) {
        guard let ctrl = try? RemoteRehandshakeControl(macIdentity: macIdentity, targetDeviceID: peerID),
              let data = try? JSONEncoder().encode(ctrl) else { return }
        let env = RemoteEnvelope(from: macIdentity.deviceID, to: peerID, counter: 0, payload: data.base64EncodedString())
        sendRawEnvelope(env)
    }

    private func handleHandshakeFrame(
        _ payloadData: Data,
        fromDevice: PairedDevice,
        peerPub: Data,
        macIdentity: DeviceIdentity
    ) {
        let accID = DeviceIdentity.accountID(fromMacPublicKey: macIdentity.publicKeyData)
        if let clientHello = try? JSONDecoder().decode(HandshakeClientHello.self, from: payloadData) {
            let driver = RemoteHandshake.ServerDriver(
                accountID: accID,
                macIdentity: macIdentity,
                expectedIosDeviceID: fromDevice.id,
                expectedIosIdentityPub: peerPub
            )
            if let serverHello = try? driver.processClientHello(clientHello),
               let encoded = try? JSONEncoder().encode(serverHello) {
                handshakesByPeer[fromDevice.id] = driver
                let env = RemoteEnvelope(
                    from: macIdentity.deviceID,
                    to: fromDevice.id,
                    counter: 0,
                    payload: encoded.base64EncodedString()
                )
                sendRawEnvelope(env)
            }
            return
        }

        if let finish = try? JSONDecoder().decode(HandshakeClientFinish.self, from: payloadData),
           let driver = handshakesByPeer.removeValue(forKey: fromDevice.id),
           let channel = try? driver.processClientFinish(finish) {
            try? attachAuthenticatedChannel(channel, for: fromDevice.id)
        }
    }

    /// Fix #19: React immediately to Worker presence events so disconnected iPhones clear badge & stop receiving encrypted events.
    func handlePresence(_ presence: String, info: [String: Any]) {
        if presence == "snapshot", let online = info["onlineDevices"] as? [String] {
            let onlineSet = Set(online)
            onlinePeersByPresence = onlineSet
            for peer in Array(connectedPeerIDs) where !onlineSet.contains(peer) {
                dropOfflinePeer(peer)
            }
            return
        }
        guard let deviceID = info["deviceId"] as? String else { return }
        if presence == "online" {
            onlinePeersByPresence.insert(deviceID)
        } else if presence == "offline" {
            onlinePeersByPresence.remove(deviceID)
            dropOfflinePeer(deviceID)
        }
    }

    private func dropOfflinePeer(_ peerID: String) {
        connectedPeerIDs.remove(peerID)
        channelsByPeer.removeValue(forKey: peerID)
        handshakesByPeer.removeValue(forKey: peerID)
        sendQueueByPeer.removeValue(forKey: peerID)
        lastSentByPeer.removeValue(forKey: peerID)
    }

    func handleRelayError(code: String, info: [String: Any]) {
        lastRelayError = code
        switch code {
        case "rateLimited":
            let retryMs = (info["retryAfterMs"] as? Double) ?? 2_000
            rateLimitPauseUntil = Date().addingTimeInterval(max(0.25, retryMs / 1000.0))
            // Fix #20: Re-queue the last rejected event at the FRONT of its peer queue to preserve order & content!
            for (peerID, lastEv) in lastSentByPeer {
                var q = sendQueueByPeer[peerID] ?? []
                q.insert(lastEv, at: 0)
                sendQueueByPeer[peerID] = q
            }
            lastSentByPeer.removeAll()
            scheduleDrain(afterSeconds: max(0.25, retryMs / 1000.0))
        case "recipientOffline":
            if let peer = info["to"] as? String {
                dropOfflinePeer(peer)
            }
        default:
            break
        }
    }

    // MARK: - Ordered Bounded Per-Peer Send Queue (Fix #20)

    private func dispatchEvent(_ event: RemoteMacEvent, to targetPeerID: String?) {
        guard isEnabled else { return }
        let targets: [String]
        if let targetPeerID {
            targets = channelsByPeer[targetPeerID] != nil ? [targetPeerID] : []
        } else {
            targets = Array(channelsByPeer.keys).sorted()
        }
        for peerID in targets {
            enqueueOrderedEvent(event, for: peerID)
        }
    }

    private func enqueueOrderedEvent(_ event: RemoteMacEvent, for peerID: String) {
        var queue = sendQueueByPeer[peerID] ?? []
        if queue.count >= maxSendQueuePerPeer && !peersInFullSync.contains(peerID) {
            // Fix #20: Queue overflow -> NEVER silently drop individual frames; clear queue & force full resync!
            // The full sync goes through this same queue, so it must not start another one.
            sendQueueByPeer[peerID] = []
            peersInFullSync.insert(peerID)
            defer { peersInFullSync.remove(peerID) }
            _ = router.emitFullSync(requestID: "overflow-resync-\(UUID().uuidString.prefix(8))", targetDeviceID: peerID)
            return
        }
        queue.append(event)
        sendQueueByPeer[peerID] = queue
        if Date() >= rateLimitPauseUntil {
            drainSendQueuesNow()
        } else {
            scheduleDrain(afterSeconds: max(0.1, rateLimitPauseUntil.timeIntervalSinceNow))
        }
    }

    private func drainSendQueuesNow() {
        guard isEnabled, Date() >= rateLimitPauseUntil else { return }
        for peerID in Array(sendQueueByPeer.keys).sorted() {
            guard channelsByPeer[peerID] != nil else {
                sendQueueByPeer.removeValue(forKey: peerID)
                continue
            }
            while var queue = sendQueueByPeer[peerID], !queue.isEmpty {
                let next = queue.removeFirst()
                sendQueueByPeer[peerID] = queue
                sendEventNow(next, to: peerID)
                if Date() < rateLimitPauseUntil {
                    return
                }
            }
            sendQueueByPeer.removeValue(forKey: peerID)
        }
    }

    private func scheduleDrain(afterSeconds: TimeInterval) {
        guard drainTask == nil else { return }
        let ns = UInt64(max(0.05, afterSeconds) * 1_000_000_000)
        drainTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: ns)
            guard !Task.isCancelled, let self else { return }
            self.drainTask = nil
            self.drainSendQueuesNow()
        }
    }

    private func sendEventNow(_ event: RemoteMacEvent, to peerID: String) {
        guard let channel = channelsByPeer[peerID] else { return }
        do {
            let plaintext = try event.encodeValidated()
            let envelope = try channel.sealEnvelope(plaintext)
            lastSentByPeer[peerID] = event
            sendRawEnvelope(envelope)
        } catch {
            if event.type != .protocolError {
                let errEv = RemoteMacEvent(
                    type: .protocolError,
                    sequence: event.sequence,
                    serverSessionID: router.serverSessionID,
                    requestID: event.requestID,
                    errorCode: .messageTooLarge,
                    errorMessage: "Failed to seal event within 256 KiB limit"
                )
                if let p = try? errEv.encodeValidated(), let env = try? channel.sealEnvelope(p) {
                    sendRawEnvelope(env)
                }
            }
        }
    }

    private func sendRawEnvelope(_ envelope: RemoteEnvelope) {
        guard let task = webSocketTask,
              let data = try? envelope.encodeValidated(),
              let text = String(data: data, encoding: .utf8) else { return }
        task.send(.string(text)) { _ in }
    }

    private func scheduleReconnect() {
        teardownSocketAndTimers()
        guard isEnabled, macIdentity != nil else {
            state = .disabled
            return
        }
        let attempt = reconnectAttempt
        reconnectAttempt += 1
        state = .reconnecting(attempt: attempt)
        let delay = backoff.delay(attempt: attempt)
        reconnectTask = Task { @MainActor [weak self] in
            let ns = UInt64(max(0.05, delay) * 1_000_000_000)
            try? await Task.sleep(nanoseconds: ns)
            guard !Task.isCancelled, let self, self.isEnabled else { return }
            self.openSocket()
        }
    }
}
