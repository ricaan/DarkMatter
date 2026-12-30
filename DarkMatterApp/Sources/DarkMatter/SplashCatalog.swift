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

    var expectedBytes: Int64 {
        Int64(downloadGB) * 1024 * 1024 * 1024
    }
}

/// Loads Splash's official `suggested-models.tsv` catalog and downloads models directly into
/// Splash's shared directories (`~/Library/Application Support/Splash/models` + `~/.cache/huggingface/hub`).
enum SplashCatalog {
    static let suggestedTSVPath = "/Applications/Splash.app/Contents/Resources/splash/install/suggested-models.tsv"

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
    /// using `HF_XET_HIGH_PERFORMANCE=1` and emits rolling byte-level `DM_PROG` telemetry.
    nonisolated static func downloadModel(
        _ entry: SplashCatalogEntry,
        onLog: @escaping @Sendable (String) -> Void
    ) async -> (ok: Bool, message: String) {
        let splashRoot = URL(fileURLWithPath: "/Applications/Splash.app/Contents/Resources/splash")
        let py = splashRoot.appendingPathComponent("python/bin/python3")
        let modelsScript = splashRoot.appendingPathComponent("install/models.py")
        guard FileManager.default.isExecutableFile(atPath: py.path),
              FileManager.default.fileExists(atPath: modelsScript.path) else {
            return (false, "Install Splash.app first (/Applications/Splash.app).")
        }

        let splashSupport = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Splash")
        let modelsDir = splashSupport.appendingPathComponent("models")
        let hfCache = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cache/huggingface/hub")
        try? FileManager.default.createDirectory(at: modelsDir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: hfCache, withIntermediateDirectories: true)

        let totalBytes = entry.expectedBytes
        let baselineBytes = dirBytes(hfCache)

        let result: (exitCode: Int, stderr: String) = await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = py
                proc.arguments = [
                    "-I", "-B", "-u", modelsScript.path,
                    "--models", modelsDir.path,
                    "--model", entry.modelId,
                    "prepare"
                ]
                var env = ProcessInfo.processInfo.environment
                env["SPLASH_DATA_DIR"] = splashSupport.path
                env["HF_HUB_CACHE"] = hfCache.path
                env["HF_XET_HIGH_PERFORMANCE"] = "1"
                env["HF_XET_NUM_CONCURRENT_RANGE_GETS"] = "16"
                env["HF_HUB_VERBOSITY"] = "error"
                env["HF_HUB_DISABLE_TELEMETRY"] = "1"
                env["PYTHONUNBUFFERED"] = "1"
                proc.environment = env

                let errPipe = Pipe()
                proc.standardOutput = Pipe()
                proc.standardError = errPipe

                var errBuf = Data()
                let lock = NSLock()
                errPipe.fileHandleForReading.readabilityHandler = { h in
                    let d = h.availableData
                    guard !d.isEmpty else { return }
                    lock.lock(); errBuf.append(d); lock.unlock()
                }

                do {
                    try proc.run()
                } catch {
                    errPipe.fileHandleForReading.readabilityHandler = nil
                    cont.resume(returning: (-1, error.localizedDescription))
                    return
                }
                ActiveSubprocessRegistry.register(proc)

                // Rolling 4-second byte monitor against HF cache growth
                let t0 = Date()
                var samples: [(Date, Int64)] = [(t0, 0)]
                while proc.isRunning {
                    Thread.sleep(forTimeInterval: 0.6)
                    let cur = max(0, dirBytes(hfCache) - baselineBytes)
                    let now = Date()
                    samples.append((now, cur))
                    samples = samples.filter { now.timeIntervalSince($0.0) <= 5.0 }
                    let oldest = samples.first ?? (t0, 0)
                    let dt = max(0.25, now.timeIntervalSince(oldest.0))
                    let speed = max(0.0, Double(cur - oldest.1) / dt)
                    let pct = min(0.99, Double(cur) / Double(max(1, totalBytes)))
                    onLog("DM_PROG|\(cur)|\(totalBytes)|\(String(format: "%.4f", pct))|\(Int(speed))")
                }

                proc.waitUntilExit()
                errPipe.fileHandleForReading.readabilityHandler = nil
                ActiveSubprocessRegistry.unregister(proc)

                lock.lock()
                let errStr = String(decoding: errBuf.suffix(1200), as: UTF8.self)
                lock.unlock()
                cont.resume(returning: (Int(proc.terminationStatus), errStr))
            }
        }

        if result.exitCode == 0 {
            onLog("DM_PROG|\(totalBytes)|\(totalBytes)|1.0000|0")
            return (true, "\(entry.name) ready in Splash/models/")
        }
        let hint = result.stderr.isEmpty ? "Download failed (exit \(result.exitCode))." : String(result.stderr.prefix(140))
        return (false, hint)
    }

    private nonisolated static func dirBytes(_ root: URL) -> Int64 {
        let fm = FileManager.default
        guard let en = fm.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]) else { return 0 }
        var total: Int64 = 0
        while let url = en.nextObject() as? URL {
            if let vals = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
               vals.isRegularFile == true, let sz = vals.fileSize {
                total += Int64(sz)
            }
        }
        return total
    }
}
