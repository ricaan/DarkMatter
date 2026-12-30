import Foundation

@MainActor
final class EngineManager: ObservableObject {
    nonisolated static let splashSupportDir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Splash")
    static let sharedModelsDir = splashSupportDir.appendingPathComponent("models")
    static let hfCacheDir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".cache/huggingface/hub")
    static let packagedSplashRoot = URL(fileURLWithPath: "/Applications/Splash.app/Contents/Resources/splash")
    nonisolated static let enginePIDFile = splashSupportDir.appendingPathComponent("DarkMatter/engine.pid")

    @Published var splashURL: String = "http://127.0.0.1:8000"
    @Published var isConnected: Bool = false
    @Published var liveModels: [LiveModelInfo] = []
    @Published var sharedModels: [SharedModelInfo] = []
    @Published var diskFreeGiB: Double = 0
    @Published var managedRunning: Bool = false
    @Published var activeManagedModel: String = ""
    @Published var memoryPressure: String = ""
    @Published var cacheHitRate: Double? = nil
    @Published var logs: [String] = []
    @Published var lastError: String? = nil

    private var process: Process?
    private var outputPipe: Pipe?
    private var pollTimer: Timer?
    private var activePort: Int = 8000

    var runtimeAvailable: Bool {
        let py = Self.packagedSplashRoot.appendingPathComponent("python/bin/python3")
        let launcher = Self.packagedSplashRoot.appendingPathComponent("install/launcher.py")
        return FileManager.default.isExecutableFile(atPath: py.path)
            && FileManager.default.fileExists(atPath: launcher.path)
    }

    init() {
        Self.cleanupStaleEnginePIDFile()
        refreshSharedModels()
        refreshDiskSpace()
        Task { await probe() }
        pollTimer = Timer.scheduledTimer(withTimeInterval: 3.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.probe()
            }
        }
    }

    func shutdown() {
        shutdownSync()
    }

    /// Synchronously stops any Splash engine tree launched by DarkMatter so port 8000 is always freed on quit.
    func shutdownSync() {
        pollTimer?.invalidate()
        pollTimer = nil
        stopEngine()
        Self.cleanupStaleEnginePIDFile()
    }

    func refreshDiskSpace() {
        if let vals = try? FileManager.default.homeDirectoryForCurrentUser.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
           let free = vals.volumeAvailableCapacityForImportantUsage {
            diskFreeGiB = Double(free) / (1024 * 1024 * 1024)
        }
    }

    func probe() async {
        let base = splashURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(base)/v1/models") else {
            isConnected = false
            liveModels = []
            return
        }
        var req = URLRequest(url: url, timeoutInterval: 1.8)
        req.setValue("Bearer darkmatter-local", forHTTPHeaderField: "Authorization")
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let items = json["data"] as? [[String: Any]] else {
                isConnected = false
                liveModels = []
                return
            }
            isConnected = true
            liveModels = items.compactMap { m in
                guard let id = m["id"] as? String else { return nil }
                let hasReasoning = (m["reasoning"] as? [String: Any]) != nil || (m["reasoning"] as? Bool) == true
                return LiveModelInfo(
                    id: id,
                    maxModelLen: m["max_model_len"] as? Int,
                    vision: (m["vision"] as? Bool) ?? false,
                    reasoning: hasReasoning
                )
            }
            // Pull live memory pressure & cache hit rate from /status for M4 16GB visibility
            if let stURL = URL(string: "\(base)/status") {
                var sreq = URLRequest(url: stURL, timeoutInterval: 1.5)
                sreq.setValue("Bearer darkmatter-local", forHTTPHeaderField: "Authorization")
                if let (sdata, _) = try? await URLSession.shared.data(for: sreq),
                   let sjson = try? JSONSerialization.jsonObject(with: sdata) as? [String: Any] {
                    memoryPressure = (sjson["memory_pressure"] as? String) ?? ""
                    if let cache = sjson["cache"] as? [String: Any],
                       let rate = cache["token_hit_rate"] as? Double {
                        cacheHitRate = rate
                    }
                }
            }
        } catch {
            isConnected = false
            liveModels = []
        }
    }

    func refreshSharedModels() {
        let fm = FileManager.default
        var found: [SharedModelInfo] = []
        var seen = Set<String>()

        // 1. Prepared Splash models in ~/Library/Application Support/Splash/models/<owner>/<repo:variant>
        if let owners = try? fm.contentsOfDirectory(at: Self.sharedModelsDir, includingPropertiesForKeys: [.isDirectoryKey]) {
            for owner in owners.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                if owner.lastPathComponent.hasPrefix(".") { continue }
                guard let models = try? fm.contentsOfDirectory(at: owner, includingPropertiesForKeys: [.isDirectoryKey]) else { continue }
                for modelDir in models.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                    if modelDir.lastPathComponent.hasPrefix(".") { continue }
                    let id = "\(owner.lastPathComponent)/\(modelDir.lastPathComponent)"
                    let size = Self.directorySize(modelDir)
                    let lower = id.lowercased()
                    seen.insert(id)
                    found.append(SharedModelInfo(
                        id: id,
                        source: "Splash Ready",
                        path: modelDir.path,
                        sizeBytes: size,
                        sizeHuman: Self.humanBytes(size),
                        ready: true,
                        supportsNVFP4: lower.contains("qwen4"),
                        supportsPLE: lower.contains("qwen4") || lower.contains("flash-next")
                    ))
                }
            }
        }

        // 2. Hugging Face cache ~/.cache/huggingface/hub/models--*
        if let repos = try? fm.contentsOfDirectory(at: Self.hfCacheDir, includingPropertiesForKeys: [.isDirectoryKey]) {
            for repo in repos.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                let name = repo.lastPathComponent
                guard name.hasPrefix("models--") else { continue }
                let repoId = String(name.dropFirst("models--".count)).replacingOccurrences(of: "--", with: "/")
                if repoId.lowercased().contains("dflash") { continue }
                let size = Self.directorySize(repo)
                if let idx = found.firstIndex(where: { $0.id.hasPrefix(repoId) }) {
                    if found[idx].sizeBytes < size {
                        let old = found[idx]
                        found[idx] = SharedModelInfo(
                            id: old.id, source: old.source, path: old.path,
                            sizeBytes: size, sizeHuman: Self.humanBytes(size),
                            ready: old.ready, supportsNVFP4: old.supportsNVFP4, supportsPLE: old.supportsPLE
                        )
                    }
                    continue
                }
                if seen.contains(repoId) { continue }
                let lower = repoId.lowercased()
                found.append(SharedModelInfo(
                    id: repoId,
                    source: "HF Cache",
                    path: repo.path,
                    sizeBytes: size,
                    sizeHuman: Self.humanBytes(size),
                    ready: size > 10 * 1024 * 1024,
                    supportsNVFP4: lower.contains("qwen4"),
                    supportsPLE: lower.contains("qwen4") || lower.contains("flash-next")
                ))
            }
        }
        sharedModels = found
        refreshDiskSpace()
    }

    static func buildServeArgs(modelId: String, port: Int = 8000, preset: EnginePreset = .m4Chat) -> [String] {
        let lower = modelId.lowercased()
        let isQwen4 = lower.contains("qwen4")
        let isFlash = lower.contains("flash-next")
        var args = [
            "serve",
            "--model", modelId,
            "--port", "\(port)",
            "--host", "127.0.0.1",
            "--language-only",
            "--max-concurrent-requests", "1",
            "--state-format", "bf16",
            "--max-context", "48K"
        ]
        if preset == .m4Fast {
            // Single-shot max speed: disable disk cache & reasoning
            args += ["--max-cache-disk", "0", "--reasoning-effort", "none"]
        } else {
            // Multi-turn agent presets: allow a capped 2G SSD cache (20G/day write limit)
            // so checkpoints survive macOS 16GB memory_pressure without 40s re-prefills.
            args += ["--max-cache-disk", "2G", "--max-cache-disk-writes", "20G"]
        }
        if isQwen4 { args += ["--kv-format", "nvfp4"] }
        if isQwen4 || isFlash { args += ["--ple-memory", "64M"] }
        if preset == .m4Quiet { args += ["--gpu-share", "75"] }
        return args
    }

    func startEngine(modelId: String, preset: EnginePreset, port: Int = 8000) {
        if managedRunning {
            lastError = "Engine is already running. Stop it first to switch models."
            return
        }
        guard runtimeAvailable else {
            lastError = "Splash.app runtime not found at /Applications/Splash.app/Contents/Resources/splash"
            return
        }
        lastError = nil
        let py = Self.packagedSplashRoot.appendingPathComponent("python/bin/python3")
        let launcher = Self.packagedSplashRoot.appendingPathComponent("install/launcher.py")
        let serveArgs = Self.buildServeArgs(modelId: modelId, port: port, preset: preset)

        let proc = Process()
        proc.executableURL = py
        proc.arguments = ["-I", "-B", "-u", launcher.path] + serveArgs

        var env = ProcessInfo.processInfo.environment
        // Share exact same directories as regular Splash.app (zero duplication).
        env["SPLASH_DATA_DIR"] = Self.splashSupportDir.path
        env["HF_HUB_CACHE"] = Self.hfCacheDir.path
        proc.environment = env

        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        outputPipe = pipe
        logs = ["$ splash " + serveArgs.joined(separator: " ")]
        activeManagedModel = modelId
        splashURL = "http://127.0.0.1:\(port)"

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            let text = String(decoding: data, as: UTF8.self)
            Task { @MainActor in
                self?.appendLog(text)
            }
        }
        proc.terminationHandler = { [weak self] p in
            Self.removePIDFile(matching: p.processIdentifier)
            Task { @MainActor in
                self?.managedRunning = false
                self?.appendLog("[engine exited with status \(p.terminationStatus)]")
                self?.outputPipe?.fileHandleForReading.readabilityHandler = nil
                self?.process = nil
            }
        }

        do {
            try proc.run()
            process = proc
            activePort = port
            managedRunning = true
            Self.writePIDFile(pid: proc.processIdentifier, port: port)
        } catch {
            lastError = "Failed to launch engine: \(error.localizedDescription)"
            managedRunning = false
        }
    }

    func stopEngine() {
        outputPipe?.fileHandleForReading.readabilityHandler = nil
        outputPipe = nil
        if let proc = process {
            let pid = proc.processIdentifier
            let port = activePort
            process = nil
            if proc.isRunning || Self.isPIDAlive(pid) {
                Self.terminateProcessTree(rootPID: pid, graceSeconds: 1.5)
            }
            Self.removePIDFile(matching: pid)
            Self.removeStaleServeLock(port: port, ownedBy: pid)
        }
        managedRunning = false
        activeManagedModel = ""
        isConnected = false
        liveModels = []
    }

    // MARK: - Guaranteed Process-Tree Cleanup

    nonisolated static func childPIDs(of pid: pid_t) -> [pid_t] {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        proc.arguments = ["-P", "\(pid)"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = Pipe()
        do { try proc.run() } catch { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self)
        return text.split(whereSeparator: { $0.isWhitespace }).compactMap { pid_t($0) }
    }

    nonisolated static func collectDescendants(of pid: pid_t, visited: inout Set<pid_t>) -> [pid_t] {
        guard visited.insert(pid).inserted else { return [] }
        var result: [pid_t] = []
        for child in childPIDs(of: pid) {
            result.append(contentsOf: collectDescendants(of: child, visited: &visited))
        }
        result.append(pid) // bottom-up: children before parent
        return result
    }

    nonisolated static func isPIDAlive(_ pid: pid_t) -> Bool {
        kill(pid, 0) == 0
    }

    nonisolated static func terminateProcessTree(rootPID: pid_t, graceSeconds: Double = 1.5) {
        guard rootPID > 1 else { return }
        var visited = Set<pid_t>()
        let pids = collectDescendants(of: rootPID, visited: &visited)
        for pid in pids { kill(pid, SIGTERM) }

        let deadline = Date().addingTimeInterval(graceSeconds)
        while Date() < deadline {
            if pids.allSatisfy({ !isPIDAlive($0) }) { return }
            Thread.sleep(forTimeInterval: 0.05)
        }
        // Re-scan in case a child spawned a helper during shutdown, then force-kill.
        var finalVisited = Set<pid_t>()
        let survivors = Set(pids).union(collectDescendants(of: rootPID, visited: &finalVisited))
        for pid in survivors where isPIDAlive(pid) {
            kill(pid, SIGKILL)
        }
    }

    private nonisolated static func commandLine(of pid: pid_t) -> String {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/ps")
        proc.arguments = ["-p", "\(pid)", "-o", "command="]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = Pipe()
        do { try proc.run() } catch { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    private nonisolated static func writePIDFile(pid: pid_t, port: Int) {
        try? FileManager.default.createDirectory(at: enginePIDFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        let payload: [String: Any] = ["pid": Int(pid), "port": port]
        if let data = try? JSONSerialization.data(withJSONObject: payload) {
            try? data.write(to: enginePIDFile)
        }
    }

    private nonisolated static func removePIDFile(matching pid: pid_t) {
        guard let data = try? Data(contentsOf: enginePIDFile),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let saved = obj["pid"] as? Int, saved == Int(pid) else { return }
        try? FileManager.default.removeItem(at: enginePIDFile)
    }

    /// Cleans up an orphaned Splash process left behind only if a previous DarkMatter crashed or was force-quit.
    private nonisolated static func cleanupStaleEnginePIDFile() {
        guard let data = try? Data(contentsOf: enginePIDFile),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let savedPID = obj["pid"] as? Int else { return }
        let pid = pid_t(savedPID)
        let port = (obj["port"] as? Int) ?? 8000
        if isPIDAlive(pid) {
            let cmd = commandLine(of: pid)
            if cmd.contains("launcher.py") || cmd.contains("server.server") || cmd.contains("engine/splash") {
                terminateProcessTree(rootPID: pid, graceSeconds: 1.0)
                removeStaleServeLock(port: port, ownedBy: pid)
            }
        }
        try? FileManager.default.removeItem(at: enginePIDFile)
    }

    private nonisolated static func removeStaleServeLock(port: Int, ownedBy pid: pid_t) {
        let runtimeDir = splashSupportDir.appendingPathComponent("runtime")
        let lockFile = runtimeDir.appendingPathComponent("serve-\(port).lock")
        let jsonFile = runtimeDir.appendingPathComponent("serve-\(port).json")
        if let data = try? Data(contentsOf: lockFile),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let lockPID = obj["pid"] as? Int, lockPID == Int(pid) {
            try? FileManager.default.removeItem(at: lockFile)
            try? FileManager.default.removeItem(at: jsonFile)
        }
    }

    /// Switches directly to `modelId` from the main chat window (restarting the managed engine if needed).
    func switchToModel(_ modelId: String, preset: EnginePreset, port: Int = 8000) {
        if liveModels.contains(where: { $0.id == modelId }) {
            return
        }
        Task { @MainActor in
            if managedRunning {
                stopEngine()
                // Give the previous Splash process a moment to release port 8000 and unified memory.
                try? await Task.sleep(nanoseconds: 1_500_000_000)
            }
            isConnected = false
            liveModels = []
            startEngine(modelId: modelId, preset: preset, port: port)
        }
    }

    private func appendLog(_ chunk: String) {
        for line in chunk.components(separatedBy: "\n") where !line.isEmpty {
            logs.append(line)
        }
        if logs.count > 160 {
            logs = Array(logs.suffix(160))
        }
    }

    private static func directorySize(_ root: URL) -> Int64 {
        let fm = FileManager.default
        guard let en = fm.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey, .isSymbolicLinkKey]) else { return 0 }
        var total: Int64 = 0
        while let url = en.nextObject() as? URL {
            if let vals = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .fileSizeKey]) {
                if vals.isSymbolicLink == true {
                    if let targetVals = try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.fileSizeKey]),
                       let sz = targetVals.fileSize {
                        total += Int64(sz)
                    }
                } else if let sz = vals.fileSize {
                    total += Int64(sz)
                }
            }
        }
        return total
    }

    nonisolated static func humanBytes(_ bytes: Int64) -> String {
        var val = Double(bytes)
        let units = ["B", "KiB", "MiB", "GiB", "TiB"]
        var idx = 0
        while val >= 1024 && idx < units.count - 1 {
            val /= 1024
            idx += 1
        }
        return idx == 0 ? "\(Int(val)) B" : String(format: "%.1f %@", val, units[idx])
    }
}
