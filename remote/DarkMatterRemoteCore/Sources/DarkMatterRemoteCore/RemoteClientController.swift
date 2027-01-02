import Foundation

/// Persisted pairing metadata stored in the iPhone Keychain (ThisDeviceOnly, never synced).
public struct PairedMacConfig: Codable, Equatable, Sendable {
    public let relayBaseURL: String
    public let accountID: String
    public let macDeviceID: String
    public let macIdentityPubBase64: String

    public init(relayBaseURL: String, accountID: String, macDeviceID: String, macIdentityPubBase64: String) {
        self.relayBaseURL = relayBaseURL
        self.accountID = accountID
        self.macDeviceID = macDeviceID
        self.macIdentityPubBase64 = macIdentityPubBase64
    }
}

/// Abstract persistence seam so the iOS app uses Keychain and tests can use in-memory storage.
public protocol RemoteClientCredentialStore: AnyObject, Sendable {
    func loadIdentity() throws -> DeviceIdentity
    func rotateIdentity() throws -> DeviceIdentity
    func loadPairedMac() -> PairedMacConfig?
    func savePairedMac(_ config: PairedMacConfig) throws
    func deletePairedMac()
}

/// In-memory credential store for deterministic unit & E2E tests.
public final class InMemoryClientCredentialStore: RemoteClientCredentialStore, @unchecked Sendable {
    private let lock = NSLock()
    private var identity: DeviceIdentity
    private var pairedMac: PairedMacConfig?

    public init(identity: DeviceIdentity = DeviceIdentity(deviceID: "ios-\(UUID().uuidString.prefix(8).lowercased())")) {
        self.identity = identity
    }

    public func loadIdentity() throws -> DeviceIdentity {
        lock.lock(); defer { lock.unlock() }
        return identity
    }

    public func rotateIdentity() throws -> DeviceIdentity {
        lock.lock(); defer { lock.unlock() }
        identity = DeviceIdentity(deviceID: "ios-\(UUID().uuidString.prefix(8).lowercased())")
        return identity
    }

    public func loadPairedMac() -> PairedMacConfig? {
        lock.lock(); defer { lock.unlock() }
        return pairedMac
    }

    public func savePairedMac(_ config: PairedMacConfig) throws {
        lock.lock(); defer { lock.unlock() }
        pairedMac = config
    }

    public func deletePairedMac() {
        lock.lock(); defer { lock.unlock() }
        pairedMac = nil
    }
}

/// Messages the iPhone shows, in the language of the phone.
enum RemoteText {
    static func t(_ en: String, _ es: String) -> String {
        Locale.preferredLanguages.first?.lowercased().hasPrefix("es") == true ? es : en
    }
}

/// Shared iPhone client connection & lifecycle controller used by BOTH `remote/ios/` AND `DarkMatterTests`.
/// Implements:
/// - Authenticated QR pairing with relay pairing token, pending-only state until Mac sends HMAC-verified `PairingResult` (Fixes #1, #2, #6, #8, #10)
/// - Identity rotation on unpair/revocation so re-pairing works cleanly (Fix #7)
/// - Connection generation IDs & single entry point so stale tasks never overwrite new state (Fix #35)
/// - Safe `scenePhase` handling (`active -> inactive -> active` during Face ID NEVER tears down a healthy channel, Fix #31)
/// - Face ID approval bound to `(approvalID, contentFingerprint)` before AND after authentication, confirmed ONLY on Mac `actionResult(.done)` (Fixes #31, #32)
/// - Unconfirmed message retry with SAME `requestID`, no silent drops (Fix #33)
/// - Automatic reconnect with backoff, presence handling, ping/pong keepalive, `watchChat` restore, and rehandshake control (Fixes #17, #19, #21, #34, #36)
@MainActor
public final class RemoteClientController: ObservableObject {
    public enum AppPhase: Equatable, Sendable {
        case active
        case inactive
        case background
    }

    public struct PendingPairingState: Equatable, Sendable {
        public let candidateConfig: PairedMacConfig
        public let pairingSecret: Data
        public let relayPairingToken: String
        public let request: PairingRequest
        public let sas: String
        public let expiresAt: Date
    }

    public let clientStore = RemoteClientStore()

    @Published public private(set) var pairedMac: PairedMacConfig?
    @Published public private(set) var pendingPairing: PendingPairingState?
    @Published public var pairingErrorMessage: String?
    @Published public var isOffline: Bool = false
    @Published public private(set) var isMacOnline: Bool = false
    @Published public private(set) var isApprovalInFlight: Bool = false

    public var pendingPairingSAS: String? { pendingPairing?.sas }

    private let credentialStore: any RemoteClientCredentialStore
    private let session: URLSession
    private let allowInsecureLocalhost: Bool
    private let pingIntervalSeconds: TimeInterval
    private let pingTimeoutSeconds: TimeInterval
    private let handshakeTimeoutSeconds: TimeInterval

    public private(set) var identity: DeviceIdentity?
    private var channel: CryptoKitSecureChannel?
    private var clientDriver: RemoteHandshake.ClientDriver?
    private var wsTask: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var pingTask: Task<Void, Never>?
    private var pairingTimeoutTask: Task<Void, Never>?
    private var handshakeTimeoutTask: Task<Void, Never>?
    private var connectionGeneration: UInt64 = 0
    private var reconnectAttempt: Int = 0
    private var lastPongAt: Date = Date()
    private var awaitingPong: Bool = false
    private var networkInterface: String?
    private var lastRehandshakeAt: Date = .distantPast
    private var appPhase: AppPhase = .active

    /// Continuations waiting for a Mac `actionResult` keyed by `requestID` (used by Face ID approval confirmation).
    private var pendingActionWaiters: [String: CheckedContinuation<RemoteActionStatus?, Never>] = [:]

    public var hasHealthyChannel: Bool {
        channel != nil && wsTask != nil && clientStore.connectionState == .connected
    }

    public init(
        credentialStore: any RemoteClientCredentialStore,
        allowInsecureLocalhost: Bool = RemoteRelayURL.defaultAllowInsecureLocalhost,
        pingIntervalSeconds: TimeInterval = 45.0,
        pingTimeoutSeconds: TimeInterval = 12.0,
        handshakeTimeoutSeconds: TimeInterval = 15.0
    ) {
        self.credentialStore = credentialStore
        self.allowInsecureLocalhost = allowInsecureLocalhost
        self.pingIntervalSeconds = pingIntervalSeconds
        self.pingTimeoutSeconds = pingTimeoutSeconds
        self.handshakeTimeoutSeconds = handshakeTimeoutSeconds

        let cfg = URLSessionConfiguration.ephemeral
        cfg.waitsForConnectivity = false
        self.session = URLSession(configuration: cfg)

        self.pairedMac = credentialStore.loadPairedMac()
        do {
            self.identity = try credentialStore.loadIdentity()
        } catch {
            self.identity = nil
            self.clientStore.lastErrorMessage = RemoteText.t("Keychain identity error", "Error al leer la identidad en el Llavero")
        }

        if pairedMac == nil {
            clientStore.connectionState = .unpaired
        }

        clientStore.onNeedsResync = { [weak self] in
            self?.sendSyncCommand()
        }
        clientStore.onNeedsChatRefresh = { [weak self] chatID in
            _ = self?.sendCommand(RemoteClientCommand(type: .getChatState, requestID: UUID().uuidString, chatID: chatID))
        }
        clientStore.onActionResult = { [weak self] reqID, status in
            if let cont = self?.pendingActionWaiters.removeValue(forKey: reqID) {
                cont.resume(returning: status)
            }
        }
    }

    deinit {
        receiveTask?.cancel()
        reconnectTask?.cancel()
        pingTask?.cancel()
        pairingTimeoutTask?.cancel()
        handshakeTimeoutTask?.cancel()
        wsTask?.cancel(with: .goingAway, reason: nil)
    }

    // MARK: - Lifecycle & Network (Fixes #31, #34, #35)

    public func handleScenePhaseChange(_ newPhase: AppPhase) {
        let previous = appPhase
        appPhase = newPhase
        switch newPhase {
        case .inactive:
            // Fix #31: Face ID / Control Center puts the app in `.inactive` temporarily.
            // NEVER tear down a healthy E2E channel on `.inactive`!
            return
        case .background:
            disconnectForBackground()
        case .active:
            if previous == .inactive && (hasHealthyChannel || wsTask != nil) {
                // Returning from Face ID or transient overlay with healthy socket: keep channel intact!
                return
            }
            if !isOffline {
                ensureConnected()
            }
        }
    }

    /// `interface` names the network in use. Going from Wi-Fi to cellular can happen without a moment offline,
    /// and the old socket is already dead by then.
    public func updateNetworkReachability(isOnline: Bool, interface: String? = nil) {
        let wasOffline = isOffline
        let changedNetwork = isOnline && interface != nil && networkInterface != nil && interface != networkInterface
        if isOnline, let interface { networkInterface = interface }
        isOffline = !isOnline
        if !isOnline {
            teardownConnection(resetBackoff: false)
            if pairedMac != nil || pendingPairing != nil {
                clientStore.connectionState = .offline
            }
        } else if changedNetwork && !wasOffline && appPhase == .active {
            failAllActionWaiters()
            forceReconnect()
        } else if wasOffline || (wsTask == nil && (pairedMac != nil || pendingPairing != nil)) {
            if appPhase == .active {
                ensureConnected()
            }
        }
    }

    /// Single entry point to connect (or resume pending pairing) without creating duplicate connections (Fix #35).
    public func ensureConnected() {
        guard !isOffline else {
            if pairedMac != nil || pendingPairing != nil {
                clientStore.connectionState = .offline
            }
            return
        }
        if hasHealthyChannel { return }
        if wsTask != nil && (clientStore.connectionState == .connecting || clientStore.connectionState == .pairing) {
            return
        }
        if pendingPairing != nil {
            connectForPendingPairing()
        } else if pairedMac != nil {
            connectToPairedMac()
        }
    }

    public func forceReconnect() {
        reconnectAttempt = 0
        teardownConnection(resetBackoff: true)
        ensureConnected()
    }

    public func disconnectForBackground() {
        teardownConnection(resetBackoff: false)
        failAllActionWaiters()
    }

    // MARK: - Pairing (Fixes #1, #2, #4, #6, #7, #8, #10)

    /// Validates QR payload and starts a temporary pairing connection WITHOUT persisting `pairedMac` yet.
    /// Returns `nil` on success, or a localized error message on failure.
    @discardableResult
    public func startQRPairing(_ rawQR: String, deviceName: String, now: Date = Date()) -> String? {
        pairingErrorMessage = nil
        guard let identity else {
            let msg = RemoteText.t("No device identity available in Keychain.", "No se pudo leer la identidad de este iPhone en el Llavero.")
            pairingErrorMessage = msg
            return msg
        }
        guard let data = rawQR.data(using: .utf8),
              let qr = try? JSONDecoder().decode(PairingQRPayload.self, from: data) else {
            let msg = RemoteText.t("Invalid QR code format.", "Este QR no es de DarkMatter.")
            pairingErrorMessage = msg
            return msg
        }

        let validated: (httpBaseURL: URL, macIdentityPub: Data, pairingSecret: Data)
        do {
            validated = try RemotePairing.validateQRPayload(qr, now: now, allowInsecureLocalhost: allowInsecureLocalhost)
        } catch RemoteCryptoError.pairingExpired {
            let msg = RemoteText.t("This QR code has expired. Generate a new one on your Mac.", "Este QR caducó. Genera otro en tu Mac.")
            pairingErrorMessage = msg
            return msg
        } catch RemoteCryptoError.accountIDMismatch {
            let msg = RemoteText.t("QR code account ID does not match the Mac identity key.", "Este QR no es válido: la cuenta no coincide con la Mac.")
            pairingErrorMessage = msg
            return msg
        } catch RemoteCryptoError.invalidRelayURL(let detail) {
            let msg = RemoteText.t("Invalid relay URL: \(detail)", "Dirección del servidor no válida: \(detail)")
            pairingErrorMessage = msg
            return msg
        } catch {
            let msg = RemoteText.t("Invalid QR code.", "Código QR no válido.")
            pairingErrorMessage = msg
            return msg
        }

        let cleanName = RemoteIdentifiers.sanitizeDeviceName(deviceName)
        let sas = RemotePairing.computeSAS(
            macIdentityPub: validated.macIdentityPub,
            iosIdentityPub: identity.publicKeyData,
            pairingSecret: validated.pairingSecret
        )
        let proof = RemotePairing.computeProof(
            pairingSecret: validated.pairingSecret,
            iosDeviceID: identity.deviceID,
            iosDeviceName: cleanName,
            iosIdentityPub: identity.publicKeyData,
            macIdentityPub: validated.macIdentityPub
        )
        let pairReq = PairingRequest(
            iosDeviceID: identity.deviceID,
            iosDeviceName: cleanName,
            iosIdentityPubBase64: identity.publicKeyBase64,
            hmacProofBase64: proof.base64EncodedString()
        )
        let candidate = PairedMacConfig(
            relayBaseURL: validated.httpBaseURL.absoluteString,
            accountID: qr.accountID,
            macDeviceID: qr.macDeviceID,
            macIdentityPubBase64: qr.macIdentityPubBase64
        )
        let token = RemotePairing.deriveRelayPairingToken(pairingSecret: validated.pairingSecret)
        let expiresAt = Date(timeIntervalSince1970: TimeInterval(qr.expiresAtEpoch))

        // Fix #2: Do NOT save `pairedMac` yet — only save after Mac sends an HMAC-authenticated `approved == true`.
        pendingPairing = PendingPairingState(
            candidateConfig: candidate,
            pairingSecret: validated.pairingSecret,
            relayPairingToken: token,
            request: pairReq,
            sas: sas,
            expiresAt: expiresAt
        )
        clientStore.connectionState = .pairing
        schedulePairingExpiry(expiresAt: expiresAt)
        connectForPendingPairing()
        return nil
    }

    public func cancelPendingPairing(reason: String? = nil) {
        pairingTimeoutTask?.cancel()
        pairingTimeoutTask = nil
        pendingPairing = nil
        if let reason { pairingErrorMessage = reason }
        teardownConnection(resetBackoff: true)
        clientStore.connectionState = pairedMac == nil ? .unpaired : .connecting
    }

    /// Unpairs and rotates the iPhone's Keychain identity so it can cleanly re-pair later (Fix #7).
    public func unpairAndWipe() {
        pairingTimeoutTask?.cancel()
        pairingTimeoutTask = nil
        pendingPairing = nil
        pairingErrorMessage = nil
        teardownConnection(resetBackoff: true)
        failAllActionWaiters()
        credentialStore.deletePairedMac()
        pairedMac = nil
        isMacOnline = false
        clientStore.wipeAllInMemoryState()
        clientStore.connectionState = .unpaired
        if let rotated = try? credentialStore.rotateIdentity() {
            identity = rotated
        }
    }

    // MARK: - Actions (Fixes #31, #32, #33, #36)

    public func sendMessage(chatID: String, text: String) {
        let cmd = clientStore.prepareSendMessage(chatID: chatID, text: text)
        if !sendCommand(cmd) {
            clientStore.markUnconfirmedFailed(requestID: cmd.requestID, reason: RemoteText.t("Waiting for connection", "Esperando conexión"))
        }
    }

    public func retryUnconfirmedMessage(requestID: String) {
        guard let cmd = clientStore.retryCommand(requestID: requestID) else { return }
        if !sendCommand(cmd) {
            clientStore.markUnconfirmedFailed(requestID: cmd.requestID, reason: RemoteText.t("Not connected", "Sin conexión"))
        }
    }

    public func watchChat(_ chatID: String, loadOlderBefore: Int? = nil) {
        clientStore.selectedChatID = chatID
        if loadOlderBefore == nil {
            _ = sendCommand(RemoteClientCommand(type: .watchChat, requestID: UUID().uuidString, chatID: chatID))
        }
        _ = sendCommand(RemoteClientCommand(
            type: .getChatState,
            requestID: UUID().uuidString,
            chatID: chatID,
            beforeMessageIndex: loadOlderBefore,
            messageLimit: RemoteProtocol.defaultRecentMessageLimit
        ))
    }

    public func requestFileChanges(chatID: String) {
        if !sendCommand(RemoteClientCommand(type: .getFileChanges, requestID: UUID().uuidString, chatID: chatID)) {
            clientStore.lastErrorMessage = RemoteText.t("Not connected to Mac.", "Sin conexión con la Mac.")
        }
    }

    @discardableResult
    public func pause(chatID: String) -> Bool {
        sendImmediateAction(RemoteClientCommand(type: .pause, requestID: UUID().uuidString, chatID: chatID))
    }

    @discardableResult
    public func resume(chatID: String) -> Bool {
        sendImmediateAction(RemoteClientCommand(type: .resume, requestID: UUID().uuidString, chatID: chatID))
    }

    @discardableResult
    public func stop(chatID: String) -> Bool {
        sendImmediateAction(RemoteClientCommand(type: .stop, requestID: UUID().uuidString, chatID: chatID))
    }

    @discardableResult
    public func discardPause(chatID: String) -> Bool {
        sendImmediateAction(RemoteClientCommand(type: .discardPause, requestID: UUID().uuidString, chatID: chatID))
    }

    /// Denying NEVER requires Face ID and is never queued silently if disconnected.
    @discardableResult
    public func denyApproval(chatID: String, approvalID: String) -> Bool {
        sendImmediateAction(RemoteClientCommand(
            type: .resolveApproval,
            requestID: UUID().uuidString,
            chatID: chatID,
            approvalID: approvalID,
            decision: .deny
        ))
    }

    /// Approving (`allowOnce` ONLY):
    /// 1. Verifies all argument chunks are complete AND captures `contentFingerprint` BEFORE authentication.
    /// 2. Runs biometric/passcode authenticator closure (which may transition `scenePhase` `active -> inactive -> active`).
    /// 3. Re-verifies `(approvalID, contentFingerprint)` AFTER authentication — aborts if anything changed (Fix #32).
    /// 4. Sends `resolveApproval(.allowOnce)` and awaits the Mac's real `actionResult` (Fix #31).
    public func approveOnce(
        chatID: String,
        approvalID: String,
        expectedFingerprint: String,
        authenticate: () async -> Bool
    ) async -> RemoteActionStatus? {
        guard let before = clientStore.approvalAssemblers[chatID],
              before.approvalID == approvalID,
              before.isComplete,
              before.contentFingerprint == expectedFingerprint else {
            clientStore.lastErrorMessage = RemoteText.t("Approval details changed or are incomplete.", "Los datos del permiso cambiaron o están incompletos.")
            return nil
        }

        isApprovalInFlight = true
        defer { isApprovalInFlight = false }

        let authed = await authenticate()
        guard authed else {
            clientStore.lastErrorMessage = RemoteText.t("Not confirmed. Nothing was approved.", "No se confirmó. No se aprobó nada.")
            return nil
        }

        // Fix #32: Re-verify exact approvalID and content fingerprint AFTER Face ID!
        guard let after = clientStore.approvalAssemblers[chatID],
              after.approvalID == approvalID,
              after.isComplete,
              after.contentFingerprint == expectedFingerprint else {
            clientStore.lastErrorMessage = RemoteText.t("Approval changed during authentication; cancelled.", "El permiso cambió mientras confirmabas. No se aprobó nada.")
            return nil
        }

        let reqID = UUID().uuidString
        let cmd = RemoteClientCommand(
            type: .resolveApproval,
            requestID: reqID,
            chatID: chatID,
            approvalID: approvalID,
            decision: .allowOnce
        )
        guard sendCommand(cmd) else {
            clientStore.lastErrorMessage = RemoteText.t("Could not send approval: not connected to Mac.", "No se pudo enviar la aprobación: sin conexión con la Mac.")
            return nil
        }

        // Fix #31: Wait for real Mac `actionResult` (with 15 s timeout) before treating approval as done!
        return await awaitActionResult(requestID: reqID, timeoutSeconds: 15.0)
    }

    private func awaitActionResult(requestID: String, timeoutSeconds: TimeInterval) async -> RemoteActionStatus? {
        await withCheckedContinuation { cont in
            pendingActionWaiters[requestID] = cont
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(timeoutSeconds * 1_000_000_000))
                if let pending = self?.pendingActionWaiters.removeValue(forKey: requestID) {
                    pending.resume(returning: nil)
                }
            }
        }
    }

    private func failAllActionWaiters() {
        let waiters = pendingActionWaiters
        pendingActionWaiters.removeAll()
        for (_, cont) in waiters { cont.resume(returning: nil) }
    }

    private func sendImmediateAction(_ cmd: RemoteClientCommand) -> Bool {
        let ok = sendCommand(cmd)
        if !ok {
            clientStore.lastErrorMessage = RemoteText.t("Action could not be sent: Mac is not connected.", "No se pudo enviar la acción: la Mac no está conectada.")
        }
        return ok
    }

    @discardableResult
    public func sendCommand(_ cmd: RemoteClientCommand) -> Bool {
        guard let channel, let task = wsTask else { return false }
        guard let plain = try? cmd.encodeValidated(),
              let env = try? channel.sealEnvelope(plain) else {
            clientStore.lastErrorMessage = RemoteText.t("Message exceeds protocol size limit.", "El mensaje es demasiado grande.")
            return false
        }
        let gen = connectionGeneration
        Task { @MainActor [weak self] in
            guard let self, self.connectionGeneration == gen else { return }
            let ok = await self.sendRawEnvelope(env, on: task)
            if !ok && self.connectionGeneration == gen {
                self.handleTransportFailure(generation: gen, closeCode: task.closeCode.rawValue)
            }
        }
        return true
    }

    private func sendSyncCommand() {
        _ = sendCommand(clientStore.makeReconnectSyncCommand())
    }

    // MARK: - Internal Connection Mechanics

    private func schedulePairingExpiry(expiresAt: Date) {
        pairingTimeoutTask?.cancel()
        let remaining = max(0.1, expiresAt.timeIntervalSinceNow)
        pairingTimeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000))
            guard let self, !Task.isCancelled, self.pendingPairing != nil else { return }
            self.cancelPendingPairing(reason: RemoteText.t("Pairing code expired. Generate a new QR code on your Mac.", "El código caducó. Genera otro QR en tu Mac."))
        }
    }

    private func teardownConnection(resetBackoff: Bool) {
        connectionGeneration &+= 1
        reconnectTask?.cancel()
        reconnectTask = nil
        pingTask?.cancel()
        pingTask = nil
        handshakeTimeoutTask?.cancel()
        handshakeTimeoutTask = nil
        receiveTask?.cancel()
        receiveTask = nil
        wsTask?.cancel(with: .normalClosure, reason: nil)
        wsTask = nil
        channel = nil
        clientDriver = nil
        awaitingPong = false
        if resetBackoff { reconnectAttempt = 0 }
    }

    private func connectForPendingPairing() {
        guard let pending = pendingPairing, let identity, !isOffline else { return }
        if Date() > pending.expiresAt {
            cancelPendingPairing(reason: RemoteText.t("Pairing code expired. Generate a new QR code on your Mac.", "El código caducó. Genera otro QR en tu Mac."))
            return
        }
        teardownConnection(resetBackoff: false)
        let gen = connectionGeneration
        clientStore.connectionState = .pairing

        receiveTask = Task { @MainActor [weak self] in
            guard let self else { return }
            guard let baseURL = URL(string: pending.candidateConfig.relayBaseURL),
                  let wsURL = try? RemoteRelayURL.webSocketURL(fromHTTPBase: baseURL, allowInsecureLocalhost: self.allowInsecureLocalhost) else {
                self.cancelPendingPairing(reason: RemoteText.t("Invalid relay URL.", "La dirección del servidor no es válida."))
                return
            }

            guard let authHeaders = await self.fetchSignedAuthHeaders(
                baseURL: baseURL,
                accountID: pending.candidateConfig.accountID,
                identity: identity,
                pairingToken: pending.relayPairingToken
            ) else {
                guard self.connectionGeneration == gen else { return }
                self.scheduleReconnect(generation: gen)
                return
            }
            guard !Task.isCancelled, self.connectionGeneration == gen, let activePending = self.pendingPairing else { return }

            var req = URLRequest(url: wsURL)
            for (k, v) in authHeaders { req.setValue(v, forHTTPHeaderField: k) }
            let task = self.session.webSocketTask(with: req)
            task.maximumMessageSize = RemoteProtocol.maxMessageBytes
            self.wsTask = task
            task.resume()

            if let data = try? JSONEncoder().encode(activePending.request) {
                let env = RemoteEnvelope(
                    from: identity.deviceID,
                    to: activePending.candidateConfig.macDeviceID,
                    counter: 0,
                    payload: data.base64EncodedString()
                )
                _ = await self.sendRawEnvelope(env, on: task)
            }

            await self.receiveLoop(task: task, generation: gen)
        }
    }

    private func connectToPairedMac() {
        guard let pairedMac, let identity, !isOffline else { return }
        teardownConnection(resetBackoff: false)
        let gen = connectionGeneration
        clientStore.connectionState = .connecting

        receiveTask = Task { @MainActor [weak self] in
            guard let self else { return }
            guard let baseURL = URL(string: pairedMac.relayBaseURL),
                  let wsURL = try? RemoteRelayURL.webSocketURL(fromHTTPBase: baseURL, allowInsecureLocalhost: self.allowInsecureLocalhost) else {
                return
            }

            let authResult = await self.fetchSignedAuthHeadersWithStatus(
                baseURL: baseURL,
                accountID: pairedMac.accountID,
                identity: identity,
                pairingToken: nil
            )
            guard !Task.isCancelled, self.connectionGeneration == gen else { return }
            guard let authHeaders = authResult.headers else {
                if authResult.statusCode == 403 && authResult.revoked {
                    self.handleConfirmedRevocation()
                } else {
                    self.clientStore.connectionState = self.isOffline ? .offline : .macOfflineOrAsleep
                    self.scheduleReconnect(generation: gen)
                }
                return
            }

            var req = URLRequest(url: wsURL)
            for (k, v) in authHeaders { req.setValue(v, forHTTPHeaderField: k) }
            let task = self.session.webSocketTask(with: req)
            task.maximumMessageSize = RemoteProtocol.maxMessageBytes
            self.wsTask = task
            task.resume()

            await self.startHandshake(pairedMac: pairedMac, identity: identity, on: task)
            await self.receiveLoop(task: task, generation: gen)
        }
    }

    private func startHandshake(pairedMac: PairedMacConfig, identity: DeviceIdentity, on task: URLSessionWebSocketTask) async {
        guard let macPub = Data(base64Encoded: pairedMac.macIdentityPubBase64) else { return }
        let driver = RemoteHandshake.ClientDriver(
            accountID: pairedMac.accountID,
            iosIdentity: identity,
            expectedMacDeviceID: pairedMac.macDeviceID,
            expectedMacIdentityPub: macPub
        )
        self.clientDriver = driver
        startHandshakeTimeout(driver: driver, generation: connectionGeneration)
        guard let helloData = try? JSONEncoder().encode(driver.makeClientHello()) else { return }
        let env = RemoteEnvelope(
            from: identity.deviceID,
            to: pairedMac.macDeviceID,
            counter: 0,
            payload: helloData.base64EncodedString()
        )
        _ = await sendRawEnvelope(env, on: task)
    }

    /// A lost hello or answer would otherwise leave the iPhone on "Connecting" until the app is reopened.
    /// While the Mac is off there is nothing to time out: its `online` notice starts a new handshake.
    private func startHandshakeTimeout(driver: RemoteHandshake.ClientDriver, generation: UInt64) {
        handshakeTimeoutTask?.cancel()
        let seconds = handshakeTimeoutSeconds
        handshakeTimeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard let self, !Task.isCancelled, self.clientDriver === driver else { return }
            self.handleTransportFailure(generation: generation, closeCode: 1006)
        }
    }

    private func startPingLoop(task: URLSessionWebSocketTask, generation: UInt64) {
        pingTask?.cancel()
        lastPongAt = Date()
        awaitingPong = false
        pingTask = Task { @MainActor [weak self] in
            guard let self else { return }
            while !Task.isCancelled && self.connectionGeneration == generation && self.wsTask === task {
                try? await Task.sleep(nanoseconds: UInt64(self.pingIntervalSeconds * 1_000_000_000))
                guard !Task.isCancelled, self.connectionGeneration == generation, self.wsTask === task else { return }
                self.awaitingPong = true
                do {
                    try await task.send(.string("ping"))
                } catch {
                    self.handleTransportFailure(generation: generation, closeCode: task.closeCode.rawValue)
                    return
                }
                let sentAt = Date()
                try? await Task.sleep(nanoseconds: UInt64(self.pingTimeoutSeconds * 1_000_000_000))
                guard !Task.isCancelled, self.connectionGeneration == generation, self.wsTask === task else { return }
                if self.awaitingPong && self.lastPongAt < sentAt {
                    self.handleTransportFailure(generation: generation, closeCode: 1006)
                    return
                }
            }
        }
    }

    private func receiveLoop(task: URLSessionWebSocketTask, generation: UInt64) async {
        while !Task.isCancelled && connectionGeneration == generation && wsTask === task {
            do {
                let msg = try await task.receive()
                guard connectionGeneration == generation else { return }
                let rawString: String?
                let data: Data
                switch msg {
                case .string(let s):
                    rawString = s
                    data = Data(s.utf8)
                case .data(let d):
                    rawString = String(data: d, encoding: .utf8)
                    data = d
                @unknown default:
                    continue
                }

                // Fix #17: Auto-response "pong" from Worker (does not wake DO!).
                if rawString == "pong" {
                    lastPongAt = Date()
                    awaitingPong = false
                    continue
                }

                // Handle Worker control frames (relayError / relayPresence).
                if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    if let presence = obj["relayPresence"] as? String {
                        handlePresence(presence, info: obj, task: task, generation: generation)
                        continue
                    }
                    if let relayErr = obj["relayError"] as? String {
                        handleRelayError(relayErr, info: obj, generation: generation)
                        continue
                    }
                }

                guard let env = try? RemoteEnvelope.decodeValidated(from: data) else { continue }

                // 1. Pairing result while awaiting Mac approval (Fix #1, #2).
                if let pending = pendingPairing,
                   let identity,
                   env.counter == 0,
                   env.from == pending.candidateConfig.macDeviceID,
                   let payload = Data(base64Encoded: env.payload),
                   let result = try? JSONDecoder().decode(PairingResult.self, from: payload),
                   let macPub = Data(base64Encoded: pending.candidateConfig.macIdentityPubBase64) {
                    let valid = RemotePairing.verifyResult(
                        result,
                        pairingSecret: pending.pairingSecret,
                        expectedIosDeviceID: identity.deviceID,
                        expectedIosIdentityPub: identity.publicKeyData,
                        expectedMacIdentityPub: macPub
                    )
                    guard valid else { continue }
                    pairingTimeoutTask?.cancel()
                    pairingTimeoutTask = nil
                    if result.approved {
                        do {
                            try credentialStore.savePairedMac(pending.candidateConfig)
                            self.pairedMac = pending.candidateConfig
                            self.pendingPairing = nil
                            self.pairingErrorMessage = nil
                            // Reconnect on a regular registered WebSocket and run handshake automatically!
                            self.connectToPairedMac()
                        } catch {
                            self.cancelPendingPairing(reason: RemoteText.t("Failed to save pairing in Keychain.", "No se pudo guardar el emparejamiento en el Llavero."))
                        }
                    } else {
                        let reasonText = RemoteText.t("Pairing was rejected on your Mac.", "El emparejamiento se rechazó en tu Mac.")
                        self.cancelPendingPairing(reason: reasonText)
                    }
                    return
                }

                // 2. Handshake / Rehandshake control frames (`counter == 0`).
                if env.counter == 0,
                   let pairedMac,
                   let identity,
                   env.from == pairedMac.macDeviceID,
                   let payload = Data(base64Encoded: env.payload) {
                    // Fix #21: Authenticated rehandshake request from Mac.
                    if let rehs = try? JSONDecoder().decode(RemoteRehandshakeControl.self, from: payload),
                       let macPub = Data(base64Encoded: pairedMac.macIdentityPubBase64),
                       rehs.verify(expectedMacDeviceID: pairedMac.macDeviceID, expectedMacPub: macPub, expectedTargetDeviceID: identity.deviceID) {
                        if Date().timeIntervalSince(lastRehandshakeAt) >= 2.0 {
                            lastRehandshakeAt = Date()
                            self.channel = nil
                            self.clientStore.connectionState = .connecting
                            await self.startHandshake(pairedMac: pairedMac, identity: identity, on: task)
                        }
                        continue
                    }

                    if let sHello = try? JSONDecoder().decode(HandshakeServerHello.self, from: payload),
                       let driver = clientDriver {
                        do {
                            let (finish, established) = try driver.processServerHello(sHello)
                            self.channel = established
                            self.clientDriver = nil
                            self.reconnectAttempt = 0
                            self.isMacOnline = true
                            if let finishData = try? JSONEncoder().encode(finish) {
                                let finishEnv = RemoteEnvelope(
                                    from: identity.deviceID,
                                    to: pairedMac.macDeviceID,
                                    counter: 0,
                                    payload: finishData.base64EncodedString()
                                )
                                _ = await sendRawEnvelope(finishEnv, on: task)
                            }
                            self.clientStore.connectionState = .connected
                            self.startPingLoop(task: task, generation: generation)
                            self.onHandshakeEstablished()
                        } catch {
                            // Fix #36: Do NOT falsely mark `.revoked` on any handshake error; only on real 4003/revoked!
                            self.clientStore.lastErrorMessage = RemoteText.t("Secure handshake failed; retrying.", "Falló la conexión segura. Reintentando.")
                            self.handleTransportFailure(generation: generation, closeCode: 1008)
                            return
                        }
                        continue
                    }
                }

                // 3. Authenticated E2E event.
                if let channel,
                   let plain = try? channel.openEnvelope(env),
                   let ev = try? RemoteMacEvent.decodeValidated(from: plain) {
                    clientStore.apply(ev)
                }
            } catch {
                guard connectionGeneration == generation else { return }
                handleTransportFailure(generation: generation, closeCode: task.closeCode.rawValue)
                return
            }
        }
    }

    private func onHandshakeEstablished() {
        // 1. Sync missed events + refresh chat list.
        sendSyncCommand()
        _ = sendCommand(RemoteClientCommand(type: .listChats, requestID: UUID().uuidString))
        // 2. Fix #36: Re-subscribe `watchChat` for the currently open chat.
        if let openChat = clientStore.selectedChatID {
            _ = sendCommand(RemoteClientCommand(type: .watchChat, requestID: UUID().uuidString, chatID: openChat))
            _ = sendCommand(RemoteClientCommand(
                type: .getChatState,
                requestID: UUID().uuidString,
                chatID: openChat,
                messageLimit: RemoteProtocol.defaultRecentMessageLimit
            ))
        }
        // 3. Fix #33: Resend any unconfirmed outgoing messages with the SAME `requestID`.
        for cmd in clientStore.commandsForPendingUnconfirmedMessages() {
            _ = sendCommand(cmd)
        }
    }

    private func handlePresence(_ presence: String, info: [String: Any], task: URLSessionWebSocketTask, generation: UInt64) {
        let macID = pairedMac?.macDeviceID ?? pendingPairing?.candidateConfig.macDeviceID
        if presence == "snapshot", let online = info["onlineDevices"] as? [String], let macID {
            // The socket is open. Watch it from now on, also while waiting for the Mac.
            if pingTask == nil { startPingLoop(task: task, generation: generation) }
            let onlineNow = online.contains(macID)
            isMacOnline = onlineNow
            if !onlineNow && pendingPairing != nil {
                pairingErrorMessage = RemoteText.t("Your Mac appears offline. Keep DarkMatter open on your Mac.", "Tu Mac parece desconectada. Mantén DarkMatter abierta en la Mac.")
            } else if !onlineNow && pairedMac != nil && channel == nil {
                clientStore.connectionState = .macOfflineOrAsleep
            }
            return
        }
        guard let macID, let devID = info["deviceId"] as? String, devID == macID else { return }
        if presence == "online" {
            isMacOnline = true
            if let pending = pendingPairing, let identity, let data = try? JSONEncoder().encode(pending.request) {
                pairingErrorMessage = nil
                let env = RemoteEnvelope(from: identity.deviceID, to: macID, counter: 0, payload: data.base64EncodedString())
                Task { @MainActor [weak self] in
                    _ = await self?.sendRawEnvelope(env, on: task)
                }
            } else if let pairedMac, let identity {
                // `online` means a new Mac socket, often a new Mac process: what came before no longer works.
                channel = nil
                clientStore.connectionState = .connecting
                Task { @MainActor [weak self] in
                    await self?.startHandshake(pairedMac: pairedMac, identity: identity, on: task)
                }
            }
        } else if presence == "offline" {
            isMacOnline = false
            channel = nil
            clientDriver = nil
            failAllActionWaiters()
            if pendingPairing != nil {
                pairingErrorMessage = RemoteText.t("Your Mac disconnected before approving.", "Tu Mac se desconectó antes de aprobar.")
            } else if pairedMac != nil && !isOffline {
                clientStore.connectionState = .macOfflineOrAsleep
            }
        }
    }

    private func handleRelayError(_ code: String, info: [String: Any], generation: UInt64) {
        if code == "recipientOffline" {
            isMacOnline = false
            if pendingPairing != nil {
                pairingErrorMessage = RemoteText.t("Your Mac is offline. Open DarkMatter on your Mac and try again.", "Tu Mac está desconectada. Abre DarkMatter en la Mac e inténtalo otra vez.")
            } else {
                channel = nil
                clientDriver = nil
                failAllActionWaiters()
                clientStore.connectionState = .macOfflineOrAsleep
            }
        } else if code == "pairingRejected" || code == "pairingExpired" {
            cancelPendingPairing(reason: RemoteText.t("Pairing expired or was rejected.", "El emparejamiento caducó o se rechazó."))
        }
    }

    private func handleTransportFailure(generation: UInt64, closeCode: Int) {
        guard connectionGeneration == generation else { return }
        failAllActionWaiters()
        if closeCode == 4003 {
            handleConfirmedRevocation()
            return
        }
        teardownConnection(resetBackoff: false)
        if isOffline {
            clientStore.connectionState = .offline
            return
        }
        if pendingPairing != nil {
            if let exp = pendingPairing?.expiresAt, Date() > exp {
                cancelPendingPairing(reason: RemoteText.t("Pairing code expired. Generate a new QR code on your Mac.", "El código caducó. Genera otro QR en tu Mac."))
                return
            }
            scheduleReconnect(generation: connectionGeneration)
            return
        }
        if pairedMac != nil {
            clientStore.connectionState = .macOfflineOrAsleep
            scheduleReconnect(generation: connectionGeneration)
        }
    }

    private func handleConfirmedRevocation() {
        teardownConnection(resetBackoff: true)
        failAllActionWaiters()
        credentialStore.deletePairedMac()
        pairedMac = nil
        pendingPairing = nil
        isMacOnline = false
        clientStore.wipeAllInMemoryState()
        clientStore.connectionState = .revoked
        // Fix #7: Rotate identity immediately so if the user chooses to pair again, it uses a fresh ID & key.
        if let rotated = try? credentialStore.rotateIdentity() {
            identity = rotated
        }
    }

    private func scheduleReconnect(generation: UInt64) {
        guard appPhase == .active, !isOffline, (pairedMac != nil || pendingPairing != nil) else { return }
        reconnectTask?.cancel()
        let attempt = reconnectAttempt
        reconnectAttempt = min(attempt + 1, 8)
        let exp = min(60.0, pow(2.0, Double(attempt)))
        let delay = exp * (0.5 + 0.5 * Double.random(in: 0...1))
        reconnectTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard let self, !Task.isCancelled, self.connectionGeneration == generation, self.appPhase == .active, !self.isOffline else { return }
            if self.pendingPairing != nil {
                self.connectForPendingPairing()
            } else if self.pairedMac != nil {
                self.connectToPairedMac()
            }
        }
    }

    @discardableResult
    private func sendRawEnvelope(_ env: RemoteEnvelope, on task: URLSessionWebSocketTask) async -> Bool {
        guard let data = try? env.encodeValidated(),
              let text = String(data: data, encoding: .utf8) else { return false }
        do {
            try await task.send(.string(text))
            return true
        } catch {
            return false
        }
    }

    private func fetchSignedAuthHeaders(
        baseURL: URL,
        accountID: String,
        identity: DeviceIdentity,
        pairingToken: String?
    ) async -> [String: String]? {
        await fetchSignedAuthHeadersWithStatus(
            baseURL: baseURL,
            accountID: accountID,
            identity: identity,
            pairingToken: pairingToken
        ).headers
    }

    private func fetchSignedAuthHeadersWithStatus(
        baseURL: URL,
        accountID: String,
        identity: DeviceIdentity,
        pairingToken: String?
    ) async -> (headers: [String: String]?, statusCode: Int?, revoked: Bool) {
        var req = URLRequest(url: baseURL.appendingPathComponent("auth/challenge"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var body: [String: Any] = ["accountId": accountID, "deviceId": identity.deviceID]
        if let pairingToken { body["pairingToken"] = pairingToken }
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse else {
            return (nil, nil, false)
        }
        if http.statusCode != 200 {
            let reason = String(data: data, encoding: .utf8)?.lowercased() ?? ""
            return (nil, http.statusCode, reason.contains("revoked"))
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let nonce = json["nonce"] as? String else {
            return (nil, http.statusCode, false)
        }

        let ts = Int64(Date().timeIntervalSince1970)
        let role = pairingToken != nil ? "pairing" : "iphone"
        let msg = DeviceIdentity.workerAuthMessage(accountID: accountID, deviceID: identity.deviceID, role: role, nonce: nonce, timestamp: ts)
        guard let sig = try? identity.sign(msg) else { return (nil, nil, false) }
        var headers: [String: String] = [
            "X-DM-Account": accountID,
            "X-DM-Device": identity.deviceID,
            "X-DM-Role": role,
            "X-DM-PubKey": identity.publicKeyBase64,
            "X-DM-Nonce": nonce,
            "X-DM-Timestamp": "\(ts)",
            "X-DM-Signature": sig.base64EncodedString()
        ]
        if let pairingToken {
            headers["X-DM-Pairing-Token"] = pairingToken
        }
        return (headers, 200, false)
    }
}
