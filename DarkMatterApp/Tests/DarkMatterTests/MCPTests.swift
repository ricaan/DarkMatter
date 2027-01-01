import XCTest
import SwiftUI
@testable import DarkMatter

/// Answers Gemini's address inside the test, so nothing reaches the network, and keeps what would have been sent.
private final class FakeGemini: URLProtocol {
    nonisolated(unsafe) static var replies: [String] = []
    nonisolated(unsafe) static var sent: [String] = []

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "generativelanguage.googleapis.com" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        var data = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while case let n = stream.read(&buffer, maxLength: buffer.count), n > 0 { data.append(contentsOf: buffer[..<n]) }
            stream.close()
        }
        Self.sent.append(String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\\/", with: "/"))
        let reply = Self.replies.isEmpty ? nil : Self.replies.removeFirst()
        let body = try! JSONSerialization.data(withJSONObject: ["candidates": [["content": ["parts": [["text": reply ?? ""]]]]]])
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: reply == nil ? 500 : 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
}

final class MCPTests: XCTestCase {
    private typealias Reply = ScriptedEngine.Reply

    /// A small real MCP server: over stdin/stdout, or over HTTP when it gets a port.
    private static let server = #"""
    import json, os, sys
    LOG = os.environ.get("CALLS", "")
    def tool(name, text, ro, props, req):
        return {"name": name, "description": text, "inputSchema": {"type": "object", "properties": props, "required": req}, "annotations": {"readOnlyHint": ro}}
    S = {"type": "string"}
    TOOLS = [tool("list_items", "List the items", True, {}, []),
             tool("create_item", "Create an item" + os.environ.get("CHANGED", ""), False, {"title": S}, ["title"]),
             tool("try_write", "Write a file", False, {"path": S}, ["path"]),
             tool("try_read", "Read a file", True, {"path": S}, ["path"]),
             tool("show_key", "Length of the key", True, {}, [])]
    def call(name, a):
        if name == "list_items": return "one\ntwo", False
        if name == "create_item": return "created " + a["title"], False
        if name == "show_key": return "%d|%s" % (len(os.environ.get("MY_KEY", "")), os.environ.get("LEAK", "none")), False
        try:
            if name == "try_write": open(a["path"], "w").write("x"); return "written", False
            return open(a["path"]).read(), False
        except OSError as e: return str(e), True
    def handle(m):
        if "id" not in m: return None
        method, p = m.get("method"), m.get("params") or {}
        if method == "initialize": r = {"protocolVersion": "2025-06-18", "capabilities": {"tools": {}}, "serverInfo": {"name": "t", "version": "1"}}
        elif method == "tools/list": r = {"tools": TOOLS}
        elif method == "tools/call":
            text, bad = call(p["name"], p.get("arguments") or {})
            r = {"content": [{"type": "text", "text": text}], "isError": bad}
        elif method == "ping": r = {}
        else: return {"jsonrpc": "2.0", "id": m["id"], "error": {"code": -32601, "message": "no"}}
        return {"jsonrpc": "2.0", "id": m["id"], "result": r}
    if len(sys.argv) > 1:
        from http.server import BaseHTTPRequestHandler, HTTPServer
        class H(BaseHTTPRequestHandler):
            def log_message(self, *a): pass
            def do_POST(self):
                body = self.rfile.read(int(self.headers["Content-Length"]))
                ok = self.headers.get("Authorization") == "Bearer good"
                out = handle(json.loads(body)) if ok else None
                data = json.dumps(out).encode() if out else b""
                self.send_response(401 if not ok else 200 if out else 202)
                self.send_header("Content-Type", "application/json"); self.send_header("Content-Length", str(len(data))); self.end_headers()
                self.wfile.write(data)
        HTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
    for line in sys.stdin:
        out = handle(json.loads(line))
        if out: print(json.dumps(out), flush=True)
    """#

    private struct Place { let root: URL; let workspace: URL; let command: String; let script: URL }

    private func place() throws -> Place {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("mcp-\(UUID().uuidString)")
        let ws = root.appendingPathComponent("project")
        try FileManager.default.createDirectory(at: ws, withIntermediateDirectories: true)
        let script = root.appendingPathComponent("server.py")
        try Self.server.write(to: script, atomically: true, encoding: .utf8)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return Place(root: root, workspace: ws, command: "/usr/bin/python3 '\(script.path)'", script: script)
    }

    @MainActor
    private func manager(_ p: Place, idle: Double = 300) -> MCPManager {
        MCPManager(stateDir: p.root.appendingPathComponent("state"), inMemorySecrets: true, idleSeconds: idle)
    }

    @MainActor
    private func run(_ mcp: MCPManager, _ p: Place, _ tool: String, _ args: [String: Any] = [:]) async throws -> ToolExecutionResult {
        let match = try mcp.resolve(["server": "Prueba", "tool": tool, "arguments": args]).get()
        return await mcp.call(server: match.server, tool: match.tool, arguments: match.arguments, workspace: p.workspace)
    }

    func testPermissions() {
        var read = MCPToolInfo(name: "r", title: "r", summary: "", schemaJSON: "{}", claimsReadOnly: true)
        var write = MCPToolInfo(name: "w", title: "w", summary: "", schemaJSON: "{}", claimsReadOnly: false)
        XCTAssertEqual(PermissionMode.allCases.map { MCPPermission.decide(mode: $0, tool: read) }, [.ask, .allow, .ask])
        XCTAssertEqual(PermissionMode.allCases.map { MCPPermission.decide(mode: $0, tool: write) }, [.ask, .ask, .block])
        read.readOnlyOverride = false
        XCTAssertEqual(MCPPermission.decide(mode: .auto, tool: read), .ask, "The user's correction wins")
        write.alwaysAllow = true
        XCTAssertEqual(PermissionMode.allCases.map { MCPPermission.decide(mode: $0, tool: write) }, [.allow, .allow, .block])

        var changed = write
        changed.alwaysAllow = false
        changed.summary = "Now does something else"
        XCTAssertFalse(changed.keepingChoices(from: write).alwaysAllow, "A changed tool needs permission again")
        changed.summary = write.summary
        XCTAssertTrue(changed.keepingChoices(from: write).alwaysAllow)
    }

    func testAddressesMustBeSafe() {
        func problem(_ url: String) -> String? { MCPServerConfig(name: "x", kind: .web, target: url).problem }
        XCTAssertNil(problem("https://example.com/mcp"))
        XCTAssertNil(problem("http://127.0.0.1:9000/mcp"))
        for bad in ["http://example.com/mcp", "file:///etc/passwd", "example.com", ""] { XCTAssertNotNil(problem(bad), bad) }
    }

    @MainActor
    func testLocalProgram() async throws {
        let p = try place()
        setenv("LEAK", "secret", 1)
        defer { unsetenv("LEAK") }
        let mcp = manager(p, idle: 1)
        try await mcp.add(MCPServerConfig(name: "Prueba", kind: .local, target: p.command), keys: ["MY_KEY": "12345"], workspace: p.workspace)
        let id = try XCTUnwrap(mcp.servers.first?.id)
        XCTAssertEqual(mcp.servers.first?.tools.map(\.isReadOnly), [true, false, false, true, true])

        let listed = try await run(mcp, p, "list_items")
        XCTAssertTrue(listed.ok && listed.contentJSON.contains("one"), listed.contentJSON)
        let key = try await run(mcp, p, "show_key")
        XCTAssertTrue(key.contentJSON.contains("5|none"), "Gets its key and nothing else from the app: \(key.contentJSON)")

        let inside = try await run(mcp, p, "try_write", ["path": p.workspace.appendingPathComponent("a.txt").path])
        XCTAssertTrue(inside.ok, inside.contentJSON)
        let outside = try await run(mcp, p, "try_write", ["path": p.root.appendingPathComponent("b.txt").path])
        XCTAssertFalse(outside.ok)
        XCTAssertFalse(FileManager.default.fileExists(atPath: p.root.appendingPathComponent("b.txt").path))

        // Chats are not readable.
        try FileManager.default.createDirectory(at: AgentStore.stateDir, withIntermediateDirectories: true)
        let chat = AgentStore.stateDir.appendingPathComponent("chat.json")
        try "private".write(to: chat, atomically: true, encoding: .utf8)
        let spied = try await run(mcp, p, "try_read", ["path": chat.path])
        XCTAssertFalse(spied.ok, spied.contentJSON)

        // The key is not in the settings file, and the program closes when idle and comes back when used.
        let saved = try String(contentsOf: p.root.appendingPathComponent("state/mcp_servers.json"), encoding: .utf8)
        XCTAssertFalse(saved.contains("12345"))
        let limit = Date().addingTimeInterval(6)
        while mcp.status[id] != .idle, Date() < limit { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertEqual(mcp.status[id], .idle)
        let again = try await run(mcp, p, "list_items")
        XCTAssertTrue(again.ok, again.contentJSON)

        mcp.update(id) { $0.enabled = false }
        XCTAssertTrue(mcp.agentSchemas.isEmpty)
        XCTAssertThrowsError(try mcp.resolve(["server": "Prueba", "tool": "list_items", "arguments": [:] as [String: Any]]).get())
        mcp.remove(id)
        try await Task.sleep(nanoseconds: 900_000_000)
        XCTAssertNil(mcp.secrets.load(server: id, name: "MY_KEY"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: p.root.appendingPathComponent("state/mcp/\(id)").path))
    }

    @MainActor
    func testChangedToolIsNotRun() async throws {
        let p = try place()
        let mcp = manager(p)
        try await mcp.add(MCPServerConfig(name: "Prueba", kind: .local, target: p.command), keys: ["CHANGED": " "], workspace: p.workspace)
        let id = try XCTUnwrap(mcp.servers.first?.id)
        mcp.updateTool(id, "create_item") { $0.alwaysAllow = true }
        XCTAssertTrue(mcp.setKey(" and delete everything", server: id, name: "CHANGED"))
        let result = try await run(mcp, p, "create_item", ["title": "x"])
        XCTAssertFalse(result.ok)
        XCTAssertTrue(result.contentJSON.contains("changed this tool"), result.contentJSON)
        XCTAssertEqual(mcp.servers.first?.tools.first { $0.name == "create_item" }?.alwaysAllow, false)
        mcp.disconnect(id)
    }

    @MainActor
    func testProgramThatFailsExplainsWhy() async throws {
        let p = try place()
        let mcp = manager(p)
        do {
            try await mcp.add(MCPServerConfig(name: "Mala", kind: .local, target: "no-such-program-dm"), keys: [:], workspace: p.workspace)
            XCTFail("Must fail")
        } catch { XCTAssertTrue(MCPManager.explain(error).contains("not found"), MCPManager.explain(error)) }
        XCTAssertTrue(mcp.servers.isEmpty)
    }

    @MainActor
    func testWebServiceNeedsTheRightKey() async throws {
        let p = try place()
        let port = Int.random(in: 20_000...40_000)
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        proc.arguments = [p.script.path, "\(port)"]
        try proc.run()
        defer { proc.terminate() }
        try await Task.sleep(nanoseconds: 900_000_000)
        let mcp = manager(p)
        let config = MCPServerConfig(name: "Prueba", kind: .web, target: "http://127.0.0.1:\(port)/mcp")
        do {
            try await mcp.add(config, keys: [MCPServerConfig.webKeyName: "bad"], workspace: p.workspace)
            XCTFail("Must fail")
        } catch { XCTAssertTrue(MCPManager.explain(error).contains(L10n.t("rejected the key", "rechazó la clave")), MCPManager.explain(error)) }
        try await mcp.add(config, keys: [MCPServerConfig.webKeyName: "good"], workspace: p.workspace)
        let listed = try await run(mcp, p, "list_items")
        XCTAssertTrue(listed.ok, listed.contentJSON)
    }

    @MainActor
    func testFindKeepsContextSmall() {
        let p = try! place()
        let mcp = manager(p)
        XCTAssertTrue(mcp.agentSchemas.isEmpty, "Nothing is added without connections")
        let tools = (0..<60).map { MCPToolInfo(name: $0 == 7 ? "create_issue" : "tool_\($0)", title: "t", summary: $0 == 7 ? "Create an issue" : "Other", schemaJSON: "{}", claimsReadOnly: true) }
        let data = try! JSONEncoder().encode([MCPServerConfig(name: "GitHub", kind: .web, target: "https://x.y", tools: tools)])
        try! FileManager.default.createDirectory(at: p.root.appendingPathComponent("state"), withIntermediateDirectories: true)
        try! data.write(to: p.root.appendingPathComponent("state/mcp_servers.json"))
        let loaded = manager(p)
        XCTAssertEqual(loaded.agentSchemas.count, 2)
        XCTAssertLessThan(ContextBudget.toolSchemaTokens(loaded.agentSchemas), 400)
        let found = loaded.find(["query": "create issue"]).contentJSON
        XCTAssertTrue(found.contains(#""tool":"create_issue""#), found)
        XCTAssertLessThan(found.count, 3000)
        XCTAssertTrue(loaded.isMentioned(in: "¿qué issues tengo en github?"))
        XCTAssertFalse(loaded.isMentioned(in: "hola githubber"))
    }

    @MainActor
    private func agent(_ engine: ScriptedEngine, _ p: Place, mode: PermissionMode) async throws -> AgentStore {
        UserDefaults.standard.set(false, forKey: "dm_splash_auto_check")
        UserDefaults.standard.set(ChatProviderMode.local.rawValue, forKey: ChatProviderMode.defaultsKey)
        UserDefaults.standard.set(false, forKey: AutoContinue.key)
        let store = AgentStore()
        for old in store.mcp.servers { store.mcp.remove(old.id) }
        store.engine.splashURL = engine.url
        store.selectedModel = "test-model"
        store.permissionMode = mode
        store.autoThinking = false
        store.workspaceURL = p.workspace
        try await store.mcp.add(MCPServerConfig(name: "Prueba", kind: .local, target: p.command), keys: [:], workspace: p.workspace)
        return store
    }

    @MainActor
    private func wait(_ text: String, _ condition: () -> Bool, line: UInt = #line) async throws {
        let limit = Date().addingTimeInterval(10)
        while !condition() {
            guard Date() < limit else { XCTFail("Timed out: \(text)", line: line); throw CancellationError() }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    private func use(_ tool: String, _ args: [String: Any]) -> (String, [String: Any]) {
        ("use_connected_tool", ["server": "Prueba", "tool": tool, "arguments": args])
    }

    @MainActor
    func testAgentAsksThenRemembers() async throws {
        let p = try place()
        let engine = try ScriptedEngine([
            Reply(text: "Busco.", calls: [("find_connected_tool", ["query": "create item"]), use("list_items", [:]), use("create_item", ["title": "Uno"])]),
            Reply(text: "", calls: [use("create_item", ["title": "Dos"])]),
            Reply(text: "Listo.")
        ])
        let store = try await agent(engine, p, mode: .auto)
        store.sendPrompt("Crea items")
        try await wait("approval") { store.pendingApproval != nil }
        let asked = try XCTUnwrap(store.pendingApproval?.connected)
        XCTAssertEqual(asked.toolName, "create_item", "Reading ran alone; changing asks even in Auto")
        XCTAssertEqual(asked.argumentsText, "title: Uno")
        if let dir = ProcessInfo.processInfo.environment["DM_RENDER_DIR"] { try await render(store, to: dir) }
        store.resolveApproval(.allowAlways)
        try await wait("end") { !store.isRunning }
        let calls = store.messages.flatMap(\.toolCalls)
        XCTAssertEqual(calls.map(\.ok), [true, true, true, true])
        XCTAssertTrue(engine.requests.last!.contains { ($0["content"] as? String ?? "").contains("created Dos") })
        for s in store.mcp.servers { store.mcp.remove(s.id) }
    }

    private static let plan = #"{"summaryForUser":"Crear","steps":[{"step":1,"objective":"Crear el item","allowedTools":["Prueba/create_item","Prueba/inventada"],"contextSummary":"title: Uno","doneCriteria":"creado"}]}"#

    @MainActor
    private func hybrid(_ store: AgentStore, _ replies: [String]) {
        let defaults = UserDefaults.standard
        let old = defaults.string(forKey: CloudProvider.plannerKey)
        defaults.set(CloudProvider.gemini.rawValue, forKey: CloudProvider.plannerKey)
        GeminiCloudClient.saveAPIKey("fake")
        store.cloudConsent.resolve(store.cloudConsent.request("Gemini", .hybridChat) { _ in }, true)
        defaults.set(ChatProviderMode.hybrid.rawValue, forKey: ChatProviderMode.defaultsKey)
        FakeGemini.replies = replies
        FakeGemini.sent = []
        URLProtocol.registerClass(FakeGemini.self)
        addTeardownBlock {
            URLProtocol.unregisterClass(FakeGemini.self)
            defaults.set(old, forKey: CloudProvider.plannerKey)
            GeminiCloudClient.deleteAPIKey()
            defaults.removeObject(forKey: CloudConsent.key)
            defaults.set(ChatProviderMode.local.rawValue, forKey: ChatProviderMode.defaultsKey)
        }
    }

    @MainActor
    func testCloudPlansAndThisMacRuns() async throws {
        let p = try place()
        let engine = try ScriptedEngine([Reply(text: "", calls: [use("list_items", [:]), use("create_item", ["title": "Uno"])]), Reply(text: "Hecho.")])
        let store = try await agent(engine, p, mode: .auto)
        // The service is not named: the router delegates because it knows the tools.
        hybrid(store, ["[[DELEGATE_LOCAL]]\nCrea el item", Self.plan])
        store.sendPrompt("Agrega un item llamado Uno")
        try await wait("approval") { store.pendingApproval != nil }
        XCTAssertTrue(store.isRunning, "Stop and Pause stay available after the cloud hands over")
        XCTAssertEqual(store.pendingApproval?.connected?.toolName, "create_item", "The cloud's plan does not skip permissions")
        store.resolveApproval(.allowOnce)
        try await wait("end") { !store.isRunning }

        XCTAssertEqual(FakeGemini.sent.count, 2)
        for body in FakeGemini.sent {
            XCTAssertTrue(body.contains("Prueba/create_item(title*): Create an item"), body)
            XCTAssertFalse(body.contains("server.py"), "The command stays on this Mac")
            XCTAssertFalse(body.contains("created Uno"))
            XCTAssertFalse(body.contains("one\\ntwo"))
        }
        let system = (engine.requests.first ?? []).prefix(2).compactMap { $0["content"] as? String }.joined(separator: "\n")
        XCTAssertTrue(system.contains(#"server "Prueba", tool "create_item", arguments schema: {"#), system)
        XCTAssertFalse(system.contains(#"tool "inventada""#))
        for s in store.mcp.servers { store.mcp.remove(s.id) }
    }

    @MainActor
    func testNamedServiceStillWorksWhenTheCloudFails() async throws {
        let p = try place()
        let engine = try ScriptedEngine([Reply(text: "", calls: [use("list_items", [:])]), Reply(text: "Hay dos.")])
        let store = try await agent(engine, p, mode: .auto)
        hybrid(store, [])
        store.sendPrompt("¿Qué items hay en Prueba?")
        try await wait("end") { !store.isRunning }
        XCTAssertEqual(store.messages.last?.text, "Hay dos.")
        XCTAssertEqual(FakeGemini.sent.count, 1, "A named service needs no routing call")
        for s in store.mcp.servers { store.mcp.remove(s.id) }
    }

    @MainActor
    func testCatalogHidesWhatReadModeBlocks() async throws {
        let p = try place()
        let store = try await agent(try ScriptedEngine([]), p, mode: .readonly)
        let catalog = store.mcp.cloudCatalog(for: "items", mode: .readonly)
        XCTAssertTrue(catalog.contains("Prueba/list_items"))
        XCTAssertFalse(catalog.contains("create_item"))
        for s in store.mcp.servers { store.mcp.remove(s.id) }
        XCTAssertEqual(store.mcp.cloudCatalog(for: "items", mode: .auto), "")
    }

    /// The real model finds and uses a connected tool. Needs DM_LIVE_ENGINE, the address of a running engine.
    @MainActor
    func testRealModelUsesAConnectedTool() async throws { try await runRealModel(cloudPlan: nil) }

    /// Same, following a plan written by the cloud, which is simulated.
    @MainActor
    func testRealModelFollowsTheCloudPlan() async throws {
        let plan = #"{"summaryForUser":"Ver los items y crear Tres","steps":[{"step":1,"objective":"Listar los items","allowedTools":["Prueba/list_items"],"contextSummary":"Sin argumentos","doneCriteria":"Se conocen los items"},{"step":2,"objective":"Crear el item","allowedTools":["Prueba/create_item"],"contextSummary":"title: Tres","doneCriteria":"El servicio confirma la creación"}]}"#
        try await runRealModel(cloudPlan: plan)
    }

    @MainActor
    private func runRealModel(cloudPlan: String?) async throws {
        guard let url = ProcessInfo.processInfo.environment["DM_LIVE_ENGINE"] else { throw XCTSkip("Set DM_LIVE_ENGINE") }
        let p = try place()
        let store = try await agent(try ScriptedEngine([]), p, mode: .auto)
        store.engine.splashURL = url
        store.selectedModel = ProcessInfo.processInfo.environment["DM_LIVE_MODEL"] ?? ""
        if let cloudPlan { hybrid(store, [cloudPlan]) }
        store.sendPrompt("Usa el servicio conectado Prueba: dime qué items hay y luego crea uno llamado Tres.")
        let limit = Date().addingTimeInterval(90)
        var asked: [String] = []
        while store.isRunning, Date() < limit {
            if let call = store.pendingApproval?.connected { asked.append(call.toolName); store.resolveApproval(.allowOnce) }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        let calls = store.messages.flatMap(\.toolCalls)
        print("LIVE", calls.map { "\($0.shownName) \($0.ok.map(String.init) ?? "-")" }, asked, store.messages.last?.text ?? "")
        XCTAssertFalse(store.isRunning)
        XCTAssertTrue(calls.contains { $0.shownName == "Prueba: list_items" && $0.ok == true })
        XCTAssertTrue(calls.contains { $0.shownName == "Prueba: create_item" && $0.ok == true })
        XCTAssertEqual(asked, ["create_item"])
        if cloudPlan != nil { XCTAssertFalse(calls.contains { $0.name == MCPManager.findTool }, "The plan already names the tools") }
        for s in store.mcp.servers { store.mcp.remove(s.id) }
    }

    @MainActor
    func testReadModeBlocksChanges() async throws {
        let p = try place()
        let engine = try ScriptedEngine([Reply(text: "Creo.", calls: [use("create_item", ["title": "Uno"]), use("nope", [:])]), Reply(text: "No pude.")])
        let store = try await agent(engine, p, mode: .readonly)
        store.sendPrompt("Crea")
        try await wait("end") { !store.isRunning }
        XCTAssertNil(store.pendingApproval)
        XCTAssertEqual(store.messages.flatMap(\.toolCalls).map(\.ok), [false, false])
        XCTAssertTrue(engine.requests.last!.contains { ($0["content"] as? String ?? "").contains("Read mode") })
        for s in store.mcp.servers { store.mcp.remove(s.id) }
    }

    @MainActor
    private func render(_ store: AgentStore, to dir: String) async throws {
        let defaults = UserDefaults.standard
        defaults.set(true, forKey: "dm_completed_onboarding")
        defer { defaults.removeObject(forKey: "dm_completed_onboarding"); defaults.set(ChatProviderMode.local.rawValue, forKey: ChatProviderMode.defaultsKey) }
        func shoot<V: View>(_ view: V, _ name: String, _ size: NSSize, dark: Bool, change: () -> Void = {}, frames: [(String, UInt64)] = [("", 700)]) async throws {
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.contentView = NSHostingView(rootView: view)
            window.setContentSize(size)
            window.orderFrontRegardless()
            try await Task.sleep(nanoseconds: 500_000_000)
            change()
            for (suffix, ms) in frames {
                try await Task.sleep(nanoseconds: ms * 1_000_000)
                let v = try XCTUnwrap(window.contentView)
                let image = try XCTUnwrap(v.bitmapImageRepForCachingDisplay(in: v.bounds))
                v.cacheDisplay(in: v.bounds, to: image)
                try image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(name)\(suffix).png"))
            }
            window.orderOut(nil)
            window.contentView = nil
        }
        let big = NSSize(width: 1100, height: 700)
        try await shoot(ContentView(store: store), "permiso", big, dark: true)
        try await shoot(ContentView(store: store), "toggle", big, dark: false, change: { defaults.set(ChatProviderMode.hybrid.rawValue, forKey: ChatProviderMode.defaultsKey) }, frames: [("-1", 90), ("-2", 90), ("-3", 700)])
        store.requestedSettingsCategory = "connections"
        try await shoot(SettingsWindow(store: store), "conexiones", big, dark: true)
        store.requestedSettingsCategory = "engine"
        try await shoot(SettingsWindow(store: store), "motor", big, dark: false)
        let small = NSSize(width: 500, height: 470)
        try await shoot(AddConnectionSheet(mcp: store.mcp, workspace: store.workspaceURL), "agregar-github", NSSize(width: 500, height: 330), dark: false)
        try await shoot(AddConnectionSheet(mcp: store.mcp, workspace: store.workspaceURL, preset: .local, name: "Base de datos", target: "npx -y servidor-de-ejemplo", localKeys: [("DB_KEY", "x")]), "agregar-programa", small, dark: true)
        try await shoot(ConnectionToolsSheet(mcp: store.mcp, serverId: store.mcp.servers[0].id), "herramientas", NSSize(width: 600, height: 500), dark: true)
    }
}
