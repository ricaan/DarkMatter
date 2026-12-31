import XCTest
@testable import DarkMatter

final class DownloadTests: XCTestCase {
    /// Runs the real download script against a local server that drops connections and redirects to another host.
    private static let harness = #"""
import hashlib, http.server, json, os, random, signal, socketserver, subprocess, sys, threading, time
script, root = open(sys.argv[1]).read(), sys.argv[2]
random.seed(7)
big, small = random.randbytes(3_000_000), b'{"a": 1}'
S = {"drop": 0, "corrupt": False, "slow": 0, "sent": 0, "leak": False, "auth": False, "peak": 0, "live": 0}
L = threading.Lock()

class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_GET(self):
        auth = self.headers.get("Authorization")
        if self.path.startswith("/api/"):
            S["auth"] = auth == "Bearer tok"
            body = json.dumps({"sha": "rev1", "siblings": [
                {"rfilename": "sub dir/big.safetensors", "size": len(big), "lfs": {"sha256": hashlib.sha256(big).hexdigest()}},
                {"rfilename": "config.json", "size": len(small)}, {"rfilename": "empty.txt", "size": 0}]}).encode()
            self.send_response(200); self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body); return
        if self.server is hub:
            self.send_response(302); self.send_header("Location", f"http://localhost:{cdn.server_port}{self.path}"); self.end_headers(); return
        if auth: S["leak"] = True
        data = big if "big" in self.path else small if "config" in self.path else b""
        rng = self.headers.get("Range")
        a, b = (int(x) for x in rng[6:].split("-")) if rng else (0, len(data) - 1)
        out = data[a:b + 1]
        with L:
            S["live"] += 1; S["peak"] = max(S["peak"], S["live"])
            drop = S["drop"] > 0 and len(out) > 1000
            if drop: S["drop"] -= 1
        try:
            self.send_response(206 if rng else 200); self.send_header("Content-Length", str(len(out))); self.end_headers()
            if S["corrupt"] and a == 0 and len(out) > 1000: out = b"XXXX" + out[4:]
            if drop: out = out[:len(out) // 2]
            time.sleep(S["slow"])
            self.wfile.write(out)
            with L: S["sent"] += len(out)
        except OSError: pass
        finally:
            with L: S["live"] -= 1

class Srv(socketserver.ThreadingMixIn, http.server.HTTPServer): daemon_threads = True
hub, cdn = Srv(("127.0.0.1", 0), H), Srv(("127.0.0.1", 0), H)
for s in (hub, cdn): threading.Thread(target=s.serve_forever, daemon=True).start()

def start(name):
    env = dict(os.environ, DM_HF_ENDPOINT=f"http://127.0.0.1:{hub.server_port}", DM_SEGMENT_BYTES="100000", HF_TOKEN="tok")
    return subprocess.Popen([sys.executable, "-c", script, "o/r", os.path.join(root, name), "1"], env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
def path(name, f="sub dir/big.safetensors"): return os.path.join(root, name, f)
def good(name):
    left = [f for _, _, fs in os.walk(os.path.join(root, name)) for f in fs if ".part" in f]
    return open(path(name), "rb").read() == big and open(path(name, "config.json"), "rb").read() == small and os.path.getsize(path(name, "empty.txt")) == 0 and not left

r = {}
S.update(drop=3, slow=0.05)
p = start("a"); out, err = p.communicate()
r["survives_drops"] = p.returncode == 0 and good("a")
r["parallel"] = S["peak"] >= 4
r["progress"] = out.strip().splitlines()[-1].endswith("1.0000|0")
r["token_only_to_hub"] = S["auth"] and not S["leak"]

S.update(slow=0.4)
p = start("b")
def segments():
    try: return len(json.load(open(path("b") + ".segments.part"))["done"])
    except (OSError, ValueError): return 0
limit = time.time() + 10
while segments() < 3 and time.time() < limit: time.sleep(0.01)
p.send_signal(signal.SIGKILL); p.wait()
r["partial_kept"] = os.path.isfile(path("b") + ".part") and not os.path.exists(path("b"))
time.sleep(0.6); S.update(sent=0, slow=0)
p = start("b"); p.communicate()
r["resumes"] = p.returncode == 0 and good("b") and S["sent"] < len(big)

os.makedirs(os.path.dirname(path("c")))
open(path("c") + ".part", "wb").write(big[:1_550_000]); S["sent"] = 0
p = start("c"); p.communicate()
r["resumes_old_format"] = p.returncode == 0 and good("c") and S["sent"] < 1_600_000

S["corrupt"] = True
p = start("d"); _, err = p.communicate()
r["rejects_corrupt"] = p.returncode != 0 and "checksum" in err and not os.path.exists(path("d")) and not os.path.exists(path("d") + ".part")
print(json.dumps(r))
"""#

    func testScriptParallelResumeRetryAndChecksum() throws {
        let python = "/usr/bin/python3"
        guard FileManager.default.isExecutableFile(atPath: python) else { throw XCTSkip("python3 not available") }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dl-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let script = dir.appendingPathComponent("script.txt"), harness = dir.appendingPathComponent("harness.txt")
        try ModelDownloadScript.python.write(to: script, atomically: true, encoding: .utf8)
        try Self.harness.write(to: harness, atomically: true, encoding: .utf8)
        let proc = Process(), out = Pipe()
        proc.executableURL = URL(fileURLWithPath: python)
        proc.arguments = [harness.path, script.path, dir.appendingPathComponent("out").path]
        proc.standardOutput = out
        try proc.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        let results = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Bool])
        XCTAssertEqual(results.count, 8)
        for (name, ok) in results { XCTAssertTrue(ok, name) }
    }

    func testRecentPartialsSurviveCleanup() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("partials-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let images = root.appendingPathComponent("images"), hub = root.appendingPathComponent("hub")
        let img = images.appendingPathComponent("some-model"), repo = hub.appendingPathComponent("models--o--r/blobs")
        for d in [img, repo] { try fm.createDirectory(at: d, withIntermediateDirectories: true) }
        try Data("x".utf8).write(to: img.appendingPathComponent("0.safetensors.part"))
        try Data("x".utf8).write(to: repo.appendingPathComponent("abc.incomplete"))
        func clean(_ keep: TimeInterval, images cleanImages: Bool = true) -> Int {
            ImageGenerator.cleanupIncompleteModels(
                imageModelsDir: images, hfCacheDir: hub, splashModelsDir: root.appendingPathComponent("splash"),
                cleanImageModels: cleanImages, keepPartialsNewerThan: keep
            ).removedPaths.count
        }
        XCTAssertEqual(clean(3600), 0)
        XCTAssertEqual(clean(0, images: false), 1)
        XCTAssertTrue(fm.fileExists(atPath: img.path))
        XCTAssertEqual(clean(0), 1)
    }

    func testStoppingAChatLeavesDownloadsRunning() throws {
        func sleeper(_ owner: ActiveSubprocessRegistry.Owner) throws -> Process {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/sleep")
            p.arguments = ["30"]
            try p.run()
            ActiveSubprocessRegistry.register(p, owner: owner)
            return p
        }
        let agent = try sleeper(.agent), one = try sleeper(.download("one")), two = try sleeper(.download("two"))
        defer { for p in [agent, one, two] where p.isRunning { p.terminate() } }
        ActiveSubprocessRegistry.terminateAsync(owner: .agent)
        agent.waitUntilExit()
        XCTAssertTrue(one.isRunning && two.isRunning)
        ActiveSubprocessRegistry.terminateAsync(owner: .download("one"))
        one.waitUntilExit()
        XCTAssertTrue(two.isRunning)
        ActiveSubprocessRegistry.unregister(two)
    }

    func testSplashProgressCountsWhatWasAlreadyThere() throws {
        var p = SplashDownloadProgress(expectedBytes: 1000)
        let t = Date()
        p.consume("Selected model from repo.")
        XCTAssertNil(p.report(at: t))
        p.consume(#"{"event":"download","repo":"a/b","done":400,"total":800}"#)
        XCTAssertEqual(p.report(at: t), "DM_PROG|400|1000|0.4000|0")
        p.consume(#"{"event":"download","repo":"a/b","done":600,"total":800}"#)
        XCTAssertEqual(p.report(at: t.addingTimeInterval(2)), "DM_PROG|600|1000|0.6000|100")
        // A second repository adds to the first, and what it already had is not speed.
        p.consume(#"{"event":"download","repo":"a/draft","done":300,"total":400}"#)
        XCTAssertEqual(p.report(at: t.addingTimeInterval(4)), "DM_PROG|900|1200|0.7500|50")
        // Nothing arrives for a while: the speed drops to zero.
        XCTAssertEqual(p.report(at: t.addingTimeInterval(20)), "DM_PROG|900|1200|0.7500|0")
    }

    func testSplashInstallerOutputReachesTheUser() async throws {
        final class Log: @unchecked Sendable {
            private let lock = NSLock()
            private var stored: [String] = []
            func add(_ s: String) { lock.lock(); stored.append(s); lock.unlock() }
            var lines: [String] { lock.lock(); defer { lock.unlock() }; return stored }
        }
        @Sendable func run(_ script: String, _ log: Log, owner: String = "splash:test") async -> (ok: Bool, message: String) {
            await SplashCatalog.runPrepare(
                executable: URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", script], environment: [:],
                owner: .download(owner), expectedBytes: 100, onLog: { log.add($0) }
            )
        }
        let event = #"{"event":"download","repo":"a/b","done":40,"total":100}"#
        let good = Log()
        let done = await run("echo '\(event)'; sleep 0.8", good)
        XCTAssertTrue(done.ok)
        XCTAssertEqual(good.lines, ["DM_PROG|40|100|0.4000|0", "DM_PROG|100|100|1.0000|0"])

        // More output than a pipe holds, then an error without a final newline.
        let bad = await run("i=0; while [ $i -lt 3000 ]; do echo '\(event)'; i=$((i+1)); done; printf '%s' '{\"event\":\"error\",\"kind\":\"disk\",\"message\":\"No room\"}'; echo noise >&2; exit 1", Log())
        XCTAssertFalse(bad.ok)
        XCTAssertEqual(bad.message, "No room")

        // Cancelling one language model stops its installer.
        let started = Date()
        async let cancelled = run("exec sleep 30", Log(), owner: "splash:cancel")
        try await Task.sleep(nanoseconds: 500_000_000)
        ActiveSubprocessRegistry.terminateAsync(owner: .download("splash:cancel"))
        let stopped = await cancelled
        XCTAssertFalse(stopped.ok)
        XCTAssertLessThan(Date().timeIntervalSince(started), 10)
    }

    func testDropdownStaysUnderItsButton() {
        let window = CGSize(width: 1200, height: 800)
        let settings = DownloadsDropdownOverlay.origin(button: CGRect(x: 900, y: 50, width: 28, height: 28), in: window)
        XCTAssertEqual(settings, CGPoint(x: 628, y: 84))
        XCTAssertEqual(DownloadsDropdownOverlay.origin(button: nil, in: window), CGPoint(x: 888, y: 48))
        XCTAssertEqual(DownloadsDropdownOverlay.origin(button: CGRect(x: 1190, y: 10, width: 28, height: 28), in: window).x, 888)
        XCTAssertEqual(DownloadsDropdownOverlay.origin(button: CGRect(x: 50, y: 10, width: 28, height: 28), in: window).x, 12)
    }
}
