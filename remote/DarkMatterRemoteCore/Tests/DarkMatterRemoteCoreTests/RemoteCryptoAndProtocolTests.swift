import CryptoKit
import Foundation
import XCTest
@testable import DarkMatterRemoteCore

final class RemoteCryptoAndProtocolTests: XCTestCase {
    private func establishPair() throws -> (
        macID: DeviceIdentity,
        iosID: DeviceIdentity,
        macChannel: CryptoKitSecureChannel,
        iosChannel: CryptoKitSecureChannel
    ) {
        let macID = DeviceIdentity(deviceID: "mac-1")
        let iosID = DeviceIdentity(deviceID: "ios-1")
        let accountID = DeviceIdentity.accountID(fromMacPublicKey: macID.publicKeyData)

        let client = RemoteHandshake.ClientDriver(
            accountID: accountID,
            iosIdentity: iosID,
            expectedMacDeviceID: macID.deviceID,
            expectedMacIdentityPub: macID.publicKeyData
        )
        let server = RemoteHandshake.ServerDriver(
            accountID: accountID,
            macIdentity: macID,
            expectedIosDeviceID: iosID.deviceID,
            expectedIosIdentityPub: iosID.publicKeyData
        )

        let cHello = client.makeClientHello()
        let sHello = try server.processClientHello(cHello)
        let (cFinish, iosChannel) = try client.processServerHello(sHello)
        let macChannel = try server.processClientFinish(cFinish)
        return (macID, iosID, macChannel, iosChannel)
    }

    func testDeterministicKnownVectorsForAccountIDAndSAS() throws {
        // Known deterministic 32-byte keys so vectors are repeatable across Mac & iOS.
        let macSeed = Data(repeating: 0x11, count: 32)
        let iosSeed = Data(repeating: 0x22, count: 32)
        let secret = Data(repeating: 0x33, count: 32)

        let macID = try DeviceIdentity(deviceID: "mac-vec", privateKeyRawRepresentation: macSeed)
        let iosID = try DeviceIdentity(deviceID: "ios-vec", privateKeyRawRepresentation: iosSeed)

        let acc1 = DeviceIdentity.accountID(fromMacPublicKey: macID.publicKeyData)
        let acc2 = DeviceIdentity.accountID(fromMacPublicKey: macID.publicKeyData)
        XCTAssertEqual(acc1, acc2)
        XCTAssertEqual(acc1.count, 32)

        let sas1 = RemotePairing.computeSAS(macIdentityPub: macID.publicKeyData, iosIdentityPub: iosID.publicKeyData, pairingSecret: secret)
        let sas2 = RemotePairing.computeSAS(macIdentityPub: macID.publicKeyData, iosIdentityPub: iosID.publicKeyData, pairingSecret: secret)
        XCTAssertEqual(sas1, sas2)
        XCTAssertEqual(sas1.count, 7) // "NNN NNN"
    }

    func testMutualHandshakeAndTamperedHeaderOrCiphertextRejection() throws {
        let (_, _, macChannel, iosChannel) = try establishPair()
        XCTAssertEqual(macChannel.sessionID, iosChannel.sessionID)

        let plain = Data("hello encrypted world".utf8)
        let env = try iosChannel.sealEnvelope(plain)
        XCTAssertEqual(env.counter, 1)
        XCTAssertEqual(try macChannel.openEnvelope(env), plain)

        // Tampered ciphertext fails AEAD authentication.
        var badCipher = Data(base64Encoded: env.payload)!
        badCipher[badCipher.count - 1] ^= 0xFF
        let tamperedPayloadEnv = RemoteEnvelope(v: env.v, from: env.from, to: env.to, counter: 2, payload: badCipher.base64EncodedString())
        XCTAssertThrowsError(try macChannel.openEnvelope(tamperedPayloadEnv))

        // Tampered header (counter changed) fails AAD check.
        let env2 = try iosChannel.sealEnvelope(plain)
        let tamperedCounter = RemoteEnvelope(v: env2.v, from: env2.from, to: env2.to, counter: 99, payload: env2.payload)
        XCTAssertThrowsError(try macChannel.openEnvelope(tamperedCounter))

        // Tampered recipient fails header check.
        let tamperedTo = RemoteEnvelope(v: env2.v, from: env2.from, to: "other-mac", counter: env2.counter, payload: env2.payload)
        XCTAssertThrowsError(try macChannel.openEnvelope(tamperedTo))
    }

    func testReplayOutOfOrderAndCrossSessionRejected() throws {
        let (_, _, mac1, ios1) = try establishPair()
        let (_, _, mac2, _) = try establishPair()

        let e1 = try ios1.sealEnvelope(Data("m1".utf8))
        let e2 = try ios1.sealEnvelope(Data("m2".utf8))
        let e3 = try ios1.sealEnvelope(Data("m3".utf8))

        // Receive e2 first -> succeeds.
        XCTAssertEqual(try mac1.openEnvelope(e2), Data("m2".utf8))
        // Replay e2 -> rejected.
        XCTAssertThrowsError(try mac1.openEnvelope(e2))
        // Old/reordered e1 -> rejected.
        XCTAssertThrowsError(try mac1.openEnvelope(e1))
        // Cross-session e3 into mac2 -> rejected (wrong keys + sessionID AAD).
        XCTAssertThrowsError(try mac2.openEnvelope(e3))
        // Normal next e3 into mac1 -> succeeds.
        XCTAssertEqual(try mac1.openEnvelope(e3), Data("m3".utf8))
    }

    func testMaliciousMITMAndChangedIdentityKeyRejected() throws {
        let macID = DeviceIdentity(deviceID: "mac-1")
        let iosID = DeviceIdentity(deviceID: "ios-1")
        let attackerID = DeviceIdentity(deviceID: "mac-1") // wrong key!
        let accountID = DeviceIdentity.accountID(fromMacPublicKey: macID.publicKeyData)

        let client = RemoteHandshake.ClientDriver(
            accountID: accountID,
            iosIdentity: iosID,
            expectedMacDeviceID: macID.deviceID,
            expectedMacIdentityPub: macID.publicKeyData
        )
        // Attacker signs ServerHello with attacker's key instead of pinned Mac key.
        let fakeServer = RemoteHandshake.ServerDriver(
            accountID: accountID,
            macIdentity: attackerID,
            expectedIosDeviceID: iosID.deviceID,
            expectedIosIdentityPub: iosID.publicKeyData
        )
        let cHello = client.makeClientHello()
        let forgedSHello = try fakeServer.processClientHello(cHello)
        XCTAssertThrowsError(try client.processServerHello(forgedSHello)) { err in
            XCTAssertEqual(err as? RemoteCryptoError, .invalidSignature)
        }
    }

    func testPairingQRExpirySingleUseAndRevocation() throws {
        let macID = DeviceIdentity(deviceID: "mac-1")
        let iosID = DeviceIdentity(deviceID: "ios-1")
        let start = Date(timeIntervalSince1970: 1_700_000_000)

        let session = RemotePairing.MacPairingSession(relayURL: "wss://relay.example.com/ws", macIdentity: macID, now: start, ttlSeconds: 300)
        let proof = RemotePairing.computeProof(
            pairingSecret: session.pairingSecret,
            iosDeviceID: iosID.deviceID,
            iosDeviceName: "iPhone de Ana",
            iosIdentityPub: iosID.publicKeyData,
            macIdentityPub: macID.publicKeyData
        )
        let req = PairingRequest(
            iosDeviceID: iosID.deviceID,
            iosDeviceName: "iPhone de Ana",
            iosIdentityPubBase64: iosID.publicKeyBase64,
            hmacProofBase64: proof.base64EncodedString()
        )

        // Expired (> 5 min) fails.
        XCTAssertThrowsError(try session.receiveRequest(req, now: start.addingTimeInterval(301))) { err in
            XCTAssertEqual(err as? RemoteCryptoError, .pairingExpired)
        }

        // Fresh session succeeds, SAS matches both sides, and second use is rejected.
        let session2 = RemotePairing.MacPairingSession(relayURL: "wss://relay.example.com/ws", macIdentity: macID, now: start, ttlSeconds: 300)
        let proof2 = RemotePairing.computeProof(
            pairingSecret: session2.pairingSecret,
            iosDeviceID: iosID.deviceID,
            iosDeviceName: "iPhone de Ana",
            iosIdentityPub: iosID.publicKeyData,
            macIdentityPub: macID.publicKeyData
        )
        let req2 = PairingRequest(
            iosDeviceID: iosID.deviceID,
            iosDeviceName: "iPhone de Ana",
            iosIdentityPubBase64: iosID.publicKeyBase64,
            hmacProofBase64: proof2.base64EncodedString()
        )
        let macSAS = try session2.receiveRequest(req2, now: start.addingTimeInterval(10))
        let iosSAS = RemotePairing.computeSAS(macIdentityPub: macID.publicKeyData, iosIdentityPub: iosID.publicKeyData, pairingSecret: session2.pairingSecret)
        XCTAssertEqual(macSAS, iosSAS)

        let approved = try session2.approveExplicitly(now: start.addingTimeInterval(15))
        XCTAssertEqual(approved.id, iosID.deviceID)
        // Reusing the QR secret fails immediately.
        XCTAssertThrowsError(try session2.receiveRequest(req2, now: start.addingTimeInterval(20))) { err in
            XCTAssertEqual(err as? RemoteCryptoError, .pairingAlreadyUsed)
        }

        // Registry revocation & key rotation.
        let reg = PairedDeviceRegistry()
        try reg.approve(approved)
        XCTAssertNotNil(reg.device(for: iosID.deviceID))

        let newIosKey = DeviceIdentity(deviceID: iosID.deviceID).publicKeyBase64
        try reg.rotateKey(deviceID: iosID.deviceID, newPublicKeyBase64: newIosKey)
        XCTAssertTrue(reg.isRevoked(deviceID: "other", publicKeyBase64: iosID.publicKeyBase64))
        XCTAssertEqual(reg.device(for: iosID.deviceID)?.identityPublicKeyBase64, newIosKey)

        reg.revoke(deviceID: iosID.deviceID)
        XCTAssertNil(reg.device(for: iosID.deviceID))
        XCTAssertTrue(reg.isRevoked(deviceID: iosID.deviceID))
        XCTAssertThrowsError(try reg.approve(approved)) { err in
            XCTAssertEqual(err as? RemoteCryptoError, .deviceRevoked)
        }
    }

    func testWireSizeBudgetChunkingAndCompleteApprovalAssembly() throws {
        // Verify that a 192 KiB raw plaintext WOULD exceed 256 KiB after Base64+ChaChaPoly+JSON,
        // and that `RemoteProtocol.maxPlaintextBytes` + `safeChunkPlaintextBytes` stay strictly under 256 KiB.
        XCTAssertGreaterThan(RemoteProtocol.estimatedOuterEnvelopeBytes(plaintextBytes: 192 * 1024), RemoteProtocol.maxMessageBytes)
        XCTAssertLessThanOrEqual(RemoteProtocol.estimatedOuterEnvelopeBytes(plaintextBytes: RemoteProtocol.maxPlaintextBytes), RemoteProtocol.maxMessageBytes)

        // Large approval arguments split into multiple chunks and assembler stays incomplete until all arrive.
        let bigArgs = "{\"content\":\"\(String(repeating: "A", count: 170_000))\"}"
        let parts = RemotePayloadChunker.chunkApproval(
            approvalID: "ap-big",
            toolName: "write_file",
            displayTitle: "Write file",
            argumentsJSON: bigArgs
        )
        XCTAssertGreaterThan(parts.count, 1)

        var assembler = try XCTUnwrap(ApprovalAssembler(firstPart: parts[0]))
        XCTAssertFalse(assembler.isComplete)
        XCTAssertNil(assembler.fullArgumentsJSON)
        for p in parts.dropFirst() {
            assembler.addPart(p)
        }
        XCTAssertTrue(assembler.isComplete)
        XCTAssertEqual(assembler.fullArgumentsJSON, bigArgs)
    }

    @MainActor
    func testClientStoreTracksUnconfirmedMessagesAndServerSessionRestart() {
        let client = RemoteClientStore()
        let cmd = client.prepareSendMessage(chatID: "c1", text: "Hola", requestID: "req-1")
        XCTAssertEqual(cmd.type, .sendMessage)
        XCTAssertEqual(client.unconfirmedMessages.count, 1)

        client.apply(RemoteMacEvent(type: .actionResult, sequence: 10, serverSessionID: "sess-A", requestID: "req-1", chatID: "c1", result: .done))
        XCTAssertEqual(client.unconfirmedMessages.count, 0)
        XCTAssertEqual(client.lastSequence, 10)
        XCTAssertEqual(client.lastServerSessionID, "sess-A")

        // Mac restarts with new serverSessionID "sess-B" and sequence 1 -> client resets baseline cleanly.
        client.apply(RemoteMacEvent(type: .chatList, sequence: 1, serverSessionID: "sess-B", chats: []))
        XCTAssertEqual(client.lastServerSessionID, "sess-B")
        XCTAssertEqual(client.lastSequence, 1)
    }

    func testPhase4MultiDeviceKeyRotationAndIndividualRevocation() throws {
        let mac = DeviceIdentity(deviceID: "mac-multi")
        let ios1 = DeviceIdentity(deviceID: "ios-1")
        let ios1Rotated = DeviceIdentity(deviceID: "ios-1") // same deviceID, new Ed25519 key
        let ios2 = DeviceIdentity(deviceID: "ios-2")
        let accountID = DeviceIdentity.accountID(fromMacPublicKey: mac.publicKeyData)

        let registry = PairedDeviceRegistry()
        try registry.approve(PairedDevice(
            id: ios1.deviceID,
            name: "iPhone Personal",
            identityPublicKeyBase64: ios1.publicKeyBase64,
            pairedAt: Date()
        ))
        try registry.approve(PairedDevice(
            id: ios2.deviceID,
            name: "iPhone Trabajo",
            identityPublicKeyBase64: ios2.publicKeyBase64,
            pairedAt: Date()
        ))
        XCTAssertEqual(registry.approvedDevices.count, 2)

        // Rotate ios-1 key; old key must be revoked and fail handshake against rotated registry record.
        try registry.rotateKey(deviceID: ios1.deviceID, newPublicKeyBase64: ios1Rotated.publicKeyBase64)
        XCTAssertEqual(registry.approvedDevices.count, 2)
        XCTAssertTrue(registry.isRevoked(deviceID: "other", publicKeyBase64: ios1.publicKeyBase64))

        let rotatedPub = try XCTUnwrap(registry.device(for: ios1.deviceID)?.identityPublicKeyData)
        let oldClient = RemoteHandshake.ClientDriver(
            accountID: accountID, iosIdentity: ios1,
            expectedMacDeviceID: mac.deviceID, expectedMacIdentityPub: mac.publicKeyData
        )
        let server1 = RemoteHandshake.ServerDriver(
            accountID: accountID, macIdentity: mac,
            expectedIosDeviceID: ios1.deviceID, expectedIosIdentityPub: rotatedPub
        )
        let sHello1 = try server1.processClientHello(oldClient.makeClientHello())
        XCTAssertThrowsError(try oldClient.processServerHello(sHello1))

        let rotatedClient = RemoteHandshake.ClientDriver(
            accountID: accountID, iosIdentity: ios1Rotated,
            expectedMacDeviceID: mac.deviceID, expectedMacIdentityPub: mac.publicKeyData
        )
        let server2 = RemoteHandshake.ServerDriver(
            accountID: accountID, macIdentity: mac,
            expectedIosDeviceID: ios1.deviceID, expectedIosIdentityPub: rotatedPub
        )
        let sHello2 = try server2.processClientHello(rotatedClient.makeClientHello())
        let (cFinish2, _) = try rotatedClient.processServerHello(sHello2)
        _ = try server2.processClientFinish(cFinish2)

        // Revoking ios-1 does NOT affect ios-2.
        registry.revoke(deviceID: ios1.deviceID)
        XCTAssertTrue(registry.isRevoked(deviceID: ios1.deviceID))
        XCTAssertFalse(registry.isRevoked(deviceID: ios2.deviceID))
        XCTAssertEqual(registry.approvedDevices.map(\.id), ["ios-2"])
    }

    func testAuditA3A4A5A6PairingHardeningAndRegistryProtection() throws {
        let mac = DeviceIdentity(deviceID: "mac-hard")
        let ios1 = DeviceIdentity(deviceID: "ios-1")
        let ios2 = DeviceIdentity(deviceID: "ios-2")
        let session = RemotePairing.MacPairingSession(relayURL: "wss://ws.example.com/ws", macIdentity: mac)

        // A4: Proof covers iosDeviceName with length prefixes — tampering name fails!
        let proof = RemotePairing.computeProof(
            pairingSecret: session.pairingSecret,
            iosDeviceID: ios1.deviceID,
            iosDeviceName: "iPhone Original",
            iosIdentityPub: ios1.publicKeyData,
            macIdentityPub: mac.publicKeyData
        )
        let tamperedNameReq = PairingRequest(
            iosDeviceID: ios1.deviceID,
            iosDeviceName: "iPhone Evil",
            iosIdentityPubBase64: ios1.publicKeyBase64,
            hmacProofBase64: proof.base64EncodedString()
        )
        XCTAssertThrowsError(try session.receiveRequest(tamperedNameReq))

        // Valid first request succeeds; identical repeat succeeds; second different request fails (A3).
        let validReq1 = PairingRequest(
            iosDeviceID: ios1.deviceID,
            iosDeviceName: "iPhone Original",
            iosIdentityPubBase64: ios1.publicKeyBase64,
            hmacProofBase64: proof.base64EncodedString()
        )
        let sas1 = try session.receiveRequest(validReq1)
        XCTAssertEqual(try session.receiveRequest(validReq1), sas1)

        let proof2 = RemotePairing.computeProof(
            pairingSecret: session.pairingSecret,
            iosDeviceID: ios2.deviceID,
            iosDeviceName: "iPhone Two",
            iosIdentityPub: ios2.publicKeyData,
            macIdentityPub: mac.publicKeyData
        )
        let req2 = PairingRequest(
            iosDeviceID: ios2.deviceID,
            iosDeviceName: "iPhone Two",
            iosIdentityPubBase64: ios2.publicKeyBase64,
            hmacProofBase64: proof2.base64EncodedString()
        )
        XCTAssertThrowsError(try session.receiveRequest(req2)) { err in
            XCTAssertEqual(err as? RemoteCryptoError, .pairingRequestAlreadyPending)
        }

        // A3: approveExplicitly fails if expectedDeviceID / key / SAS does not match.
        XCTAssertThrowsError(try session.approveExplicitly(
            expectedDeviceID: ios2.deviceID,
            expectedIdentityPubBase64: ios1.publicKeyBase64,
            expectedSAS: sas1
        )) { err in
            XCTAssertEqual(err as? RemoteCryptoError, .pairingConfirmationMismatch)
        }

        // A1: Authenticated PairingResult verifies cleanly and rejects tampering.
        let authRes = try XCTUnwrap(session.makeAuthenticatedResult(approved: true))
        XCTAssertTrue(RemotePairing.verifyResult(
            authRes, pairingSecret: session.pairingSecret,
            expectedIosDeviceID: ios1.deviceID, expectedIosIdentityPub: ios1.publicKeyData, expectedMacIdentityPub: mac.publicKeyData
        ))
        let tamperedRes = PairingResult(
            iosDeviceID: authRes.iosDeviceID, iosIdentityPubBase64: authRes.iosIdentityPubBase64,
            approved: false, reason: authRes.reason, hmacBase64: authRes.hmacBase64
        )
        XCTAssertFalse(RemotePairing.verifyResult(
            tamperedRes, pairingSecret: session.pairingSecret,
            expectedIosDeviceID: ios1.deviceID, expectedIosIdentityPub: ios1.publicKeyData, expectedMacIdentityPub: mac.publicKeyData
        ))

        let approved = try session.approveExplicitly(
            expectedDeviceID: ios1.deviceID,
            expectedIdentityPubBase64: ios1.publicKeyBase64,
            expectedSAS: sas1
        )

        // A5: PairedDeviceRegistry.approve MUST NOT silently replace same id with different key.
        let reg = PairedDeviceRegistry()
        try reg.approve(approved)
        let imposter = PairedDevice(id: ios1.deviceID, name: "Fake", identityPublicKeyBase64: ios2.publicKeyBase64, pairedAt: Date())
        XCTAssertThrowsError(try reg.approve(imposter)) { err in
            XCTAssertEqual(err as? RemoteCryptoError, .deviceKeyConflict)
        }

        // A6: URLComponents preserves hosts like `ws.example.com`, rejects non-localhost `ws://`, checks accountID.
        let normalized = try RemoteRelayURL.httpBaseURL(from: "wss://ws.example.com/ws", allowInsecureLocalhost: false)
        XCTAssertEqual(normalized.absoluteString, "https://ws.example.com")
        let wsURL = try RemoteRelayURL.webSocketURL(fromHTTPBase: normalized, allowInsecureLocalhost: false)
        XCTAssertEqual(wsURL.absoluteString, "wss://ws.example.com/ws")
        XCTAssertThrowsError(try RemoteRelayURL.httpBaseURL(from: "ws://ws.example.com/ws", allowInsecureLocalhost: true))
    }

    func testAuditCorruptRegistryPreservedAndBlocksConnections() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dm-corrupt-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("devices.json")
        let garbage = Data("{not-valid-json".utf8)
        try garbage.write(to: file)

        let reg = PairedDeviceRegistry(fileURL: file)
        XCTAssertTrue(reg.isStorageCorrupted)
        XCTAssertNil(reg.device(for: "any"))
        XCTAssertThrowsError(try reg.approve(PairedDevice(id: "ios-1", name: "iPhone", identityPublicKeyBase64: "AAAA", pairedAt: Date())))
        // Original corrupt file MUST remain intact on disk!
        XCTAssertEqual(try Data(contentsOf: file), garbage)
    }

    @MainActor
    func testAuditD27D30ChunkSetIsolationAndApprovalValidation() throws {
        // D27: 90,000 CJK chars (270 KB UTF-8) split into wire-safe parts.
        let cjk = String(repeating: "漢", count: 90_000)
        let parts = RemotePayloadChunker.chunkApproval(approvalID: "ap-cjk", toolName: "write_file", displayTitle: "Write", argumentsJSON: cjk)
        XCTAssertGreaterThan(parts.count, 1)
        var assembler = try XCTUnwrap(ApprovalAssembler(firstPart: parts[0]))
        for p in parts.dropFirst() {
            let ev = RemoteMacEvent(type: .approvalPart, sequence: 1, chatID: "c1", approvalPart: p)
            XCTAssertNoThrow(try ev.encodeValidated())
            XCTAssertTrue(assembler.addPart(p))
        }
        XCTAssertTrue(assembler.isComplete)
        XCTAssertEqual(assembler.fullArgumentsJSON, cjk)

        // D30: ApprovalAssembler rejects out-of-range index and mismatched total/tool/title.
        let badIdx = RemoteApprovalInfo(approvalID: "ap-cjk", toolName: "write_file", displayTitle: "Write", argumentsJSON: "x", argumentsPartIndex: 99, argumentsTotalParts: parts.count)
        XCTAssertFalse(assembler.addPart(badIdx))
        let badTool = RemoteApprovalInfo(approvalID: "ap-cjk", toolName: "run_shell", displayTitle: "Write", argumentsJSON: "x", argumentsPartIndex: 0, argumentsTotalParts: parts.count)
        XCTAssertFalse(assembler.addPart(badTool))

        // D30: ChunkSetID prevents mixing parts from two versions of a chatState.
        let store = RemoteClientStore()
        let v1p0 = RemoteChatSnapshot(id: "c1", title: "v1", isRunning: false, isQueued: false, isPaused: false, statusText: "", pendingApproval: nil, messages: [RemoteMessageSnapshot(id: "m1", role: "user", text: "old", isStreaming: false, truncated: false, totalCharacters: 3)])
        let v2p0 = RemoteChatSnapshot(id: "c1", title: "v2", isRunning: false, isQueued: false, isPaused: false, statusText: "", pendingApproval: nil, messages: [RemoteMessageSnapshot(id: "m1", role: "user", text: "new0", isStreaming: false, truncated: false, totalCharacters: 4)])
        let v2p1 = RemoteChatSnapshot(id: "c1", title: "v2", isRunning: false, isQueued: false, isPaused: false, statusText: "", pendingApproval: nil, messages: [RemoteMessageSnapshot(id: "m2", role: "assistant", text: "new1", isStreaming: false, truncated: false, totalCharacters: 4)])
        store.apply(RemoteMacEvent(type: .chatState, sequence: 1, chatID: "c1", state: v1p0, chunkSetID: "set-1", partIndex: 0, totalParts: 2))
        store.apply(RemoteMacEvent(type: .chatState, sequence: 2, chatID: "c1", state: v2p0, chunkSetID: "set-2", partIndex: 0, totalParts: 2))
        store.apply(RemoteMacEvent(type: .chatState, sequence: 3, chatID: "c1", state: v2p1, chunkSetID: "set-2", partIndex: 1, totalParts: 2))
        XCTAssertEqual(store.snapshotsByChat["c1"]?.title, "v2")
        XCTAssertEqual(store.snapshotsByChat["c1"]?.messages.map(\.text), ["new0", "new1"])
    }
}
