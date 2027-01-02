import DarkMatterRemoteCore
import Foundation
import XCTest
@testable import DarkMatter

/// Lost events, restarts and presence: the iPhone must always end up showing what the Mac shows.
final class RemoteRecoveryTests: XCTestCase {
    private typealias Reply = ScriptedEngine.Reply
    private let help = PauseTests()

    /// A finished chat whose last message the test can grow by hand.
    @MainActor
    private func finishedChat(_ engine: ScriptedEngine) async throws -> (AgentStore, String) {
        let ws = try help.folder()
        let store = help.store(engine, workspace: ws, mode: .ask)
        let id = store.startInBackground("x", workspace: ws, mode: .ask)
        try await help.wait("chat ends") { !store.coordinator.isRunning(id) }
        return (store, id)
    }

    @MainActor
    private func append(_ text: String, to id: String, in store: AgentStore) {
        store.coordinator.updateSession(id) { state in
            state.messages[state.messages.count - 1].text += text
        }
    }

    // MARK: - Sequence gaps

    @MainActor
    func testLostEventIsRecoveredBySync() async throws {
        let engine = try ScriptedEngine([Reply(text: "Hola.")])
        defer { withExtendedLifetime(engine) {} }
        let (store, id) = try await finishedChat(engine)
        let router = RemoteRouter(store: store)
        router.connectedDeviceIDsProvider = { ["ios"] }
        let client = RemoteClientStore()
        var lose = false
        var syncs = 0
        router.onEmit = { _, event in if !lose { client.apply(event) } }
        client.onNeedsResync = {
            syncs += 1
            _ = router.handle(client.makeReconnectSyncCommand(), fromDeviceID: "ios")
        }
        router.startLiveBridge()
        defer { router.stopLiveBridge() }
        _ = router.handle(RemoteClientCommand(type: .getChatState, requestID: "a", chatID: id), fromDeviceID: "ios")

        lose = true
        append(" Uno.", to: id, in: store); router.flushPendingDeltas()
        append(" Dos.", to: id, in: store); router.flushPendingDeltas()
        lose = false
        append(" Tres.", to: id, in: store); router.flushPendingDeltas()

        XCTAssertEqual(client.snapshotsByChat[id]?.messages.last?.text, "Hola. Uno. Dos. Tres.")
        XCTAssertEqual(client.lastSequence, router.currentSequence(for: "ios"))
        XCTAssertEqual(syncs, 1)
    }

    @MainActor
    func testLostEventsOlderThanTheBufferForceFullSync() async throws {
        let engine = try ScriptedEngine([Reply(text: "Hola.")])
        defer { withExtendedLifetime(engine) {} }
        let (store, id) = try await finishedChat(engine)
        let router = RemoteRouter(store: store, maxBufferedEvents: 3)
        router.connectedDeviceIDsProvider = { ["ios"] }
        let client = RemoteClientStore()
        var lose = false
        router.onEmit = { _, event in if !lose { client.apply(event) } }
        client.onNeedsResync = { _ = router.handle(client.makeReconnectSyncCommand(), fromDeviceID: "ios") }
        router.startLiveBridge()
        defer { router.stopLiveBridge() }
        _ = router.handle(RemoteClientCommand(type: .getChatState, requestID: "a", chatID: id), fromDeviceID: "ios")

        lose = true
        for n in 0..<10 { append(" \(n)", to: id, in: store); router.flushPendingDeltas() }
        lose = false
        append(" fin", to: id, in: store); router.flushPendingDeltas()

        XCTAssertEqual(client.snapshotsByChat[id]?.messages.last?.text, "Hola. 0 1 2 3 4 5 6 7 8 9 fin")
        XCTAssertEqual(client.lastSequence, router.currentSequence(for: "ios"))
    }

    // MARK: - Snapshots while text is arriving

    @MainActor
    func testSnapshotForOneIPhoneDoesNotBreakTheOther() async throws {
        let engine = try ScriptedEngine([Reply(text: "Hola.")])
        defer { withExtendedLifetime(engine) {} }
        let (store, id) = try await finishedChat(engine)
        let router = RemoteRouter(store: store)
        router.connectedDeviceIDsProvider = { ["ios-A", "ios-B"] }
        let clients = ["ios-A": RemoteClientStore(), "ios-B": RemoteClientStore()]
        router.onEmit = { target, event in if let target { clients[target]?.apply(event) } }
        router.startLiveBridge()
        defer { router.stopLiveBridge() }
        for device in clients.keys {
            _ = router.handle(RemoteClientCommand(type: .getChatState, requestID: "a", chatID: id), fromDeviceID: device)
        }
        var refreshes = 0
        clients["ios-B"]?.onNeedsChatRefresh = { _ in refreshes += 1 }

        // Text that is still waiting to be sent when A asks for the chat again.
        store.coordinator.updateSession(id) { $0.messages[$0.messages.count - 1].isStreaming = true }
        append(" Uno.", to: id, in: store)
        _ = router.handle(RemoteClientCommand(type: .getChatState, requestID: "b", chatID: id), fromDeviceID: "ios-A")
        append(" Dos.", to: id, in: store)
        router.flushPendingDeltas()

        XCTAssertEqual(refreshes, 0)
        for client in clients.values {
            XCTAssertEqual(client.snapshotsByChat[id]?.messages.last?.text, "Hola. Uno. Dos.")
        }
    }

    @MainActor
    func testCutMessageThatKeepsGrowingDoesNotAskForTheChatAgain() {
        let client = RemoteClientStore()
        var refreshes = 0
        client.onNeedsChatRefresh = { _ in refreshes += 1 }
        let cut = RemoteMessageSnapshot(id: "m", role: "assistant", text: "abc", isStreaming: true, truncated: true, totalCharacters: 40_000)
        client.apply(RemoteMacEvent(type: .chatState, sequence: 1, chatID: "c", state: RemoteChatSnapshot(
            id: "c", title: "t", isRunning: true, isQueued: false, isPaused: false, statusText: "", pendingApproval: nil, messages: [cut]
        )))
        for n in 0..<20 {
            client.apply(RemoteMacEvent(type: .textDelta, sequence: UInt64(n + 2), chatID: "c", messageID: "m", messageRole: "assistant", delta: "x", offsetUTF8: 40_000 + n, isStreaming: true))
        }
        XCTAssertEqual(refreshes, 0)
        XCTAssertEqual(client.snapshotsByChat["c"]?.messages.last?.text, "abc")
    }

    @MainActor
    func testNewLiveMessageKeepsTheOlderMessagesIndexRight() {
        let client = RemoteClientStore()
        let last = RemoteMessageSnapshot(id: "m99", role: "user", text: "q", isStreaming: false, truncated: false, totalCharacters: 1)
        client.apply(RemoteMacEvent(type: .chatState, sequence: 1, chatID: "c", state: RemoteChatSnapshot(
            id: "c", title: "t", isRunning: true, isQueued: false, isPaused: false, statusText: "", pendingApproval: nil,
            messages: [last], hasOlderMessages: true, totalMessageCount: 100
        )))
        client.apply(RemoteMacEvent(type: .textDelta, sequence: 2, chatID: "c", messageID: "m100", messageRole: "assistant", delta: "r", offsetUTF8: 0, isStreaming: false))
        let snap = client.snapshotsByChat["c"]
        XCTAssertEqual((snap?.totalMessageCount ?? 0) - (snap?.messages.count ?? 0), 99)
        XCTAssertEqual(snap?.isRunning, true, "one finished message does not end the work")
    }

    @MainActor
    func testChatListClearsAnApprovalAnsweredWhileTheIPhoneWasAway() {
        let client = RemoteClientStore()
        client.apply(RemoteMacEvent(type: .approvalPart, sequence: 1, chatID: "c", approvalPart: RemoteApprovalInfo(
            approvalID: "a", toolName: "run", displayTitle: "run", argumentsJSON: "{}")))
        XCTAssertEqual(client.chatsWithPendingApproval, ["c"])
        client.apply(RemoteMacEvent(type: .chatList, sequence: 2, chats: [
            RemoteChatSummary(id: "c", title: "t", updatedAt: Date(), isRunning: false, isPaused: false, hasPendingApproval: false)
        ]))
        XCTAssertEqual(client.chatsWithPendingApproval, [])
    }

    @MainActor
    func testChatStartedOnTheMacShowsAsWorking() async throws {
        let ws = try help.folder()
        let engine = try ScriptedEngine([Reply(text: "Hola.")])
        defer { withExtendedLifetime(engine) {} }
        let store = help.store(engine, workspace: ws, mode: .ask)
        let router = RemoteRouter(store: store)
        router.connectedDeviceIDsProvider = { ["ios"] }
        var sawRunning = false
        router.onEmit = { _, event in if event.chatSummary?.isRunning == true { sawRunning = true } }
        router.startLiveBridge()
        defer { router.stopLiveBridge() }
        let id = store.startInBackground("x", workspace: ws, mode: .ask)
        try await help.wait("running is announced") { sawRunning }
        try await help.wait("chat ends") { !store.coordinator.isRunning(id) }
    }

    // MARK: - Retry

    @MainActor
    func testRetryWorksOnceTheMacIsBackInLocalMode() async throws {
        let engine = try ScriptedEngine([Reply(text: "Hola."), Reply(text: "Segunda.")])
        defer { withExtendedLifetime(engine) {} }
        let (store, id) = try await finishedChat(engine)
        let router = RemoteRouter(store: store)
        let client = RemoteClientStore()
        router.onEmit = { _, event in client.apply(event) }
        let key = ChatProviderMode.defaultsKey
        defer { UserDefaults.standard.set(ChatProviderMode.local.rawValue, forKey: key) }

        UserDefaults.standard.set(ChatProviderMode.hybrid.rawValue, forKey: key)
        _ = router.handle(client.prepareSendMessage(chatID: id, text: "otra"), fromDeviceID: "ios")
        let rejected = try XCTUnwrap(client.unconfirmedMessages.first)
        XCTAssertEqual(rejected.status, .unavailable)

        UserDefaults.standard.set(ChatProviderMode.local.rawValue, forKey: key)
        let retry = try XCTUnwrap(client.retryCommand(requestID: rejected.id))
        _ = router.handle(retry, fromDeviceID: "ios")
        XCTAssertTrue(client.unconfirmedMessages.isEmpty)
        try await help.wait("answer") { !store.coordinator.isRunning(id) }
        XCTAssertEqual(store.coordinator.session(for: id)?.messages.filter { $0.text == "otra" }.count, 1)
    }

    @MainActor
    func testRetryWithoutAnAnswerKeepsTheSameRequest() {
        let client = RemoteClientStore()
        let sent = client.prepareSendMessage(chatID: "c", text: "hola")
        client.markUnconfirmedFailed(requestID: sent.requestID, reason: "x")
        XCTAssertEqual(client.retryCommand(requestID: sent.requestID)?.requestID, sent.requestID, "the Mac may have run it already")
    }

    // MARK: - Real workerd: the iPhone opens first, and the server loses its data

    @MainActor
    func testIPhoneOpenedFirstConnectsWhenTheMacArrivesAndSurvivesDeletedServerData() async throws {
        let node = "/opt/homebrew/bin/node"
        let workerDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("remote/worker")
        let wrangler = workerDir.appendingPathComponent("node_modules/wrangler/bin/wrangler.js")
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: node) && FileManager.default.fileExists(atPath: wrangler.path),
                          "needs node and remote/worker/node_modules")

        let ws = try help.folder()
        let mac = DeviceIdentity(deviceID: "mac-recovery")
        let ios = DeviceIdentity(deviceID: "ios-recovery")
        let account = DeviceIdentity.accountID(fromMacPublicKey: mac.publicKeyData)
        let port = 19_990 + Int.random(in: 0..<300)
        let base = URL(string: "http://127.0.0.1:\(port)")!
        let server = Process()
        server.currentDirectoryURL = workerDir
        server.executableURL = URL(fileURLWithPath: node)
        server.arguments = [wrangler.path, "dev", "--local", "--ip", "127.0.0.1", "--port", "\(port)",
                            "--persist-to", ws.appendingPathComponent("wrangler").path,
                            "--var", "ALLOWED_ACCOUNTS:\(account)", "--log-level", "error"]
        server.environment = ProcessInfo.processInfo.environment.merging(["WRANGLER_SEND_METRICS": "false"]) { $1 }
        try server.run()
        defer { server.terminate() }
        var ready = false
        for _ in 0..<80 where !ready {
            ready = ((try? await URLSession.shared.data(from: base.appendingPathComponent("health")))?.1 as? HTTPURLResponse)?.statusCode == 200
            if !ready { try await Task.sleep(nanoseconds: 250_000_000) }
        }
        XCTAssertTrue(ready)

        let engine = try ScriptedEngine([])
        let store = help.store(engine, workspace: ws, mode: .ask)
        // Approved on the Mac, but the server never heard of it (it was unreachable at that moment).
        let registry = PairedDeviceRegistry()
        try registry.approve(PairedDevice(id: ios.deviceID, name: "iPhone", identityPublicKeyBase64: ios.publicKeyBase64, pairedAt: Date()))
        let conn = RemoteConnection(router: RemoteRouter(store: store), registry: registry, macIdentity: mac)
        conn.configure(relayBaseURL: base, macIdentity: mac)
        XCTAssertTrue(conn.enable())
        defer { conn.disable() }

        let credentials = InMemoryClientCredentialStore(identity: ios)
        try credentials.savePairedMac(PairedMacConfig(
            relayBaseURL: base.absoluteString, accountID: account, macDeviceID: mac.deviceID, macIdentityPubBase64: mac.publicKeyBase64))
        let phone = RemoteClientController(credentialStore: credentials, allowInsecureLocalhost: true)
        defer { phone.disconnectForBackground() }
        phone.ensureConnected()
        try await help.wait("the Mac registers it by itself") { phone.hasHealthyChannel }

        // Wi-Fi to cellular without a moment offline: a new connection right away, not when the ping gives up.
        phone.updateNetworkReachability(isOnline: true, interface: "en0")
        XCTAssertTrue(phone.hasHealthyChannel, "the first report is not a change")
        phone.updateNetworkReachability(isOnline: true, interface: "pdp_ip0")
        XCTAssertFalse(phone.hasHealthyChannel)
        try await help.wait("iPhone back on cellular") { phone.hasHealthyChannel && conn.connectedDeviceCount == 1 }

        // The iPhone opens while the Mac is off, and the Mac comes back later.
        phone.disconnectForBackground()
        conn.disable()
        try await Task.sleep(nanoseconds: 500_000_000)
        phone.ensureConnected()
        try await help.wait("iPhone sees the Mac off") { phone.clientStore.connectionState == .macOfflineOrAsleep }
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertTrue(conn.enable())
        try await help.wait("iPhone connects when the Mac arrives") { phone.hasHealthyChannel }

        // The Mac's socket is replaced without a clean goodbye (sleep, change of network).
        XCTAssertTrue(conn.enable())
        try await help.wait("both keep the same channel") { phone.hasHealthyChannel && conn.connectedDeviceCount == 1 }

        // Server data deleted, then remote control on again: the approved iPhone comes back.
        let deleted = await conn.deleteAllWorkerData()
        XCTAssertTrue(deleted)
        XCTAssertTrue(conn.enable())
        try await Task.sleep(nanoseconds: 1_000_000_000)
        phone.forceReconnect()
        try await help.wait("iPhone back after delete") { phone.hasHealthyChannel && conn.connectedDeviceCount == 1 }
    }
}
