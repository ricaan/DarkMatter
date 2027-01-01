import AppKit
import CryptoKit
import Foundation

struct SplashReleaseInfo: Equatable {
    let version: String
    let htmlURL: String
    let dmgURL: String?
    let dmgName: String?
    let dmgSize: Int64
    let shaSumsURL: String?
    let notes: String
}

@MainActor
final class SplashUpdateManager: ObservableObject {
    nonisolated static let splashAppURL = URL(fileURLWithPath: "/Applications/Splash.app")
    /// Updates go here: an app the user installed is never replaced.
    nonisolated static let ownAppURL = EngineManager.splashSupportDir.appendingPathComponent("DarkMatter/engine/Splash.app")

    /// DarkMatter's own copy, unless Splash.app is newer.
    nonisolated static var activeAppURL: URL {
        guard let own = version(of: ownAppURL) else { return splashAppURL }
        guard let installed = version(of: splashAppURL) else { return ownAppURL }
        return isVersionNewer(installed, than: own) ? splashAppURL : ownAppURL
    }

    nonisolated static func version(of app: URL) -> String? {
        guard let data = try? Data(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
              let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
        return (dict["CFBundleShortVersionString"] as? String) ?? (dict["CFBundleVersion"] as? String)
    }
    static let latestReleaseAPI = URL(string: "https://api.github.com/repos/incoai/splash/releases/latest")!

    @Published var installedVersion: String = "—"
    @Published var latestRelease: SplashReleaseInfo? = nil
    @Published var updateAvailable: Bool = false
    @Published var isChecking: Bool = false
    @Published var isInstalling: Bool = false
    @Published var progressText: String = ""
    @Published var progressFraction: Double = 0
    @Published var statusMessage: String = ""
    @Published var lastError: String? = nil
    @Published var dismissedVersion: String = ""

    @Published var autoCheck: Bool {
        didSet { UserDefaults.standard.set(autoCheck, forKey: "dm_splash_auto_check") }
    }
    @Published var autoInstall: Bool {
        didSet { UserDefaults.standard.set(autoInstall, forKey: "dm_splash_auto_install") }
    }

    init() {
        autoCheck = UserDefaults.standard.object(forKey: "dm_splash_auto_check") as? Bool ?? true
        autoInstall = UserDefaults.standard.object(forKey: "dm_splash_auto_install") as? Bool ?? false
        refreshInstalledVersion()
    }

    func refreshInstalledVersion() {
        installedVersion = Self.version(of: Self.activeAppURL) ?? L10n.t("Not installed", "No instalado")
    }

    func checkForUpdates(silent: Bool = false, onAutoInstallReady: (() -> Void)? = nil) async {
        // Con el motor incluido, se actualiza junto con DarkMatter
        guard EngineManager.bundledSplashRoot == nil else { return }
        guard !isChecking && !isInstalling else { return }
        refreshInstalledVersion()
        isChecking = true
        lastError = nil
        if !silent { statusMessage = L10n.t("Checking GitHub releases…", "Buscando en GitHub Releases…") }
        defer { isChecking = false }

        var req = URLRequest(url: Self.latestReleaseAPI, timeoutInterval: 10)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("DarkMatter/2.0", forHTTPHeaderField: "User-Agent")

        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tag = json["tag_name"] as? String else {
                if !silent { lastError = L10n.t("Could not check Splash releases.", "No se pudo consultar GitHub Releases de Splash.") }
                return
            }

            let assets = (json["assets"] as? [[String: Any]]) ?? []
            let dmgAsset = Self.pickDMGAsset(from: assets)
            let shaAsset = assets.first { (($0["name"] as? String) ?? "") == "SHA256SUMS" }
            let cleanLatest = Self.cleanVersion(tag)
            let info = SplashReleaseInfo(
                version: cleanLatest,
                htmlURL: (json["html_url"] as? String) ?? "https://github.com/incoai/splash/releases/latest",
                dmgURL: dmgAsset?["browser_download_url"] as? String,
                dmgName: dmgAsset?["name"] as? String,
                dmgSize: Int64((dmgAsset?["size"] as? Int) ?? 0),
                shaSumsURL: shaAsset?["browser_download_url"] as? String,
                notes: (json["body"] as? String) ?? ""
            )
            latestRelease = info
            let newer = Self.isVersionNewer(cleanLatest, than: installedVersion)
            updateAvailable = newer
            if newer {
                statusMessage = L10n.t("Update available: v\(cleanLatest)", "Actualización disponible: v\(cleanLatest)")
                if autoInstall && info.dmgURL != nil {
                    onAutoInstallReady?()
                }
            } else {
                statusMessage = L10n.t("Splash is up to date (v\(installedVersion)).", "Splash está al día (v\(installedVersion)).")
            }
        } catch {
            if !silent {
                lastError = L10n.t("Update check failed: \(error.localizedDescription)", "Error al buscar actualizaciones: \(error.localizedDescription)")
            }
        }
    }

    var shouldShowBanner: Bool {
        guard updateAvailable, let latest = latestRelease else { return false }
        return dismissedVersion != latest.version
    }

    func dismissBanner() {
        if let v = latestRelease?.version {
            dismissedVersion = v
        }
    }

    func openReleasePage() {
        guard let urlStr = latestRelease?.htmlURL, let url = URL(string: urlStr) else { return }
        NSWorkspace.shared.open(url)
    }

    /// Downloads Splash DMG, verifies SHA-256 against SHA256SUMS when present, and installs it in DarkMatter's own folder.
    func installLatestUpdate(stopEngineBeforeInstall: @escaping () async -> Void) async {
        guard !isInstalling,
              let rel = latestRelease,
              let dmgStr = rel.dmgURL,
              let dmgURL = URL(string: dmgStr) else {
            openReleasePage()
            return
        }

        isInstalling = true
        lastError = nil
        progressFraction = 0.05
        progressText = L10n.t("Downloading Splash \(rel.version)…", "Descargando Splash \(rel.version)…")
        defer {
            isInstalling = false
        }

        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("dm_splash_update_\(UUID().uuidString)")
        let mountDir = tmpDir.appendingPathComponent("mnt")
        let dmgFile = tmpDir.appendingPathComponent(rel.dmgName ?? "Splash.dmg")
        try? FileManager.default.createDirectory(at: mountDir, withIntermediateDirectories: true)
        defer {
            _ = Self.run("/usr/bin/hdiutil", args: ["detach", mountDir.path, "-quiet", "-force"])
            try? FileManager.default.removeItem(at: tmpDir)
        }

        do {
            let (downloadedURL, resp) = try await URLSession.shared.download(from: dmgURL)
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                lastError = L10n.t("Download failed.", "Falló la descarga del instalador.")
                return
            }
            try FileManager.default.moveItem(at: downloadedURL, to: dmgFile)
            progressFraction = 0.55

            // Verify SHA-256 if SHA256SUMS is available
            if let shaStr = rel.shaSumsURL, let shaURL = URL(string: shaStr),
               let (shaData, _) = try? await URLSession.shared.data(from: shaURL),
               let shaText = String(data: shaData, encoding: .utf8),
               let expected = Self.extractExpectedSHA256(for: rel.dmgName ?? "Splash.dmg", from: shaText) {
                progressText = L10n.t("Verifying SHA-256 checksum…", "Verificando checksum SHA-256…")
                let actual = try await Task.detached(priority: .utility) { try Self.sha256Hex(of: dmgFile) }.value
                guard actual.lowercased() == expected.lowercased() else {
                    lastError = L10n.t("Checksum mismatch — installation aborted.", "El checksum no coincide — instalación cancelada.")
                    return
                }
            }

            progressFraction = 0.72
            progressText = L10n.t("Mounting disk image…", "Montando imagen DMG…")
            guard Self.run("/usr/bin/hdiutil", args: ["attach", dmgFile.path, "-mountpoint", mountDir.path, "-nobrowse", "-quiet"]) == 0 else {
                lastError = L10n.t("Could not mount Splash DMG.", "No se pudo montar el archivo DMG de Splash.")
                return
            }

            let srcApp = mountDir.appendingPathComponent("Splash.app")
            guard FileManager.default.fileExists(atPath: srcApp.path) else {
                lastError = L10n.t("Splash.app not found inside DMG.", "No se encontró Splash.app dentro del DMG.")
                return
            }

            // The engine must not be running while its files change.
            progressFraction = 0.82
            progressText = L10n.t("Stopping running Splash engine…", "Deteniendo motor Splash…")
            await stopEngineBeforeInstall()

            progressFraction = 0.90
            progressText = L10n.t("Installing Splash \(rel.version)…", "Instalando Splash \(rel.version)…")
            let backupURL = tmpDir.appendingPathComponent("Splash.old.app")
            let destApp = Self.ownAppURL
            try FileManager.default.createDirectory(at: destApp.deletingLastPathComponent(), withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: destApp.path) {
                try FileManager.default.moveItem(at: destApp, to: backupURL)
            }
            if Self.run("/usr/bin/ditto", args: [srcApp.path, destApp.path]) != 0 {
                // Roll back backup if copy failed
                if FileManager.default.fileExists(atPath: backupURL.path) {
                    try? FileManager.default.moveItem(at: backupURL, to: destApp)
                }
                lastError = L10n.t("The engine could not be copied. Opening release page.", "No se pudo copiar el motor. Abriendo página de descarga.")
                openReleasePage()
                return
            }
            _ = Self.run("/usr/bin/xattr", args: ["-dr", "com.apple.quarantine", destApp.path])

            progressFraction = 1.0
            refreshInstalledVersion()
            updateAvailable = Self.isVersionNewer(rel.version, than: installedVersion)
            statusMessage = L10n.t("Splash updated to v\(installedVersion) ✓", "Splash actualizado a v\(installedVersion) ✓")
            progressText = ""
        } catch {
            lastError = error.localizedDescription
            progressText = ""
        }
    }

    // MARK: - Pure Unit-Testable Helpers

    nonisolated static func cleanVersion(_ raw: String) -> String {
        var v = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if v.lowercased().hasPrefix("v") { v.removeFirst() }
        return v
    }

    nonisolated static func isVersionNewer(_ candidate: String, than current: String) -> Bool {
        let a = cleanVersion(candidate).split(separator: ".").compactMap { Int($0.prefix(while: \.isNumber)) }
        let b = cleanVersion(current).split(separator: ".").compactMap { Int($0.prefix(while: \.isNumber)) }
        guard !a.isEmpty, !b.isEmpty else { return false }
        let count = max(a.count, b.count)
        for i in 0..<count {
            let av = i < a.count ? a[i] : 0
            let bv = i < b.count ? b[i] : 0
            if av != bv { return av > bv }
        }
        return false
    }

    nonisolated static func pickDMGAsset(from assets: [[String: Any]]) -> [String: Any]? {
        // Prefer versioned Splash-X.Y.Z.dmg, fallback to Splash.dmg
        let dmgs = assets.filter { (($0["name"] as? String) ?? "").lowercased().hasSuffix(".dmg") }
        return dmgs.first { (($0["name"] as? String) ?? "").contains("-") } ?? dmgs.first
    }

    nonisolated static func extractExpectedSHA256(for filename: String, from sumsText: String) -> String? {
        for line in sumsText.components(separatedBy: .newlines) {
            if line.contains(filename) {
                let first = line.trimmingCharacters(in: .whitespaces).split(separator: " ").first.map(String.init)
                if let h = first, h.count == 64 { return h }
            }
        }
        return nil
    }

    /// Reads 4 MB at a time, so a large file never fills the memory.
    nonisolated static func sha256Hex(of fileURL: URL) throws -> String {
        let file = try FileHandle(forReadingFrom: fileURL)
        defer { try? file.close() }
        var hash = SHA256()
        while try autoreleasepool(invoking: {
            guard let part = try file.read(upToCount: 4 * 1024 * 1024), !part.isEmpty else { return false }
            hash.update(data: part)
            return true
        }) {}
        let digest = hash.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private nonisolated static func run(_ executable: String, args: [String]) -> Int32 {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = args
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        ActiveSubprocessRegistry.register(proc)
        defer { ActiveSubprocessRegistry.unregister(proc) }
        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus
        } catch {
            return -1
        }
    }
}
