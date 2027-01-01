import AppKit
import Foundation

enum ImageGenProvider: String, CaseIterable, Identifiable, Codable, Sendable {
    case local = "local"
    case openai = "openai"
    case gemini = "gemini"
    case custom = "custom"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .local:  return "Local (mflux / Draw Things)"
        case .openai: return "OpenAI (ChatGPT)"
        case .gemini: return "Google Gemini"
        case .custom: return "Custom API"
        }
    }

    /// Who receives the description of the image, or nil when it stays on this Mac.
    func service(_ config: ImageGenConfig) -> String? {
        switch self {
        case .local: return nil
        case .openai: return "OpenAI"
        case .gemini: return "Gemini"
        case .custom: return URL(string: config.customBaseURL)?.host ?? "Custom API"
        }
    }
}

enum LocalImageModel: String, CaseIterable, Identifiable, Codable, Sendable {
    case flux2Klein4B = "flux2-klein-4b"
    case zImageTurbo = "z-image-turbo"
    case schnell = "schnell"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .flux2Klein4B: return "FLUX.2-klein-4B (4-bit)"
        case .zImageTurbo:  return "Z-Image-Turbo (4-bit)"
        case .schnell:      return "FLUX.1-schnell (4-bit)"
        }
    }

    /// The size is already in the download button, or in the description once it is here.
    var badge: String? { self == .flux2Klein4B ? L10n.t("Recommended", "Recomendado") : nil }

    var hfRepo: String {
        switch self {
        case .flux2Klein4B: return "mflux-community/flux2-klein-4b-mflux-q4"
        case .zImageTurbo:  return "mflux-community/z-image-turbo-mflux-q4"
        case .schnell:      return "mflux-community/flux-1-schnell-mflux-q4"
        }
    }

    var expectedBytes: Int64 {
        switch self {
        case .flux2Klein4B: return Int64(4.30 * 1024 * 1024 * 1024)
        case .zImageTurbo:  return Int64(5.51 * 1024 * 1024 * 1024)
        case .schnell:      return Int64(8.96 * 1024 * 1024 * 1024)
        }
    }

    var expectedSizeLabel: String {
        switch self {
        case .flux2Klein4B: return "4.3 GB"
        case .zImageTurbo:  return "5.5 GB"
        case .schnell:      return "9.0 GB"
        }
    }

    var folderName: String {
        switch self {
        case .flux2Klein4B: return "flux2-klein-4b-q4"
        case .zImageTurbo:  return "z-image-turbo-q4"
        case .schnell:      return "schnell-q4"
        }
    }

    var binaryName: String {
        switch self {
        case .flux2Klein4B: return "mflux-generate-flux2"
        case .zImageTurbo:  return "mflux-generate-z-image-turbo"
        case .schnell:      return "mflux-generate"
        }
    }

    var requiresHFToken: Bool {
        false
    }

    var subtitle: String {
        switch self {
        case .flux2Klein4B: return L10n.t("Pre-quantized 4-bit · Fast 4-step FLUX 4B, ideal for 16GB M4 (no token needed)", "4 bits · FLUX 4B rápido en 4 pasos, ideal para M4 de 16 GB (sin token)")
        case .zImageTurbo:  return L10n.t("Pre-quantized 4-bit · Fast distilled model with SSD streaming support", "4 bits · Modelo destilado rápido que puede leer del SSD")
        case .schnell:      return L10n.t("Pre-quantized 4-bit · Classic FLUX.1 schnell (ungated 4-bit weights)", "4 bits · FLUX.1 schnell clásico (sin acceso restringido)")
        }
    }
}

struct ImageGenConfig: Codable, Equatable, Sendable {
    var provider: ImageGenProvider = .local
    var localModel: LocalImageModel = .flux2Klein4B
    var defaultSize: Int = 512
    var defaultSteps: Int = 4
    var openaiModel: String = "gpt-image-1"
    var geminiModel: String = "gemini-2.5-flash-image"
    var customBaseURL: String = ""
    var customModel: String = ""

    static let `default` = ImageGenConfig()
}

struct ImageGenProgressUpdate: Sendable {
    let fraction: Double
    let stage: String
    var etaSeconds: Int? = nil
}

/// On-demand, zero-idle-RAM image generation engine (local `mflux` / Draw Things + optional cloud APIs).
/// Local models live directly inside Splash's default models folder (`~/Library/Application Support/Splash/models/image-gen/`).
enum ImageGenerator {
    static let keychainOpenAI = "openai_api_key"
    static let keychainGemini = "gemini_api_key"
    static let keychainCustom = "custom_api_key"
    static let keychainHF = "hf_token"

    nonisolated static var splashModelsImageDir: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Splash/models/image-gen")
    }

    nonisolated static var customVenvDir: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Splash/DarkMatter/image-gen-venv")
    }

    nonisolated static var hfCacheDirPath: String {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".cache/huggingface/hub").path
    }

    nonisolated static func localModelDir(for model: LocalImageModel) -> URL {
        splashModelsImageDir.appendingPathComponent(model.folderName)
    }

    nonisolated static func isModelDownloaded(_ model: LocalImageModel) -> Bool {
        let dir = localModelDir(for: model)
        return isModelDirectoryComplete(dir, expectedBytes: model.expectedBytes)
    }

    /// Requires at least one `.safetensors` file, zero `.part` files, and >= 85% of expected size
    /// so partial/aborted downloads are never mistaken for ready models.
    nonisolated static func isModelDirectoryComplete(_ dir: URL, expectedBytes: Int64) -> Bool {
        let fm = FileManager.default
        guard fm.fileExists(atPath: dir.path),
              let en = fm.enumerator(at: dir, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]) else {
            return false
        }
        var total: Int64 = 0
        var hasSafetensors = false
        while let url = en.nextObject() as? URL {
            let name = url.lastPathComponent.lowercased()
            if name.hasSuffix(".part") || name.hasSuffix(".incomplete") { return false }
            if name.hasSuffix(".safetensors") { hasSafetensors = true }
            if let vals = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
               vals.isRegularFile == true,
               let sz = vals.fileSize {
                total += Int64(sz)
            }
        }
        let minRequired = Int64(Double(expectedBytes) * 0.85)
        return hasSafetensors && total >= minRequired
    }

    nonisolated static func modelDiskSize(_ model: LocalImageModel) -> Int64 {
        let dir = localModelDir(for: model)
        guard FileManager.default.fileExists(atPath: dir.path) else { return 0 }
        return directorySize(dir)
    }

    nonisolated static func deleteModel(_ model: LocalImageModel) {
        try? FileManager.default.removeItem(at: localModelDir(for: model))
    }

    /// Automatically removes incomplete/aborted image-gen model folders (`.part` / `.incomplete` / < 85% complete)
    /// and unreferenced partial Hugging Face cache repos (never touching installed Splash models, `dflash` drafts,
    /// complete weights, or folders currently downloading).
    @discardableResult
    nonisolated static func cleanupIncompleteModels(
        imageModelsDir: URL = splashModelsImageDir,
        hfCacheDir: URL = URL(fileURLWithPath: hfCacheDirPath),
        splashModelsDir: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Splash/models"),
        activeImageModelFolders: Set<String> = [],
        skipHFCache: Bool = false,
        cleanImageModels: Bool = true,
        keepPartialsNewerThan keepAge: TimeInterval = 0
    ) -> (removedPaths: [String], reclaimedBytes: Int64) {
        let fm = FileManager.default
        var removed: [String] = []
        var reclaimed: Int64 = 0

        // A recent partial download can still be resumed, so it is not junk yet.
        func isResumable(_ dir: URL) -> Bool {
            guard keepAge > 0 else { return false }
            let limit = Date().addingTimeInterval(-keepAge)
            let key: Set<URLResourceKey> = [.contentModificationDateKey]
            if let d = try? dir.resourceValues(forKeys: key).contentModificationDate, d > limit { return true }
            guard let en = fm.enumerator(at: dir, includingPropertiesForKeys: Array(key)) else { return false }
            while let f = en.nextObject() as? URL {
                if let d = try? f.resourceValues(forKeys: key).contentModificationDate, d > limit { return true }
            }
            return false
        }

        // 1. Clean incomplete folders in Splash/models/image-gen/
        if cleanImageModels, let dirs = try? fm.contentsOfDirectory(at: imageModelsDir, includingPropertiesForKeys: [.isDirectoryKey]) {
            for dir in dirs {
                let name = dir.lastPathComponent
                if name.hasPrefix(".") || activeImageModelFolders.contains(name) { continue }
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue else { continue }
                let expected = LocalImageModel.allCases.first(where: { $0.folderName == name })?.expectedBytes
                    ?? Int64(500 * 1024 * 1024)
                if !isModelDirectoryComplete(dir, expectedBytes: expected), !isResumable(dir) {
                    let sz = directorySize(dir)
                    if (try? fm.removeItem(at: dir)) != nil {
                        removed.append(dir.path)
                        reclaimed += sz
                    }
                }
            }
        }

        // 2. Clean unreferenced partial/stub repos in ~/.cache/huggingface/hub/
        if !skipHFCache && activeImageModelFolders.isEmpty {
            // Protect every owner/repo installed in Splash/models/
            var protectedPrefixes = Set<String>()
            if let owners = try? fm.contentsOfDirectory(at: splashModelsDir, includingPropertiesForKeys: [.isDirectoryKey]) {
                for owner in owners {
                    let oName = owner.lastPathComponent
                    if oName.hasPrefix(".") || oName.lowercased() == "image-gen" { continue }
                    guard let models = try? fm.contentsOfDirectory(at: owner, includingPropertiesForKeys: [.isDirectoryKey]) else { continue }
                    for m in models where !m.lastPathComponent.hasPrefix(".") {
                        let baseRepo = m.lastPathComponent.components(separatedBy: ":").first ?? m.lastPathComponent
                        protectedPrefixes.insert("models--\(oName)--\(baseRepo)".lowercased())
                    }
                }
            }

            let locksDir = hfCacheDir.appendingPathComponent(".locks")
            if let repos = try? fm.contentsOfDirectory(at: hfCacheDir, includingPropertiesForKeys: [.isDirectoryKey]) {
                for repo in repos {
                    let name = repo.lastPathComponent
                    guard name.hasPrefix("models--") else { continue }
                    let lower = name.lowercased()
                    if lower.contains("dflash") || protectedPrefixes.contains(lower) { continue }

                    var hasIncomplete = false
                    var hasWeights = false
                    var size: Int64 = 0
                    if let en = fm.enumerator(at: repo, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]) {
                        while let f = en.nextObject() as? URL {
                            let fn = f.lastPathComponent.lowercased()
                            if fn.hasSuffix(".incomplete") || fn.hasSuffix(".part") {
                                hasIncomplete = true
                            }
                            if fn.hasSuffix(".gguf") || fn.hasSuffix(".safetensors") {
                                hasWeights = true
                            }
                            if let vals = try? f.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                               vals.isRegularFile == true, let sz = vals.fileSize {
                                size += Int64(sz)
                            }
                        }
                    }

                    let isEmptyStub = !hasWeights && size < 50 * 1024 * 1024
                    if (hasIncomplete || isEmptyStub) && !isResumable(repo) {
                        if (try? fm.removeItem(at: repo)) != nil {
                            removed.append(repo.path)
                            reclaimed += size
                            let lockEntry = locksDir.appendingPathComponent(name)
                            if fm.fileExists(atPath: lockEntry.path) {
                                try? fm.removeItem(at: lockEntry)
                            }
                        }
                    }
                }
            }
        }

        return (removed, reclaimed)
    }

    nonisolated static func findMfluxBinary(named name: String = "mflux-generate") -> String? {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        let candidates = [
            "\(customVenvDir.path)/bin/\(name)",
            "\(home)/.local/bin/\(name)",
            "/opt/homebrew/bin/\(name)",
            "/usr/local/bin/\(name)"
        ]
        for path in candidates where fm.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }

    nonisolated static func findUvBinary() -> String? {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        for path in ["/opt/homebrew/bin/uv", "/usr/local/bin/uv", "\(home)/.local/bin/uv"] {
            if fm.isExecutableFile(atPath: path) { return path }
        }
        return nil
    }

    nonisolated static func isLocalHTTPListening(port: Int = 7860) async -> Bool {
        guard let url = URL(string: "http://127.0.0.1:\(port)/sdapi/v1/sd-models") else { return false }
        var req = URLRequest(url: url, timeoutInterval: 0.45)
        req.httpMethod = "GET"
        do {
            let (_, resp) = try await URLSession.shared.data(for: req)
            return (resp as? HTTPURLResponse).map { (200...499).contains($0.statusCode) } ?? false
        } catch {
            return false
        }
    }

    nonisolated static func detectStatus(config: ImageGenConfig = .default) async -> (available: Bool, backend: String, detail: String) {
        switch config.provider {
        case .openai:
            let has = KeychainHelper.hasKey(account: keychainOpenAI)
            return (has, "OpenAI (\(config.openaiModel))", has ? L10n.t("API key stored in Keychain", "API key guardada en el Llavero") : L10n.t("Add your OpenAI API key in Image Generation settings", "Agrega tu API key de OpenAI en Ajustes de imágenes"))
        case .gemini:
            let has = KeychainHelper.hasKey(account: keychainGemini)
            return (has, "Google Gemini (\(config.geminiModel))", has ? L10n.t("API key stored in Keychain", "API key guardada en el Llavero") : L10n.t("Add your Gemini API key in Image Generation settings", "Agrega tu API key de Gemini en Ajustes de imágenes"))
        case .custom:
            let ok = !config.customBaseURL.trimmingCharacters(in: .whitespaces).isEmpty && KeychainHelper.hasKey(account: keychainCustom)
            return (ok, "Custom API", ok ? config.customBaseURL : L10n.t("Configure Base URL & API key in Image Generation settings", "Configura la URL y la API key en Ajustes de imágenes"))
        case .local:
            if let bin = findMfluxBinary(named: config.localModel.binaryName) {
                let saved = isModelDownloaded(config.localModel)
                return (true, "mflux · \(config.localModel.displayName)", saved ? L10n.t("Model ready in Splash/models/image-gen", "Modelo listo en Splash/models/image-gen") : L10n.t("mflux installed (\(bin)). Download model in Settings → Image Generation.", "mflux instalado (\(bin)). Descarga el modelo en Ajustes → Generar imágenes."))
            }
            if await isLocalHTTPListening(port: 7860) {
                return (true, "Draw Things / SD API", "http://127.0.0.1:7860")
            }
            return (false, L10n.t("Not installed", "No instalado"), L10n.t("Open Settings → Image Generation to install mflux & download a model into Splash's models folder.", "Abre Ajustes → Generar imágenes para instalar mflux y descargar un modelo en la carpeta de Splash."))
        }
    }

    /// Installs `uv` (via Homebrew if needed) and `mflux` inside an isolated Python 3.12 venv.
    nonisolated static func installMfluxRuntime(onLog: @escaping @Sendable (String) -> Void) async -> (ok: Bool, message: String) {
        onLog(L10n.t("Checking uv…", "Buscando uv…"))
        var uvPath = findUvBinary()
        if uvPath == nil {
            let brew = FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/brew") ? "/opt/homebrew/bin/brew" : "/usr/local/bin/brew"
            guard FileManager.default.isExecutableFile(atPath: brew) else {
                return (false, L10n.t("Homebrew not found. Install uv manually (`curl -LsSf https://astral.sh/uv/install.sh | sh`).", "No se encontró Homebrew. Instala uv a mano (`curl -LsSf https://astral.sh/uv/install.sh | sh`)."))
            }
            onLog(L10n.t("Installing uv via Homebrew…", "Instalando uv con Homebrew…"))
            let brewRes = await runSubprocess(executable: brew, args: ["install", "uv"], cwd: FileManager.default.homeDirectoryForCurrentUser, timeoutSecs: 180, owner: .download("mflux-runtime"), onLog: onLog)
            if brewRes.exitCode != 0 {
                return (false, L10n.t("Failed to install uv (exit \(brewRes.exitCode)).", "No se pudo instalar uv (código \(brewRes.exitCode))."))
            }
            uvPath = findUvBinary()
        }
        guard let uv = uvPath else {
            return (false, L10n.t("Could not locate uv after installation.", "No se encontró uv después de instalarlo."))
        }

        try? FileManager.default.createDirectory(at: customVenvDir.deletingLastPathComponent(), withIntermediateDirectories: true)
        onLog(L10n.t("Creating isolated Python 3.12 environment…", "Creando un entorno aislado de Python 3.12…"))
        let venvRes = await runSubprocess(executable: uv, args: ["venv", "--python", "3.12", customVenvDir.path], cwd: customVenvDir.deletingLastPathComponent(), timeoutSecs: 120, owner: .download("mflux-runtime"), onLog: onLog)
        if venvRes.exitCode != 0 {
            return (false, L10n.t("Failed creating venv (exit \(venvRes.exitCode)).", "No se pudo crear el entorno (código \(venvRes.exitCode))."))
        }

        let pyBin = customVenvDir.appendingPathComponent("bin/python").path
        onLog(L10n.t("Installing mflux + MLX…", "Instalando mflux y MLX…"))
        let pipRes = await runSubprocess(executable: uv, args: ["pip", "install", "--python", pyBin, "mflux"], cwd: customVenvDir, timeoutSecs: 300, owner: .download("mflux-runtime"), onLog: onLog)
        if pipRes.exitCode == 0 && findMfluxBinary(named: "mflux-generate-flux2") != nil {
            return (true, L10n.t("mflux installed cleanly (0 MB resident while idle).", "mflux instalado (0 MB en reposo)."))
        }
        return (false, L10n.t("mflux installation failed (exit \(pipRes.exitCode)).", "La instalación de mflux falló (código \(pipRes.exitCode))."))
    }

    /// Downloads a pre-quantized 4-bit mflux model directly into Splash's default models directory
    /// over 8 parallel HTTPS connections (resumes finished segments, verifies SHA-256, live `DM_PROG` telemetry).
    nonisolated static func downloadLocalModel(
        _ model: LocalImageModel,
        hfToken: String?,
        onLog: @escaping @Sendable (String) -> Void
    ) async -> (ok: Bool, message: String) {
        let pyBin = customVenvDir.appendingPathComponent("bin/python").path
        guard FileManager.default.isExecutableFile(atPath: pyBin) else {
            return (false, L10n.t("Install the mflux runtime first.", "Instala mflux primero."))
        }
        try? FileManager.default.createDirectory(at: splashModelsImageDir, withIntermediateDirectories: true)
        let dest = localModelDir(for: model)
        try? FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)

        var extraEnv: [String: String] = [
            "PYTHONUNBUFFERED": "1",
            "HF_HUB_VERBOSITY": "error",
            "HF_HUB_DISABLE_TELEMETRY": "1"
        ]
        if let tok = hfToken?.trimmingCharacters(in: .whitespacesAndNewlines), !tok.isEmpty {
            extraEnv["HF_TOKEN"] = tok
            extraEnv["HUGGING_FACE_HUB_TOKEN"] = tok
        }

        let args = ["-c", ModelDownloadScript.python, model.hfRepo, dest.path, "\(model.expectedBytes)"]
        let res = await runSubprocess(executable: pyBin, args: args, cwd: splashModelsImageDir, timeoutSecs: 24 * 3600, extraEnv: extraEnv, owner: .download("model:\(model.rawValue)"), onLog: onLog)
        if res.exitCode == 0 && isModelDownloaded(model) {
            let sz = EngineManager.humanBytes(modelDiskSize(model))
            return (true, L10n.t("Saved \(model.displayName) (\(sz))", "\(model.displayName) guardado (\(sz))"))
        }
        let errHint = res.stderr.contains("401") || res.stderr.contains("403") || res.stderr.contains("gated")
            ? L10n.t("Authentication required. Add an HF token in Settings.", "Hace falta autenticarse. Agrega un token de HF en Ajustes.")
            : L10n.t("Interrupted. Retry to continue where it stopped.", "Se interrumpió. Reintenta para continuar donde quedó.")
        return (false, errHint)
    }

    /// Builds memory-safe `mflux` CLI args tuned for M4 16GB unified memory.
    nonisolated static func buildMfluxArgs(
        prompt: String,
        outputPath: String,
        width: Int = 512,
        height: Int = 512,
        steps: Int = 4,
        model: String = "flux2-klein-4b",
        localPath: String? = nil,
        seed: Int? = nil,
        photo: String? = nil
    ) -> [String] {
        let safeW = max(256, min(1024, (width / 16) * 16))
        let safeH = max(256, min(1024, (height / 16) * 16))
        let safeSteps = max(2, min(8, steps))

        var args: [String] = []
        if let localPath, !localPath.isEmpty {
            args += ["--model", localPath]
        } else {
            args += ["--model", model, "--quantize", "4"]
        }
        args += [
            "--prompt", prompt,
            "--steps", "\(safeSteps)",
            "--width", "\(safeW)",
            "--height", "\(safeH)",
            "--low-ram",
            "--mlx-cache-limit-gb", "6",
            "--output", outputPath
        ]
        if let seed, seed >= 0 {
            args += ["--seed", "\(seed)"]
        }
        if let photo { args += ["--image-paths", photo] }
        return args
    }

    /// The model that edits photos, and its program.
    nonisolated static let editModel = LocalImageModel.flux2Klein4B
    nonisolated static let editBinary = "mflux-generate-flux2-edit"

    /// The size of an edited photo: the same shape, in the multiples of 16 the model needs.
    nonisolated static func editSize(width: Int, height: Int, longest: Int) -> (width: Int, height: Int) {
        guard width > 0, height > 0 else { return (longest, longest) }
        let scale = Double(min(1024, max(768, longest))) / Double(max(width, height))
        func side(_ value: Int) -> Int { max(256, Int((Double(value) * scale / 16).rounded()) * 16) }
        return (side(width), side(height))
    }

    /// Takes the chat model out of memory before `mflux` loads its own; Splash loads it again on the next request.
    /// Returns false when a running engine still holds its weights.
    nonisolated static func releaseSplashMemory(splashURL: String, attempts: Int = 5) async -> Bool {
        let base = splashURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(base)/v1/memory/release") else { return true }
        var req = URLRequest(url: url, timeoutInterval: 6.0)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer darkmatter-local", forHTTPHeaderField: "Authorization")
        req.httpBody = Data("{}".utf8)
        for attempt in 1...max(1, attempts) {
            do {
                let (data, _) = try await URLSession.shared.data(for: req)
                let reply = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
                if reply?["released"] as? Bool == true { return true }
            } catch let error as URLError where error.code == .cannotConnectToHost {
                return true // No engine, so no model in memory.
            } catch {}
            if Task.isCancelled { return false }
            if attempt < attempts { try? await Task.sleep(nanoseconds: 1_000_000_000) }
        }
        return false
    }

    nonisolated static func generate(
        args: [String: Any],
        workspace: URL,
        splashURL: String,
        config: ImageGenConfig = .default,
        onProgress: (@Sendable (ImageGenProgressUpdate) -> Void)? = nil
    ) async -> ToolExecutionResult {
        let prompt = ((args["prompt"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else {
            return ToolExecutionResult(ok: false, contentJSON: #"{"error":"Missing prompt parameter."}"#, summary: "Missing prompt", errorText: "Missing prompt")
        }
        // Only the app fills in "photo_path". Photos are edited on this Mac, whichever service creates the pictures.
        let photo = args["photo_path"] as? String
        if let reason = photo == nil ? ImageSafety.blocked(prompt) : ImageSafety.blockedEdit(prompt) {
            return ToolExecutionResult(ok: false, contentJSON: ToolEngine.jsonString(["error": reason, "do_not_retry": true]), summary: reason, errorText: reason)
        }

        var width = (args["width"] as? Int) ?? config.defaultSize
        var height = (args["height"] as? Int) ?? config.defaultSize
        if let photo {
            guard let image = NSImageRep(contentsOf: URL(fileURLWithPath: photo)) else {
                let text = L10n.t("The photo could not be opened.", "No se pudo abrir la foto.")
                return ToolExecutionResult(ok: false, contentJSON: ToolEngine.jsonString(["error": text]), summary: text, errorText: text)
            }
            (width, height) = editSize(width: image.pixelsWide, height: image.pixelsHigh, longest: config.defaultSize)
        }
        let steps = (args["steps"] as? Int) ?? config.defaultSteps
        let seed = args["seed"] as? Int

        let defaultName = "image-\(Int(Date().timeIntervalSince1970)).png"
        let rawPath = ((args["path"] as? String) ?? defaultName).trimmingCharacters(in: .whitespacesAndNewlines)
        let target: URL
        do {
            let normalized = rawPath.lowercased().hasSuffix(".png") || rawPath.lowercased().hasSuffix(".jpg") ? rawPath : rawPath + ".png"
            let asked = try ToolEngine.resolveWorkspaceURL(workspace: workspace, rawPath: normalized)
            let folder = asked.deletingLastPathComponent()
            // An edit never replaces the original.
            target = photo == nil ? asked : folder.appendingPathComponent(DirectImage.freeName(asked.lastPathComponent, in: folder))
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        } catch {
            return ToolExecutionResult(ok: false, contentJSON: #"{"error":"Invalid output path."}"#, summary: "Invalid path", errorText: error.localizedDescription)
        }
        let rel = ToolEngine.relativePath(workspace: workspace, url: target)

        // Cloud API providers (opt-in via Settings → Image Generation)
        switch photo == nil ? config.provider : .local {
        case .openai:
            guard let key = KeychainHelper.load(account: keychainOpenAI) else {
                return ToolExecutionResult(ok: false, contentJSON: #"{"error":"OpenAI API key not configured. Add it in Settings → Image Generation."}"#, summary: "Missing OpenAI key", errorText: "OpenAI API key missing")
            }
            onProgress?(ImageGenProgressUpdate(fraction: 0.12, stage: L10n.t("Calling OpenAI (\(config.openaiModel))…", "Llamando a OpenAI (\(config.openaiModel))…")))
            return await generateOpenAICompatible(
                prompt: prompt, target: target, rel: rel, width: width, height: height,
                apiKey: key, baseURL: "https://api.openai.com/v1", model: config.openaiModel, label: "OpenAI"
            )
        case .custom:
            guard let key = KeychainHelper.load(account: keychainCustom),
                  !config.customBaseURL.trimmingCharacters(in: .whitespaces).isEmpty else {
                return ToolExecutionResult(ok: false, contentJSON: #"{"error":"Custom API URL or key missing. Configure in Settings → Image Generation."}"#, summary: "Missing Custom API config", errorText: "Custom API not configured")
            }
            let modelName = config.customModel.isEmpty ? "gpt-image-1" : config.customModel
            onProgress?(ImageGenProgressUpdate(fraction: 0.12, stage: L10n.t("Calling Custom API (\(modelName))…", "Llamando a Custom API (\(modelName))…")))
            return await generateOpenAICompatible(
                prompt: prompt, target: target, rel: rel, width: width, height: height,
                apiKey: key, baseURL: config.customBaseURL, model: modelName, label: "Custom API"
            )
        case .gemini:
            guard let key = KeychainHelper.load(account: keychainGemini) else {
                return ToolExecutionResult(ok: false, contentJSON: #"{"error":"Gemini API key not configured. Add it in Settings → Image Generation."}"#, summary: "Missing Gemini key", errorText: "Gemini API key missing")
            }
            onProgress?(ImageGenProgressUpdate(fraction: 0.12, stage: L10n.t("Calling Google Gemini (\(config.geminiModel))…", "Llamando a Google Gemini (\(config.geminiModel))…")))
            return await generateGemini(prompt: prompt, target: target, rel: rel, apiKey: key, model: config.geminiModel)
        case .local:
            break
        }

        // Local Backend 1: ephemeral `mflux` CLI (unloads 100% RAM on exit)
        let selectedModel: LocalImageModel
        if photo != nil {
            selectedModel = editModel
            guard findMfluxBinary(named: editBinary) != nil, isModelDownloaded(editModel) else {
                let text = L10n.t("To edit photos, download \(editModel.displayName) in Settings → Image Generation.",
                                  "Para editar fotos, descarga \(editModel.displayName) en Ajustes → Generar imágenes.")
                return ToolExecutionResult(ok: false, contentJSON: ToolEngine.jsonString(["error": text, "needs_setup": true, "do_not_retry": true]), summary: text, errorText: text)
            }
        } else if let reqModel = (args["model"] as? String)?.lowercased(),
           let parsed = LocalImageModel.allCases.first(where: { $0.rawValue == reqModel }) {
            selectedModel = parsed
        } else {
            selectedModel = config.localModel
        }

        if let mfluxBin = findMfluxBinary(named: photo == nil ? selectedModel.binaryName : editBinary) ?? findMfluxBinary(named: "mflux-generate-flux2") {
            let localDir = localModelDir(for: selectedModel)
            let useLocal = isModelDownloaded(selectedModel)
            guard useLocal else {
                let onDisk = EngineManager.humanBytes(modelDiskSize(selectedModel))
                let payload: [String: Any] = [
                    "ok": false,
                    "needs_setup": true,
                    "do_not_retry": true,
                    "error": "Local model \(selectedModel.displayName) is not completely downloaded yet (\(onDisk) / \(selectedModel.expectedSizeLabel)). Ask the user to finish downloading it in Settings → Image Generation (or switch to OpenAI/Gemini API). Do NOT call generate_image again with another model."
                ]
                return ToolExecutionResult(
                    ok: false,
                    contentJSON: ToolEngine.jsonString(payload),
                    summary: "Model not downloaded (\(onDisk) / \(selectedModel.expectedSizeLabel))",
                    errorText: "Download \(selectedModel.displayName) in Settings → Image Generation first."
                )
            }
            onProgress?(ImageGenProgressUpdate(fraction: 0.04, stage: L10n.t("Releasing Splash RAM…", "Liberando la RAM de Splash…")))
            guard await releaseSplashMemory(splashURL: splashURL) else {
                let text = L10n.t("The chat model is still in memory, so the image was not started. Try again in a moment.",
                                  "El modelo de chat sigue en la memoria, así que no empecé la imagen. Inténtalo de nuevo en un momento.")
                return ToolExecutionResult(ok: false, contentJSON: ToolEngine.jsonString(["error": text]), summary: L10n.t("Memory not released", "Memoria sin liberar"), errorText: text)
            }
            onProgress?(ImageGenProgressUpdate(fraction: 0.08, stage: L10n.t("Loading \(selectedModel.displayName)…", "Cargando \(selectedModel.displayName)…")))
            let cliArgs = buildMfluxArgs(
                prompt: prompt,
                outputPath: target.path,
                width: width,
                height: height,
                steps: steps,
                model: selectedModel.rawValue,
                localPath: localDir.path,
                seed: seed,
                photo: photo
            )
            var extraEnv: [String: String] = ["HF_HUB_CACHE": hfCacheDirPath, "PYTHONUNBUFFERED": "1", "TQDM_DISABLE": "0"]
            if let hfTok = KeychainHelper.load(account: keychainHF) {
                extraEnv["HF_TOKEN"] = hfTok
                extraEnv["HUGGING_FACE_HUB_TOKEN"] = hfTok
            }
            let t0 = Date()
            let run = await runSubprocess(executable: mfluxBin, args: cliArgs, cwd: workspace, timeoutSecs: 420, extraEnv: extraEnv) { line in
                if let parsed = Self.parseGenerationProgress(from: line, defaultSteps: steps) {
                    onProgress?(parsed)
                }
            }
            let elapsed = String(format: "%.1fs", Date().timeIntervalSince(t0))
            if run.exitCode == 0 && FileManager.default.fileExists(atPath: target.path) {
                let sz = ((try? FileManager.default.attributesOfItem(atPath: target.path))?[.size] as? Int64) ?? 0
                let json = ToolEngine.jsonString([
                    "ok": true,
                    "backend": "mflux-4bit (\(selectedModel.rawValue))",
                    "local_weights": useLocal,
                    "path": rel,
                    "size_bytes": sz,
                    "elapsed": elapsed,
                    "memory_released": true
                ])
                return ToolExecutionResult(
                    ok: true,
                    contentJSON: json,
                    summary: "Generated \(rel) via mflux (\(elapsed), RAM freed)",
                    changedPath: rel,
                    changeKind: "created",
                    imagePath: target.path
                )
            }
            let detail = String((run.stderr.isEmpty ? run.stdout : run.stderr).prefix(500))
            return ToolExecutionResult(
                ok: false,
                contentJSON: ToolEngine.jsonString(["error": "mflux failed", "exit_code": run.exitCode, "detail": detail]),
                summary: "mflux exited \(run.exitCode)",
                errorText: detail
            )
        }

        // Local Backend 2: Draw Things / SD WebUI API on loopback:7860
        if await isLocalHTTPListening(port: 7860),
           let apiURL = URL(string: "http://127.0.0.1:7860/sdapi/v1/txt2img") {
            let safeW = max(256, min(1024, (width / 16) * 16))
            let safeH = max(256, min(1024, (height / 16) * 16))
            var body: [String: Any] = ["prompt": prompt, "width": safeW, "height": safeH, "steps": max(2, min(20, steps))]
            if let seed, seed >= 0 { body["seed"] = seed }
            var req = URLRequest(url: apiURL, timeoutInterval: 180)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try? JSONSerialization.data(withJSONObject: body)
            if let (data, resp) = try? await URLSession.shared.data(for: req),
               let http = resp as? HTTPURLResponse, http.statusCode == 200,
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let first = (obj["images"] as? [String])?.first,
               let imgData = Data(base64Encoded: first.components(separatedBy: ",").last ?? first, options: .ignoreUnknownCharacters) {
                try? imgData.write(to: target, options: .atomic)
                return ToolExecutionResult(
                    ok: true,
                    contentJSON: ToolEngine.jsonString(["ok": true, "backend": "draw-things-api", "path": rel, "size_bytes": imgData.count]),
                    summary: "Generated \(rel) via local API",
                    changedPath: rel,
                    changeKind: "created",
                    imagePath: target.path
                )
            }
        }

        let payload: [String: Any] = [
            "ok": false,
            "needs_setup": true,
            "error": "No local image generator backend ready (0 MB resident).",
            "options": [
                "Open Settings → Image Generation to install mflux and download FLUX.2-klein-4B into Splash's models folder.",
                "Or switch Provider to OpenAI (ChatGPT) / Google Gemini with your API key in Settings → Image Generation.",
                "Or install Draw Things from the App Store and enable its Local API Server on port 7860."
            ]
        ]
        return ToolExecutionResult(ok: false, contentJSON: ToolEngine.jsonString(payload), summary: "Image backend not ready", errorText: "Configure in Settings → Image Generation.")
    }

    // MARK: - Cloud Image REST Helpers

    nonisolated static func parseOpenAIImageData(from jsonData: Data) -> Data? {
        guard let obj = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any],
              let arr = obj["data"] as? [[String: Any]],
              let b64 = arr.first?["b64_json"] as? String else { return nil }
        return Data(base64Encoded: b64, options: .ignoreUnknownCharacters)
    }

    nonisolated static func parseGeminiImageData(from jsonData: Data) -> Data? {
        guard let obj = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any],
              let cands = obj["candidates"] as? [[String: Any]],
              let parts = (cands.first?["content"] as? [String: Any])?["parts"] as? [[String: Any]] else { return nil }
        for part in parts {
            let inline = (part["inlineData"] as? [String: Any]) ?? (part["inline_data"] as? [String: Any])
            if let b64 = inline?["data"] as? String,
               let decoded = Data(base64Encoded: b64, options: .ignoreUnknownCharacters) {
                return decoded
            }
        }
        return nil
    }

    private nonisolated static func generateOpenAICompatible(
        prompt: String, target: URL, rel: String, width: Int, height: Int,
        apiKey: String, baseURL: String, model: String, label: String
    ) async -> ToolExecutionResult {
        let base = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(base)/images/generations") else {
            return ToolExecutionResult(ok: false, contentJSON: #"{"error":"Invalid API Base URL."}"#, summary: "Invalid URL", errorText: "Invalid URL")
        }
        let size = (width >= 1024 || height >= 1024) ? "1024x1024" : "1024x1024"
        let body: [String: Any] = ["model": model, "prompt": prompt, "n": 1, "size": size]
        var req = URLRequest(url: url, timeoutInterval: 120)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200 else {
                let errText = String(decoding: data.prefix(400), as: UTF8.self)
                return ToolExecutionResult(ok: false, contentJSON: ToolEngine.jsonString(["error": "\(label) HTTP \(code)", "detail": errText]), summary: "\(label) HTTP \(code)", errorText: errText)
            }
            if let imgData = parseOpenAIImageData(from: data) {
                try imgData.write(to: target, options: .atomic)
                return ToolExecutionResult(
                    ok: true,
                    contentJSON: ToolEngine.jsonString(["ok": true, "backend": label, "model": model, "path": rel, "size_bytes": imgData.count]),
                    summary: "Generated \(rel) via \(label)",
                    changedPath: rel,
                    changeKind: "created",
                    imagePath: target.path
                )
            }
            return ToolExecutionResult(ok: false, contentJSON: #"{"error":"API response did not contain b64_json image data."}"#, summary: "Invalid image response", errorText: "Missing b64_json")
        } catch {
            return ToolExecutionResult(ok: false, contentJSON: ToolEngine.jsonString(["error": error.localizedDescription]), summary: "\(label) error", errorText: error.localizedDescription)
        }
    }

    private nonisolated static func generateGemini(
        prompt: String, target: URL, rel: String, apiKey: String, model: String
    ) async -> ToolExecutionResult {
        let cleanModel = model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "gemini-2.5-flash-image" : model
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(cleanModel):generateContent") else {
            return ToolExecutionResult(ok: false, contentJSON: #"{"error":"Invalid Gemini model name."}"#, summary: "Invalid model", errorText: "Invalid Gemini model")
        }
        let body: [String: Any] = [
            "contents": [["role": "user", "parts": [["text": prompt]]]],
            "generationConfig": ["responseModalities": ["TEXT", "IMAGE"]]
        ]
        var req = URLRequest(url: url, timeoutInterval: 120)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200 else {
                let errText = String(decoding: data.prefix(400), as: UTF8.self)
                return ToolExecutionResult(ok: false, contentJSON: ToolEngine.jsonString(["error": "Gemini HTTP \(code)", "detail": errText]), summary: "Gemini HTTP \(code)", errorText: errText)
            }
            if let imgData = parseGeminiImageData(from: data) {
                try imgData.write(to: target, options: .atomic)
                return ToolExecutionResult(
                    ok: true,
                    contentJSON: ToolEngine.jsonString(["ok": true, "backend": "Google Gemini", "model": cleanModel, "path": rel, "size_bytes": imgData.count]),
                    summary: "Generated \(rel) via Gemini",
                    changedPath: rel,
                    changeKind: "created",
                    imagePath: target.path
                )
            }
            return ToolExecutionResult(ok: false, contentJSON: #"{"error":"Gemini response did not include inline image bytes."}"#, summary: "No image returned", errorText: "Missing inlineData")
        } catch {
            return ToolExecutionResult(ok: false, contentJSON: ToolEngine.jsonString(["error": error.localizedDescription]), summary: "Gemini error", errorText: error.localizedDescription)
        }
    }

    /// Parses `tqdm` remaining time token `<MM:SS` or `<HH:MM:SS` into seconds.
    nonisolated static func parseTqdmETA(from line: String) -> Int? {
        guard let r = line.range(of: #"<(\d{1,2}):(\d{2})(?::(\d{2}))?"#, options: .regularExpression) else { return nil }
        let token = String(line[r]).dropFirst() // remove '<'
        let parts = token.split(separator: ":").compactMap { Int($0) }
        if parts.count == 2 {
            return parts[0] * 60 + parts[1]
        } else if parts.count == 3 {
            return parts[0] * 3600 + parts[1] * 60 + parts[2]
        }
        return nil
    }

    /// Maps real mflux generation lines into `ImageGenProgressUpdate`, strictly ignoring Python warnings,
    /// `INFO:` logs, and Hugging Face `Fetching` lines so the progress bar never spikes to 92% falsely.
    nonisolated static func parseGenerationProgress(from line: String, defaultSteps: Int = 4) -> ImageGenProgressUpdate? {
        let low = line.lowercased().trimmingCharacters(in: .whitespaces)
        if low.isEmpty { return nil }
        if low.contains("userwarning") || low.contains("warning:") || low.contains("info:") ||
           low.contains("unauthenticated requests") || low.contains("set a hf_token") ||
           low.contains("warn_encode_only_tiling") || low.contains("vae-tiling") ||
           low.contains("fetching ") || low.contains("downloading") {
            return nil
        }

        let eta = parseTqdmETA(from: line)

        if let pctRange = line.range(of: #"(\d{1,3})\s*%"#, options: .regularExpression) {
            let numStr = line[pctRange].replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespaces)
            if let pct = Int(numStr), (0...100).contains(pct) {
                let mapped = 0.14 + (Double(pct) / 100.0) * 0.76
                return ImageGenProgressUpdate(fraction: mapped, stage: L10n.t("Denoising", "Generando") + " · \(pct)%", etaSeconds: eta)
            }
        }
        if let stepRange = line.range(of: #"\b(\d+)\s*/\s*(\d+)\b"#, options: .regularExpression) {
            let parts = line[stepRange].split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2, let cur = Int(parts[0]), let tot = Int(parts[1]), tot > 0, tot <= 50, cur <= tot {
                let mapped = 0.14 + (Double(cur) / Double(tot)) * 0.76
                return ImageGenProgressUpdate(fraction: mapped, stage: "Step \(cur) / \(tot)", etaSeconds: eta)
            }
        }
        if (low.contains("decoding") || low.contains("vae decod")) && !low.contains("option") {
            return ImageGenProgressUpdate(fraction: 0.92, stage: L10n.t("Decoding image…", "Decodificando imagen…"), etaSeconds: 3)
        }
        if low.contains("saving image") || low.contains("saved to") || low.contains("writing png") {
            return ImageGenProgressUpdate(fraction: 0.97, stage: L10n.t("Saving PNG…", "Guardando PNG…"), etaSeconds: 1)
        }
        if low.contains("loading model") || low.contains("encoding prompt") {
            return ImageGenProgressUpdate(fraction: 0.10, stage: L10n.t("Loading weights…", "Cargando pesos…"), etaSeconds: nil)
        }
        return nil
    }

    // MARK: - Subprocess & Disk Helpers

    private nonisolated static func directorySize(_ root: URL) -> Int64 {
        let fm = FileManager.default
        guard let en = fm.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        while let url = en.nextObject() as? URL {
            if let sz = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                total += Int64(sz)
            }
        }
        return total
    }

    private nonisolated static func runSubprocess(
        executable: String,
        args: [String],
        cwd: URL,
        timeoutSecs: Int,
        extraEnv: [String: String] = [:],
        owner: ActiveSubprocessRegistry.Owner = .agent,
        onLog: (@Sendable (String) -> Void)? = nil
    ) async -> (exitCode: Int, stdout: String, stderr: String) {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: owner == .agent ? .userInitiated : .utility).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: executable)
                proc.arguments = args
                proc.currentDirectoryURL = cwd
                // A program does not take the priority of the queue that opens it.
                proc.qualityOfService = owner == .agent ? .userInitiated : .utility
                var env = ProcessInfo.processInfo.environment
                env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:\(FileManager.default.homeDirectoryForCurrentUser.path)/.local/bin:" + (env["PATH"] ?? "/usr/bin:/bin")
                for (k, v) in extraEnv { env[k] = v }
                proc.environment = env

                let outPipe = Pipe()
                let errPipe = Pipe()
                proc.standardOutput = outPipe
                proc.standardError = errPipe

                var outBuf = Data()
                var errBuf = Data()
                let lock = NSLock()
                outPipe.fileHandleForReading.readabilityHandler = { h in
                    let d = h.availableData
                    guard !d.isEmpty else { return }
                    lock.lock(); outBuf.append(d); lock.unlock()
                    if let chunk = String(data: d, encoding: .utf8) {
                        for line in chunk.components(separatedBy: CharacterSet(charactersIn: "\r\n")) {
                            let t = line.trimmingCharacters(in: .whitespaces)
                            if !t.isEmpty { onLog?(t) }
                        }
                    }
                }
                errPipe.fileHandleForReading.readabilityHandler = { h in
                    let d = h.availableData
                    guard !d.isEmpty else { return }
                    lock.lock(); errBuf.append(d); lock.unlock()
                    if let chunk = String(data: d, encoding: .utf8) {
                        for line in chunk.components(separatedBy: CharacterSet(charactersIn: "\r\n")) {
                            let t = line.trimmingCharacters(in: .whitespaces)
                            if !t.isEmpty { onLog?(t) }
                        }
                    }
                }

                do {
                    try proc.run()
                } catch {
                    outPipe.fileHandleForReading.readabilityHandler = nil
                    errPipe.fileHandleForReading.readabilityHandler = nil
                    cont.resume(returning: (-1, "", error.localizedDescription))
                    return
                }
                ActiveSubprocessRegistry.register(proc, owner: owner)

                let timer = DispatchSource.makeTimerSource(queue: .global())
                timer.schedule(deadline: .now() + .seconds(timeoutSecs))
                timer.setEventHandler {
                    if proc.isRunning {
                        EngineManager.terminateProcessTree(rootPID: proc.processIdentifier, graceSeconds: 1.0)
                    }
                }
                timer.resume()

                proc.waitUntilExit()
                timer.cancel()
                outPipe.fileHandleForReading.readabilityHandler = nil
                errPipe.fileHandleForReading.readabilityHandler = nil
                ActiveSubprocessRegistry.unregister(proc)

                lock.lock()
                let outStr = String(decoding: outBuf.suffix(4000), as: UTF8.self)
                let errStr = String(decoding: errBuf.suffix(4000), as: UTF8.self)
                lock.unlock()
                cont.resume(returning: (Int(proc.terminationStatus), outStr, errStr))
            }
        }
    }
}
