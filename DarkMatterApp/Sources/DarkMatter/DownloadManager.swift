import AppKit
import Foundation
import SwiftUI

enum DownloadState: String, Equatable {
    case running
    case completed
    case failed
    case cancelled
}

struct DownloadTaskItem: Identifiable, Equatable {
    let id: String
    var title: String
    var subtitle: String
    var progress: Double? = nil // 0.0...1.0 when known, nil = indeterminate
    var downloadedBytes: Int64 = 0
    var totalBytes: Int64 = 0
    var speedBytesPerSec: Double = 0
    var detailLine: String = ""
    var state: DownloadState = .running
    var startedAt: Date = Date()
    var completedAt: Date? = nil

    var sizeSummary: String? {
        guard totalBytes > 0 else { return nil }
        return "\(EngineManager.humanBytes(downloadedBytes)) / \(EngineManager.humanBytes(totalBytes))"
    }
}

/// Centralized download tracker so `mflux` runtime & model downloads survive closing Settings
/// and show live byte-level progress inside the in-window Downloads dropdown and Settings.
@MainActor
final class DownloadManager: ObservableObject {
    @Published var items: [DownloadTaskItem] = []
    @Published var showPopover: Bool = false
    @Published var hasUnreadCompletion: Bool = false

    private var activeTasks: [String: Task<Void, Never>] = [:]
    private var restart: [String: () -> Void] = [:]
    var onStateChange: (() -> Void)? = nil

    var activeItems: [DownloadTaskItem] {
        items.filter { $0.state == .running }
    }

    var hasActive: Bool {
        !activeItems.isEmpty
    }

    var overallProgress: Double? {
        let active = activeItems
        guard !active.isEmpty else { return nil }
        let known = active.compactMap(\.progress)
        guard !known.isEmpty else { return nil }
        return known.reduce(0, +) / Double(known.count)
    }

    func item(for id: String) -> DownloadTaskItem? {
        items.first { $0.id == id }
    }

    func isDownloading(_ id: String) -> Bool {
        items.contains { $0.id == id && $0.state == .running }
    }

    func markPopoverOpened() {
        hasUnreadCompletion = false
    }

    func clearFinished() {
        items.removeAll { $0.state != .running }
        hasUnreadCompletion = false
    }

    var activeImageModelFolders: Set<String> {
        Set(activeItems.compactMap { item in
            guard item.id.hasPrefix("model:") else { return nil }
            let raw = String(item.id.dropFirst("model:".count))
            return LocalImageModel(rawValue: raw)?.folderName
        })
    }

    func cancel(_ id: String) {
        activeTasks[id]?.cancel()
        activeTasks.removeValue(forKey: id)
        if let idx = items.firstIndex(where: { $0.id == id }) {
            items[idx].state = .cancelled
            items[idx].progress = nil
            items[idx].speedBytesPerSec = 0
            items[idx].detailLine = L10n.t("Cancelled — incomplete files removed", "Cancelado — archivos incompletos eliminados")
            items[idx].completedAt = Date()
        }
        let targetModel: LocalImageModel? = id.hasPrefix("model:")
            ? LocalImageModel(rawValue: String(id.dropFirst("model:".count)))
            : nil
        let noActive = activeItems.isEmpty
        onStateChange?()
        // Kill only this download's process tree off @MainActor, then delete its incomplete files.
        let isSplash = id.hasPrefix("splash:")
        ActiveSubprocessRegistry.terminateAsync(owner: .download(id))
        Task.detached(priority: .utility) { [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            if let m = targetModel, !ImageGenerator.isModelDownloaded(m) {
                ImageGenerator.deleteModel(m)
            }
            if isSplash, await self?.isDownloading(id) == false {
                SplashCatalog.removePartials(for: String(id.dropFirst("splash:".count)))
            }
            if noActive && isSplash {
                ImageGenerator.cleanupIncompleteModels(cleanImageModels: false)
            }
            await MainActor.run { [weak self] in
                self?.onStateChange?()
            }
        }
    }

    func canRetry(_ item: DownloadTaskItem) -> Bool {
        (item.state == .failed || item.state == .cancelled) && restart[item.id] != nil
    }

    func retry(_ id: String) {
        restart[id]?()
    }

    func startMfluxInstall() {
        let id = "mflux-runtime"
        guard !isDownloading(id) else {
            showPopover = true
            return
        }
        restart[id] = { [weak self] in self?.startMfluxInstall() }
        upsert(DownloadTaskItem(
            id: id,
            title: "mflux (4-bit MLX)",
            subtitle: "",
            progress: nil,
            detailLine: L10n.t("Preparing…", "Preparando…"),
            state: .running
        ))
        showPopover = true

        let mgr = self
        let task = Task { @MainActor in
            let res = await ImageGenerator.installMfluxRuntime { line in
                let parsed = Self.parseProgress(from: line)
                Task { @MainActor in
                    mgr.applyParsed(id: id, parsed: parsed)
                }
            }
            mgr.finishTask(id: id, ok: res.ok, message: res.message)
        }
        activeTasks[id] = task
    }

    func startModelDownload(_ model: LocalImageModel, hfToken: String?) {
        let id = "model:\(model.rawValue)"
        guard !isDownloading(id) else {
            showPopover = true
            return
        }
        restart[id] = { [weak self] in self?.startModelDownload(model, hfToken: hfToken) }
        upsert(DownloadTaskItem(
            id: id,
            title: model.displayName,
            subtitle: "",
            progress: nil,
            totalBytes: model.expectedBytes,
            detailLine: L10n.t("Preparing…", "Preparando…"),
            state: .running
        ))
        showPopover = true

        let mgr = self
        let task = Task { @MainActor in
            let res = await ImageGenerator.downloadLocalModel(model, hfToken: hfToken) { line in
                let parsed = Self.parseProgress(from: line)
                Task { @MainActor in
                    mgr.applyParsed(id: id, parsed: parsed)
                }
            }
            mgr.finishTask(id: id, ok: res.ok, message: res.message)
        }
        activeTasks[id] = task
    }

    func startSplashModelDownload(_ entry: SplashCatalogEntry) {
        let id = "splash:\(entry.modelId)"
        guard !isDownloading(id) else {
            showPopover = true
            return
        }
        restart[id] = { [weak self] in self?.startSplashModelDownload(entry) }
        upsert(DownloadTaskItem(
            id: id,
            title: entry.name,
            subtitle: "",
            progress: 0.01,
            downloadedBytes: 0,
            totalBytes: entry.expectedBytes,
            detailLine: "0 B / \(EngineManager.humanBytes(entry.expectedBytes))",
            state: .running
        ))
        showPopover = true

        let mgr = self
        let task = Task { @MainActor in
            let res = await SplashCatalog.downloadModel(entry) { line in
                let parsed = Self.parseProgress(from: line)
                Task { @MainActor in
                    mgr.applyParsed(id: id, parsed: parsed)
                }
            }
            mgr.finishTask(id: id, ok: res.ok, message: res.message)
        }
        activeTasks[id] = task
    }

    private func upsert(_ item: DownloadTaskItem) {
        items.removeAll { $0.id == item.id }
        items.insert(item, at: 0)
    }

    private func finishTask(id: String, ok: Bool, message: String) {
        activeTasks.removeValue(forKey: id)
        guard let idx = items.firstIndex(where: { $0.id == id }),
              items[idx].state == .running else { return }
        items[idx].state = ok ? .completed : .failed
        if ok {
            items[idx].progress = 1.0
            if items[idx].totalBytes > 0 { items[idx].downloadedBytes = items[idx].totalBytes }
        }
        // A failed download keeps its files, so a retry continues instead of starting over.
        items[idx].speedBytesPerSec = 0
        items[idx].detailLine = message
        items[idx].completedAt = Date()
        if !showPopover { hasUnreadCompletion = true }
        onStateChange?()
    }

    private func applyParsed(id: String, parsed: ParsedProgress) {
        guard let idx = items.firstIndex(where: { $0.id == id }), items[idx].state == .running else { return }
        if let done = parsed.downloadedBytes { items[idx].downloadedBytes = done }
        if let tot = parsed.totalBytes, tot > 0 { items[idx].totalBytes = tot }
        if let spd = parsed.speedBytesPerSec { items[idx].speedBytesPerSec = spd }
        if let f = parsed.fraction {
            items[idx].progress = max(0.0, min(0.99, f))
        }
        if !parsed.label.isEmpty {
            items[idx].detailLine = parsed.label
        }
    }

    struct ParsedProgress: Sendable {
        var fraction: Double?
        var label: String
        var downloadedBytes: Int64? = nil
        var totalBytes: Int64? = nil
        var speedBytesPerSec: Double? = nil
    }

    /// Parses structured `DM_PROG|done|total|pct|speed` telemetry, `tqdm` `%` lines, and filters HF unauth noise.
    nonisolated static func parseProgress(from rawLine: String) -> ParsedProgress {
        let noANSI = rawLine.replacingOccurrences(of: #"\x1B\[[0-9;]*[A-Za-z]"#, with: "", options: .regularExpression)
        let cleaned = noANSI.components(separatedBy: CharacterSet(charactersIn: "\r\n"))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .last { !$0.isEmpty } ?? ""
        guard !cleaned.isEmpty else { return ParsedProgress(fraction: nil, label: "") }

        // Structured real-byte telemetry from ImageGenerator Python downloader
        if cleaned.hasPrefix("DM_PROG|") {
            let parts = cleaned.split(separator: "|")
            if parts.count >= 5,
               let done = Int64(parts[1]),
               let total = Int64(parts[2]),
               let pct = Double(parts[3]),
               let spd = Double(parts[4]) {
                let speedText = spd > 1024 ? " · \(EngineManager.humanBytes(Int64(spd)))/s" : ""
                var etaText = ""
                if spd > 10_240 && total > done {
                    let secs = Int(Double(total - done) / spd)
                    if secs >= 60 {
                        etaText = " · ~\(secs / 60)m \(secs % 60)s"
                    } else if secs > 0 {
                        etaText = " · ~\(secs)s"
                    }
                }
                let sizeText = "\(EngineManager.humanBytes(done)) / \(EngineManager.humanBytes(total))"
                return ParsedProgress(
                    fraction: pct,
                    label: sizeText + speedText + etaText,
                    downloadedBytes: done,
                    totalBytes: total,
                    speedBytesPerSec: spd
                )
            }
        }

        // Ignore harmless Hugging Face unauthenticated rate-limit warning noise.
        let lower = cleaned.lowercased()
        if lower.contains("unauthenticated requests") || lower.contains("set a hf_token") || lower.contains("hf_hub_disable") {
            return ParsedProgress(fraction: nil, label: "")
        }

        var fraction: Double? = nil
        if let pctRange = cleaned.range(of: #"(\d{1,3})\s*%"#, options: .regularExpression) {
            let numStr = cleaned[pctRange].replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespaces)
            if let pct = Int(numStr), (0...100).contains(pct) {
                fraction = Double(pct) / 100.0
            }
        }

        let concise: String
        if lower.contains("quantiz") {
            concise = L10n.t("Quantizing 4-bit weights…", "Cuantizando a 4 bits…")
        } else if lower.contains("saving") {
            concise = L10n.t("Saving to Splash/models/image-gen…", "Guardando en Splash/models/image-gen…")
        } else if lower.contains("fetching") && fraction != nil {
            concise = L10n.t("Fetching weights", "Descargando pesos") + " · \(Int(((fraction ?? 0) * 100).rounded()))%"
        } else if cleaned.count > 56 {
            concise = String(cleaned.prefix(54)) + "…"
        } else {
            concise = cleaned
        }
        return ParsedProgress(fraction: fraction, label: concise)
    }
}

/// Top-bar download icon button with live circular progress ring.
struct DownloadsToolbarButton: View {
    @ObservedObject var downloads: DownloadManager

    var body: some View {
        Button(action: {
            downloads.showPopover.toggle()
            if downloads.showPopover {
                downloads.markPopoverOpened()
            }
        }) {
            ZStack {
                if downloads.hasActive {
                    Circle()
                        .stroke(DMTheme.borderStrong, lineWidth: 2)
                        .frame(width: 19, height: 19)
                    if let prog = downloads.overallProgress {
                        Circle()
                            .trim(from: 0, to: max(0.05, min(1, prog)))
                            .stroke(
                                DMTheme.accent,
                                style: StrokeStyle(lineWidth: 2, lineCap: .round)
                            )
                            .rotationEffect(.degrees(-90))
                            .frame(width: 19, height: 19)
                    } else {
                        Circle()
                            .trim(from: 0, to: 0.35)
                            .stroke(DMTheme.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .frame(width: 19, height: 19)
                    }
                    Image(systemName: "arrow.down")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(DMTheme.accent)
                } else {
                    Image(systemName: "arrow.down.circle")
                        .font(.system(size: 13.5))
                        .hoverMotion(.nudge(x: 0, y: 2.5))
                        .foregroundStyle(downloads.items.isEmpty ? DMTheme.textSecondary : DMTheme.textPrimary)
                }
            }
            .frame(width: 28, height: 28)
            .background(
                downloads.showPopover ? DMTheme.elevated : Color.clear,
                in: RoundedRectangle(cornerRadius: 7)
            )
            .overlay(alignment: .topTrailing) {
                if downloads.hasUnreadCompletion && !downloads.hasActive {
                    Circle()
                        .fill(DMTheme.accent)
                        .frame(width: 6.5, height: 6.5)
                        .offset(x: -4, y: 4)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.motion)
        .anchorPreference(key: DownloadsButtonAnchorKey.self, value: .bounds) { $0 }
        .help(L10n.t("Downloads", "Descargas"))
    }
}

/// Where the visible Downloads button is, so the dropdown always opens right below it.
struct DownloadsButtonAnchorKey: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

/// Observes the manager directly: the window's own view does not redraw when only the downloads change.
struct DownloadsDropdownOverlay: View {
    @ObservedObject var downloads: DownloadManager
    let anchor: Anchor<CGRect>?
    let openImageSettings: () -> Void
    static let cardWidth: CGFloat = 300

    var body: some View {
        GeometryReader { geo in
            if downloads.showPopover {
                Button { downloads.showPopover = false } label: { Color.clear.contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityLabel(L10n.t("Close downloads", "Cerrar descargas"))
                    .ignoresSafeArea()

                let origin = Self.origin(button: anchor.map { geo[$0] }, in: geo.size)
                DownloadsDropdownCard(downloads: downloads, openImageSettings: openImageSettings)
                    .offset(x: origin.x, y: origin.y)
            }
        }
    }

    /// Right-aligned under the button and kept inside the window; top-right corner when no button is visible.
    static func origin(button: CGRect?, in size: CGSize) -> CGPoint {
        let margin: CGFloat = 12
        let x = (button?.maxX ?? size.width - margin) - cardWidth
        return CGPoint(
            x: max(margin, min(size.width - cardWidth - margin, x)),
            y: button.map { $0.maxY + 6 } ?? 48
        )
    }
}

/// Compact pure-SwiftUI frosted Downloads card (no AppKit NSVisualEffectView hit-test bugs, instant close).
struct DownloadsDropdownCard: View {
    @ObservedObject var downloads: DownloadManager
    let openImageSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(L10n.t("Downloads", "Descargas"))
                    .font(DMFont.demi(13))
                    .foregroundStyle(DMTheme.textPrimary)
                if downloads.hasActive {
                    Text("\(downloads.activeItems.count)")
                        .font(DMFont.mono(10, weight: .semibold))
                        .foregroundStyle(DMTheme.accent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .well(Capsule(), fill: DMTheme.accent.opacity(0.14), border: nil)
                }
                Spacer()
                if downloads.items.contains(where: { $0.state != .running }) {
                    Button(L10n.t("Clear", "Limpiar")) {
                        downloads.clearFinished()
                    }
                    .font(DMFont.medium(11.5))
                    .foregroundStyle(DMTheme.textMuted)
                    .buttonStyle(.borderless)
                }
                Button(action: { downloads.showPopover = false }) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(DMTheme.textSecondary)
                        .frame(width: 24, height: 24)
                        .key(Circle(), fill: DMTheme.overlayTint.opacity(0.75))
                }
                .plainKey()
                .contentShape(Circle())
                .keyboardShortcut(.cancelAction)
                .help(L10n.t("Close", "Cerrar"))
            }

            if downloads.items.isEmpty {
                Text(L10n.t("No downloads yet", "Sin descargas"))
                    .font(DMFont.regular(12))
                    .foregroundStyle(DMTheme.textMuted)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
            } else if downloads.items.count > 3 {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(downloads.items) { item in
                            downloadRow(item)
                        }
                    }
                }
                .frame(maxHeight: 220)
            } else {
                VStack(spacing: 6) {
                    ForEach(downloads.items) { item in
                        downloadRow(item)
                    }
                }
            }

            HStack(spacing: 8) {
                Button(action: {
                    downloads.showPopover = false
                    openImageSettings()
                }) {
                    Label(L10n.t("Image Models", "Modelos de imagen"), systemImage: "photo.on.rectangle.angled")
                        .font(DMFont.medium(11.5))
                }
                .borderedKey()
                .controlSize(.small)

                Spacer()

                Button(action: {
                    try? FileManager.default.createDirectory(at: ImageGenerator.splashModelsImageDir, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(ImageGenerator.splashModelsImageDir)
                }) {
                    Image(systemName: "folder")
                        .font(.system(size: 11))
                }
                .borderedKey()
                .controlSize(.small)
                .help(L10n.openInFinder)
            }
        }
        .padding(12)
        .frame(width: DownloadsDropdownOverlay.cardWidth)
        .modifier(FloatingCard())
    }

    private struct FloatingCard: ViewModifier {
        @ViewBuilder func body(content: Content) -> some View {
            if Relief.isOn {
                let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
                content
                    .background(Relief.floating, in: shape)
                    .overlay(shape.strokeBorder(DMTheme.borderStrong, lineWidth: 0.5))
                    .compositingGroup()
                    .floatingShadow()
            } else {
                content
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(DMTheme.borderStrong, lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.18), radius: 18, y: 8)
            }
        }
    }

    private func downloadRow(_ item: DownloadTaskItem) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 7) {
                statusIcon(item.state)
                Text(item.title)
                    .font(DMFont.medium(12))
                    .foregroundStyle(DMTheme.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if item.state == .running {
                    if let p = item.progress {
                        Text("\(Int((p * 100).rounded()))%")
                            .font(DMFont.mono(10.5, weight: .semibold))
                            .foregroundStyle(DMTheme.textSecondary)
                    }
                    Button(action: { downloads.cancel(item.id) }) {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(DMTheme.textMuted)
                            .frame(width: 20, height: 20)
                    }
                    .buttonStyle(.plain)
                    .contentShape(Circle())
                    .help(L10n.t("Cancel", "Cancelar"))
                } else if downloads.canRetry(item) {
                    Button(L10n.t("Retry", "Reintentar")) { downloads.retry(item.id) }
                        .font(DMFont.medium(11))
                        .foregroundStyle(DMTheme.accent)
                        .buttonStyle(.borderless)
                        .disabled(downloads.isDownloading(item.id))
                }
            }

            if item.state == .running {
                if let p = item.progress, Relief.isOn {
                    GrooveProgress(value: p)
                } else if let p = item.progress {
                    ProgressView(value: max(0.01, min(1.0, p)))
                        .progressViewStyle(.linear)
                        .tint(DMTheme.accent)
                } else {
                    ProgressView()
                        .progressViewStyle(.linear)
                        .tint(DMTheme.accent)
                }
            }

            if !item.detailLine.isEmpty {
                Text(item.detailLine)
                    .font(DMFont.mono(10))
                    .foregroundStyle(item.state == .failed ? DMTheme.danger : DMTheme.textMuted)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .card(RoundedRectangle(cornerRadius: 9, style: .continuous), fill: DMTheme.surface.opacity(0.6), border: DMTheme.border.opacity(0.75), height: .row)
    }

    @ViewBuilder
    private func statusIcon(_ state: DownloadState) -> some View {
        switch state {
        case .running:
            ProgressView().controlSize(.mini).tint(DMTheme.accent)
        case .completed:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(DMTheme.success)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12))
                .foregroundStyle(DMTheme.danger)
        case .cancelled:
            Image(systemName: "minus.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(DMTheme.textMuted)
        }
    }
}
