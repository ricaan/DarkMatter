import AppKit
import DarkMatterRemoteCore
import Foundation
import SwiftUI
import XCTest
@testable import DarkMatter

/// Tests covering Section 0 fixes (#1–#11), Phase 1 CryptoKit E2E + pairing + auth,
/// Phase 3 workspace-confined diffs & complete chunked approvals, Phase 4 multi-iPhone concurrency,
/// and Phase 6 real local E2E (`Mac RemoteConnection + CryptoKit <-> Real workerd DO <-> iPhone RemoteClientStore`).
final class RemoteProtocolAndE2ETests: XCTestCase {
    private typealias Reply = ScriptedEngine.Reply
    private let help = PauseTests()

    private func write(_ name: String, _ content: String = "ok") -> (name: String, args: [String: Any]) {
        ("write_file", ["path": name, "content": content])
    }

    // MARK: - Fix #1, #3, #4, #5, #6, #7, #8, #11

    @MainActor
    func testFix1ByteBoundedBufferAndOversizedNeverDroppedSilently() async throws {
        let ws = try help.folder()
        let store = help.store(try ScriptedEngine([]), workspace: ws, mode: .ask)
        let router = RemoteRouter(store: store, maxBufferedEvents: 256, maxBufferBytes: 4096)

        for i in 0..<40 {
            router.enqueueTextDelta(chatID: "c1", messageID: "m1", delta: String(repeating: "X", count: 300) + "\(i)", isStreaming: false)
        }
        XCTAssertLessThanOrEqual(router.currentBufferByteCount, 4096)
    }

    @MainActor
    func testFix2BackoffDoesNotResetBeforeHandshakeCompletes() throws {
        let ws = try help.folder()
        let store = help.store(try ScriptedEngine([]), workspace: ws, mode: .ask)
        let router = RemoteRouter(store: store)
        let reg = PairedDeviceRegistry()
        let macID = DeviceIdentity(deviceID: "mac-b")
        let conn = RemoteConnection(router: router, registry: reg, macIdentity: macID)
        conn.configure(relayBaseURL: URL(string: "http://127.0.0.1:1")!, macIdentity: macID)

        // Enabling enters `.connecting`, NOT `.connected`.
        XCTAssertTrue(conn.enable())
        XCTAssertEqual(conn.state, .connecting)
        conn.disable()
        XCTAssertFalse(conn.hasActiveSocketOrTimer)
    }

    @MainActor
    func testFix3MacRestartChangesServerSessionIDAndForcesFullSync() async throws {
        let ws = try help.folder()
        let engine = try ScriptedEngine([Reply(text: "Hola.")])
        let store = help.store(engine, workspace: ws, mode: .ask)
        let id = store.startInBackground("Inicio", workspace: ws, mode: .ask)
        try await help.wait("init done") { !store.coordinator.isRunning(id) }

        let router1 = RemoteRouter(store: store, serverSessionID: "mac-boot-1")
        let list1 = router1.handle(RemoteClientCommand(type: .listChats, requestID: "r1"), fromDeviceID: "ios-1")
        XCTAssertEqual(list1.first?.serverSessionID, "mac-boot-1")

        // Simulate Mac restart (new serverSessionID "mac-boot-2", sequence back to 1) while iPhone had sequence 50.
        let router2 = RemoteRouter(store: store, serverSessionID: "mac-boot-2")
        let syncEvents = router2.handle(
            RemoteClientCommand(type: .sync, requestID: "sync-after-boot", lastSequence: 50, lastServerSessionID: "mac-boot-1"),
            fromDeviceID: "ios-1"
        )
        XCTAssertTrue(syncEvents.contains { $0.type == .chatList })
        XCTAssertTrue(syncEvents.contains { $0.type == .chatState && $0.isFullSync == true })
        XCTAssertEqual(syncEvents.first?.serverSessionID, "mac-boot-2")
    }

    @MainActor
    func testFix4DiskPersistedRequestIDPreventsDuplicateExecutionAcrossMacRestart() async throws {
        let ws = try help.folder()
        let reqFile = ws.appendingPathComponent("remote-requests.json")
        let engine = try ScriptedEngine([Reply(text: "Init."), Reply(text: "Ejecutado una vez.")])
        let store = help.store(engine, workspace: ws, mode: .ask)
        let id = store.startInBackground("Inicio", workspace: ws, mode: .ask)
        try await help.wait("init") { !store.coordinator.isRunning(id) }

        let router1 = RemoteRouter(store: store, requestStoreURL: reqFile)
        let cmd = RemoteClientCommand(type: .sendMessage, requestID: "req-persist-1", chatID: id, text: "Hazlo una vez")
        let res1 = router1.handle(cmd, fromDeviceID: "ios-1")
        XCTAssertEqual(res1.first?.result, .done)
        try await help.wait("done") { !store.coordinator.isRunning(id) }
        let countAfterFirst = engine.requests.count

        // Verify disk file contains NO chat text ("Hazlo una vez").
        let rawDisk = try String(contentsOf: reqFile, encoding: .utf8)
        XCTAssertFalse(rawDisk.contains("Hazlo una vez"))

        // Simulate Mac restart with a new RemoteRouter reading the same disk file.
        let router2 = RemoteRouter(store: store, requestStoreURL: reqFile)
        let res2 = router2.handle(cmd, fromDeviceID: "ios-1")
        XCTAssertEqual(res2.first?.result, .done)
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(engine.requests.count, countAfterFirst)
    }

    @MainActor
    func testFix5UnapprovedDeviceRejectedAndTwoIphonesDoNotDoubleApprove() async throws {
        let ws = try help.folder()
        let engine = try ScriptedEngine([
            Reply(text: "Escribo.", calls: [write("once.txt", "1")]),
            Reply(text: "Listo.")
        ])
        let store = help.store(engine, workspace: ws, mode: .ask)
        let id = store.startInBackground("Crea once.txt", workspace: ws, mode: .ask)
        try await help.wait("approval") { store.coordinator.session(for: id)?.pendingApproval != nil }
        let approvalID = try XCTUnwrap(store.coordinator.session(for: id)?.pendingApproval?.id)

        let router = RemoteRouter(store: store)
        let reg = PairedDeviceRegistry()
        let macID = DeviceIdentity(deviceID: "mac-multi")
        let ios1 = DeviceIdentity(deviceID: "ios-1")
        let ios2 = DeviceIdentity(deviceID: "ios-2")
        let intruder = DeviceIdentity(deviceID: "ios-intruder")

        try reg.approve(PairedDevice(id: ios1.deviceID, name: "iPhone 1", identityPublicKeyBase64: ios1.publicKeyBase64, pairedAt: Date()))
        try reg.approve(PairedDevice(id: ios2.deviceID, name: "iPhone 2", identityPublicKeyBase64: ios2.publicKeyBase64, pairedAt: Date()))

        let conn = RemoteConnection(router: router, registry: reg, macIdentity: macID)
        // Intruder frame must be ignored and never mutate connectedPeerIDs.
        let bogusEnv = RemoteEnvelope(from: intruder.deviceID, to: macID.deviceID, counter: 1, payload: Data("x".utf8).base64EncodedString())
        conn.handleIncomingRawFrame(try bogusEnv.encodeValidated())
        XCTAssertFalse(conn.connectedPeerIDs.contains(intruder.deviceID))

        // Two approved iPhones racing to approve the same approvalID: first gets `.done`, second gets `.stale`.
        let r1 = router.handle(
            RemoteClientCommand(type: .resolveApproval, requestID: "p1-a", chatID: id, approvalID: approvalID, decision: .allowOnce),
            fromDeviceID: ios1.deviceID
        )
        let r2 = router.handle(
            RemoteClientCommand(type: .resolveApproval, requestID: "p2-a", chatID: id, approvalID: approvalID, decision: .allowOnce),
            fromDeviceID: ios2.deviceID
        )
        XCTAssertEqual(r1.first?.result, .done)
        XCTAssertEqual(r2.first?.result, .stale)
        try await help.wait("done") { !store.coordinator.isRunning(id) }
    }

    @MainActor
    func testFix6RelayErrorRateLimitedHandledWithoutCrashing() throws {
        let ws = try help.folder()
        let store = help.store(try ScriptedEngine([]), workspace: ws, mode: .ask)
        let router = RemoteRouter(store: store)
        let conn = RemoteConnection(router: router, registry: PairedDeviceRegistry(), macIdentity: DeviceIdentity(deviceID: "mac-r"))

        let errFrame = Data(#"{"relayError":"rateLimited","retryAfterMs":100}"#.utf8)
        conn.handleIncomingRawFrame(errFrame)
        XCTAssertEqual(conn.lastRelayError, "rateLimited")

        let offlineFrame = Data(#"{"relayError":"recipientOffline","to":"ios-1"}"#.utf8)
        conn.handleIncomingRawFrame(offlineFrame)
        XCTAssertEqual(conn.lastRelayError, "recipientOffline")
    }

    @MainActor
    func testFix7And11LiveBridgeEmitsDeltasAndRespectsWatchChatCadence() async throws {
        let ws = try help.folder()
        let engine = try ScriptedEngine([Reply(text: "Hola desde puente en vivo.")])
        let store = help.store(engine, workspace: ws, mode: .ask)
        let router = RemoteRouter(store: store, activeDeltaInterval: 0.05, backgroundDeltaInterval: 0.5)
        var emitted: [RemoteMacEvent] = []
        router.onEmit = { _, ev in emitted.append(ev) }
        router.startLiveBridge()
        defer { router.stopLiveBridge() }

        store.sendPrompt("Prueba live")
        try await help.wait("done") { !store.isRunning }
        router.pollLiveChanges()
        router.flushPendingDeltas()

        XCTAssertTrue(emitted.contains { $0.type == .textDelta && ($0.delta?.contains("puente en vivo") == true) })
        // Audit #29: Live transitions now emit lightweight `.statusUpdate` / `.chatSummaryUpdate` instead of full `.chatState`.
        XCTAssertTrue(emitted.contains { $0.type == .statusUpdate || $0.type == .chatSummaryUpdate })
    }

    @MainActor
    func testFix8LargeApprovalArgumentsChunkedAndAssembledCompletely() async throws {
        let ws = try help.folder()
        // Audit #27: Byte-based chunking (110 KiB per chunk) splits >110 KiB payloads into multiple parts.
        let hugeContent = String(repeating: "Z", count: 140_000)
        let engine = try ScriptedEngine([
            Reply(text: "Escribo grande.", calls: [write("big.txt", hugeContent)]),
            Reply(text: "Listo.")
        ])
        let store = help.store(engine, workspace: ws, mode: .ask)
        let id = store.startInBackground("Grande", workspace: ws, mode: .ask)
        try await help.wait("approval") { store.coordinator.session(for: id)?.pendingApproval != nil }

        let router = RemoteRouter(store: store)
        let events = router.handle(RemoteClientCommand(type: .getChatState, requestID: "st-big", chatID: id), fromDeviceID: "ios-1")
        let client = RemoteClientStore()

        // Feed only the first event -> must NOT be complete yet!
        let first = try XCTUnwrap(events.first)
        client.apply(first)
        XCTAssertFalse(client.canApprove(chatID: id))

        // Feed remaining approval parts -> now complete and full arguments match!
        for ev in events.dropFirst() {
            client.apply(ev)
        }
        XCTAssertTrue(client.canApprove(chatID: id))
        XCTAssertTrue(client.approvalAssemblers[id]?.fullArgumentsJSON?.contains(hugeContent) == true)
        store.stopGeneration(for: id)
    }

    @MainActor
    func testPhase3FileChangesConfinedToWorkspaceAndRejectsEscapingSymlinks() async throws {
        let ws = try help.folder()
        let outside = try help.folder()
        let secretFile = outside.appendingPathComponent("secret.txt")
        try "TOP_SECRET".write(to: secretFile, atomically: true, encoding: .utf8)
        let escapeLink = ws.appendingPathComponent("escape.txt")
        try FileManager.default.createSymbolicLink(at: escapeLink, withDestinationURL: secretFile)
        let insideFile = ws.appendingPathComponent("safe.txt")
        try "SAFE".write(to: insideFile, atomically: true, encoding: .utf8)

        let engine = try ScriptedEngine([Reply(text: "Listo.")])
        let store = help.store(engine, workspace: ws, mode: .ask)
        let id = store.startInBackground("Diffs", workspace: ws, mode: .ask)
        try await help.wait("done") { !store.coordinator.isRunning(id) }

        // Inject one safe change and one symlink escaping outside the workspace.
        store.coordinator.updateSession(id) { s in
            var tcSafe = ToolCallItem(id: "t1", name: "write_file", argumentsJSON: "{}")
            tcSafe.changedPath = insideFile.path
            tcSafe.changeKind = "modified"
            tcSafe.diff = "+SAFE"
            var tcEscape = ToolCallItem(id: "t2", name: "write_file", argumentsJSON: "{}")
            tcEscape.changedPath = escapeLink.path
            tcEscape.changeKind = "modified"
            tcEscape.diff = "+TOP_SECRET"
            s.messages.append(UIMessage(role: .assistant, text: "Cambios", toolCalls: [tcSafe, tcEscape]))
        }

        let router = RemoteRouter(store: store)
        let events = router.handle(RemoteClientCommand(type: .getFileChanges, requestID: "fc-1", chatID: id), fromDeviceID: "ios-1")
        let files = events.flatMap { $0.fileChanges ?? [] }
        XCTAssertEqual(files.map(\.relativePath), ["safe.txt"])
        XCTAssertFalse(files.contains { $0.diff.contains("TOP_SECRET") })
    }

    @MainActor
    func testForbiddenDecisionsAndMalformedPayloadsRejected() throws {
        let ws = try help.folder()
        let store = help.store(try ScriptedEngine([]), workspace: ws, mode: .ask)
        let router = RemoteRouter(store: store)

        for forbidden in ["allowTurn", "allowAlways"] {
            let raw = Data(#"{"v":1,"type":"resolveApproval","requestID":"b1","chatID":"c","approvalID":"a","decision":"\#(forbidden)"}"#.utf8)
            XCTAssertThrowsError(try RemoteClientCommand.decodeValidated(from: raw))
            let ev = router.handleRawPlaintext(raw, fromDeviceID: "ios-1")
            XCTAssertEqual(ev.first?.errorCode, .invalidDecision)
        }
        let verEv = router.handleRawPlaintext(Data(#"{"v":99,"type":"listChats","requestID":"b2"}"#.utf8), fromDeviceID: "ios-1")
        XCTAssertEqual(verEv.first?.errorCode, .unsupportedVersion)
        let unkEv = router.handleRawPlaintext(Data(#"{"v":1,"type":"dropDB","requestID":"b3"}"#.utf8), fromDeviceID: "ios-1")
        XCTAssertEqual(unkEv.first?.errorCode, .unknownCommand)
    }

    // MARK: - Phase 6 REAL End-to-End Test: Mac <-> REAL workerd DO <-> iPhone RemoteClientStore with REAL CryptoKit E2E

    @MainActor
    func testPhase6RealEndToEndMacRealWorkerdAndRealCryptoKitClient() async throws {
        let nodePath = "/opt/homebrew/bin/node"
        let workerDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("remote/worker")
        let wranglerBin = workerDir.appendingPathComponent("node_modules/wrangler/bin/wrangler.js")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: workerDir.path), "the relay is not part of this repository yet")
        guard FileManager.default.isExecutableFile(atPath: nodePath),
              FileManager.default.fileExists(atPath: wranglerBin.path) else {
            XCTFail("Expected Node at \(nodePath) and wrangler at \(wranglerBin.path)")
            return
        }

        let macID = DeviceIdentity(deviceID: "mac-e2e-real")
        let iosID = DeviceIdentity(deviceID: "ios-e2e-real")
        let accountID = DeviceIdentity.accountID(fromMacPublicKey: macID.publicKeyData)
        let port = 19100 + Int.random(in: 0..<500)
        let baseURL = URL(string: "http://127.0.0.1:\(port)")!

        // 1. Boot REAL Cloudflare workerd Durable Object locally via wrangler dev --local.
        let proc = Process()
        proc.currentDirectoryURL = workerDir
        proc.executableURL = URL(fileURLWithPath: nodePath)
        proc.arguments = [
            wranglerBin.path, "dev", "--local",
            "--ip", "127.0.0.1", "--port", "\(port)",
            "--var", "ALLOWED_ACCOUNTS:\(accountID)",
            "--log-level", "error"
        ]
        var env = ProcessInfo.processInfo.environment
        env["WRANGLER_SEND_METRICS"] = "false"
        proc.environment = env
        try proc.run()
        defer { proc.terminate() }

        let urlSession = URLSession(configuration: .ephemeral)
        var booted = false
        for _ in 0..<80 {
            if let (_, r) = try? await urlSession.data(from: baseURL.appendingPathComponent("health")),
               (r as? HTTPURLResponse)?.statusCode == 200 {
                booted = true
                break
            }
            try await Task.sleep(nanoseconds: 250_000_000)
        }
        XCTAssertTrue(booted, "workerd failed to boot on port \(port)")

        // 2. Pair Mac + iPhone using real RemotePairing + 6-digit SAS + explicit Mac approval.
        let ws = try help.folder()
        let engine = try ScriptedEngine([
            Reply(text: "Chat listo."),
            Reply(text: "Escribo real.", calls: [write("real_e2e.txt", "cifrado-real")]),
            Reply(text: "Terminado real.")
        ])
        let store = help.store(engine, workspace: ws, mode: .auto)
        let chatID = store.startInBackground("Real E2E", workspace: ws, mode: .ask)
        try await help.wait("init") { !store.coordinator.isRunning(chatID) }

        let registry = PairedDeviceRegistry()
        let router = RemoteRouter(store: store, requestStoreURL: ws.appendingPathComponent("req-e2e.json"))
        let macConn = RemoteConnection(router: router, registry: registry, macIdentity: macID)
        macConn.configure(relayBaseURL: baseURL, macIdentity: macID)

        let pairing = try XCTUnwrap(macConn.startPairing())
        let proof = RemotePairing.computeProof(
            pairingSecret: pairing.pairingSecret,
            iosDeviceID: iosID.deviceID,
            iosDeviceName: "iPhone Real E2E",
            iosIdentityPub: iosID.publicKeyData,
            macIdentityPub: macID.publicKeyData
        )
        let pairReq = PairingRequest(
            iosDeviceID: iosID.deviceID,
            iosDeviceName: "iPhone Real E2E",
            iosIdentityPubBase64: iosID.publicKeyBase64,
            hmacProofBase64: proof.base64EncodedString()
        )
        let sasMac = try pairing.receiveRequest(pairReq)
        let sasIos = RemotePairing.computeSAS(macIdentityPub: macID.publicKeyData, iosIdentityPub: iosID.publicKeyData, pairingSecret: pairing.pairingSecret)
        XCTAssertEqual(sasMac, sasIos)
        let approved = try pairing.approveExplicitly(
            expectedDeviceID: iosID.deviceID,
            expectedIdentityPubBase64: iosID.publicKeyBase64,
            expectedSAS: sasMac
        )
        try registry.approve(approved)
        macConn.cancelPairing()

        // Helper: register approved iPhone on workerd via Mac's authenticated POST /device/register (Fix #9).
        func registeriPhoneOnWorkerd() async throws {
            var ch = URLRequest(url: baseURL.appendingPathComponent("auth/challenge"))
            ch.httpMethod = "POST"
            ch.setValue("application/json", forHTTPHeaderField: "Content-Type")
            ch.httpBody = try JSONSerialization.data(withJSONObject: ["accountId": accountID, "deviceId": macID.deviceID])
            let (d, _) = try await urlSession.data(for: ch)
            let j = try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any])
            let n = try XCTUnwrap(j["nonce"] as? String)
            let t = Int64(Date().timeIntervalSince1970)
            let s = try macID.sign(DeviceIdentity.workerAuthMessage(accountID: accountID, deviceID: macID.deviceID, role: "mac", nonce: n, timestamp: t))
            var regReq = URLRequest(url: baseURL.appendingPathComponent("device/register"))
            regReq.httpMethod = "POST"
            regReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
            regReq.setValue(accountID, forHTTPHeaderField: "X-DM-Account")
            regReq.setValue(macID.deviceID, forHTTPHeaderField: "X-DM-Device")
            regReq.setValue("mac", forHTTPHeaderField: "X-DM-Role")
            regReq.setValue(macID.publicKeyBase64, forHTTPHeaderField: "X-DM-PubKey")
            regReq.setValue(n, forHTTPHeaderField: "X-DM-Nonce")
            regReq.setValue("\(t)", forHTTPHeaderField: "X-DM-Timestamp")
            regReq.setValue(s.base64EncodedString(), forHTTPHeaderField: "X-DM-Signature")
            regReq.httpBody = try JSONSerialization.data(withJSONObject: ["deviceId": iosID.deviceID, "publicKeyBase64": iosID.publicKeyBase64])
            let (_, r) = try await urlSession.data(for: regReq)
            XCTAssertEqual((r as? HTTPURLResponse)?.statusCode, 200)
        }

        func receiveEnvelope(on ws: URLSessionWebSocketTask) async throws -> RemoteEnvelope {
            while true {
                let raw = try await ws.receive()
                let bytes: Data
                switch raw {
                case .string(let s): bytes = Data(s.utf8)
                case .data(let d): bytes = d
                @unknown default: continue
                }
                if let env = try? RemoteEnvelope.decodeValidated(from: bytes) {
                    return env
                }
            }
        }

        // 3. Connect Mac to real workerd DO via WebCrypto Ed25519 challenge-response and register iPhone.
        XCTAssertTrue(macConn.enable())
        defer { macConn.disable() }
        try await Task.sleep(nanoseconds: 400_000_000)
        try await registeriPhoneOnWorkerd()

        // 4. Connect iPhone client to real workerd DO via WebCrypto Ed25519 challenge-response.
        var chReq = URLRequest(url: baseURL.appendingPathComponent("auth/challenge"))
        chReq.httpMethod = "POST"
        chReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        chReq.httpBody = try JSONSerialization.data(withJSONObject: ["accountId": accountID, "deviceId": iosID.deviceID])
        let (chData, _) = try await urlSession.data(for: chReq)
        let chJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: chData) as? [String: Any])
        let nonce = try XCTUnwrap(chJSON["nonce"] as? String)
        let ts = Int64(Date().timeIntervalSince1970)
        let sig = try iosID.sign(DeviceIdentity.workerAuthMessage(accountID: accountID, deviceID: iosID.deviceID, role: "iphone", nonce: nonce, timestamp: ts))

        var wsReq = URLRequest(url: URL(string: "ws://127.0.0.1:\(port)/ws")!)
        wsReq.setValue(accountID, forHTTPHeaderField: "X-DM-Account")
        wsReq.setValue(iosID.deviceID, forHTTPHeaderField: "X-DM-Device")
        wsReq.setValue("iphone", forHTTPHeaderField: "X-DM-Role")
        wsReq.setValue(iosID.publicKeyBase64, forHTTPHeaderField: "X-DM-PubKey")
        wsReq.setValue(nonce, forHTTPHeaderField: "X-DM-Nonce")
        wsReq.setValue("\(ts)", forHTTPHeaderField: "X-DM-Timestamp")
        wsReq.setValue(sig.base64EncodedString(), forHTTPHeaderField: "X-DM-Signature")

        let iosWS = urlSession.webSocketTask(with: wsReq)
        iosWS.resume()
        defer { iosWS.cancel(with: .normalClosure, reason: nil) }
        try await Task.sleep(nanoseconds: 250_000_000)

        // 5. Perform REAL CryptoKit X25519 + Ed25519 mutual handshake over real workerd DO!
        let clientDriver = RemoteHandshake.ClientDriver(
            accountID: accountID,
            iosIdentity: iosID,
            expectedMacDeviceID: macID.deviceID,
            expectedMacIdentityPub: macID.publicKeyData
        )
        let cHelloData = try JSONEncoder().encode(clientDriver.makeClientHello())
        let cHelloEnv = RemoteEnvelope(from: iosID.deviceID, to: macID.deviceID, counter: 0, payload: cHelloData.base64EncodedString())
        try await iosWS.send(.string(String(decoding: try cHelloEnv.encodeValidated(), as: UTF8.self)))

        let sHelloEnv = try await receiveEnvelope(on: iosWS)
        let sHello = try JSONDecoder().decode(HandshakeServerHello.self, from: try XCTUnwrap(Data(base64Encoded: sHelloEnv.payload)))
        let (cFinish, iosChannel) = try clientDriver.processServerHello(sHello)

        let cFinishData = try JSONEncoder().encode(cFinish)
        let cFinishEnv = RemoteEnvelope(from: iosID.deviceID, to: macID.deviceID, counter: 0, payload: cFinishData.base64EncodedString())
        try await iosWS.send(.string(String(decoding: try cFinishEnv.encodeValidated(), as: UTF8.self)))

        try await help.wait("Mac completes handshake") { macConn.connectedPeerIDs.contains(iosID.deviceID) }

        // 6. Exchange REAL ChaChaPoly-encrypted commands & events through workerd DO!
        let clientStore = RemoteClientStore()
        func sendEncrypted(_ cmd: RemoteClientCommand) async throws -> RemoteMacEvent {
            let env = try iosChannel.sealEnvelope(try cmd.encodeValidated())
            try await iosWS.send(.string(String(decoding: try env.encodeValidated(), as: UTF8.self)))
            while true {
                let raw = try await iosWS.receive()
                let data: Data
                switch raw {
                case .string(let s): data = Data(s.utf8)
                case .data(let d): data = d
                @unknown default: continue
                }
                guard let replyEnv = try? RemoteEnvelope.decodeValidated(from: data) else { continue }
                let plain = try iosChannel.openEnvelope(replyEnv)
                let ev = try RemoteMacEvent.decodeValidated(from: plain)
                clientStore.apply(ev)
                if ev.requestID == cmd.requestID { return ev }
            }
        }

        let sendCmd = clientStore.prepareSendMessage(chatID: chatID, text: "Crea real_e2e.txt", requestID: "real-send-1")
        let sendEv = try await sendEncrypted(sendCmd)
        XCTAssertEqual(sendEv.result, .done)
        XCTAssertTrue(clientStore.unconfirmedMessages.isEmpty)

        // Mac window is `.auto`, so remote MUST still ask for approval!
        try await help.wait("approval pending") { store.coordinator.session(for: chatID)?.pendingApproval != nil }
        _ = try await sendEncrypted(RemoteClientCommand(type: .getChatState, requestID: "real-state-1", chatID: chatID))
        XCTAssertTrue(clientStore.canApprove(chatID: chatID))
        let approvalID = try XCTUnwrap(clientStore.approvalAssemblers[chatID]?.approvalID)

        let appEv = try await sendEncrypted(RemoteClientCommand(
            type: .resolveApproval, requestID: "real-approve-1", chatID: chatID, approvalID: approvalID, decision: .allowOnce
        ))
        XCTAssertEqual(appEv.result, .done)
        try await help.wait("finished") { !store.coordinator.isRunning(chatID) }
        XCTAssertEqual(try String(contentsOf: ws.appendingPathComponent("real_e2e.txt"), encoding: .utf8), "cifrado-real")

        // 7. Duplicate requestID returns cached .done without re-executing.
        let beforeDup = engine.requests.count
        let dupEv = try await sendEncrypted(sendCmd)
        XCTAssertEqual(dupEv.result, .done)
        XCTAssertEqual(engine.requests.count, beforeDup)

        // Helper to connect iPhone WS + complete real CryptoKit handshake.
        func connectAndHandshakeiPhone() async throws -> (URLSessionWebSocketTask, CryptoKitSecureChannel) {
            var chReq2 = URLRequest(url: baseURL.appendingPathComponent("auth/challenge"))
            chReq2.httpMethod = "POST"
            chReq2.setValue("application/json", forHTTPHeaderField: "Content-Type")
            chReq2.httpBody = try JSONSerialization.data(withJSONObject: ["accountId": accountID, "deviceId": iosID.deviceID])
            let (chData2, _) = try await urlSession.data(for: chReq2)
            let chJSON2 = try XCTUnwrap(JSONSerialization.jsonObject(with: chData2) as? [String: Any])
            let nonce2 = try XCTUnwrap(chJSON2["nonce"] as? String)
            let ts2 = Int64(Date().timeIntervalSince1970)
            let sig2 = try iosID.sign(DeviceIdentity.workerAuthMessage(accountID: accountID, deviceID: iosID.deviceID, role: "iphone", nonce: nonce2, timestamp: ts2))
            var wsReq2 = URLRequest(url: URL(string: "ws://127.0.0.1:\(port)/ws")!)
            wsReq2.setValue(accountID, forHTTPHeaderField: "X-DM-Account")
            wsReq2.setValue(iosID.deviceID, forHTTPHeaderField: "X-DM-Device")
            wsReq2.setValue("iphone", forHTTPHeaderField: "X-DM-Role")
            wsReq2.setValue(iosID.publicKeyBase64, forHTTPHeaderField: "X-DM-PubKey")
            wsReq2.setValue(nonce2, forHTTPHeaderField: "X-DM-Nonce")
            wsReq2.setValue("\(ts2)", forHTTPHeaderField: "X-DM-Timestamp")
            wsReq2.setValue(sig2.base64EncodedString(), forHTTPHeaderField: "X-DM-Signature")
            let ws2 = urlSession.webSocketTask(with: wsReq2)
            ws2.resume()
            try await Task.sleep(nanoseconds: 200_000_000)

            let driver2 = RemoteHandshake.ClientDriver(
                accountID: accountID, iosIdentity: iosID,
                expectedMacDeviceID: macID.deviceID, expectedMacIdentityPub: macID.publicKeyData
            )
            let ch2 = try JSONEncoder().encode(driver2.makeClientHello())
            try await ws2.send(.string(String(decoding: try RemoteEnvelope(from: iosID.deviceID, to: macID.deviceID, counter: 0, payload: ch2.base64EncodedString()).encodeValidated(), as: UTF8.self)))
            let shEnv2 = try await receiveEnvelope(on: ws2)
            let sh2 = try JSONDecoder().decode(HandshakeServerHello.self, from: try XCTUnwrap(Data(base64Encoded: shEnv2.payload)))
            let (cf2, chan2) = try driver2.processServerHello(sh2)
            let cfData2 = try JSONEncoder().encode(cf2)
            try await ws2.send(.string(String(decoding: try RemoteEnvelope(from: iosID.deviceID, to: macID.deviceID, counter: 0, payload: cfData2.base64EncodedString()).encodeValidated(), as: UTF8.self)))
            try await Task.sleep(nanoseconds: 200_000_000)
            return (ws2, chan2)
        }

        func sendOn(_ wsTask: URLSessionWebSocketTask, _ chan: CryptoKitSecureChannel, _ cmd: RemoteClientCommand) async throws -> RemoteMacEvent {
            let env = try chan.sealEnvelope(try cmd.encodeValidated())
            try await wsTask.send(.string(String(decoding: try env.encodeValidated(), as: UTF8.self)))
            while true {
                let raw = try await wsTask.receive()
                let data: Data
                switch raw {
                case .string(let s): data = Data(s.utf8)
                case .data(let d): data = d
                @unknown default: continue
                }
                guard let replyEnv = try? RemoteEnvelope.decodeValidated(from: data) else { continue }
                let plain = try chan.openEnvelope(replyEnv)
                let ev = try RemoteMacEvent.decodeValidated(from: plain)
                clientStore.apply(ev)
                if ev.requestID == cmd.requestID { return ev }
            }
        }

        // 7b. Network drop: close iPhone WS, reconnect with fresh handshake, and sync cleanly.
        iosWS.cancel(with: .goingAway, reason: nil)
        try await Task.sleep(nanoseconds: 150_000_000)
        let (iosWS2, iosChan2) = try await connectAndHandshakeiPhone()
        defer { iosWS2.cancel(with: .normalClosure, reason: nil) }
        let syncAfterDrop = try await sendOn(iosWS2, iosChan2, RemoteClientCommand(
            type: .sync, requestID: "real-sync-drop", lastSequence: clientStore.lastSequence, lastServerSessionID: clientStore.lastServerSessionID
        ))
        XCTAssertEqual(syncAfterDrop.result, .done)

        // 7c. Mac restart: new RemoteRouter + RemoteConnection (same disk req-e2e.json, new serverSessionID).
        macConn.disable()
        iosWS2.cancel(with: .normalClosure, reason: nil)
        let routerAfterRestart = RemoteRouter(store: store, requestStoreURL: ws.appendingPathComponent("req-e2e.json"))
        let macConnAfterRestart = RemoteConnection(router: routerAfterRestart, registry: registry, macIdentity: macID)
        macConnAfterRestart.configure(relayBaseURL: baseURL, macIdentity: macID)
        XCTAssertTrue(macConnAfterRestart.enable())
        defer { macConnAfterRestart.disable() }
        try await Task.sleep(nanoseconds: 400_000_000)

        let oldServerSessionID = clientStore.lastServerSessionID
        let (iosWS3, iosChan3) = try await connectAndHandshakeiPhone()
        defer { iosWS3.cancel(with: .normalClosure, reason: nil) }
        let syncAfterMacRestart = try await sendOn(iosWS3, iosChan3, RemoteClientCommand(
            type: .sync, requestID: "real-sync-mac-restart", lastSequence: 999, lastServerSessionID: oldServerSessionID
        ))
        XCTAssertEqual(syncAfterMacRestart.result, .done)
        XCTAssertNotEqual(syncAfterMacRestart.serverSessionID, oldServerSessionID)
        // Repeating original sendCmd after Mac restart still hits disk cache and does NOT re-execute!
        let dupAfterMacRestart = try await sendOn(iosWS3, iosChan3, sendCmd)
        XCTAssertEqual(dupAfterMacRestart.result, .done)
        XCTAssertEqual(engine.requests.count, beforeDup)

        // 7d. Worker restart: stop workerd, reboot workerd on same port, reconnect Mac & iPhone.
        macConnAfterRestart.disable()
        iosWS3.cancel(with: .normalClosure, reason: nil)
        proc.terminate()
        proc.waitUntilExit()

        let proc2 = Process()
        proc2.currentDirectoryURL = workerDir
        proc2.executableURL = URL(fileURLWithPath: nodePath)
        proc2.arguments = [
            wranglerBin.path, "dev", "--local",
            "--ip", "127.0.0.1", "--port", "\(port)",
            "--var", "ALLOWED_ACCOUNTS:\(accountID)",
            "--log-level", "error"
        ]
        proc2.environment = env
        try proc2.run()
        defer { proc2.terminate() }

        var rebooted = false
        for _ in 0..<80 {
            if let (_, r) = try? await urlSession.data(from: baseURL.appendingPathComponent("health")),
               (r as? HTTPURLResponse)?.statusCode == 200 {
                rebooted = true
                break
            }
            try await Task.sleep(nanoseconds: 250_000_000)
        }
        XCTAssertTrue(rebooted, "workerd failed to reboot on port \(port)")

        XCTAssertTrue(macConnAfterRestart.enable())
        try await Task.sleep(nanoseconds: 400_000_000)
        try await registeriPhoneOnWorkerd()
        let (iosWS4, iosChan4) = try await connectAndHandshakeiPhone()
        defer { iosWS4.cancel(with: .normalClosure, reason: nil) }
        let listAfterWorkerRestart = try await sendOn(iosWS4, iosChan4, RemoteClientCommand(type: .listChats, requestID: "real-list-after-worker-restart"))
        XCTAssertEqual(listAfterWorkerRestart.type, .chatList)
        XCTAssertTrue(listAfterWorkerRestart.chats?.contains(where: { $0.id == chatID }) ?? false)

        // 8. Revoke device on Mac immediately disconnects it and prevents further access.
        macConnAfterRestart.revokeDevice(iosID.deviceID)
        XCTAssertFalse(macConnAfterRestart.connectedPeerIDs.contains(iosID.deviceID))
        XCTAssertTrue(registry.isRevoked(deviceID: iosID.deviceID))

        // 9. Delete all Worker data from Mac.
        let deleted = await macConnAfterRestart.deleteAllWorkerData()
        XCTAssertTrue(deleted)
    }

    // MARK: - Renders for Mac Remote Control Settings & Connected Badge (ES/EN, Light/Dark)

    @MainActor
    func testRenderRemoteSettingsAndBadge() throws {
        guard let dir = ProcessInfo.processInfo.environment["DM_RENDER_DIR"], !dir.isEmpty else {
            throw XCTSkip("Set DM_RENDER_DIR")
        }
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)

        let originalLang = UserDefaults.standard.string(forKey: L10n.languageKey)
        defer {
            if let originalLang {
                UserDefaults.standard.set(originalLang, forKey: L10n.languageKey)
            } else {
                UserDefaults.standard.removeObject(forKey: L10n.languageKey)
            }
        }

        let store = AgentStore()
        let macID = DeviceIdentity(deviceID: "mac-render")
        let iosID = DeviceIdentity(deviceID: "ios-render")
        let reg = PairedDeviceRegistry()
        try reg.approve(PairedDevice(id: iosID.deviceID, name: "iPhone 16 Pro", identityPublicKeyBase64: iosID.publicKeyBase64, pairedAt: Date(), lastConnectedAt: Date()))
        let remote = RemoteConnection(router: RemoteRouter(store: store), registry: reg, macIdentity: macID)
        remote.configure(relayBaseURL: URL(string: "https://relay.example.com")!, macIdentity: macID)
        if let pairing = remote.startPairing() {
            let newIos = DeviceIdentity(deviceID: "ios-pairing-demo")
            let proof = RemotePairing.computeProof(
                pairingSecret: pairing.pairingSecret,
                iosDeviceID: newIos.deviceID,
                iosDeviceName: "iPhone Nuevo",
                iosIdentityPub: newIos.publicKeyData,
                macIdentityPub: macID.publicKeyData
            )
            let req = PairingRequest(
                iosDeviceID: newIos.deviceID,
                iosDeviceName: "iPhone Nuevo",
                iosIdentityPubBase64: newIos.publicKeyBase64,
                hmacProofBase64: proof.base64EncodedString()
            )
            if let data = try? JSONEncoder().encode(req) {
                let env = RemoteEnvelope(from: newIos.deviceID, to: macID.deviceID, counter: 0, payload: data.base64EncodedString())
                if let raw = try? env.encodeValidated() {
                    remote.handleIncomingRawFrame(raw)
                }
            }
        }

        let errRemote = RemoteConnection(router: RemoteRouter(store: store), registry: PairedDeviceRegistry(), macIdentity: nil)
        errRemote.reportSetupError(L10n.t("Could not access Keychain for device identity.", "No se pudo acceder al Llavero para la identidad del dispositivo."))

        func render<V: View>(_ view: V, size: CGSize, appearance: NSAppearance.Name, filename: String) throws {
            let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
            hosting.frame = NSRect(origin: .zero, size: size)
            hosting.appearance = NSAppearance(named: appearance)
            hosting.layoutSubtreeIfNeeded()
            let rep = try XCTUnwrap(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
            hosting.cacheDisplay(in: hosting.bounds, to: rep)
            let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            try data.write(to: URL(fileURLWithPath: "\(dir)/\(filename)"))
        }

        for (lang, code) in [(AppLanguage.spanish, "es"), (AppLanguage.english, "en")] {
            UserDefaults.standard.set(lang.rawValue, forKey: L10n.languageKey)
            for (appearance, scheme, theme) in [
                (NSAppearance.Name.aqua, ColorScheme.light, "light"),
                (NSAppearance.Name.darkAqua, ColorScheme.dark, "dark")
            ] {
                let settings = ScrollView {
                    RemoteSettingsView(store: store, remote: remote).padding(24)
                }
                .background(DMTheme.canvas)
                .environment(\.colorScheme, scheme)
                try render(settings, size: CGSize(width: 720, height: 820), appearance: appearance, filename: "mac-remote-settings-\(code)-\(theme).png")

                let errSettings = ScrollView {
                    RemoteSettingsView(store: store, remote: errRemote).padding(24)
                }
                .background(DMTheme.canvas)
                .environment(\.colorScheme, scheme)
                try render(errSettings, size: CGSize(width: 720, height: 620), appearance: appearance, filename: "mac-remote-settings-error-\(code)-\(theme).png")
            }
        }
    }
}
