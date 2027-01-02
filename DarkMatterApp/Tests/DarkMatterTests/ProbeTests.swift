import DarkMatterRemoteCore
import Foundation
import XCTest
@testable import DarkMatter

/// Converted from `docs/auditoria-final/ProbeTests.swift.txt`, preserving all 5 tests and assertions.
final class ProbeTests: XCTestCase {
    private typealias Reply = ScriptedEngine.Reply
    private let help = PauseTests()

    @MainActor func test1TextoDuplicado() async throws {
        let ws = try help.folder()
        let engine = try ScriptedEngine([Reply(text: "Hola.")]); defer { withExtendedLifetime(engine) {} }; let store = help.store(engine, workspace: ws, mode: .ask)
        let id = store.startInBackground("x", workspace: ws, mode: .ask)
        try await help.wait("done") { !store.coordinator.isRunning(id) }
        let router = RemoteRouter(store: store)
        let client = RemoteClientStore()
        router.onEmit = { _, e in client.apply(e) }
        router.startLiveBridge()
        _ = router.handle(RemoteClientCommand(type: .getChatState, requestID: "a", chatID: id), fromDeviceID: "ios")
        let real = store.coordinator.session(for: id)?.messages.last?.text
        router.pollLiveChanges(); router.flushPendingDeltas()
        XCTAssertEqual(client.snapshotsByChat[id]?.messages.last?.text, real)
        router.stopLiveBridge()
    }

    @MainActor func test2PermisoConMuchosEscapes() async throws {
        let ws = try help.folder()
        let big = String(repeating: "漢", count: 90_000)
        let engine = try ScriptedEngine([Reply(text: "E", calls: [("write_file", ["path": "b.txt", "content": big])])]); defer { withExtendedLifetime(engine) {} }; let store = help.store(engine, workspace: ws, mode: .ask)
        let id = store.startInBackground("x", workspace: ws, mode: .ask)
        try await help.wait("approval") { store.coordinator.session(for: id)?.pendingApproval != nil }
        let router = RemoteRouter(store: store)
        let client = RemoteClientStore()
        router.onEmit = { _, e in client.apply(e) }
        _ = router.handle(RemoteClientCommand(type: .getChatState, requestID: "a", chatID: id), fromDeviceID: "ios")
        XCTAssertTrue(client.canApprove(chatID: id), client.lastErrorMessage ?? "sin error")
        store.stopGeneration(for: id)
    }

    @MainActor func test3BorrarSinServidorApaga() async throws {
        let ws = try help.folder()
        let store = help.store(try ScriptedEngine([]), workspace: ws, mode: .ask)
        let mac = DeviceIdentity(deviceID: "mac")
        let c = RemoteConnection(router: RemoteRouter(store: store), registry: PairedDeviceRegistry(), macIdentity: mac)
        c.configure(relayBaseURL: URL(string: "http://127.0.0.1:1")!, macIdentity: mac)
        c.enable()
        let ok = await c.deleteAllWorkerData()
        XCTAssertFalse(ok)
        XCTAssertFalse(c.isEnabled, "la UI dice que quedó apagado")
        c.disable()
    }

    @MainActor func test4SegundaSolicitudNoReemplaza() throws {
        let mac = DeviceIdentity(deviceID: "mac")
        let p = RemotePairing.MacPairingSession(relayURL: "wss://x/ws", macIdentity: mac)
        func req(_ d: DeviceIdentity) -> PairingRequest {
            PairingRequest(
                iosDeviceID: d.deviceID,
                iosDeviceName: d.deviceID,
                iosIdentityPubBase64: d.publicKeyBase64,
                hmacProofBase64: RemotePairing.computeProof(
                    pairingSecret: p.pairingSecret,
                    iosDeviceID: d.deviceID,
                    iosDeviceName: d.deviceID,
                    iosIdentityPub: d.publicKeyData,
                    macIdentityPub: mac.publicKeyData
                ).base64EncodedString()
            )
        }
        _ = try p.receiveRequest(req(DeviceIdentity(deviceID: "ios-mio")))
        _ = try? p.receiveRequest(req(DeviceIdentity(deviceID: "ios-otro")))
        let d = try? p.approveExplicitly()
        XCTAssertNotEqual(d?.id, "ios-otro")
        XCTAssertEqual(d?.id, "ios-mio")
    }

    @MainActor func test5SyncNoMezclaDispositivos() throws {
        let ws = try help.folder()
        let store = help.store(try ScriptedEngine([]), workspace: ws, mode: .ask)
        let router = RemoteRouter(store: store)
        _ = router.handle(RemoteClientCommand(type: .listChats, requestID: "de-A"), fromDeviceID: "A")
        let evs = router.handle(RemoteClientCommand(type: .sync, requestID: "s", lastSequence: 0), fromDeviceID: "B")
        XCTAssertFalse(evs.contains { $0.requestID == "de-A" })
    }
}
