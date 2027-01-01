import AppKit
import Foundation

@MainActor
final class EngineManager: ObservableObject {
    nonisolated static let splashSupportDir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Splash")
    nonisolated static let promptCacheDir = AgentStore.isRunningTests
        ? AgentStore.stateDir.appendingPathComponent("prompt-cache")
        : FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches/DarkMatter/prompt-cache")
    @Published var promptCacheBytes: Int64 = 0
    nonisolated static let sharedModelsDir = splashSupportDir.appendingPathComponent("models")
    nonisolated static let hfCacheDir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".cache/huggingface/hub")
    nonisolated static let bundledSplashRoot: URL? = {
        guard let root = Bundle.main.resourceURL?.appendingPathComponent("splash"),
              FileManager.default.fileExists(atPath: root.appendingPathComponent("install/launcher.py").path)
        else { return nil }
        return root
    }()
    /// The engine inside DarkMatter, else the one DarkMatter updated in its own folder, else Splash.app's.
    nonisolated static var packagedSplashRoot: URL { bundledSplashRoot ?? SplashUpdateManager.activeAppURL.appendingPathComponent("Contents/Resources/splash") }
    /// Creating an `EngineManager` closes the engine named here, so tests need their own file or they close the user's.
    nonisolated static let enginePIDFile = AgentStore.stateDir.appendingPathComponent("engine.pid")

    @Published var splashURL: String = "http://127.0.0.1:8000"
    @Published var isConnected: Bool = false
    @Published var liveModels: [LiveModelInfo] = []
    @Published var sharedModels: [SharedModelInfo] = []
    @Published var diskFreeGiB: Double = 0
    @Published var managedRunning: Bool = false
    @Published var activeManagedModel: String = ""
    @Published var activeManagedPreset: EnginePreset? = nil
    @Published var activeManagedContext: String = ""
    @Published var memoryPressure: String = ""
    @Published var cacheHitRate: Double? = nil
    @Published var logs: [String] = []
    @Published var lastError: String? = nil

    private var process: Process?
    private var outputPipe: Pipe?
    private var pollTimer: Timer?
    /// The previous process while it closes. A new one waits for it: both need the port and the memory.
    private var closing: (pid: pid_t, task: Task<Void, Never>)?
    private var starting: Task<Void, Never>?
    @Published private(set) var isReleasing = false
    private var activePort: Int = 8000
    /// The process ended without anyone stopping it, so opening it again is what the user would want.
    private(set) var exitedByItself = false
    private var offline = false

    var runtimeAvailable: Bool {
        let py = Self.packagedSplashRoot.appendingPathComponent("python/bin/python3")
        let launcher = Self.packagedSplashRoot.appendingPathComponent("install/launcher.py")
        return FileManager.default.isExecutableFile(atPath: py.path)
            && FileManager.default.fileExists(atPath: launcher.path)
    }

    init() {
        Self.cleanupStaleEnginePIDFile()
        refreshSharedModels()
        Task { await probe() }
        schedulePoll()
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                await self?.probe()
                self?.schedulePoll()
            }
        }

        NotificationCenter.default.addObserver(
            forName: NSNotification.Name("dm.stopLocalAgent"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.stopEngine() }
        }
    }

    /// With no engine there is little to watch, and less with DarkMatter in the background. Half as often while the Mac saves battery or is hot.
    nonisolated static func pollInterval(engineOn: Bool, appActive: Bool, saving: Bool = false) -> TimeInterval {
        (engineOn ? (appActive ? 3.5 : 7) : (appActive ? 10 : 30)) * (saving ? 2 : 1)
    }

    private var isShutDown = false

    private func schedulePoll() {
        pollTimer?.invalidate()
        guard !isShutDown else { return }
        let wait = Self.pollInterval(engineOn: managedRunning || isConnected, appActive: NSApplication.shared.isActive,
                                     saving: EnergyMonitor.shared.conditions.shouldSave)
        let timer = Timer(timeInterval: wait, repeats: false) { [weak self] _ in
            Task { @MainActor in
                await self?.probe()
                self?.schedulePoll()
            }
        }
        // macOS may group it with other wakeups.
        timer.tolerance = wait * 0.2
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    func shutdown() {
        shutdownSync()
    }

    /// Synchronously stops any Splash engine tree launched by DarkMatter so port 8000 is always freed on quit.
    func shutdownSync() {
        isShutDown = true
        pollTimer?.invalidate()
        pollTimer = nil
        stopEngine(waiting: true)
        // One that was still closing must not outlive the app.
        if let closing { Self.terminateProcessTree(rootPID: closing.pid, graceSeconds: 1.5) }
        Self.cleanupStaleEnginePIDFile()
    }

    private nonisolated static func freeDiskGiB() -> Double? {
        let vals = try? FileManager.default.homeDirectoryForCurrentUser.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return vals?.volumeAvailableCapacityForImportantUsage.map { Double($0) / (1024 * 1024 * 1024) }
    }

    /// Setting a published value redraws the views even when it is the same one.
    private func update<Value: Equatable>(_ key: ReferenceWritableKeyPath<EngineManager, Value>, _ value: Value) {
        if self[keyPath: key] != value { self[keyPath: key] = value }
    }

    func probe() async {
        // The process that is closing may still answer.
        guard closing == nil else { return }
        let base = splashURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(base)/v1/models") else {
            update(\.isConnected, false)
            update(\.liveModels, [])
            return
        }
        var req = URLRequest(url: url, timeoutInterval: 1.8)
        req.setValue("Bearer darkmatter-local", forHTTPHeaderField: "Authorization")
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let items = json["data"] as? [[String: Any]] else {
                update(\.isConnected, false)
                update(\.liveModels, [])
                return
            }
            guard closing == nil else { return }
            update(\.isConnected, true)
            update(\.liveModels, items.compactMap { m in
                guard let id = m["id"] as? String else { return nil }
                let hasReasoning = (m["reasoning"] as? [String: Any]) != nil || (m["reasoning"] as? Bool) == true
                return LiveModelInfo(
                    id: id,
                    maxModelLen: m["max_model_len"] as? Int,
                    vision: (m["vision"] as? Bool) ?? false,
                    reasoning: hasReasoning
                )
            })
            // Pull live memory pressure & cache hit rate from /status for M4 16GB visibility
            if let stURL = URL(string: "\(base)/status") {
                var sreq = URLRequest(url: stURL, timeoutInterval: 1.5)
                sreq.setValue("Bearer darkmatter-local", forHTTPHeaderField: "Authorization")
                if let (sdata, _) = try? await URLSession.shared.data(for: sreq),
                   let sjson = try? JSONSerialization.jsonObject(with: sdata) as? [String: Any] {
                    update(\.memoryPressure, (sjson["memory_pressure"] as? String) ?? "")
                    if let cache = sjson["cache"] as? [String: Any],
                       let rate = cache["token_hit_rate"] as? Double {
                        update(\.cacheHitRate, rate)
                    }
                }
            }
        } catch {
            update(\.isConnected, false)
            update(\.liveModels, [])
        }
    }

    /// Returns true for non-LLM repositories/folders (image generators, draft models, etc.)
    /// that must never appear in the Splash LLM Engine & Models list.
    nonisolated static func isNonLLMModelId(_ id: String) -> Bool {
        let lower = id.lowercased()
        let blocked = [
            "image-gen", "mflux", "flux-", "flux.", "flux1", "flux2",
            "z-image", "sdxl", "stable-diffusion", "dflash", "controlnet",
            "whisper", "kokoro"
        ]
        return blocked.contains { lower.contains($0) }
    }

    private var modelScan: Task<Void, Never>?
    private var modelScanIsWaiting = false

    /// Reads the installed models and the free space away from the window. Await the task's `value` to use the new list right away.
    @discardableResult
    func refreshSharedModels() -> Task<Void, Never> {
        // One that has not started yet will also see what just changed.
        if let modelScan, modelScanIsWaiting { return modelScan }
        let previous = modelScan
        modelScanIsWaiting = true
        let scan = Task {
            await previous?.value
            modelScanIsWaiting = false
            let (models, free) = await Task.detached(priority: .userInitiated) { (Self.scanSharedModels(), Self.freeDiskGiB()) }.value
            update(\.sharedModels, models)
            if let free { update(\.diskFreeGiB, free) }
        }
        modelScan = scan
        return scan
    }

    /// Only for the first launch, where the model is chosen before the window appears.
    func loadSharedModelsNow() { update(\.sharedModels, Self.scanSharedModels()) }

    private nonisolated static func scanSharedModels() -> [SharedModelInfo] {
        let fm = FileManager.default
        var found: [SharedModelInfo] = []
        var seen = Set<String>()
        let minCacheBytes: Int64 = 100 * 1024 * 1024

        // 1. Prepared Splash models in ~/Library/Application Support/Splash/models/<owner>/<repo:variant>
        if let owners = try? fm.contentsOfDirectory(at: Self.sharedModelsDir, includingPropertiesForKeys: [.isDirectoryKey]) {
            for owner in owners.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                let ownerName = owner.lastPathComponent
                if ownerName.hasPrefix(".") || ownerName.lowercased() == "image-gen" { continue }
                guard let models = try? fm.contentsOfDirectory(at: owner, includingPropertiesForKeys: [.isDirectoryKey]) else { continue }
                for modelDir in models.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                    if modelDir.lastPathComponent.hasPrefix(".") { continue }
                    let id = "\(ownerName)/\(modelDir.lastPathComponent)"
                    if Self.isNonLLMModelId(id) { continue }
                    let size = Self.directorySize(modelDir)
                    guard size > 0 else { continue }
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

        // 2. Hugging Face cache ~/.cache/huggingface/hub/models--* (real LLM weights >= 100 MiB only)
        if let repos = try? fm.contentsOfDirectory(at: Self.hfCacheDir, includingPropertiesForKeys: [.isDirectoryKey]) {
            for repo in repos.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                let name = repo.lastPathComponent
                guard name.hasPrefix("models--") else { continue }
                let repoId = String(name.dropFirst("models--".count)).replacingOccurrences(of: "--", with: "/")
                if Self.isNonLLMModelId(repoId) { continue }
                if found.contains(where: { $0.id.hasPrefix(repoId) }) || seen.contains(repoId) { continue }
                let size = Self.directorySize(repo)
                guard size >= minCacheBytes else { continue }
                let lower = repoId.lowercased()
                found.append(SharedModelInfo(
                    id: repoId,
                    source: "HF Cache",
                    path: repo.path,
                    sizeBytes: size,
                    sizeHuman: Self.humanBytes(size),
                    ready: true,
                    supportsNVFP4: lower.contains("qwen4"),
                    supportsPLE: lower.contains("qwen4") || lower.contains("flash-next")
                ))
            }
        }
        return found
    }

    nonisolated static let saveMemoryKey = "dm_save_memory"
    nonisolated static let idleReleaseKey = "dm_idle_release_minutes"
    /// What `splash serve` does on its own.
    nonisolated static let idleReleaseDefault = 10
    nonisolated static let idleReleaseChoices = [2, 10, 30]

    static func buildServeArgs(modelId: String, port: Int = 8000, preset: EnginePreset = .m4Chat, contextOverride: String? = nil, saveMemory: Bool = false,
                               idleReleaseMinutes: Int = idleReleaseDefault, memoryGB: Int = SplashCatalog.hostMemoryGB, offline: Bool = false) -> [String] {
        let room = MacPower.engineRoom(memoryGB: memoryGB)
        let lower = modelId.lowercased()
        let isQwen4 = lower.contains("qwen4")
        let isFlash = lower.contains("flash-next")
        let contextCap = contextOverride ?? ((preset == .m4Fast) ? "24K" : "32K")
        var args = [
            "serve",
            "--model", modelId,
            "--port", "\(port)",
            "--host", "127.0.0.1",
            "--max-concurrent-requests", "1",
            "--state-format", "bf16",
            "--max-context", contextCap
        ]
        // Benchmarked on M4 16GB: keeping vision enabled with --max-context 32K and
        // capped --max-image-pixels (768K vs Splash's 4M default) saves ~450 MiB of vision
        // scratch while matching --language-only decode speed (~26-29 t/s even in Low Power Mode)
        // and letting dragged images work automatically without switching presets.
        if !preset.enablesVision {
            args.append("--language-only")
        } else {
            let maxPixels = (preset == .m4Vision) ? room.detailedImagePixels : room.imagePixels
            args += ["--max-image-pixels", "\(maxPixels)"]
        }
        if preset == .m4Fast {
            // Single-shot max speed: disable disk cache & reasoning
            args += ["--max-cache-disk", "0", "--reasoning-effort", "none"]
        } else {
            // Multi-turn agent presets: allow a capped SSD cache (2G and 20G of writes a day on 16GB, more on larger Macs)
            // so checkpoints survive macOS 16GB memory_pressure without 40s re-prefills.
            args += ["--max-cache-disk", "\(room.diskCacheGB)G", "--max-cache-disk-writes", "\(room.diskCacheGB * 10)G"]
            // Kept encrypted across restarts, apart from Splash.app's own cache: a reopened chat answers in ~1 s, not ~10 s.
            args += ["--persistent-cache", "--cache-dir", promptCacheDir.path]
        }
        if isQwen4 { args += ["--kv-format", "nvfp4"] }
        // The engine predicts which experts come next and reads the others from the SSD. On 16GB, 2G is the measured balance; 1G halves the speed.
        if isQwen4 && saveMemory { args += ["--expert-memory", "\(room.expertGB)G"] }
        if isQwen4 || isFlash, let table = saveMemory ? "64M" : room.tableMemory { args += ["--ple-memory", table] }
        if idleReleaseMinutes != idleReleaseDefault, idleReleaseChoices.contains(idleReleaseMinutes) { args += ["--idle-release", "\(idleReleaseMinutes)m"] }
        if preset == .m4Quiet { args += ["--gpu-share", "75"] }
        if offline { args.append("--offline") }
        return args
    }

    func startEngine(modelId: String, preset: EnginePreset, port: Int = 8000, contextOverride: String? = nil) {
        if managedRunning {
            lastError = "Engine is already running. Stop it first to switch models."
            return
        }
        guard runtimeAvailable else {
            lastError = "Splash.app runtime not found at /Applications/Splash.app/Contents/Resources/splash"
            return
        }
        lastError = nil
        // An installed model opens without asking Hugging Face: about 1 s sooner, and nothing leaves the Mac. If it closed, the next try may use the network.
        offline = !exitedByItself && sharedModels.contains { $0.id == modelId && $0.ready }
        exitedByItself = false
        let resolvedCtx = contextOverride ?? ((preset == .m4Fast) ? "24K" : "32K")
        managedRunning = true
        activeManagedModel = modelId
        activeManagedPreset = preset
        activeManagedContext = resolvedCtx
        splashURL = "http://127.0.0.1:\(port)"
        schedulePoll()
        guard let closing else { return launch(modelId: modelId, preset: preset, port: port, resolvedCtx: resolvedCtx) }
        starting = Task { [weak self] in
            await closing.task.value
            guard !Task.isCancelled, let self else { return }
            self.starting = nil
            self.launch(modelId: modelId, preset: preset, port: port, resolvedCtx: resolvedCtx)
        }
    }

    private func launch(modelId: String, preset: EnginePreset, port: Int, resolvedCtx: String) {
        let py = Self.packagedSplashRoot.appendingPathComponent("python/bin/python3")
        let launcher = Self.packagedSplashRoot.appendingPathComponent("install/launcher.py")
        let idle = UserDefaults.standard.object(forKey: Self.idleReleaseKey) as? Int ?? Self.idleReleaseDefault
        let serveArgs = Self.buildServeArgs(modelId: modelId, port: port, preset: preset, contextOverride: resolvedCtx,
                                            saveMemory: UserDefaults.standard.bool(forKey: Self.saveMemoryKey), idleReleaseMinutes: idle, offline: offline)

        let proc = Process()
        proc.executableURL = py
        proc.arguments = ["-I", "-B", "-u", launcher.path] + serveArgs
        proc.qualityOfService = .userInitiated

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
                // One that was stopped on purpose says nothing about the one running now.
                guard let self, self.process === p else { return }
                self.exitedByItself = true
                self.managedRunning = false
                self.update(\.isConnected, false)
                self.appendLog("[engine exited with status \(p.terminationStatus)]")
                self.outputPipe?.fileHandleForReading.readabilityHandler = nil
                self.process = nil
            }
        }

        do {
            try proc.run()
            process = proc
            activePort = port
            Self.writePIDFile(pid: proc.processIdentifier, port: port)
        } catch {
            lastError = "Failed to launch engine: \(error.localizedDescription)"
            managedRunning = false
        }
    }

    /// Deletes the chats' processed prompts. The engine keeps them open, so it stops first and starts again with the next message.
    func clearPromptCache() {
        if managedRunning { stopEngine() }
        Task {
            await waitUntilClosed()
            try? FileManager.default.removeItem(at: Self.promptCacheDir)
            refreshPromptCacheSize()
        }
    }

    /// The model leaves memory now and loads again with the next message.
    @discardableResult
    func releaseMemory() async -> Bool {
        guard !isReleasing else { return false }
        isReleasing = true
        defer { isReleasing = false }
        let ok = await ImageGenerator.releaseSplashMemory(splashURL: splashURL, attempts: 2)
        lastError = ok ? nil : L10n.t("The memory could not be freed. Try again in a moment.", "No se pudo liberar la memoria. Inténtalo de nuevo en un momento.")
        return ok
    }

    func waitUntilClosed() async { await closing?.task.value }

    func refreshPromptCacheSize() {
        let files = FileManager.default.enumerator(at: Self.promptCacheDir, includingPropertiesForKeys: [.totalFileAllocatedSizeKey])
        promptCacheBytes = (files?.compactMap { ($0 as? URL).flatMap { try? $0.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize } } ?? [])
            .reduce(0) { $0 + Int64($1) }
    }

    /// The process closes in the background, up to 1.5 s, so the window never freezes. Only quitting waits for it.
    func stopEngine(waiting: Bool = false) {
        starting?.cancel()
        starting = nil
        exitedByItself = false
        outputPipe?.fileHandleForReading.readabilityHandler = nil
        outputPipe = nil
        if let proc = process {
            let pid = proc.processIdentifier
            let port = activePort
            let before = closing?.task
            process = nil
            let close: @Sendable () -> Void = {
                if proc.isRunning || Self.isPIDAlive(pid) { Self.terminateProcessTree(rootPID: pid, graceSeconds: 1.5) }
                Self.removePIDFile(matching: pid)
                Self.removeStaleServeLock(port: port, ownedBy: pid)
            }
            if waiting {
                close()
            } else {
                let task = Task.detached(priority: .userInitiated) {
                    await before?.value
                    await withCheckedContinuation { done in
                        DispatchQueue.global(qos: .userInitiated).async { close(); done.resume() }
                    }
                }
                closing = (pid, task)
                Task { [weak self] in
                    await task.value
                    if self?.closing?.pid == pid { self?.closing = nil }
                }
            }
        }
        managedRunning = false
        activeManagedModel = ""
        activeManagedPreset = nil
        activeManagedContext = ""
        isConnected = false
        liveModels = []
    }

    /// Deletes a downloaded Splash model safely via Splash's own `models.py remove`
    /// (preserving any blobs shared by other models), falling back to removing the symlink/folder.
    func deleteSharedModel(_ model: SharedModelInfo, completion: ((Bool, String) -> Void)? = nil) {
        if managedRunning && activeManagedModel == model.id {
            stopEngine()
        }
        let modelId = model.id
        let fallbackPath = model.path
        let py = Self.packagedSplashRoot.appendingPathComponent("python/bin/python3")
        let modelsScript = Self.packagedSplashRoot.appendingPathComponent("install/models.py")
        let modelsDir = Self.sharedModelsDir.path
        let supportDir = Self.splashSupportDir.path
        let hfCache = Self.hfCacheDir.path
        let stopped = closing?.task

        Task.detached(priority: .userInitiated) { [weak self] in
            await stopped?.value
            var ok = false
            var msg = ""
            if FileManager.default.isExecutableFile(atPath: py.path),
               FileManager.default.fileExists(atPath: modelsScript.path),
               model.source.lowercased().contains("splash") {
                let proc = Process()
                proc.executableURL = py
                proc.arguments = ["-I", "-B", "-u", modelsScript.path, "--models", modelsDir, "--model", modelId, "remove"]
                var env = ProcessInfo.processInfo.environment
                env["SPLASH_DATA_DIR"] = supportDir
                env["HF_HUB_CACHE"] = hfCache
                proc.environment = env
                proc.standardOutput = Pipe()
                let errPipe = Pipe()
                proc.standardError = errPipe
                do {
                    try proc.run()
                    proc.waitUntilExit()
                    ok = (proc.terminationStatus == 0)
                    let errStr = String(decoding: errPipe.fileHandleForReading.readDataToEndOfFile().prefix(200), as: UTF8.self)
                    msg = ok ? "Removed \(modelId)" : (errStr.isEmpty ? "Remove exited \(proc.terminationStatus)" : errStr)
                } catch {
                    msg = error.localizedDescription
                }
            } else {
                do {
                    try FileManager.default.removeItem(atPath: fallbackPath)
                    ok = true
                    msg = "Removed \(modelId)"
                } catch {
                    msg = error.localizedDescription
                }
            }
            let finalOK = ok
            let finalMsg = msg
            await self?.refreshSharedModels().value
            await MainActor.run { completion?(finalOK, finalMsg) }
        }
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

    /// Switches directly to `modelId` (or restarts the same model with a different `preset` or `contextOverride`).
    func switchToModel(_ modelId: String, preset: EnginePreset, port: Int = 8000, contextOverride: String? = nil, forceRestart: Bool = false) {
        let sameContext = (contextOverride == nil || activeManagedContext == contextOverride)
        if !forceRestart && activeManagedPreset == preset && sameContext && liveModels.contains(where: { $0.id == modelId }) {
            return
        }
        if managedRunning { stopEngine() }
        isConnected = false
        liveModels = []
        startEngine(modelId: modelId, preset: preset, port: port, contextOverride: contextOverride)
    }

    private func appendLog(_ chunk: String) {
        for line in chunk.components(separatedBy: "\n") where !line.isEmpty {
            logs.append(line)
        }
        if logs.count > 160 {
            logs = Array(logs.suffix(160))
        }
    }

    /// Computes unique on-disk size by deduplicating `(st_dev, st_ino)` across symlinks
    /// so HF cache `blobs/` + `snapshots/` are never double-counted.
    private nonisolated static func directorySize(_ root: URL) -> Int64 {
        let fm = FileManager.default
        guard let en = fm.enumerator(at: root.resolvingSymlinksInPath(), includingPropertiesForKeys: [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey]) else { return 0 }
        var seenPaths = Set<String>()
        var seenInodes = Set<String>()
        var total: Int64 = 0
        while let url = en.nextObject() as? URL {
            let resolved = url.resolvingSymlinksInPath()
            let rpath = resolved.path
            guard seenPaths.insert(rpath).inserted else { continue }
            var st = stat()
            if stat(rpath, &st) == 0 && (st.st_mode & S_IFMT) == S_IFREG {
                let key = "\(st.st_dev):\(st.st_ino)"
                if seenInodes.insert(key).inserted {
                    total += Int64(st.st_size)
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
