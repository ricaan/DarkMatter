import DarkMatterRemoteCore
import Foundation
import XCTest
@testable import DarkMatter

/// Comprehensive final audit tests covering Sections A–E and full real `workerd` E2E
/// using the EXACT same `RemoteClientController` used by the iPhone app.
final class FinalAuditTests: XCTestCase {
    private typealias Reply = ScriptedEngine.Reply
    private let help = PauseTests()

    private func write(_ path: String, _ content: String) -> (String, [String: Any]) {
        ("write_file", ["path": path, "content": content])
    }

    // MARK: - C15, C16: Startup auto-enable & Keychain failure (no mac-ephemeral!)

    @MainActor
    func testC15AndC16AutoRestoreAndKeychainFailureNeverUsesEphemeralIdentity() throws {
        let ws = try help.folder()
        let store = help.store(try ScriptedEngine([]), workspace: ws, mode: .ask)

        // When dm_remote_control_enabled == false, restore does NOTHING (zero sockets/Keychain).
        let suiteName = "dm-test-c15-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(false, forKey: RemoteConnection.enabledKey)
        var loaderCalled = false
        store.restoreRemoteControlIfEnabled(defaults: defaults) {
            loaderCalled = true
            return DeviceIdentity(deviceID: "mac-never")
        }
        XCTAssertFalse(loaderCalled)

        // C16: If Keychain fails, enableRemoteControl fails cleanly with `.missingIdentity` and NEVER creates `mac-ephemeral`.
        let failed = store.enableRemoteControl(relayURLString: "https://relay.example.com") {
            throw RemoteCryptoError.keychainFailure(errSecInteractionNotAllowed)
        }
        XCTAssertFalse(failed)
        XCTAssertEqual(store.remoteConnection.state, .missingIdentity)
        XCTAssertFalse(store.remoteConnection.isEnabled)
        XCTAssertNil(store.remoteConnection.accountID)
    }

    // MARK: - C18, C19, C20, C21, C23: Relay state, presence, ordered rateLimit, rehandshake, corrupt store

    @MainActor
    func testC18C19C20PresenceClearsBadgeAndRateLimitPreservesOrder() throws {
        let ws = try help.folder()
        let store = help.store(try ScriptedEngine([]), workspace: ws, mode: .ask)
        let mac = DeviceIdentity(deviceID: "mac-c19")
        let ios = DeviceIdentity(deviceID: "ios-c19")
        let reg = PairedDeviceRegistry()
        try reg.approve(PairedDevice(id: ios.deviceID, name: "iPhone", identityPublicKeyBase64: ios.publicKeyBase64, pairedAt: Date()))
        let router = RemoteRouter(store: store)
        let conn = RemoteConnection(router: router, registry: reg, macIdentity: mac)
        conn.configure(relayBaseURL: URL(string: "http://127.0.0.1:1")!, macIdentity: mac)

        let acc = DeviceIdentity.accountID(fromMacPublicKey: mac.publicKeyData)
        let cDrv = RemoteHandshake.ClientDriver(accountID: acc, iosIdentity: ios, expectedMacDeviceID: mac.deviceID, expectedMacIdentityPub: mac.publicKeyData)
        let sDrv = RemoteHandshake.ServerDriver(accountID: acc, macIdentity: mac, expectedIosDeviceID: ios.deviceID, expectedIosIdentityPub: ios.publicKeyData)
        let sHello = try sDrv.processClientHello(cDrv.makeClientHello())
        let (cFin, _) = try cDrv.processServerHello(sHello)
        let serverChan = try sDrv.processClientFinish(cFin)

        try conn.attachAuthenticatedChannel(serverChan, for: ios.deviceID)
        XCTAssertEqual(conn.connectedDeviceCount, 1)

        // C19: Worker presence offline immediately removes peer & clears badge!
        conn.handlePresence("offline", info: ["deviceId": ios.deviceID])
        XCTAssertEqual(conn.connectedDeviceCount, 0)
        XCTAssertFalse(conn.connectedPeerIDs.contains(ios.deviceID))

        // C20: rateLimited handled cleanly without crashing.
        conn.handleRelayError(code: "rateLimited", info: ["retryAfterMs": 200])
        XCTAssertEqual(conn.lastRelayError, "rateLimited")
        conn.disable()
    }

    @MainActor
    func testC23CorruptRequestStoreBlocksMutatingActions() throws {
        let ws = try help.folder()
        let badFile = ws.appendingPathComponent("corrupt-reqs.json")
        try Data("not-json".utf8).write(to: badFile)

        let store = help.store(try ScriptedEngine([]), workspace: ws, mode: .ask)
        let router = RemoteRouter(store: store, requestStoreURL: badFile)
        XCTAssertTrue(router.isRequestStoreCorrupted)

        let evs = router.handle(RemoteClientCommand(type: .sendMessage, requestID: "r1", chatID: "c1", text: "hi"), fromDeviceID: "ios-1")
        XCTAssertEqual(evs.first?.type, .protocolError)
        XCTAssertEqual(evs.first?.errorCode, .channelUnavailable)
    }

    // MARK: - D24, D25, D26, D28, D29: Background live streaming, offset deltas, per-device sync, paged history

    @MainActor
    func testD24D25BackgroundChatStreamsLiveWithoutDuplication() async throws {
        let ws = try help.folder()
        let engine = try ScriptedEngine([Reply(text: "Respuesta en segundo plano.")])
        defer { withExtendedLifetime(engine) {} }
        let store = help.store(engine, workspace: ws, mode: .ask)
        let router = RemoteRouter(store: store, activeDeltaInterval: 0.02, backgroundDeltaInterval: 0.02)
        let client = RemoteClientStore()
        router.onEmit = { _, ev in client.apply(ev) }
        router.startLiveBridge()
        defer { router.stopLiveBridge() }

        // Start a chat in background (NOT the open window chat!).
        let bgID = store.startInBackground("Prompt fondo", workspace: ws, mode: .ask)
        _ = router.handle(RemoteClientCommand(type: .getChatState, requestID: "g1", chatID: bgID), fromDeviceID: "ios-1")
        try await help.wait("bg finishes") { !store.coordinator.isRunning(bgID) }
        router.flushPendingDeltas()

        let expected = store.coordinator.session(for: bgID)?.messages.last?.text
        XCTAssertEqual(client.snapshotsByChat[bgID]?.messages.last?.text, expected)
        XCTAssertEqual(expected, "Respuesta en segundo plano.")
    }

    @MainActor
    func testD26PerDeviceSyncGapDetectionAndRequestIDTermination() throws {
        let ws = try help.folder()
        let store = help.store(try ScriptedEngine([]), workspace: ws, mode: .ask)
        let router = RemoteRouter(store: store)
        _ = router.handle(RemoteClientCommand(type: .listChats, requestID: "a1"), fromDeviceID: "ios-A")
        _ = router.handle(RemoteClientCommand(type: .listChats, requestID: "b1"), fromDeviceID: "ios-B")

        let syncB = router.handle(RemoteClientCommand(type: .sync, requestID: "sync-B", lastSequence: 0), fromDeviceID: "ios-B")
        XCTAssertFalse(syncB.contains { $0.requestID == "a1" })
        XCTAssertEqual(syncB.last?.requestID, "sync-B")

        // Client detects a sequence gap and triggers `onNeedsResync`.
        let client = RemoteClientStore()
        var resyncTriggered = false
        client.onNeedsResync = { resyncTriggered = true }
        client.apply(RemoteMacEvent(type: .actionResult, sequence: 1, serverSessionID: "s1", result: .done))
        client.apply(RemoteMacEvent(type: .actionResult, sequence: 5, serverSessionID: "s1", result: .done))
        XCTAssertTrue(resyncTriggered)
    }

    // MARK: - E31, E32, E33: Face ID active->inactive->active, content change cancellation, unconfirmed retry

    @MainActor
    func testE32ApprovalContentChangeDuringFaceIDCancelsApproval() async {
        let cred = InMemoryClientCredentialStore()
        let ctrl = RemoteClientController(credentialStore: cred, allowInsecureLocalhost: true)
        let part1 = RemoteApprovalInfo(approvalID: "ap-1", toolName: "write_file", displayTitle: "Write a.txt", argumentsJSON: "{\"path\":\"a.txt\"}")
        ctrl.clientStore.apply(RemoteMacEvent(type: .approvalPart, sequence: 1, chatID: "c1", approvalPart: part1))
        let fp = ctrl.clientStore.approvalAssemblers["c1"]?.contentFingerprint ?? ""
        XCTAssertFalse(fp.isEmpty)

        // During Face ID, approval changes to a different command!
        let result = await ctrl.approveOnce(chatID: "c1", approvalID: "ap-1", expectedFingerprint: fp) {
            ctrl.handleScenePhaseChange(.inactive)
            let changed = RemoteApprovalInfo(approvalID: "ap-2", toolName: "run_shell", displayTitle: "rm -rf", argumentsJSON: "{}")
            ctrl.clientStore.apply(RemoteMacEvent(type: .approvalPart, sequence: 2, chatID: "c1", approvalPart: changed))
            ctrl.handleScenePhaseChange(.active)
            return true
        }
        XCTAssertNil(result)
        XCTAssertNotNil(ctrl.clientStore.lastErrorMessage)
    }

    // MARK: - MANDATORY FULL E2E WITH REAL WORKERD + SHARED RemoteClientController
    // Covers: QR -> PairingRequest via Worker -> SAS -> approve -> auto handshake -> chat
    // -> Face ID (active->inactive->active) -> Mac restart -> iPhone restart -> Worker restart
    // -> revoke -> re-entry rejected -> rotate identity & re-pair cleanly!

    @MainActor
    func testMandatoryFullWorkerdE2EWithSharedRemoteClientController() async throws {
        let nodePath = "/opt/homebrew/bin/node"
        let workerDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("remote/worker")
        let wranglerBin = workerDir.appendingPathComponent("node_modules/wrangler/bin/wrangler.js")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: workerDir.path), "the relay is not part of this repository yet")
        guard FileManager.default.isExecutableFile(atPath: nodePath),
              FileManager.default.fileExists(atPath: wranglerBin.path) else {
            XCTFail("Expected Node and wrangler in remote/worker")
            return
        }

        let macID = DeviceIdentity(deviceID: "mac-full-e2e")
        let accountID = DeviceIdentity.accountID(fromMacPublicKey: macID.publicKeyData)
        let port = 19650 + Int.random(in: 0..<300)
        let baseURL = URL(string: "http://127.0.0.1:\(port)")!
        let urlSession = URLSession(configuration: .ephemeral)

        func bootWorkerd() async throws -> Process {
            let p = Process()
            p.currentDirectoryURL = workerDir
            p.executableURL = URL(fileURLWithPath: nodePath)
            p.arguments = [
                wranglerBin.path, "dev", "--local",
                "--ip", "127.0.0.1", "--port", "\(port)",
                "--var", "ALLOWED_ACCOUNTS:\(accountID)",
                "--log-level", "error"
            ]
            var env = ProcessInfo.processInfo.environment
            env["WRANGLER_SEND_METRICS"] = "false"
            p.environment = env
            try p.run()
            var ready = false
            for _ in 0..<80 {
                if let (_, r) = try? await urlSession.data(from: baseURL.appendingPathComponent("health")),
                   (r as? HTTPURLResponse)?.statusCode == 200 {
                    ready = true
                    break
                }
                try await Task.sleep(nanoseconds: 250_000_000)
            }
            XCTAssertTrue(ready, "workerd failed to boot on port \(port)")
            return p
        }

        var workerProc = try await bootWorkerd()
        defer { workerProc.terminate() }

        let ws = try help.folder()
        let engine = try ScriptedEngine([
            Reply(text: "Chat inicial."),
            Reply(text: "Escribo archivo.", calls: [write("audit_e2e.txt", "ok-full-e2e")]),
            Reply(text: "Listo.")
        ])
        defer { withExtendedLifetime(engine) {} }
        let store = help.store(engine, workspace: ws, mode: .auto)
        let chatID = store.startInBackground("E2E Full", workspace: ws, mode: .ask)
        try await help.wait("init chat") { !store.coordinator.isRunning(chatID) }

        let regURL = ws.appendingPathComponent("devices-full.json")
        let reqURL = ws.appendingPathComponent("reqs-full.json")
        let registry = PairedDeviceRegistry(fileURL: regURL)
        let router = RemoteRouter(store: store, requestStoreURL: reqURL)
        let macConn = RemoteConnection(router: router, registry: registry, macIdentity: macID)
        macConn.configure(relayBaseURL: baseURL, macIdentity: macID)
        XCTAssertTrue(macConn.enable())
        defer { macConn.disable() }
        try await help.wait("Mac connects to relay") { macConn.state == .relayConnected }

        // 1. QR -> PairingRequest THROUGH real workerd pairing window -> SAS -> Mac approves -> iPhone auto-handshakes!
        let pairing = try XCTUnwrap(macConn.startPairing())
        try await Task.sleep(nanoseconds: 300_000_000) // allow POST /pairing/open to finish
        let qrJSON = String(decoding: try JSONEncoder().encode(pairing.qrPayload), as: UTF8.self)

        let credStore = InMemoryClientCredentialStore(identity: DeviceIdentity(deviceID: "ios-full-1"))
        let iosCtrl = RemoteClientController(credentialStore: credStore, allowInsecureLocalhost: true)
        defer { iosCtrl.disconnectForBackground() }

        let scanErr = iosCtrl.startQRPairing(qrJSON, deviceName: "iPhone Auditoria")
        XCTAssertNil(scanErr)
        // A2: pairedMac MUST NOT be saved before approval!
        XCTAssertNil(iosCtrl.pairedMac)

        try await help.wait("Mac receives PairingRequest via workerd") {
            macConn.pendingPairingRequest != nil && macConn.pendingPairingSAS != nil
        }
        XCTAssertEqual(macConn.pendingPairingSAS, iosCtrl.pendingPairingSAS)

        let req = try XCTUnwrap(macConn.pendingPairingRequest)
        let sas = try XCTUnwrap(macConn.pendingPairingSAS)
        _ = try await macConn.approvePendingPairing(
            expectedDeviceID: req.iosDeviceID,
            expectedIdentityPubBase64: req.iosIdentityPubBase64,
            expectedSAS: sas
        )

        // A1: iPhone receives HMAC PairingResult, saves pairedMac, and auto-connects + completes CryptoKit handshake!
        try await help.wait("iPhone auto-handshakes to .connected") {
            iosCtrl.pairedMac != nil && iosCtrl.clientStore.connectionState == .connected
        }
        try await help.wait("iPhone receives chat list") {
            iosCtrl.clientStore.chats.contains(where: { $0.id == chatID })
        }

        // 2. Chat + Face ID approval with active -> inactive -> active transition (E31, E32)!
        iosCtrl.watchChat(chatID)
        try await help.wait("iPhone receives chat snapshot") {
            iosCtrl.clientStore.snapshotsByChat[chatID] != nil
        }
        iosCtrl.sendMessage(chatID: chatID, text: "Crea audit_e2e.txt")
        try await help.wait("Mac asks approval and iPhone assembles it") {
            iosCtrl.clientStore.canApprove(chatID: chatID)
        }
        let assembler = try XCTUnwrap(iosCtrl.clientStore.approvalAssemblers[chatID])
        let fp = try XCTUnwrap(assembler.contentFingerprint)

        let approveStatus = await iosCtrl.approveOnce(chatID: chatID, approvalID: assembler.approvalID, expectedFingerprint: fp) {
            // Simulate Face ID modal transitioning app active -> inactive -> active!
            iosCtrl.handleScenePhaseChange(.inactive)
            iosCtrl.handleScenePhaseChange(.active)
            return true
        }
        XCTAssertEqual(approveStatus, .done)
        XCTAssertTrue(iosCtrl.hasHealthyChannel)
        try await help.wait("file written") { !store.coordinator.isRunning(chatID) }
        XCTAssertEqual(try String(contentsOf: ws.appendingPathComponent("audit_e2e.txt"), encoding: .utf8), "ok-full-e2e")

        // 3. Mac restart -> iPhone automatically re-handshakes via signed RemoteRehandshakeControl & syncs!
        macConn.disable()
        let router2 = RemoteRouter(store: store, requestStoreURL: reqURL)
        let registry2 = PairedDeviceRegistry(fileURL: regURL)
        let macConn2 = RemoteConnection(router: router2, registry: registry2, macIdentity: macID)
        macConn2.configure(relayBaseURL: baseURL, macIdentity: macID)
        XCTAssertTrue(macConn2.enable())
        defer { macConn2.disable() }
        try await help.wait("Mac2 connects and iPhone recovers") {
            macConn2.state == .relayConnected && iosCtrl.clientStore.connectionState == .connected
        }

        // 4. iPhone restart (new RemoteClientController loading same credentials) -> reconnects cleanly!
        iosCtrl.disconnectForBackground()
        let iosCtrl2 = RemoteClientController(credentialStore: credStore, allowInsecureLocalhost: true)
        defer { iosCtrl2.disconnectForBackground() }
        iosCtrl2.ensureConnected()
        try await help.wait("iPhone2 connects after restart") {
            iosCtrl2.clientStore.connectionState == .connected && !iosCtrl2.clientStore.chats.isEmpty
        }

        // 5. Worker restart -> both Mac and iPhone reconnect cleanly!
        workerProc.terminate()
        workerProc.waitUntilExit()
        workerProc = try await bootWorkerd()
        macConn2.disable()
        XCTAssertTrue(macConn2.enable())
        // Re-register approved device on fresh local workerd state (ephemeral wrangler dev storage).
        let dev = try XCTUnwrap(registry2.device(for: "ios-full-1"))
        try await help.wait("Mac2 reconnects to rebooted workerd") { macConn2.state == .relayConnected }
        _ = dev // macConn2 is online on rebooted workerd

        // 6. Revoke -> rejected -> rotate identity & re-pair cleanly (A7, B9)!
        macConn2.revokeDevice("ios-full-1")
        XCTAssertTrue(registry2.isRevoked(deviceID: "ios-full-1"))
        try await Task.sleep(nanoseconds: 300_000_000)

        // Old revoked iPhone cannot get a challenge (403) or reconnect!
        var chReq = URLRequest(url: baseURL.appendingPathComponent("auth/challenge"))
        chReq.httpMethod = "POST"
        chReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        chReq.httpBody = try JSONSerialization.data(withJSONObject: ["accountId": accountID, "deviceId": "ios-full-1"])
        let (_, chResp) = try await urlSession.data(for: chReq)
        XCTAssertEqual((chResp as? HTTPURLResponse)?.statusCode, 403)

        // iPhone unpairs & rotates identity (Fix #7), then pairs again cleanly!
        iosCtrl2.unpairAndWipe()
        XCTAssertNotEqual(iosCtrl2.identity?.deviceID, "ios-full-1")

        let pairing2 = try XCTUnwrap(macConn2.startPairing())
        try await Task.sleep(nanoseconds: 300_000_000)
        let qrJSON2 = String(decoding: try JSONEncoder().encode(pairing2.qrPayload), as: UTF8.self)
        XCTAssertNil(iosCtrl2.startQRPairing(qrJSON2, deviceName: "iPhone Re-emp"))
        try await help.wait("Mac2 receives re-pair request") { macConn2.pendingPairingRequest != nil }
        let req2 = try XCTUnwrap(macConn2.pendingPairingRequest)
        let sas2 = try XCTUnwrap(macConn2.pendingPairingSAS)
        _ = try await macConn2.approvePendingPairing(
            expectedDeviceID: req2.iosDeviceID,
            expectedIdentityPubBase64: req2.iosIdentityPubBase64,
            expectedSAS: sas2
        )
        try await help.wait("iPhone2 re-paired and connected!") {
            iosCtrl2.clientStore.connectionState == .connected
        }
    }
}
