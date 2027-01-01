import AppKit
import SwiftUI

// MARK: - Dedicated Performance Dashboard View (moved from Right Panel into Sidebar)

struct PerformanceWorkspaceView: View {
    @ObservedObject var store: AgentStore
    @ObservedObject var engine: EngineManager
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled

    private var avgTokPerSec: Double {
        guard !store.performanceRuns.isEmpty else { return 0 }
        return store.performanceRuns.map(\.tokPerSec).reduce(0, +) / Double(store.performanceRuns.count)
    }

    private var avgTTFTMs: Int {
        guard !store.performanceRuns.isEmpty else { return 0 }
        return store.performanceRuns.map(\.ttftMs).reduce(0, +) / store.performanceRuns.count
    }

    private var activeModelLabel: String {
        if let m = engine.liveModels.first { return L10n.compactModelName(m.id) }
        if !store.selectedModel.isEmpty { return L10n.compactModelName(store.selectedModel) }
        return L10n.offline
    }

    var body: some View {
        VStack(spacing: 0) {
            // Seamless top header
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.performanceTitle)
                        .font(DMFont.bold(20))
                        .foregroundStyle(DMTheme.textPrimary)
                    Text(L10n.performanceSub)
                        .font(DMFont.regular(12.5))
                        .foregroundStyle(DMTheme.textMuted)
                }
                Spacer()
                Button(action: { Task { await engine.probe() } }) {
                    Label(L10n.refreshModels, systemImage: "arrow.clockwise")
                        .font(DMFont.medium(12))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                if !store.performanceRuns.isEmpty {
                    Button(L10n.clearHistory) {
                        store.clearPerformanceRuns()
                    }
                    .font(DMFont.medium(12))
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, 32)
            .padding(.top, 26)
            .padding(.bottom, 18)

            Rectangle().fill(DMTheme.divider).frame(height: 1)

            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if lowPower {
                        HStack(spacing: 10) {
                            Image(systemName: "battery.25percent")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(DMTheme.warning)
                            Text(L10n.t(
                                "Low Power Mode is on — macOS limits GPU/CPU speed for local models. Disable it in System Settings → Battery for full tok/s.",
                                "Ahorro de batería activo — macOS reduce la velocidad GPU/CPU en modelos locales. Desactívalo en Configuración → Batería para máximos tok/s."
                            ))
                            .font(DMFont.medium(12))
                            .foregroundStyle(DMTheme.textPrimary)
                            Spacer()
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(DMTheme.warning.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(DMTheme.warning.opacity(0.32)))
                    }

                    // KPI Overview Cards (clean Tessera-inspired rounded cards)
                    LazyVGrid(columns: [
                        GridItem(.flexible(), spacing: 14),
                        GridItem(.flexible(), spacing: 14),
                        GridItem(.flexible(), spacing: 14),
                        GridItem(.flexible(), spacing: 14)
                    ], spacing: 14) {
                        PerfMetricCard(
                            title: L10n.lastSpeed,
                            value: store.lastTokPerSec > 0 ? String(format: "%.1f", store.lastTokPerSec) : "—",
                            unit: "tok/s",
                            footnote: avgTokPerSec > 0 ? "\(L10n.avgSpeed): \(String(format: "%.1f", avgTokPerSec))" : activeModelLabel,
                            icon: "speedometer",
                            accent: DMTheme.accentBlue
                        )
                        PerfMetricCard(
                            title: L10n.lastTTFT,
                            value: store.lastTTFTMs > 0 ? "\(store.lastTTFTMs)" : "—",
                            unit: "ms",
                            footnote: avgTTFTMs > 0 ? L10n.t("Avg \(avgTTFTMs) ms", "Promedio: \(avgTTFTMs) ms") : L10n.t("Time to first token", "Tiempo al primer token"),
                            icon: "timer",
                            accent: DMTheme.accentOrange
                        )
                        PerfMetricCard(
                            title: L10n.t("Prefix Cache", "Caché de prefijos"),
                            value: engine.cacheHitRate.map { String(format: "%.0f%%", $0 * 100) } ?? "—",
                            unit: "",
                            footnote: String(format: "%.1f GiB \(L10n.freeDisk.lowercased())", engine.diskFreeGiB),
                            icon: "memorychip",
                            accent: DMTheme.accentOrangeLight
                        )
                        PerfMetricCard(
                            title: L10n.memory,
                            value: engine.memoryPressure.isEmpty ? "—" : engine.memoryPressure.capitalized,
                            unit: "",
                            footnote: engine.isConnected ? activeModelLabel : L10n.offline,
                            icon: "waveform.path.ecg",
                            accent: engine.memoryPressure == "nominal" ? DMTheme.success : (engine.memoryPressure.isEmpty ? DMTheme.textMuted : DMTheme.warning)
                        )
                    }

                    // Active Engine Status Strip
                    HStack(spacing: 16) {
                        HStack(spacing: 8) {
                            Circle()
                                .fill(engine.isConnected ? DMTheme.success : DMTheme.danger)
                                .frame(width: 7, height: 7)
                            Text(engine.isConnected ? activeModelLabel : L10n.offline)
                                .font(DMFont.demi(12.5))
                                .foregroundStyle(DMTheme.textPrimary)
                        }
                        Spacer()
                        Text(store.latestMetrics)
                            .font(DMFont.mono(11.5, weight: .medium))
                            .foregroundStyle(DMTheme.textSecondary)
                        Button(L10n.settings) {
                            store.showSettings = true
                        }
                        .font(DMFont.medium(11.5))
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(DMTheme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(DMTheme.border))

                    // Recent Inference Runs Table
                    VStack(alignment: .leading, spacing: 0) {
                        HStack {
                            Text(L10n.recentRuns)
                                .font(DMFont.demi(13.5))
                                .foregroundStyle(DMTheme.textPrimary)
                            Spacer()
                            Text("\(store.performanceRuns.count)")
                                .font(DMFont.mono(11))
                                .foregroundStyle(DMTheme.textMuted)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)

                        Rectangle().fill(DMTheme.divider).frame(height: 1)

                        if store.performanceRuns.isEmpty {
                            VStack(spacing: 10) {
                                Image(systemName: "speedometer")
                                    .font(.system(size: 26))
                                    .foregroundStyle(DMTheme.textMuted.opacity(0.6))
                                Text(L10n.noPerfRuns)
                                    .font(DMFont.regular(12.5))
                                    .foregroundStyle(DMTheme.textMuted)
                                    .multilineTextAlignment(.center)
                                    .frame(maxWidth: 380)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 48)
                        } else {
                            // Column headers
                            HStack {
                                Text(L10n.t("Model", "Modelo")).frame(maxWidth: .infinity, alignment: .leading)
                                Text(L10n.t("Speed", "Velocidad")).frame(width: 90, alignment: .trailing)
                                Text("TTFT").frame(width: 82, alignment: .trailing)
                                Text("Tokens").frame(width: 68, alignment: .trailing)
                                Text(L10n.t("Effort", "Esfuerzo")).frame(width: 68, alignment: .trailing)
                                Text(L10n.t("Time", "Hora")).frame(width: 78, alignment: .trailing)
                            }
                            .font(DMFont.medium(10.5))
                            .foregroundStyle(DMTheme.textMuted)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(DMTheme.overlayTint)

                            ForEach(store.performanceRuns) { run in
                                HStack {
                                    Text(L10n.compactModelName(run.model))
                                        .font(DMFont.medium(12))
                                        .foregroundStyle(DMTheme.textPrimary)
                                        .lineLimit(1)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    Text(String(format: "%.1f t/s", run.tokPerSec))
                                        .font(DMFont.mono(11.5, weight: .semibold))
                                        .foregroundStyle(DMTheme.accentBlue)
                                        .frame(width: 90, alignment: .trailing)
                                    Text("\(run.ttftMs) ms")
                                        .font(DMFont.mono(11.5))
                                        .foregroundStyle(DMTheme.accentOrange)
                                        .frame(width: 82, alignment: .trailing)
                                    Text("\(run.tokens)")
                                        .font(DMFont.mono(11.5))
                                        .foregroundStyle(DMTheme.textSecondary)
                                        .frame(width: 68, alignment: .trailing)
                                    Text(run.reasoningEffort)
                                        .font(DMFont.regular(11))
                                        .foregroundStyle(DMTheme.textMuted)
                                        .frame(width: 68, alignment: .trailing)
                                    Text(run.timestamp, style: .time)
                                        .font(DMFont.mono(10.5))
                                        .foregroundStyle(DMTheme.textMuted)
                                        .frame(width: 78, alignment: .trailing)
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 10)
                                Rectangle().fill(DMTheme.divider).frame(height: 1)
                            }
                        }
                    }
                    .background(DMTheme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(DMTheme.border))
                }
                .padding(.horizontal, 32)
                .padding(.vertical, 24)
            }
        }
        .background(DMTheme.canvas)
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange).receive(on: RunLoop.main)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
    }
}

private struct PerfMetricCard: View {
    let title: String
    let value: String
    let unit: String
    let footnote: String
    let icon: String
    let accent: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title)
                    .font(DMFont.medium(11.5))
                    .foregroundStyle(DMTheme.textSecondary)
                Spacer()
                Image(systemName: icon)
                    .font(.system(size: 13))
                    .foregroundStyle(accent)
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value)
                    .font(DMFont.bold(24))
                    .foregroundStyle(DMTheme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                if !unit.isEmpty {
                    Text(unit)
                        .font(DMFont.medium(11.5))
                        .foregroundStyle(DMTheme.textMuted)
                }
            }
            Text(footnote)
                .font(DMFont.regular(11))
                .foregroundStyle(DMTheme.textMuted)
                .lineLimit(1)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DMTheme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(DMTheme.border))
    }
}

// MARK: - Dedicated Documents & Artifacts History View

struct DocumentsWorkspaceView: View {
    @ObservedObject var store: AgentStore
    @State private var search: String = ""
    @State private var filterKind: String = "all" // all | pdf | artifact | file

    private var filteredItems: [DocumentHistoryItem] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return store.documentHistory.filter { item in
            let matchesKind = (filterKind == "all") || (item.kind == filterKind)
            let matchesSearch = q.isEmpty
                || item.title.lowercased().contains(q)
                || item.relativePath.lowercased().contains(q)
                || item.workspaceName.lowercased().contains(q)
            return matchesKind && matchesSearch
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.documentsTitle)
                        .font(DMFont.bold(20))
                        .foregroundStyle(DMTheme.textPrimary)
                    Text(L10n.documentsSub)
                        .font(DMFont.regular(12.5))
                        .foregroundStyle(DMTheme.textMuted)
                }
                Spacer()
                Button(action: { store.scanWorkspaceDocuments() }) {
                    Label(L10n.scanWorkspace, systemImage: "arrow.clockwise")
                        .font(DMFont.medium(12))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                if !store.documentHistory.isEmpty {
                    Button(L10n.clearHistory) {
                        store.clearDocumentHistory()
                    }
                    .font(DMFont.medium(12))
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, 32)
            .padding(.top, 26)
            .padding(.bottom, 16)

            // Search & Filter strip
            HStack(spacing: 10) {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12))
                        .foregroundStyle(DMTheme.textMuted)
                    TextField(L10n.searchDocs, text: $search)
                        .textFieldStyle(.plain)
                        .font(DMFont.regular(12.5))
                        .foregroundStyle(DMTheme.textPrimary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6.5)
                .frame(maxWidth: 320)
                .background(DMTheme.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(DMTheme.border))

                HStack(spacing: 4) {
                    filterChip("all", L10n.filterAll)
                    filterChip("pdf", L10n.filterPDF)
                    filterChip("artifact", L10n.filterArtifacts)
                    filterChip("file", L10n.filterFiles)
                }
                Spacer()
                Text("\(filteredItems.count)")
                    .font(DMFont.mono(11))
                    .foregroundStyle(DMTheme.textMuted)
            }
            .padding(.horizontal, 32)
            .padding(.bottom, 14)

            Rectangle().fill(DMTheme.divider).frame(height: 1)

            ScrollView {
                if filteredItems.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "doc.richtext")
                            .font(.system(size: 28))
                            .foregroundStyle(DMTheme.textMuted.opacity(0.6))
                        Text(L10n.noDocsYet)
                            .font(DMFont.regular(12.5))
                            .foregroundStyle(DMTheme.textMuted)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 380)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 72)
                } else {
                    VStack(spacing: 8) {
                        ForEach(filteredItems) { item in
                            DocumentHistoryRow(item: item, store: store)
                        }
                    }
                    .padding(.horizontal, 32)
                    .padding(.vertical, 20)
                }
            }
        }
        .background(DMTheme.canvas)
    }

    private func filterChip(_ id: String, _ title: String) -> some View {
        let active = filterKind == id
        return Button(title) {
            withAnimation(.easeOut(duration: 0.12)) { filterKind = id }
        }
        .font(active ? DMFont.demi(11.5) : DMFont.regular(11.5))
        .foregroundStyle(active ? DMTheme.textPrimary : DMTheme.textSecondary)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(active ? DMTheme.elevated : Color.clear, in: Capsule())
        .overlay(Capsule().strokeBorder(active ? DMTheme.borderStrong : Color.clear))
        .buttonStyle(.plain)
    }
}

private struct DocumentHistoryRow: View {
    let item: DocumentHistoryItem
    @ObservedObject var store: AgentStore
    @State private var hovering = false

    private var exists: Bool {
        FileManager.default.fileExists(atPath: item.path)
    }

    private var iconInfo: (name: String, color: Color) {
        switch item.kind {
        case "pdf": return ("doc.fill", DMTheme.accentOrange)
        case "artifact": return ("doc.richtext.fill", DMTheme.accentBlue)
        default: return ("doc.text.fill", DMTheme.textSecondary)
        }
    }

    private var canPreviewInEditor: Bool {
        let ext = URL(fileURLWithPath: item.path).pathExtension.lowercased()
        return ["md", "txt", "json", "py", "swift", "js", "ts", "html", "css", "yml", "yaml", "sh"].contains(ext)
    }

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(iconInfo.color.opacity(0.12))
                    .frame(width: 36, height: 36)
                Image(systemName: iconInfo.name)
                    .font(.system(size: 15))
                    .foregroundStyle(iconInfo.color)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 7) {
                    Text(item.title)
                        .font(DMFont.demi(13))
                        .foregroundStyle(exists ? DMTheme.textPrimary : DMTheme.textMuted)
                        .lineLimit(1)
                    if !exists {
                        Text(L10n.fileMissing)
                            .font(DMFont.demi(10))
                            .foregroundStyle(DMTheme.danger)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(DMTheme.danger.opacity(0.1), in: Capsule())
                    }
                }
                HStack(spacing: 8) {
                    Text(item.workspaceName)
                        .font(DMFont.medium(11))
                        .foregroundStyle(DMTheme.textSecondary)
                    Text("·")
                        .foregroundStyle(DMTheme.textMuted)
                    Text(item.relativePath)
                        .font(DMFont.mono(10.5))
                        .foregroundStyle(DMTheme.textMuted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            Spacer(minLength: 10)

            VStack(alignment: .trailing, spacing: 2) {
                Text(EngineManager.humanBytes(item.sizeBytes))
                    .font(DMFont.mono(10.5))
                    .foregroundStyle(DMTheme.textSecondary)
                Text(item.createdAt, style: .relative)
                    .font(DMFont.regular(10.5))
                    .foregroundStyle(DMTheme.textMuted)
            }
            .padding(.trailing, 4)

            HStack(spacing: 6) {
                if exists {
                    Button(L10n.open) {
                        store.openDocumentInApp(item)
                    }
                    .font(DMFont.demi(11.5))
                    .buttonStyle(.borderedProminent)
                    .tint(DMTheme.actionBlue)
                    .controlSize(.small)

                    Button(action: { store.revealDocument(item) }) {
                        Image(systemName: "folder")
                            .font(.system(size: 11.5))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help(L10n.revealInFinder)

                    if canPreviewInEditor {
                        Button(L10n.openInEditor) {
                            store.openDocumentInEditor(item)
                        }
                        .font(DMFont.medium(11.5))
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }

                Button(action: { store.removeDocumentEntry(item) }) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(DMTheme.textMuted)
                }
                .buttonStyle(.plain)
                .frame(width: 22, height: 22)
                .help(L10n.removeFromList)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(hovering ? DMTheme.elevated.opacity(0.65) : DMTheme.surface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(DMTheme.border))
        .onHover { hovering = $0 }
    }
}

// MARK: - Dedicated Workspace Folder Browser View

struct WorkspaceBrowserView: View {
    @ObservedObject var store: AgentStore
    @State private var currentDir: URL? = nil
    @State private var entries: [WorkspaceEntry] = []
    @State private var search: String = ""

    private var activeDir: URL {
        currentDir ?? store.workspaceURL
    }

    private var wsRootPath: String {
        store.workspaceURL.resolvingSymlinksInPath().path
    }

    private var relativeSubtitle: String {
        let cur = activeDir.resolvingSymlinksInPath().path
        if cur == wsRootPath { return wsRootPath }
        if cur.hasPrefix(wsRootPath + "/") {
            return "\(store.workspaceURL.lastPathComponent)/" + String(cur.dropFirst(wsRootPath.count + 1))
        }
        return cur
    }

    private var canGoUp: Bool {
        let cur = activeDir.resolvingSymlinksInPath().path
        return cur != wsRootPath && cur.hasPrefix(wsRootPath + "/")
    }

    private var filteredEntries: [WorkspaceEntry] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return entries }
        return entries.filter { $0.name.lowercased().contains(q) }
    }

    private var workspaceChats: [ConversationSummary] {
        let ws = wsRootPath
        return store.conversations.filter {
            URL(fileURLWithPath: $0.workspacePath).resolvingSymlinksInPath().path == ws
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(DMTheme.accentOrange.opacity(0.14))
                        .frame(width: 38, height: 38)
                    Image(systemName: "folder.fill")
                        .font(.system(size: 17))
                        .foregroundStyle(DMTheme.accentOrange)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(activeDir.lastPathComponent)
                        .font(DMFont.bold(20))
                        .foregroundStyle(DMTheme.textPrimary)
                        .lineLimit(1)
                    Text(relativeSubtitle)
                        .font(DMFont.mono(11))
                        .foregroundStyle(DMTheme.textMuted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 12)

                Button(action: { store.revealWorkspace(activeDir) }) {
                    Label(L10n.openInFinder, systemImage: "folder")
                        .font(DMFont.medium(12))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button(action: { reloadEntries() }) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11.5))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button(action: {
                    store.sidebarSection = .chat
                    store.newChat()
                }) {
                    Label(L10n.newChatHere, systemImage: "plus")
                        .font(DMFont.demi(12))
                }
                .buttonStyle(.borderedProminent)
                .tint(DMTheme.actionBlue)
                .controlSize(.small)
            }
            .padding(.horizontal, 32)
            .padding(.top, 26)
            .padding(.bottom, 16)

            // Navigation & search strip
            HStack(spacing: 10) {
                if canGoUp {
                    Button(action: {
                        currentDir = activeDir.deletingLastPathComponent()
                        reloadEntries()
                    }) {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold))
                            Text(activeDir.deletingLastPathComponent().lastPathComponent)
                                .font(DMFont.medium(12))
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12))
                        .foregroundStyle(DMTheme.textMuted)
                    TextField(L10n.searchFiles, text: $search)
                        .textFieldStyle(.plain)
                        .font(DMFont.regular(12.5))
                        .foregroundStyle(DMTheme.textPrimary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6.5)
                .frame(maxWidth: 320)
                .background(DMTheme.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(DMTheme.border))

                Spacer()

                Text(L10n.items(filteredEntries.count))
                    .font(DMFont.mono(11))
                    .foregroundStyle(DMTheme.textMuted)
            }
            .padding(.horizontal, 32)
            .padding(.bottom, 14)

            Rectangle().fill(DMTheme.divider).frame(height: 1)

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    // Files & subfolders card
                    VStack(spacing: 0) {
                        if filteredEntries.isEmpty {
                            VStack(spacing: 8) {
                                Image(systemName: "folder")
                                    .font(.system(size: 26))
                                    .foregroundStyle(DMTheme.textMuted.opacity(0.6))
                                Text(L10n.workspaceEmpty)
                                    .font(DMFont.regular(12.5))
                                    .foregroundStyle(DMTheme.textMuted)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 44)
                        } else {
                            ForEach(filteredEntries) { entry in
                                WorkspaceEntryRow(
                                    entry: entry,
                                    onOpenFolder: {
                                        currentDir = entry.url
                                        search = ""
                                        reloadEntries()
                                    },
                                    onOpenFile: {
                                        NSWorkspace.shared.open(entry.url)
                                    },
                                    onOpenInEditor: {
                                        let std = entry.url.resolvingSymlinksInPath().path
                                        let rel = std.hasPrefix(wsRootPath + "/") ? String(std.dropFirst(wsRootPath.count + 1)) : entry.name
                                        store.openFile(relPath: rel, renderMarkdown: entry.name.lowercased().hasSuffix(".md"))
                                        store.sidebarSection = .chat
                                        withAnimation(.easeInOut(duration: 0.16)) { store.showInspector = true }
                                    },
                                    onReveal: {
                                        NSWorkspace.shared.activateFileViewerSelecting([entry.url])
                                    }
                                )
                                Rectangle().fill(DMTheme.divider).frame(height: 1)
                            }
                        }
                    }
                    .background(DMTheme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(DMTheme.border))

                    // Chats associated with this workspace
                    if !workspaceChats.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(L10n.workspaceChats)
                                .font(DMFont.demi(13))
                                .foregroundStyle(DMTheme.textPrimary)

                            VStack(spacing: 0) {
                                ForEach(workspaceChats.prefix(8)) { conv in
                                    Button(action: {
                                        store.sidebarSection = .chat
                                        store.loadConversation(conv.id)
                                    }) {
                                        HStack(spacing: 10) {
                                            Image(systemName: "bubble.left")
                                                .font(.system(size: 12))
                                                .foregroundStyle(DMTheme.textSecondary)
                                            Text(conv.title)
                                                .font(DMFont.medium(12.5))
                                                .foregroundStyle(DMTheme.textPrimary)
                                                .lineLimit(1)
                                            Spacer()
                                            Text("\(conv.messageCount)")
                                                .font(DMFont.mono(10.5))
                                                .foregroundStyle(DMTheme.textMuted)
                                            Image(systemName: "chevron.right")
                                                .font(.system(size: 10, weight: .semibold))
                                                .foregroundStyle(DMTheme.textMuted)
                                        }
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 10)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    Rectangle().fill(DMTheme.divider).frame(height: 1)
                                }
                            }
                            .background(DMTheme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(DMTheme.border))
                        }
                    }
                }
                .padding(.horizontal, 32)
                .padding(.vertical, 20)
            }
        }
        .background(DMTheme.canvas)
        .onAppear {
            currentDir = store.workspaceURL
            reloadEntries()
        }
        .onChange(of: store.workspaceURL) { _, newURL in
            currentDir = newURL
            search = ""
            reloadEntries()
        }
    }

    private func reloadEntries() {
        let fm = FileManager.default
        let dir = activeDir
        let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        guard let urls = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else {
            entries = []
            return
        }
        let items: [WorkspaceEntry] = urls.compactMap { url in
            let vals = try? url.resourceValues(forKeys: Set(keys))
            return WorkspaceEntry(
                url: url,
                name: url.lastPathComponent,
                isDirectory: vals?.isDirectory ?? false,
                sizeBytes: Int64(vals?.fileSize ?? 0),
                modifiedAt: vals?.contentModificationDate ?? Date()
            )
        }
        entries = items.sorted {
            if $0.isDirectory != $1.isDirectory { return $0.isDirectory }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }
}

private struct WorkspaceEntry: Identifiable {
    var id: String { url.path }
    let url: URL
    let name: String
    let isDirectory: Bool
    let sizeBytes: Int64
    let modifiedAt: Date
}

private struct WorkspaceEntryRow: View {
    let entry: WorkspaceEntry
    let onOpenFolder: () -> Void
    let onOpenFile: () -> Void
    let onOpenInEditor: () -> Void
    let onReveal: () -> Void
    @State private var hovering = false

    private var canEdit: Bool {
        guard !entry.isDirectory else { return false }
        let ext = entry.url.pathExtension.lowercased()
        return ["md", "txt", "json", "py", "swift", "js", "ts", "html", "css", "yml", "yaml", "sh", "toml", "csv"].contains(ext)
    }

    private var iconInfo: (String, Color) {
        if entry.isDirectory { return ("folder.fill", DMTheme.accentOrange) }
        let ext = entry.url.pathExtension.lowercased()
        if ext == "pdf" { return ("doc.fill", DMTheme.danger) }
        if ext == "md" { return ("doc.richtext", DMTheme.accentBlue) }
        return ("doc.text", DMTheme.textSecondary)
    }

    var body: some View {
        HStack(spacing: 12) {
            Button {
                if entry.isDirectory { onOpenFolder() } else if canEdit { onOpenInEditor() } else { onOpenFile() }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: iconInfo.0)
                        .font(.system(size: 14))
                        .foregroundStyle(iconInfo.1)
                        .frame(width: 20)
                    Text(entry.name)
                        .font(entry.isDirectory ? DMFont.demi(13) : DMFont.regular(13))
                        .foregroundStyle(DMTheme.textPrimary)
                        .lineLimit(1)
                    Spacer(minLength: 10)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if !entry.isDirectory {
                Text(EngineManager.humanBytes(entry.sizeBytes))
                    .font(DMFont.mono(10.5))
                    .foregroundStyle(DMTheme.textMuted)
            }

            Text(entry.modifiedAt, style: .relative)
                .font(DMFont.regular(10.5))
                .foregroundStyle(DMTheme.textMuted)
                .frame(width: 82, alignment: .trailing)

            if hovering {
                HStack(spacing: 5) {
                    if canEdit {
                        Button(L10n.openInEditor, action: onOpenInEditor)
                            .font(DMFont.medium(11))
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                    Button(L10n.openInFinder, action: onReveal)
                        .font(DMFont.medium(11))
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9.5)
        .background(hovering ? DMTheme.overlayTint : Color.clear)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
}
