import Foundation

struct SplashCatalogEntry: Identifiable, Equatable, Sendable {
    var id: String { modelId }
    let modelId: String
    let name: String
    let minMemoryGB: Int
    let downloadGB: Int
    let about: String

    var isRecommendedForThisMac: Bool {
        minMemoryGB <= SplashCatalog.hostMemoryGB
    }

    /// The catalog's description, which Splash writes in English.
    var localizedAbout: String {
        let spanish = [
            "Newest, 1M-token context": "El más nuevo, contexto de 1M de tokens",
            "Fast all-rounder": "Rápido y versátil",
            "Agentic all-rounder": "Versátil, bueno como agente",
            "Strongest at this size, slower": "El más capaz de su tamaño, más lento",
            "Agentic, smallest download": "Bueno como agente, la descarga más pequeña"
        ]
        return L10n.t(about, spanish[about] ?? about)
    }

    /// The catalog's size is in whole decimal GB: model, vision projector and draft.
    var expectedBytes: Int64 {
        Int64(downloadGB) * 1_000_000_000
    }
}

/// Loads Splash's official `suggested-models.tsv` catalog and downloads models directly into
/// Splash's shared directories (`~/Library/Application Support/Splash/models` + `~/.cache/huggingface/hub`).
enum SplashCatalog {
    static let suggestedTSVPath = EngineManager.packagedSplashRoot.appendingPathComponent("install/suggested-models.tsv").path

    nonisolated static var hostMemoryGB: Int {
        max(8, Int((Double(ProcessInfo.processInfo.physicalMemory) / (1024.0 * 1024.0 * 1024.0)).rounded()))
    }

    nonisolated static func loadEntries() -> [SplashCatalogEntry] {
        if let raw = try? String(contentsOfFile: suggestedTSVPath, encoding: .utf8) {
            let parsed = parseTSV(raw)
            if !parsed.isEmpty { return parsed }
        }
        return fallbackEntries
    }

    nonisolated static func parseTSV(_ raw: String) -> [SplashCatalogEntry] {
        var out: [SplashCatalogEntry] = []
        for line in raw.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { continue }
            let cols = trimmed.components(separatedBy: "\t")
            guard cols.count >= 5,
                  let mem = Int(cols[2].trimmingCharacters(in: .whitespaces)),
                  let sz = Int(cols[3].trimmingCharacters(in: .whitespaces)) else { continue }
            out.append(SplashCatalogEntry(
                modelId: cols[0].trimmingCharacters(in: .whitespaces),
                name: cols[1].trimmingCharacters(in: .whitespaces),
                minMemoryGB: mem,
                downloadGB: sz,
                about: cols[4].trimmingCharacters(in: .whitespaces)
            ))
        }
        return out
    }

    /// Best variant per model family that fits inside `memoryGB` (matching the official Splash desktop app).
    nonisolated static func bestVariantPerModel(entries: [SplashCatalogEntry], memoryGB: Int = hostMemoryGB) -> [SplashCatalogEntry] {
        var bestByName: [String: SplashCatalogEntry] = [:]
        var order: [String] = []
        for e in entries where e.minMemoryGB <= memoryGB {
            if bestByName[e.name] == nil {
                order.append(e.name)
                bestByName[e.name] = e
            } else if let cur = bestByName[e.name], e.minMemoryGB > cur.minMemoryGB {
                bestByName[e.name] = e
            }
        }
        return order.compactMap { bestByName[$0] }
    }

    /// Official fallback list matching Splash 1.9.3 `suggested-models.tsv` when `Splash.app` is not yet installed.
    static let fallbackEntries: [SplashCatalogEntry] = [
        SplashCatalogEntry(modelId: "unsloth/Qwen4-35B-A3B-GGUF:UD-Q2_K_XL", name: "Qwen4-35B-A3B", minMemoryGB: 16, downloadGB: 29, about: "Newest, 1M-token context"),
        SplashCatalogEntry(modelId: "unsloth/Qwen3.6-35B-A3B-GGUF:UD-Q2_K_XL", name: "Qwen3.6-35B-A3B", minMemoryGB: 16, downloadGB: 14, about: "Fast all-rounder"),
        SplashCatalogEntry(modelId: "unsloth/Inkling-2-Mini-GGUF:UD-Q2_K_XL", name: "Inkling-2-Mini", minMemoryGB: 16, downloadGB: 11, about: "Agentic all-rounder"),
        SplashCatalogEntry(modelId: "unsloth/Qwen3.8-27B-GGUF:UD-IQ3_XXS", name: "Qwen3.8-27B", minMemoryGB: 24, downloadGB: 16, about: "Strongest at this size, slower"),
        SplashCatalogEntry(modelId: "prism-ml/Ternary-Bonsai-2.5-27B-GGUF:PQ2_0", name: "Ternary-Bonsai-2.5-27B", minMemoryGB: 24, downloadGB: 12, about: "Agentic, smallest download"),
        SplashCatalogEntry(modelId: "unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_M", name: "Qwen4-35B-A3B", minMemoryGB: 24, downloadGB: 37, about: "Newest, 1M-token context")
    ]

    /// Downloads & prepares an official Splash model directly via Splash's own `install/models.py prepare`
    /// and turns its JSON progress into `DM_PROG` lines.
    nonisolated static func downloadModel(
        _ entry: SplashCatalogEntry,
        onLog: @escaping @Sendable (String) -> Void
    ) async -> (ok: Bool, message: String) {
        let splashRoot = EngineManager.packagedSplashRoot
        let py = splashRoot.appendingPathComponent("python/bin/python3")
        let modelsScript = splashRoot.appendingPathComponent("install/models.py")
        guard FileManager.default.isExecutableFile(atPath: py.path),
              FileManager.default.fileExists(atPath: modelsScript.path) else {
            return (false, L10n.t("Install Splash.app first (/Applications/Splash.app).", "Instala Splash.app primero (/Applications/Splash.app)."))
        }

        let splashSupport = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Splash")
        let modelsDir = splashSupport.appendingPathComponent("models")
        let hfCache = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cache/huggingface/hub")
        try? FileManager.default.createDirectory(at: modelsDir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: hfCache, withIntermediateDirectories: true)

        var env = ProcessInfo.processInfo.environment
        env["SPLASH_DATA_DIR"] = splashSupport.path
        env["HF_HUB_CACHE"] = hfCache.path
        env["HF_XET_HIGH_PERFORMANCE"] = "1"
        env["HF_HUB_VERBOSITY"] = "error"
        env["HF_HUB_DISABLE_TELEMETRY"] = "1"
        env["PYTHONUNBUFFERED"] = "1"

        let result = await runPrepare(
            executable: py,
            arguments: [
                "-I", "-B", "-u", "-c", ModelDownloadScript.splash,
                modelsScript.path, partialsDir(for: entry.modelId).path,
                "--models", modelsDir.path,
                "--model", entry.modelId,
                "prepare", "--json-progress"
            ],
            environment: env,
            owner: .download("splash:\(entry.modelId)"),
            expectedBytes: entry.expectedBytes,
            onLog: onLog
        )
        if result.ok { removePartials(for: entry.modelId) }
        return result.ok ? (true, L10n.t("\(entry.name) ready in Splash/models/", "\(entry.name) listo en Splash/models/")) : (false, result.message)
    }

    /// Unfinished files of language models, kept out of the Hugging Face cache because Splash deletes them there.
    nonisolated static var partialsRoot: URL {
        AgentStore.stateDir.appendingPathComponent("partial-downloads", isDirectory: true)
    }

    nonisolated static func partialsDir(for modelId: String) -> URL {
        let name = modelId.replacingOccurrences(of: "/", with: "--").replacingOccurrences(of: ":", with: "--")
        return partialsRoot.appendingPathComponent(name, isDirectory: true)
    }

    nonisolated static func removePartials(for modelId: String) {
        try? FileManager.default.removeItem(at: partialsDir(for: modelId))
    }

    /// Deletes downloads nobody continued: those without a write for `age` seconds.
    nonisolated static func removeAbandonedPartials(olderThan age: TimeInterval) {
        let fm = FileManager.default
        let key = URLResourceKey.contentModificationDateKey
        for dir in (try? fm.contentsOfDirectory(at: partialsRoot, includingPropertiesForKeys: nil)) ?? [] {
            let files = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [key])) ?? []
            let last = (files + [dir]).compactMap { try? $0.resourceValues(forKeys: [key]).contentModificationDate }.max()
            if let last, Date().timeIntervalSince(last) > age { try? fm.removeItem(at: dir) }
        }
    }

    /// Runs Splash's installer, reporting its progress as it arrives. On failure `message` is Splash's own explanation.
    nonisolated static func runPrepare(
        executable: URL,
        arguments: [String],
        environment: [String: String],
        owner: ActiveSubprocessRegistry.Owner,
        expectedBytes: Int64,
        onLog: @escaping @Sendable (String) -> Void
    ) async -> (ok: Bool, message: String) {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .utility).async {
                let proc = Process()
                proc.executableURL = executable
                proc.arguments = arguments
                proc.environment = environment
                // A program does not take the priority of the queue that opens it.
                proc.qualityOfService = .utility
                let outPipe = Pipe(), errPipe = Pipe()
                proc.standardOutput = outPipe
                proc.standardError = errPipe
                do {
                    try proc.run()
                } catch {
                    cont.resume(returning: (false, error.localizedDescription))
                    return
                }
                ActiveSubprocessRegistry.register(proc, owner: owner)

                var errData = Data()
                let errDone = DispatchGroup()
                DispatchQueue.global(qos: .utility).async(group: errDone) {
                    errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                }

                // Splash prints only when bytes arrive, so a timer refreshes the speed of a stalled download.
                let queue = DispatchQueue(label: "darkmatter.splash-download")
                var progress = SplashDownloadProgress(expectedBytes: expectedBytes)
                var lastReport = ""
                let timer = DispatchSource.makeTimerSource(queue: queue)
                timer.schedule(deadline: .now() + 0.5, repeating: 0.5)
                timer.setEventHandler {
                    guard let line = progress.report(at: Date()), line != lastReport else { return }
                    lastReport = line
                    onLog(line)
                }
                timer.resume()

                var pending = Data()
                func consume(_ line: Data) {
                    let text = String(decoding: line, as: UTF8.self)
                    queue.sync { progress.consume(text) }
                    if text.contains("waiting") && !text.hasPrefix("{") {
                        onLog(L10n.t("Waiting for another Splash download…", "Esperando otra descarga de Splash…"))
                    }
                }
                while true {
                    let chunk = outPipe.fileHandleForReading.availableData
                    if chunk.isEmpty { break }
                    pending.append(chunk)
                    while let end = pending.firstIndex(of: 0x0A) {
                        consume(pending.subdata(in: pending.startIndex..<end))
                        pending.removeSubrange(pending.startIndex...end)
                    }
                }
                if !pending.isEmpty { consume(pending) }

                proc.waitUntilExit()
                errDone.wait()
                ActiveSubprocessRegistry.unregister(proc)
                let failure: String? = queue.sync {
                    timer.cancel()
                    return progress.failure
                }

                if proc.terminationStatus == 0 {
                    onLog("DM_PROG|\(expectedBytes)|\(expectedBytes)|1.0000|0")
                    cont.resume(returning: (true, ""))
                    return
                }
                let lastError = String(decoding: errData, as: UTF8.self)
                    .split(separator: "\n").last.map(String.init)
                let message = failure ?? lastError ?? L10n.t("Download failed (exit \(proc.terminationStatus)).", "La descarga falló (código \(proc.terminationStatus)).")
                cont.resume(returning: (false, String(message.prefix(200))))
            }
        }
    }
}

/// Adds up the progress Splash reports for each repository of a model (weights, projector, draft).
struct SplashDownloadProgress {
    private struct Part {
        var done: Int64
        var total: Int64
        /// Bytes that were on disk before this download, which say nothing about its speed.
        var held: Int64
    }

    private struct Event: Decodable {
        let event: String
        var repo: String?
        var done: Int64?
        var total: Int64?
        var kind: String?
        var message: String?
    }

    let expectedBytes: Int64
    private(set) var failure: String?
    private var parts: [String: Part] = [:]
    /// Bytes an earlier attempt left, until the event that includes them arrives.
    private var resumed: [String: Int64] = [:]
    private var samples: [(time: Date, received: Int64)] = []

    init(expectedBytes: Int64) {
        self.expectedBytes = expectedBytes
    }

    /// Takes one line of `models.py prepare --json-progress`; other text is ignored.
    mutating func consume(_ line: String) {
        guard line.hasPrefix("{"), let event = try? JSONDecoder().decode(Event.self, from: Data(line.utf8)) else { return }
        if event.event == "error" {
            failure = event.kind == "interrupted"
                ? L10n.t("Interrupted. Retry to continue where it stopped.", "Se interrumpió. Reintenta para continuar donde quedó.")
                : event.message
        } else if event.event == "resumed", let repo = event.repo {
            resumed[repo] = event.done
        } else if event.event == "download", let repo = event.repo, let done = event.done, let total = event.total {
            // One repository can be fetched in several batches, told apart by their size.
            let key = "\(repo)|\(total)"
            var part = parts[key] ?? Part(done: done, total: total, held: done)
            if let extra = resumed[repo], done - part.done >= extra {
                part.held += extra
                resumed[repo] = nil
            }
            part.done = done
            parts[key] = part
        }
    }

    /// A `DM_PROG` line with everything on disk so far and the speed of the last 5 seconds; nil before the first event.
    mutating func report(at now: Date) -> String? {
        guard !parts.isEmpty else { return nil }
        let done = parts.values.reduce(0) { $0 + $1.done }
        let total = max(expectedBytes, parts.values.reduce(0) { $0 + $1.total })
        let received = parts.values.reduce(0) { $0 + $1.done - $1.held }
        samples.removeAll { now.timeIntervalSince($0.time) > 5 }
        samples.append((now, received))
        let first = samples[0]
        let elapsed = now.timeIntervalSince(first.time)
        let speed = elapsed > 0 ? max(0, Double(received - first.received) / elapsed) : 0
        let fraction = min(0.99, Double(done) / Double(max(1, total)))
        return "DM_PROG|\(done)|\(total)|\(String(format: "%.4f", fraction))|\(Int(speed))"
    }
}
