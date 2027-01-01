import AppKit
import SwiftUI
import UniformTypeIdentifiers

private enum AppearancePreference: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return L10n.t("System", "Sistema")
        case .light: return L10n.t("Light", "Claro")
        case .dark: return L10n.t("Dark", "Oscuro")
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

struct ContentView: View {
    @ObservedObject var store: AgentStore
    @AppStorage("dm_appearance") private var appearanceRaw: String = AppearancePreference.system.rawValue
    @AppStorage("dm_completed_onboarding") private var completedOnboarding: Bool = false
    @AppStorage(L10n.languageKey) private var languageRaw: String = AppLanguage.system.rawValue
    @State private var showOnboarding: Bool = false
    @State private var draft: String = ""
    @State private var showProfileMenu: Bool = false
    @FocusState private var composerFocused: Bool

    private var preferredScheme: ColorScheme? {
        (AppearancePreference(rawValue: appearanceRaw) ?? .system).colorScheme
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if store.showSettings {
                SettingsWorkspaceView(store: store, engine: store.engine)
            } else {
                HStack(spacing: 0) {
                    ChatSidebarView(
                        store: store,
                        engine: store.engine,
                        coordinator: store.coordinator,
                        showProfileMenu: $showProfileMenu
                    )
                    .frame(width: 236)
                    .overlay(alignment: .trailing) {
                        Rectangle().fill(DMTheme.border).frame(width: 0.75)
                            .ignoresSafeArea()
                    }
                    .zIndex(10)

                    Group {
                        switch store.sidebarSection {
                        case .chat:
                            ChatMainView(store: store, engine: store.engine, coordinator: store.coordinator, draft: $draft, composerFocused: $composerFocused)
                        case .performance:
                            PerformanceWorkspaceView(store: store, engine: store.engine)
                        case .documents:
                            DocumentsWorkspaceView(store: store)
                        case .workspace:
                            WorkspaceBrowserView(store: store)
                        case .classes:
                            ClassWorkspaceView(store: store)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    if store.showInspector && store.sidebarSection == .chat {
                        CollapsibleRightPanel(store: store, engine: store.engine)
                            .frame(width: 328)
                            .overlay(alignment: .leading) {
                                Rectangle().fill(DMTheme.border).frame(width: 0.75)
                                    .ignoresSafeArea()
                            }
                    }
                }
                .ignoresSafeArea(.container, edges: .top)
            }

            // Floating frosted context card (Screenshot 3) anchored above sidebar footer
            if showProfileMenu && !store.showSettings {
                Color.black.opacity(0.001)
                    .ignoresSafeArea()
                    .onTapGesture {
                        withAnimation(.easeOut(duration: 0.14)) { showProfileMenu = false }
                    }
                    .zIndex(20)

                SidebarContextCard(
                    store: store,
                    engine: store.engine,
                    dismissMenu: {
                        withAnimation(.easeOut(duration: 0.14)) { showProfileMenu = false }
                    }
                )
                .padding(.leading, 10)
                .padding(.bottom, 58)
                .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .bottomLeading)))
                .zIndex(30)
            }

            // First-boot splash screen summarizing DarkMatter + direct Splash model downloader
            if !completedOnboarding || showOnboarding {
                FirstBootOnboardingView(
                    store: store,
                    engine: store.engine,
                    downloads: store.downloads,
                    onFinish: {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            completedOnboarding = true
                            showOnboarding = false
                        }
                    }
                )
                .transition(.opacity)
                .zIndex(100)
            }
        }
        // Rebuilds every view with the new texts; the draft lives here, outside, so it is kept.
        .id(languageRaw)
        .environment(\.locale, L10n.locale)
        .overlayPreferenceValue(DownloadsButtonAnchorKey.self) { anchor in
            if completedOnboarding && !showOnboarding {
                DownloadsDropdownOverlay(downloads: store.downloads, anchor: anchor) {
                    store.requestedSettingsCategory = SettingsCategory.imageGen.rawValue
                    store.showSettings = true
                }
            }
        }
        .animation(.easeInOut(duration: 0.16), value: store.showSettings)
        .preferredColorScheme(preferredScheme)
        .frame(minWidth: 920, minHeight: 620)
        .onAppear {
            store.downloads.onStateChange = {
                store.engine.refreshSharedModels()
            }
            // Tests must not clean up the user's real models.
            guard !AgentStore.isRunningTests else { return }
            let activeFolders = store.downloads.activeImageModelFolders
            let skipHF = !store.downloads.activeItems.isEmpty
            Task.detached(priority: .utility) {
                if !skipHF { SplashCatalog.removeAbandonedPartials(olderThan: 7 * 24 * 3600) }
                let res = ImageGenerator.cleanupIncompleteModels(
                    activeImageModelFolders: activeFolders,
                    skipHFCache: skipHF,
                    keepPartialsNewerThan: 7 * 24 * 3600
                )
                if !res.removedPaths.isEmpty {
                    await MainActor.run {
                        store.engine.refreshSharedModels()
                    }
                }
            }
        }
        .sheet(isPresented: $store.showNewClassSheet) {
            NewClassSheetView(store: store)
                .preferredColorScheme(preferredScheme)
        }
        .sheet(isPresented: $store.showNewProjectSheet) {
            NewProjectSheetView(store: store)
                .preferredColorScheme(preferredScheme)
        }
        .sheet(isPresented: $store.showDriveSetupSheet) {
            DriveSetupSheetView(store: store)
                .preferredColorScheme(preferredScheme)
        }
    }

    private var dividerLine: some View {
        Rectangle().fill(DMTheme.border).frame(width: 1)
    }
}

// MARK: - Left Sidebar (Frosted behind-window glass, ChatGPT macOS style)

private struct ChatSidebarView: View {
    @ObservedObject var store: AgentStore
    @ObservedObject var engine: EngineManager
    @ObservedObject var coordinator: ChatGenerationCoordinator
    @Binding var showProfileMenu: Bool
    @State private var classesExpanded: Bool = true
    @State private var sidebarTab: String = "classes" // classes | projects

    private func sidebarTabButton(_ id: String, _ title: String) -> some View {
        let selected = sidebarTab == id
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        return Button(action: { sidebarTab = id; classesExpanded = true }) {
            Text(title)
                .font(DMFont.demi(12))
                .foregroundStyle(selected ? DMTheme.textPrimary : DMTheme.textMuted)
                .frame(maxWidth: .infinity)
                .frame(height: 28)
                .background(selected ? DMTheme.accentBlue.opacity(0.18) : Color.clear, in: shape)
                .overlay(shape.strokeBorder(selected ? DMTheme.accentBlue : Color.clear, lineWidth: 1))
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    var body: some View {
        VStack(spacing: 0) {
            // Brand header (clear of macOS traffic lights)
            HStack(spacing: 9) {
                DarkMatterLogoBadge(size: 26)
                Text("DarkMatter")
                    .font(DMFont.demi(15))
                    .foregroundStyle(DMTheme.textPrimary)
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.top, 38)
            .padding(.bottom, 12)

            // Botón principal "+ New chat" debajo del logo
            Button(action: {
                store.sidebarSection = .chat
                store.newChat()
            }) {
                HStack(spacing: 6) {
                    Image(systemName: "plus")
                        .font(.system(size: 13, weight: .semibold))
                        .hoverMotion(.quarterTurn)
                    Text(L10n.newChat)
                        .font(DMFont.demi(13))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 36)
                .background(DMTheme.actionBlue, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.motion)
            .padding(.horizontal, 12)
            .padding(.bottom, 12)

            // Quick navigation rows (Performance & Documents history, matching reference screenshot)
            VStack(spacing: 2) {
                SidebarNavRow(
                    icon: "speedometer",
                    title: L10n.performanceTitle,
                    badgeText: store.lastTokPerSec > 0 ? String(format: "%.0f t/s", store.lastTokPerSec) : nil,
                    isActive: store.sidebarSection == .performance
                ) {
                    store.sidebarSection = .performance
                }

                SidebarNavRow(
                    icon: "doc.richtext",
                    title: L10n.documentsTitle,
                    badgeText: store.documentHistory.isEmpty ? nil : "\(store.documentHistory.count)",
                    isActive: store.sidebarSection == .documents
                ) {
                    store.scanWorkspaceDocuments()
                    store.sidebarSection = .documents
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 10)

            // Classes | Projects: pestañas y lista dentro del mismo borde
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    sidebarTabButton("classes", L10n.classesSection)
                    sidebarTabButton("projects", L10n.t("Projects", "Proyectos"))
                    if sidebarTab == "projects" {
                        Button(action: { store.showNewProjectSheet = true }) {
                            Image(systemName: "plus")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(DMTheme.textSecondary)
                                .frame(width: 22, height: 22)
                                .background(DMTheme.overlayTint, in: RoundedRectangle(cornerRadius: 6))
                        }
                        .buttonStyle(.plain)
                    }
                    Button(action: {
                        withAnimation(.easeInOut(duration: 0.14)) { classesExpanded.toggle() }
                    }) {
                        Image(systemName: classesExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(DMTheme.textMuted)
                            .frame(width: 22, height: 22)
                            .background(DMTheme.overlayTint, in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.bottom, 4)

                if classesExpanded && sidebarTab == "projects" {
                    if store.projects.isEmpty {
                        Button(action: { store.showNewProjectSheet = true }) {
                            HStack(spacing: 8) {
                                Image(systemName: "plus.circle")
                                    .font(.system(size: 12))
                                    .foregroundStyle(DMTheme.accentBlue)
                                Text(L10n.t("New project...", "Nuevo proyecto..."))
                                    .font(DMFont.regular(12.5))
                                    .foregroundStyle(DMTheme.textSecondary)
                                Spacer()
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5.5)
                        }
                        .buttonStyle(.plain)
                    } else {
                        ForEach(store.projects) { proj in
                            let isActiveProj = (store.activeProjectId == proj.id)
                            Button(action: { store.openProject(proj) }) {
                                HStack(spacing: 8) {
                                    Image(systemName: isActiveProj ? "folder.fill.badge.gearshape" : "folder.badge.gearshape")
                                        .font(.system(size: 12))
                                        .hoverMotion(.tilt)
                                        .foregroundStyle(isActiveProj ? DMTheme.accentBlue : DMTheme.textSecondary)
                                    Text(proj.name)
                                        .font(isActiveProj ? DMFont.medium(12.5) : DMFont.regular(12.5))
                                        .foregroundStyle(isActiveProj ? DMTheme.textPrimary : DMTheme.textSecondary)
                                        .lineLimit(1)
                                    Spacer()
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5.5)
                                .background(
                                    isActiveProj ? DMTheme.elevated : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                                )
                            }
                            .buttonStyle(.motion)
                            if isActiveProj {
                                ForEach(store.sidebarChats.filter { $0.workspacePath == proj.path }.prefix(6)) { conv in
                                    Button(action: {
                                        store.sidebarSection = .chat
                                        store.loadConversation(conv.id)
                                    }) {
                                        Text(conv.title)
                                            .font(DMFont.regular(11.5))
                                            .foregroundStyle(DMTheme.textSecondary)
                                            .lineLimit(1)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .padding(.leading, 30)
                                            .padding(.vertical, 3)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                } else if classesExpanded {
                    ForEach(store.classes) { cls in
                        let isClassSelected = store.sidebarSection == .classes && store.selectedClassId == cls.id
                        let isSelectedRoot = isClassSelected && store.selectedClassSubfolder.isEmpty
                        let isAttached = store.activeClassId == cls.id
                        let topFolders = cls.subfolders.filter { !$0.contains("/") }
                        VStack(alignment: .leading, spacing: 1) {
                            Button(action: {
                                store.selectedClassId = cls.id
                                store.selectedClassSubfolder = ""
                                store.sidebarSection = .classes
                            }) {
                                HStack(spacing: 8) {
                                    Image(systemName: isClassSelected ? "book.closed.fill" : "book.closed")
                                        .font(.system(size: 12))
                                        .hoverMotion(.tilt)
                                        .foregroundStyle(Color(hex: cls.colorHex))
                                    Text(cls.name)
                                        .font(isSelectedRoot ? DMFont.medium(12.5) : DMFont.regular(12.5))
                                        .foregroundStyle(isSelectedRoot ? DMTheme.textPrimary : DMTheme.textSecondary)
                                        .lineLimit(1)
                                    Spacer()
                                    if isAttached {
                                        Circle()
                                            .fill(Color(hex: cls.colorHex))
                                            .frame(width: 5.5, height: 5.5)
                                    }
                                    if !cls.materials.isEmpty {
                                        Text("\(cls.materials.count)")
                                            .font(DMFont.mono(10))
                                            .foregroundStyle(DMTheme.textMuted)
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5.5)
                                .background(
                                    isSelectedRoot ? DMTheme.elevated : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.motion)
                            .contextMenu {
                                Button(L10n.newFolder) {
                                    store.selectedClassId = cls.id
                                    store.selectedClassSubfolder = ""
                                    store.sidebarSection = .classes
                                }
                                Button(L10n.chatWithClass) { store.startChatWithClass(cls) }
                                Button(L10n.revealInFinder) { store.revealClassFolder(cls) }
                                Button(L10n.deleteClass, role: .destructive) { store.deleteClass(cls) }
                            }

                            if !topFolders.isEmpty && isClassSelected {
                                ForEach(topFolders, id: \.self) { sf in
                                    let sfActive = store.selectedClassSubfolder == sf || store.selectedClassSubfolder.hasPrefix(sf + "/")
                                    Button(action: {
                                        store.selectedClassId = cls.id
                                        store.selectedClassSubfolder = sf
                                        store.sidebarSection = .classes
                                    }) {
                                        HStack(spacing: 7) {
                                            Image(systemName: sfActive ? "folder.fill" : "folder")
                                                .font(.system(size: 11))
                                                .foregroundStyle(sfActive ? Color(hex: cls.colorHex) : DMTheme.textMuted)
                                            Text(sf)
                                                .font(sfActive ? DMFont.medium(12) : DMFont.regular(12))
                                                .foregroundStyle(sfActive ? DMTheme.textPrimary : DMTheme.textSecondary)
                                                .lineLimit(1)
                                            Spacer()
                                        }
                                        .padding(.leading, 26)
                                        .padding(.trailing, 10)
                                        .padding(.vertical, 4)
                                        .background(
                                            sfActive ? DMTheme.elevated : Color.clear,
                                            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        )
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    Button(action: { store.showNewClassSheet = true }) {
                        HStack(spacing: 8) {
                            Image(systemName: "plus")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(DMTheme.textMuted)
                                .frame(width: 15)
                            Text(L10n.newClass)
                                .font(DMFont.regular(12))
                                .foregroundStyle(DMTheme.textMuted)
                            Spacer()
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4.5)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(5)
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(DMTheme.borderStrong))
            .padding(.horizontal, 8)
            .padding(.bottom, 12)

            // Recents header
            HStack {
                Text(L10n.recents)
                    .font(DMFont.demi(12))
                    .foregroundStyle(DMTheme.textSecondary)
                Spacer()
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 6)

            // Clean chat list
            ScrollView {
                LazyVStack(spacing: 1) {
                    if store.conversations.isEmpty {
                        Text(L10n.emptyChats)
                            .font(DMFont.regular(11.5))
                            .foregroundStyle(DMTheme.textMuted)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        ForEach(store.sidebarChats) { conv in
                            let isActive = store.sidebarSection == .chat && store.chainKey(conv.id) == store.chainKey(store.currentConvId ?? "")
                            let isConvRunning = coordinator.isRunning(conv.id)
                            let isConvQueued = coordinator.isQueued(conv.id)
                            let hasConvApproval = coordinator.hasPendingApproval(conv.id)
                            HStack(spacing: 8) {
                                Text(conv.title.replacingOccurrences(of: "**", with: ""))
                                    .font(isActive ? DMFont.medium(12.5) : DMFont.regular(12.5))
                                    .foregroundStyle(isActive ? DMTheme.textPrimary : DMTheme.textSecondary)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                if hasConvApproval {
                                    Circle()
                                        .fill(DMTheme.accentOrange)
                                        .frame(width: 7, height: 7)
                                        .help(L10n.t("Waiting for approval", "Esperando aprobación"))
                                } else if isConvQueued {
                                    Image(systemName: "clock")
                                        .font(.system(size: 10))
                                        .foregroundStyle(DMTheme.textMuted)
                                        .help(L10n.t("Queued", "En cola"))
                                } else if isConvRunning {
                                    ProgressView()
                                        .controlSize(.mini)
                                        .help(L10n.t("Generating…", "Generando…"))
                                } else if conv.isPaused {
                                    Image(systemName: "pause.circle.fill")
                                        .font(.system(size: 11))
                                        .foregroundStyle(DMTheme.accentBlue)
                                        .help(L10n.t("Paused", "En pausa"))
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(
                                isActive ? DMTheme.elevated : Color.clear,
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(isActive ? DMTheme.borderStrong : Color.clear, lineWidth: 1)
                            )
                            .contentShape(Rectangle())
                            .onTapGesture {
                                store.sidebarSection = .chat
                                store.loadConversation(conv.id)
                            }
                            .contextMenu {
                                Button(role: .destructive) {
                                    store.deleteConversation(conv.id)
                                } label: {
                                    Label(L10n.deleteChat, systemImage: "trash")
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 8)
            }
            .frame(maxHeight: .infinity)

            Rectangle().fill(DMTheme.divider).frame(height: 1)

            // Minimal footer matching OpenAI Skydive placement: profile/context card trigger left + settings right
            HStack(spacing: 8) {
                Button(action: {
                    withAnimation(.easeOut(duration: 0.14)) {
                        showProfileMenu.toggle()
                    }
                }) {
                    HStack(spacing: 9) {
                        ZStack {
                            Circle()
                                .fill(DMTheme.elevated.opacity(0.9))
                                .frame(width: 26, height: 26)
                                .overlay(Circle().strokeBorder(DMTheme.borderStrong, lineWidth: 1))
                            Text("DM")
                                .font(DMFont.bold(9.5))
                                .foregroundStyle(DMTheme.brandGradient)
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            Text("DarkMatter")
                                .font(DMFont.medium(12.5))
                                .foregroundStyle(DMTheme.textPrimary)
                            HStack(spacing: 4) {
                                Circle().fill(statusColor).frame(width: 5.5, height: 5.5)
                                Text(statusLabel)
                                    .font(DMFont.regular(10.5))
                                    .foregroundStyle(DMTheme.textMuted)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 4)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .background(
                        showProfileMenu ? DMTheme.overlayTint : Color.clear,
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                // Quick Settings gear button
                SettingsSidebarButton {
                    showProfileMenu = false
                    store.showSettings = true
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 10)
        }
        .background(
            FrostedBackground(
                material: .sidebar,
                blendingMode: .behindWindow,
                tintColor: DMTheme.sidebarTint
            )
            .ignoresSafeArea()
        )
    }

    private var statusColor: Color {
        if engine.isConnected { return DMTheme.accentBlue }
        if engine.managedRunning { return DMTheme.accentOrange }
        return DMTheme.danger
    }

    private var statusLabel: String {
        if let m = engine.liveModels.first {
            return L10n.compactModelName(m.id)
        }
        if engine.managedRunning { return L10n.loadingEngine }
        return L10n.offline
    }
}

private struct SidebarNavRow: View {
    let icon: String
    let title: String
    let badgeText: String?
    let isActive: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.system(size: 13))
                    .hoverMotion(.tilt)
                    .foregroundStyle(isActive ? DMTheme.textPrimary : DMTheme.textSecondary)
                    .frame(width: 18)
                Text(title)
                    .font(isActive ? DMFont.demi(12.5) : DMFont.medium(12.5))
                    .foregroundStyle(isActive ? DMTheme.textPrimary : DMTheme.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let badgeText {
                    Text(badgeText)
                        .font(DMFont.regular(12))
                        .foregroundStyle(DMTheme.textSecondary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6.5)
            .background(
                (isActive || hovering) ? DMTheme.elevated.opacity(isActive ? 1 : 0.65) : Color.clear,
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.motion)
        .onHover { hovering = $0 }
    }
}

// MARK: - Center Chat View (ChatGPT-clean + Antigravity composer bar)

private struct ChatMainView: View {
    @ObservedObject var store: AgentStore
    @ObservedObject var engine: EngineManager
    @ObservedObject var coordinator: ChatGenerationCoordinator
    @Binding var draft: String
    var composerFocused: FocusState<Bool>.Binding
    @State private var showAddContext = false
    @State private var showThinkingPopover = false
    @State private var isChatDropTargeted = false

    var body: some View {
        VStack(spacing: 0) {
            // Ultra-minimal top bar (no redundant DarkMatter dropdown on empty splash screen)
            HStack(spacing: 10) {
                if !store.messages.isEmpty {
                    Text(store.currentConvTitle)
                        .font(DMFont.demi(14))
                        .foregroundStyle(DMTheme.textPrimary)
                        .lineLimit(1)
                }

                Spacer()

                DownloadsToolbarButton(downloads: store.downloads)

                Button(action: { store.showSettings = true }) {
                    ZStack(alignment: .topTrailing) {
                        Image(systemName: "gearshape")
                            .font(.system(size: 13))
                            .hoverMotion(.spin)
                            .foregroundStyle(DMTheme.textSecondary)
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                        if store.splashUpdater.updateAvailable {
                            Circle()
                                .fill(DMTheme.accentOrange)
                                .frame(width: 7, height: 7)
                                .offset(x: -4, y: 4)
                        }
                    }
                }
                .buttonStyle(.motion)
                .help("\(L10n.settings) (⌘,)")

                Button(action: {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        store.showInspector.toggle()
                    }
                }) {
                    Image(systemName: "sidebar.right")
                        .font(.system(size: 13))
                        .hoverMotion(.nudge(x: -2.5, y: 0))
                        .foregroundStyle(store.showInspector ? DMTheme.accentOrange : DMTheme.textSecondary)
                        .frame(width: 28, height: 28)
                        .background(
                            store.showInspector ? DMTheme.accentOrange.opacity(0.14) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 7)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.motion)
                .help(L10n.togglePanel)
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)
            .padding(.bottom, 10)
            .background(DMTheme.canvas)

            // Non-intrusive Splash backend update alert strip
            if store.splashUpdater.shouldShowBanner {
                SplashUpdateBanner(updater: store.splashUpdater, engine: engine)
            }

            // Messages stream
            ScrollViewReader { proxy in
                ScrollView {
                    if store.messages.isEmpty {
                        MinimalWelcomeView(store: store, engine: engine) { starter in
                            draft = starter
                            send()
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 112)
                    } else {
                        LazyVStack(alignment: .leading, spacing: 26) {
                            ForEach($store.messages) { $msg in
                                if !(msg.role == .user && msg.text.hasPrefix("Automatic handoff from previous chat")) {
                                    MessageRow(msg: $msg)
                                        .environment(\.sendFollowUp, followUp(for: msg))
                                        .frame(maxWidth: 760, alignment: msg.role == .user ? .trailing : .leading)
                                        .frame(maxWidth: .infinity)
                                }
                            }
                            let displaySteps = livePlanSteps()
                            if store.isRunning && !displaySteps.isEmpty {
                                CompactPlanCard(
                                    steps: displaySteps,
                                    isRunning: store.isRunning,
                                    statusText: store.statusText,
                                    startedAt: store.currentTurnStartedAt
                                )
                                .frame(maxWidth: 760, alignment: .leading)
                                .frame(maxWidth: .infinity)
                            }
                            if let paused = store.paused, !store.isRunning {
                                PausedTaskCard(record: paused, onResume: store.resumePaused, onDiscard: store.discardPause)
                                    .frame(maxWidth: 760)
                                    .frame(maxWidth: .infinity)
                            }
                            if let changed = store.fileChanges, !changed.files.isEmpty, !store.isRunning, store.paused == nil {
                                FileChangesCard(changes: changed, onToggle: store.toggleFileChanges)
                                    .frame(maxWidth: 760)
                                    .frame(maxWidth: .infinity)
                            }
                            if let alert = store.modelAlert {
                                ModelAlertBanner(alert: alert, onStop: {
                                    store.stopGeneration()
                                }, onDismiss: {
                                    store.modelAlert = nil
                                })
                                .frame(maxWidth: 760)
                                .frame(maxWidth: .infinity)
                            }
                            if let apr = store.pendingApproval {
                                Group {
                                    if let connected = apr.connected {
                                        ConnectedApprovalCard(call: connected, resolve: store.resolveApproval)
                                    } else {
                                        ApprovalCardView(item: apr, store: store)
                                    }
                                }
                                    .frame(maxWidth: 760)
                                    .frame(maxWidth: .infinity)
                            }
                            if store.isGeneratingImage {
                                ImageCreatingCard(
                                    progress: store.imageGenProgress,
                                    stage: store.imageGenStage,
                                    startedAt: store.imageGenStartedAt,
                                    etaSeconds: store.imageGenETASeconds
                                )
                                .frame(maxWidth: 760, alignment: .leading)
                                .frame(maxWidth: .infinity)
                            }
                            if store.isRunning && !store.isGeneratingImage && (store.messages.last?.isStreaming != true) {
                                HStack(spacing: 7) {
                                    if let cid = store.currentConvId, coordinator.isQueued(cid) {
                                        Image(systemName: "clock")
                                            .font(.system(size: 11))
                                            .foregroundStyle(DMTheme.textMuted)
                                    } else {
                                        ProgressView().controlSize(.mini).tint(DMTheme.accentOrange)
                                    }
                                    Text(store.statusText)
                                        .font(DMFont.regular(12))
                                        .foregroundStyle(DMTheme.textMuted)
                                }
                                .frame(maxWidth: 760, alignment: .leading)
                                .frame(maxWidth: .infinity)
                            }
                            Color.clear.frame(height: 16).id("bottom")
                        }
                        .padding(.horizontal, 28)
                        .padding(.vertical, 20)
                    }
                }
                .onChange(of: store.currentConvId) { _, _ in
                    proxy.scrollTo("bottom", anchor: .bottom)
                }
                .onChange(of: store.messages.count) { _, _ in
                    withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo("bottom", anchor: .bottom) }
                }
                .onChange(of: store.messages.last?.text.count ?? 0) { _, _ in
                    if store.isRunning {
                        proxy.scrollTo("bottom", anchor: .bottom)
                    }
                }
            }

            // Antigravity-style compact composer bubble WITH model picker & permission pill inside
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 6) {
                    if let cls = store.activeClass {
                        let sub = store.activeClassSubfolder
                        let scopedCount = sub.isEmpty
                            ? cls.materials.count
                            : cls.materials.filter { $0.subfolder == sub || $0.subfolder.hasPrefix(sub + "/") }.count
                        let labelText = sub.isEmpty ? cls.name : "\(cls.name) › \(sub.replacingOccurrences(of: "/", with: " › "))"
                        HStack(spacing: 6) {
                            Image(systemName: sub.isEmpty ? "book.closed.fill" : "folder.fill")
                                .font(.system(size: 10))
                                .foregroundStyle(Color(hex: cls.colorHex))
                            Text("\(labelText) · \(scopedCount)")
                                .font(DMFont.medium(11))
                                .foregroundStyle(DMTheme.textPrimary)
                                .lineLimit(1)
                            Button(action: { store.setSkillReference(classId: nil) }) {
                                Image(systemName: "xmark")
                                    .font(.system(size: 8.5, weight: .bold))
                                    .foregroundStyle(DMTheme.textMuted)
                            }
                            .buttonStyle(.plain)
                            .help(L10n.detachClass)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3.5)
                        .background(Color(hex: cls.colorHex).opacity(0.13), in: Capsule())
                        .padding(.horizontal, 4)
                    }

                    if !store.attachedFiles.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(store.attachedFiles) { att in
                                    HStack(spacing: 5) {
                                        if att.isProcessing {
                                            ProgressView()
                                                .controlSize(.mini)
                                                .tint(DMTheme.accentOrange)
                                                .frame(width: 14, height: 14)
                                        } else if let td = att.thumbnailData, let nsImg = NSImage(data: td) {
                                            Image(nsImage: nsImg)
                                                .resizable()
                                                .scaledToFill()
                                                .frame(width: 20, height: 20)
                                                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                                        } else {
                                            Image(systemName: "paperclip")
                                                .font(.system(size: 10))
                                                .foregroundStyle(DMTheme.accentBlue)
                                        }
                                        Text(att.name)
                                            .font(DMFont.medium(11))
                                            .foregroundStyle(DMTheme.textPrimary)
                                            .lineLimit(1)
                                        Button(action: { store.removeAttachment(att.id) }) {
                                            Image(systemName: "xmark")
                                                .font(.system(size: 8.5, weight: .bold))
                                                .foregroundStyle(DMTheme.textMuted)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 3.5)
                                    .background(DMTheme.elevated, in: Capsule())
                                    .overlay(Capsule().strokeBorder(DMTheme.borderStrong))
                                }
                            }
                            .padding(.horizontal, 4)
                        }

                        if store.attachedFiles.contains(where: \.isImage) && !isVisionActive && !store.selectedPreset.enablesVision {
                            Button(action: { store.switchToVisionPreset() }) {
                                HStack(spacing: 5) {
                                    Image(systemName: "eye")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(DMTheme.accentOrange)
                                    Text(L10n.t("Fast text mode (OCR only) · Switch to Vision", "Modo texto rápido (solo OCR) · Cambiar a Visión"))
                                        .font(DMFont.medium(11))
                                        .foregroundStyle(DMTheme.textSecondary)
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 3.5)
                                .background(DMTheme.accentOrange.opacity(0.11), in: Capsule())
                                .overlay(Capsule().strokeBorder(DMTheme.accentOrange.opacity(0.28)))
                            }
                            .buttonStyle(.plain)
                            .padding(.horizontal, 4)
                        }
                    }

                    TextField(L10n.askPlaceholder, text: $draft, axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(DMFont.regular(14.5))
                        .foregroundStyle(DMTheme.textPrimary)
                        .lineLimit(1...7)
                        .focused(composerFocused)
                        .padding(.horizontal, 6)
                        .padding(.top, 4)
                        .onSubmit {
                            if !NSEvent.modifierFlags.contains(.shift) { send() }
                        }

                    // Bottom toolbar inside bubble
                    HStack(spacing: 6) {
                        Button(action: { showAddContext.toggle() }) {
                            Image(systemName: "plus")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(showAddContext ? DMTheme.textPrimary : DMTheme.textSecondary)
                                .modifier(PlusTurn(open: showAddContext))
                                .modifier(ComposerControl(fill: showAddContext ? DMTheme.elevated : DMTheme.canvas, circle: true))
                        }
                        .buttonStyle(.motion)
                        .popover(isPresented: $showAddContext, arrowEdge: .top) {
                            AddContextPopoverView(
                                store: store,
                                draft: $draft,
                                dismiss: { showAddContext = false }
                            )
                            .modifier(UnfoldIn())
                        }
                        .help(L10n.addContext)

                        // Switch compacto Local <-> Orchestrator
                        LocalOrchestratorSwitch()

                        // Compact model picker inside the chat bubble
                        Menu {
                            if !engine.liveModels.isEmpty {
                                Section(L10n.activeModel) {
                                    ForEach(engine.liveModels) { m in
                                        Button(action: { store.selectedModel = m.id }) {
                                            Label(L10n.compactModelName(m.id), systemImage: "checkmark.circle.fill")
                                        }
                                    }
                                }
                            }
                            if !engine.sharedModels.isEmpty {
                                Section(L10n.installedModels) {
                                    ForEach(engine.sharedModels) { m in
                                        let isLive = engine.liveModels.contains { $0.id == m.id }
                                        let short = L10n.compactModelName(m.id)
                                        Button(action: {
                                            store.selectedModel = m.id
                                            if !isLive {
                                                let ctxOverride = (store.selectedPreset == .m4Fast) ? nil : store.reasoningLevel.serverContextLabel
                                                engine.switchToModel(m.id, preset: store.selectedPreset, contextOverride: ctxOverride)
                                            }
                                        }) {
                                            if isLive {
                                                Label("\(short) · \(m.sizeHuman)", systemImage: "checkmark")
                                            } else if m.ready {
                                                Text("\(short) · \(m.sizeHuman) (\(m.source))")
                                            } else {
                                                Text("\(short) · \(m.sizeHuman) (\(L10n.downloading))")
                                            }
                                        }
                                        .disabled(!m.ready && !isLive)
                                    }
                                }
                            }
                            Divider()
                            Button(action: { engine.refreshSharedModels() }) {
                                Label(L10n.refreshModels, systemImage: "arrow.clockwise")
                            }
                            Button(action: { store.showSettings = true }) {
                                Label(L10n.engineSettings, systemImage: "gearshape")
                            }
                        } label: {
                            HStack(spacing: 5) {
                                if engine.managedRunning && !engine.isConnected {
                                    ProgressView().controlSize(.mini).tint(DMTheme.accentOrange)
                                } else {
                                    Image(systemName: "sparkles")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(DMTheme.brandGradient)
                                }
                                Text(compactDisplayModel)
                                    .font(DMFont.medium(11.5))
                                    .foregroundStyle(DMTheme.textSecondary)
                                    .lineLimit(1)
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 8.5, weight: .semibold))
                                    .foregroundStyle(DMTheme.textMuted)
                            }
                            .modifier(ComposerControl())
                        }
                        .menuStyle(.button)
                        .buttonStyle(.plain)
                        .menuIndicator(.hidden)
                        .fixedSize()

                        // Compact always-visible Thinking Level button opening magnetic haptic slider popover
                        Button(action: {
                            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                            showThinkingPopover.toggle()
                        }) {
                            HStack(spacing: 4) {
                                Image(systemName: "brain")
                                    .font(.system(size: 18, weight: .regular))
                                    .foregroundStyle(DMTheme.thinkingOrange)
                                if store.autoThinking {
                                    Circle()
                                        .fill(DMTheme.accentBlue)
                                        .frame(width: 4.5, height: 4.5)
                                }
                                Text(L10n.effortLabel(store.reasoningLevel))
                                    .font(DMFont.medium(11.5))
                                    .foregroundStyle(DMTheme.textSecondary)
                                    .lineLimit(1)
                                // Con el motor en marcha se muestra su ventana real, no la que pediría el nivel.
                                let ctxTokens = ContextBudget.displayWindow(
                                    reported: (engine.liveModels.first(where: { $0.id == store.selectedModel }) ?? engine.liveModels.first)?.maxModelLen,
                                    level: store.reasoningLevel
                                )
                                if ctxTokens > 32768, !store.isPausing {
                                    Text("\(ctxTokens / 1024)K")
                                        .font(DMFont.mono(9.5, weight: .medium))
                                        .foregroundStyle(DMTheme.textMuted)
                                }
                            }
                            .modifier(ComposerControl(fill: showThinkingPopover ? DMTheme.elevated : DMTheme.canvas))
                        }
                        .buttonStyle(.plain)
                        .fixedSize()
                        .popover(isPresented: $showThinkingPopover, arrowEdge: .top) {
                            ThinkingLevelPopoverView(
                                store: store,
                                engine: engine,
                                dismiss: { showThinkingPopover = false }
                            )
                        }
                        .help(store.autoThinking && !store.lastAutoReason.isEmpty ? store.lastAutoReason : L10n.effortTitle)

                        // Compact Skill / Folder reference picker inside the chat bubble
                        Menu {
                            Button(action: { store.pickTemporaryFolder() }) {
                                Label(L10n.t("Choose Folder…", "Elegir carpeta…"), systemImage: "folder.badge.plus")
                            }
                            .disabled(store.isRunning)
                            if store.workspaceBeforeTemp != nil {
                                Button(action: { store.clearTemporaryFolder() }) {
                                    Label(L10n.t("Remove Folder", "Quitar carpeta"), systemImage: "folder.badge.minus")
                                }
                                .disabled(store.isRunning)
                            }
                            Menu(L10n.t("Recent folders", "Carpetas recientes")) {
                                ForEach(store.recentWorkspaces.prefix(4), id: \.path) { url in
                                    Button(action: {
                                        store.clearTemporaryFolder()
                                        store.switchWorkspace(to: url, openBrowser: false)
                                    }) {
                                        if url.resolvingSymlinksInPath().path == store.workspaceURL.resolvingSymlinksInPath().path {
                                            Label(url.lastPathComponent, systemImage: "checkmark")
                                        } else {
                                            Text(url.lastPathComponent)
                                        }
                                    }
                                }
                                Divider()
                                Button(L10n.openFolder) {
                                    store.clearTemporaryFolder()
                                    store.pickWorkspace()
                                }
                            }
                            .disabled(store.isRunning)
                            Divider()
                            if store.activeClassId != nil {
                                Button(role: .destructive, action: { store.setSkillReference(classId: nil) }) {
                                    Label(L10n.detachClass, systemImage: "xmark.circle")
                                }
                                Divider()
                            }
                            ForEach(store.classes) { cls in
                                Menu {
                                    Button(action: { store.setSkillReference(classId: cls.id, subfolder: "") }) {
                                        let isExact = store.activeClassId == cls.id && store.activeClassSubfolder.isEmpty
                                        if isExact {
                                            Label("\(L10n.skillAllClass) (\(cls.materials.count))", systemImage: "checkmark")
                                        } else {
                                            Label("\(L10n.skillAllClass) (\(cls.materials.count))", systemImage: "book.closed")
                                        }
                                    }
                                    if !cls.subfolders.isEmpty {
                                        Divider()
                                        ForEach(cls.subfolders, id: \.self) { sf in
                                            let count = cls.materials.filter { $0.subfolder == sf || $0.subfolder.hasPrefix(sf + "/") }.count
                                            let isExact = store.activeClassId == cls.id && store.activeClassSubfolder == sf
                                            Button(action: { store.setSkillReference(classId: cls.id, subfolder: sf) }) {
                                                let nice = sf.replacingOccurrences(of: "/", with: " › ")
                                                if isExact {
                                                    Label("\(nice) (\(count))", systemImage: "checkmark")
                                                } else {
                                                    Label("\(nice) (\(count))", systemImage: "folder")
                                                }
                                            }
                                        }
                                    }
                                } label: {
                                    Label(cls.name, systemImage: "book.closed.fill")
                                }
                            }
                            Divider()
                            Button(action: { store.showNewClassSheet = true }) {
                                Label(L10n.newClass, systemImage: "plus")
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: store.activeClass == nil && store.workspaceBeforeTemp == nil ? "at" : "folder.fill")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(store.activeClass.map { Color(hex: $0.colorHex) } ?? DMTheme.textMuted)
                                // The wide "Pause now" button needs this room.
                                if !store.isPausing {
                                    Text(skillChipLabel)
                                        .font(DMFont.medium(11.5))
                                        .foregroundStyle(store.activeClass == nil ? DMTheme.textSecondary : DMTheme.textPrimary)
                                        .lineLimit(1)
                                }
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 8, weight: .semibold))
                                    .foregroundStyle(DMTheme.textMuted)
                            }
                            .modifier(ComposerControl(fill: store.activeClass.map { Color(hex: $0.colorHex).opacity(0.12) } ?? DMTheme.canvas))
                        }
                        .menuStyle(.button)
                        .buttonStyle(.plain)
                        .menuIndicator(.hidden)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .help(L10n.skillFocus)

                        Spacer()

                        // Compact permission mode pill (matches Turbo badge in image 2)
                        Menu {
                            ForEach(PermissionMode.allCases) { mode in
                                Button(action: { store.permissionMode = mode }) {
                                    if store.permissionMode == mode {
                                        Label(L10n.modeLabel(mode), systemImage: "checkmark")
                                    } else {
                                        Text(L10n.modeLabel(mode))
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "shield")
                                    .font(.system(size: 10))
                                    .foregroundStyle(store.permissionMode == .auto ? DMTheme.accentOrangeLight : DMTheme.textMuted)
                                Text(L10n.modeLabel(store.permissionMode))
                                    .font(DMFont.medium(11.5))
                                    .foregroundStyle(DMTheme.textSecondary)
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 8.5, weight: .semibold))
                                    .foregroundStyle(DMTheme.textMuted)
                            }
                            .modifier(ComposerControl())
                        }
                        .menuStyle(.button)
                        .buttonStyle(.plain)
                        .menuIndicator(.hidden)
                        .fixedSize()

                        // Send / Stop circular button
                        if store.isRunning {
                            if store.canPause && !store.isGeneratingImage {
                                PauseButton(isPausing: store.isPausing, canPauseNow: store.canPauseNow, action: store.pauseGeneration)
                            }
                            Button(action: { store.stopGeneration() }) {
                                Image(systemName: "stop.fill")
                                    .font(.system(size: 10.5, weight: .bold))
                                    .foregroundStyle(.white)
                                    .modifier(ComposerControl(fill: DMTheme.danger, circle: true))
                            }
                            .buttonStyle(.plain)
                            .help(L10n.t("Stop: ends the task", "Detener: termina la tarea"))
                            .accessibilityLabel(L10n.t("Stop", "Detener"))
                        } else {
                            let empty = draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && store.attachedFiles.isEmpty
                            Button(action: send) {
                                Image(systemName: "arrow.up")
                                    .font(.system(size: 15, weight: .bold))
                                    .hoverMotion(.nudge(x: 0, y: -2.5))
                                    .foregroundStyle(empty ? Color(hex: 0xB4B4C0) : Color(nsColor: .textBackgroundColor))
                                    .modifier(ComposerControl(fill: empty ? DMTheme.canvas : DMTheme.textPrimary, circle: true))
                            }
                            .buttonStyle(.motion)
                            .disabled(empty)
                            .accessibilityLabel(L10n.t("Send message", "Enviar mensaje"))
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(DMTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(
                            composerFocused.wrappedValue ? AnyShapeStyle(DMTheme.accentLineGradient) : AnyShapeStyle(DMTheme.borderStrong),
                            lineWidth: composerFocused.wrappedValue ? 1.15 : 1
                        )
                )
                .frame(maxWidth: 760)
            }
            .padding(.horizontal, 28)
            .padding(.top, 6)
            .padding(.bottom, 18)
            .background(DMTheme.canvas)
        }
        .background(DMTheme.canvas)
        .overlay {
            if isChatDropTargeted {
                ZStack {
                    DMTheme.canvas.opacity(0.84)
                    VStack(spacing: 10) {
                        Image(systemName: "arrow.down.doc.fill")
                            .font(.system(size: 32))
                            .foregroundStyle(DMTheme.brandGradient)
                        Text(L10n.t("Drop files or images to attach", "Suelta archivos o imágenes para adjuntar"))
                            .font(DMFont.demi(15))
                            .foregroundStyle(DMTheme.textPrimary)
                        Text(L10n.t("Images (OCR & Vision) · PDF · PPTX · DOCX · MD · TXT · Code", "Imágenes (OCR y visión) · PDF · PPTX · DOCX · MD · TXT · Código"))
                            .font(DMFont.mono(11))
                            .foregroundStyle(DMTheme.textMuted)
                    }
                    .padding(32)
                    .background(DMTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(DMTheme.brandGradient, style: StrokeStyle(lineWidth: 2, dash: [8, 5]))
                    )
                }
                .allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isChatDropTargeted) { providers in
            handleChatDrop(providers)
        }
    }

    private func handleChatDrop(_ providers: [NSItemProvider]) -> Bool {
        var matched = false
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                matched = true
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    var fileURL: URL?
                    if let data = item as? Data {
                        fileURL = URL(dataRepresentation: data, relativeTo: nil)
                    } else if let url = item as? URL {
                        fileURL = url
                    }
                    guard let resolved = fileURL.map({ ($0 as NSURL).filePathURL ?? $0 }) else { return }
                    Task { @MainActor in
                        store.attachFilesAsync([resolved])
                    }
                }
            }
        }
        return matched
    }

    private var isVisionActive: Bool {
        let modelHasVision = engine.liveModels.first(where: { $0.id == store.selectedModel })?.vision ?? false
        return modelHasVision && (!engine.managedRunning || engine.activeManagedPreset?.enablesVision == true)
    }

    private var skillChipLabel: String {
        if store.workspaceBeforeTemp != nil {
            return store.workspaceURL.lastPathComponent
        }
        guard let cls = store.activeClass else {
            return L10n.t("Folder", "Carpeta")
        }
        if !store.activeClassSubfolder.isEmpty {
            return URL(fileURLWithPath: store.activeClassSubfolder).lastPathComponent
        }
        return cls.name
    }

    private var compactDisplayModel: String {
        if engine.managedRunning && !engine.isConnected {
            let loading = L10n.compactModelName(engine.activeManagedModel)
            return loading.isEmpty ? L10n.loadingEngine : loading
        }
        let raw = store.selectedModel.isEmpty ? (engine.liveModels.first?.id ?? "") : store.selectedModel
        return raw.isEmpty ? L10n.chooseModel : L10n.compactModelName(raw)
    }

    /// Uses explicit `update_plan` steps when the model called `update_plan`, or automatically
    /// synthesizes live progress rows from the current turn's tool calls so the Antigravity-style
    /// step card always appears during multi-step work and disappears cleanly when finished.
    private func livePlanSteps() -> [PlanStep] {
        if !store.planSteps.isEmpty {
            return store.planSteps
        }
        guard store.isRunning else { return [] }
        guard let lastMsg = store.messages.last,
              lastMsg.role == .assistant,
              !lastMsg.toolCalls.isEmpty else {
            let label = store.statusText.isEmpty ? L10n.thinking : store.statusText
            return [PlanStep(title: label, status: "in_progress")]
        }
        let recent = Array(lastMsg.toolCalls.suffix(5))
        var rows: [PlanStep] = recent.map { tc in
            let st: String
            if tc.ok == true { st = "done" }
            else if tc.ok == false { st = "failed" }
            else { st = "in_progress" }
            let label = tc.summary.isEmpty ? L10n.t("Running \(tc.shownName)", "Ejecutando \(tc.shownName)") : "\(tc.shownName) · \(tc.summary)"
            return PlanStep(title: label, status: st)
        }
        if rows.allSatisfy({ $0.status == "done" || $0.status == "failed" }) {
            let nextLabel = store.statusText.isEmpty ? L10n.t("Preparing next step…", "Preparando siguiente paso…") : store.statusText
            rows.append(PlanStep(title: nextLabel, status: "in_progress"))
        }
        return rows
    }

    /// Options are only active on the latest answer, once the agent has finished.
    private func followUp(for msg: UIMessage) -> ((String) -> Void)? {
        guard !store.isRunning, msg.id == store.messages.last?.id else { return nil }
        return { store.sendPrompt($0) }
    }

    private func send() {
        let text = draft
        draft = ""
        store.sendPrompt(text)
    }
}

// MARK: - Add Context Popover ("+" button menu matching screenshot)

private struct AddContextPopoverView: View {
    @ObservedObject var store: AgentStore
    @Binding var draft: String
    let dismiss: () -> Void

    @State private var panel: String = "root" // root | folder | mentions | actions

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if panel == "root" {
                Text(L10n.addContext)
                    .font(DMFont.medium(11.5))
                    .foregroundStyle(DMTheme.textMuted)
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
                    .padding(.bottom, 4)

                popRow(icon: "paperclip", title: L10n.ctxFiles) {
                    dismiss()
                    store.pickChatAttachments()
                }
                popRow(icon: "folder", title: L10n.ctxFolder, showChevron: true) {
                    panel = "folder"
                }
                popRow(icon: "folder.badge.gearshape", title: L10n.t("Project", "Proyecto"), showChevron: true) {
                    panel = "project"
                }
                popRow(icon: "at", title: L10n.ctxMentions, showChevron: true) {
                    panel = "mentions"
                }
                popRow(icon: "square.and.pencil", title: L10n.ctxActions, showChevron: true) {
                    panel = "actions"
                }
                popRow(
                    icon: "externaldrive.badge.icloud",
                    title: L10n.ctxDrive,
                    trailing: store.isDriveLinked() ? L10n.driveLinked : L10n.ctxSetup,
                    trailingColor: store.isDriveLinked() ? DMTheme.success : DMTheme.accentBlue
                ) {
                    dismiss()
                    store.showDriveSetupSheet = true
                }
            } else if panel == "folder" {
                backHeader(L10n.ctxFolder)
                popRow(icon: "folder.badge.plus", title: L10n.attachWorkspace) {
                    dismiss()
                    store.pickWorkspace()
                }
                if !store.classes.isEmpty {
                    Rectangle().fill(DMTheme.divider).frame(height: 1).padding(.vertical, 3)
                    ForEach(store.classes) { cls in
                        popRow(icon: "book.closed.fill", title: cls.name, iconColor: Color(hex: cls.colorHex)) {
                            store.setSkillReference(classId: cls.id, subfolder: "")
                            dismiss()
                        }
                        ForEach(cls.subfolders, id: \.self) { sf in
                            popRow(icon: "folder", title: "  \(sf.replacingOccurrences(of: "/", with: " › "))", iconColor: Color(hex: cls.colorHex)) {
                                store.setSkillReference(classId: cls.id, subfolder: sf)
                                dismiss()
                            }
                        }
                    }
                }
                Rectangle().fill(DMTheme.divider).frame(height: 1).padding(.vertical, 3)
                popRow(icon: "plus", title: L10n.newClass) {
                    dismiss()
                    store.showNewClassSheet = true
                }
            } else if panel == "project" {
                backHeader(L10n.t("Project", "Proyecto"))
                popRow(icon: "plus", title: L10n.t("New project...", "Nuevo proyecto...")) {
                    dismiss()
                    store.showNewProjectSheet = true
                }
                if !store.projects.isEmpty {
                    Rectangle().fill(DMTheme.divider).frame(height: 1).padding(.vertical, 3)
                    ForEach(store.projects) { proj in
                        popRow(icon: "folder.badge.gearshape", title: proj.name, iconColor: DMTheme.accentBlue) {
                            store.openProject(proj)
                            dismiss()
                        }
                    }
                }
            } else if panel == "mentions" {
                backHeader(L10n.ctxMentions)
                ForEach(store.classes) { cls in
                    popRow(icon: "book.closed", title: "@\(cls.name)", iconColor: Color(hex: cls.colorHex)) {
                        store.setSkillReference(classId: cls.id, subfolder: "")
                        draft += (draft.isEmpty || draft.hasSuffix(" ") ? "" : " ") + "@\(cls.name) "
                        dismiss()
                    }
                    ForEach(cls.subfolders.prefix(6), id: \.self) { sf in
                        let short = URL(fileURLWithPath: sf).lastPathComponent
                        popRow(icon: "folder", title: "  @\(short)", iconColor: Color(hex: cls.colorHex)) {
                            store.setSkillReference(classId: cls.id, subfolder: sf)
                            draft += (draft.isEmpty || draft.hasSuffix(" ") ? "" : " ") + "@\(short) "
                            dismiss()
                        }
                    }
                }
                ForEach(store.documentHistory.prefix(5)) { doc in
                    popRow(icon: "doc.text", title: "@\(doc.title)") {
                        draft += (draft.isEmpty || draft.hasSuffix(" ") ? "" : " ") + "@\(doc.relativePath) "
                        dismiss()
                    }
                }
                if store.classes.isEmpty && store.documentHistory.isEmpty {
                    Text(L10n.t("No classes or files yet.", "Sin clases ni archivos aún."))
                        .font(DMFont.regular(12))
                        .foregroundStyle(DMTheme.textMuted)
                        .padding(12)
                }
            } else if panel == "actions" {
                backHeader(L10n.ctxActions)
                popRow(icon: "text.alignleft", title: L10n.t("Summarize documents", "Resumir documentos")) {
                    draft = L10n.t("Summarize the key points from the referenced documents with exact page/slide citations.", "Resume los puntos clave de los documentos referenciados citando páginas o slides exactos.")
                    dismiss()
                }
                popRow(icon: "doc.richtext", title: L10n.t("Create PDF report", "Crear reporte PDF")) {
                    draft = L10n.t("Create a clean PDF report using create_pdf about ", "Crea un reporte PDF limpio usando create_pdf sobre ")
                    dismiss()
                }
                popRow(icon: "globe", title: L10n.t("Search the web", "Buscar en la web")) {
                    draft = L10n.t("Search the web using web_search for ", "Busca en la web usando web_search sobre ")
                    dismiss()
                }
                if !store.skillManager.skills.isEmpty {
                    Rectangle().fill(DMTheme.divider).frame(height: 1).padding(.vertical, 3)
                    ForEach(store.skillManager.skills) { sk in
                        let pinned = store.pinnedSkillIds.contains(sk.id)
                        popRow(
                            icon: pinned ? "checkmark.circle.fill" : "wand.and.stars",
                            title: sk.name,
                            iconColor: pinned ? DMTheme.accentOrange : DMTheme.textSecondary,
                            trailing: pinned ? L10n.t("Active", "Activo") : nil,
                            trailingColor: DMTheme.accentOrange
                        ) {
                            if pinned { store.pinnedSkillIds.remove(sk.id) }
                            else { store.pinnedSkillIds.insert(sk.id) }
                        }
                    }
                }
            }
        }
        .padding(.bottom, 6)
        .padding(.horizontal, 4)
        .frame(width: 248)
        .background(DMTheme.canvas)
    }

    private func backHeader(_ title: String) -> some View {
        Button(action: { panel = "root" }) {
            HStack(spacing: 6) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 10.5, weight: .semibold))
                Text(title)
                    .font(DMFont.demi(12))
                Spacer()
            }
            .foregroundStyle(DMTheme.textSecondary)
            .padding(.horizontal, 10)
            .padding(.top, 8)
            .padding(.bottom, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func popRow(
        icon: String,
        title: String,
        iconColor: Color = DMTheme.textSecondary,
        showChevron: Bool = false,
        trailing: String? = nil,
        trailingColor: Color = DMTheme.accentBlue,
        action: @escaping () -> Void
    ) -> some View {
        AddContextRowView(
            icon: icon,
            title: title,
            iconColor: iconColor,
            showChevron: showChevron,
            trailing: trailing,
            trailingColor: trailingColor,
            action: action
        )
    }
}

private struct AddContextRowView: View {
    let icon: String
    let title: String
    let iconColor: Color
    let showChevron: Bool
    let trailing: String?
    let trailingColor: Color
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 13.5, weight: .regular))
                    .foregroundStyle(iconColor)
                    .frame(width: 18)
                Text(title)
                    .font(DMFont.medium(13))
                    .foregroundStyle(DMTheme.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if let trailing {
                    Text(trailing)
                        .font(DMFont.demi(12))
                        .foregroundStyle(trailingColor)
                } else if showChevron {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(DMTheme.textMuted)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7.5)
            .background(
                hovering ? DMTheme.overlayTint : Color.clear,
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

// MARK: - Local Drive Setup Sheet (Google Drive / iCloud Drive synced folders)

private struct DriveSetupSheetView: View {
    @ObservedObject var store: AgentStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let detected = store.detectedLocalDriveFolders()
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Image(systemName: "externaldrive.badge.icloud")
                    .font(.system(size: 18))
                    .foregroundStyle(DMTheme.accentBlue)
                Text(L10n.t("Connect Local Drive", "Conectar Drive local"))
                    .font(DMFont.bold(16))
                    .foregroundStyle(DMTheme.textPrimary)
                Spacer()
                Button(L10n.done) { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .tint(DMTheme.accentBlue)
                    .controlSize(.small)
            }

            Text(L10n.t(
                "DarkMatter works 100% locally. Link a synced Google Drive or iCloud Drive folder on this Mac so local models can search and reference its files with zero cloud tokens.",
                "DarkMatter funciona 100% local. Vincula tu carpeta sincronizada de Google Drive o iCloud Drive en esta Mac para que los modelos locales lean sus archivos sin tokens en la nube."
            ))
            .font(DMFont.regular(12.5))
            .foregroundStyle(DMTheme.textSecondary)

            if detected.isEmpty {
                Text(L10n.t("No synced Google Drive or iCloud Drive folders detected automatically. Choose any folder manually.", "No se detectó automáticamente una carpeta de Google Drive o iCloud Drive. Elige cualquier carpeta manualmente."))
                    .font(DMFont.regular(12))
                    .foregroundStyle(DMTheme.textMuted)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(DMTheme.surface, in: RoundedRectangle(cornerRadius: 10))
            } else {
                VStack(spacing: 8) {
                    ForEach(detected, id: \.url.path) { item in
                        let linked = store.recentWorkspaces.contains { $0.resolvingSymlinksInPath().path == item.url.resolvingSymlinksInPath().path }
                        HStack {
                            Image(systemName: "folder.fill")
                                .foregroundStyle(DMTheme.accentBlue)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.label)
                                    .font(DMFont.demi(13))
                                    .foregroundStyle(DMTheme.textPrimary)
                                Text(item.url.path)
                                    .font(DMFont.mono(10))
                                    .foregroundStyle(DMTheme.textMuted)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            Spacer()
                            Button(linked ? L10n.driveLinked : L10n.connect) {
                                store.switchWorkspace(to: item.url, openBrowser: true)
                                dismiss()
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(linked ? DMTheme.success : DMTheme.accentBlue)
                            .controlSize(.small)
                        }
                        .padding(11)
                        .background(DMTheme.surface, in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(DMTheme.border))
                    }
                }
            }

            HStack {
                Spacer()
                Button(L10n.attachWorkspace) {
                    dismiss()
                    store.pickWorkspace()
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(22)
        .frame(width: 480)
        .background(DMTheme.canvas)
    }
}

private struct MinimalWelcomeView: View {
    @ObservedObject var store: AgentStore
    @ObservedObject var engine: EngineManager
    let onSelect: (String) -> Void

    private var activeModelId: String {
        if !store.selectedModel.isEmpty { return store.selectedModel }
        if let first = engine.liveModels.first { return first.id }
        return ""
    }

    private var liveModel: LiveModelInfo? {
        engine.liveModels.first { $0.id == activeModelId } ?? engine.liveModels.first
    }

    private var supportsReasoning: Bool {
        if let live = liveModel {
            if live.reasoning { return true }
        }
        let lower = activeModelId.lowercased()
        if lower.isEmpty { return store.enableThinking }
        return lower.contains("inkling") || lower.contains("qwen4") || lower.contains("qwen3") || lower.contains("r1") || lower.contains("think")
    }

    private var supportsVision: Bool {
        if let live = liveModel {
            return live.vision
        }
        let lower = activeModelId.lowercased()
        return lower.contains("vl") || lower.contains("vision") || lower.contains("qwen4-35b")
    }

    private var contextBadge: String? {
        if let len = liveModel?.maxModelLen, len > 0 {
            return len >= 1024 ? "\(len / 1024)K" : "\(len)"
        }
        return nil
    }

    var body: some View {
        let starters = [
            (L10n.starterExplore, L10n.starterExplorePrompt),
            (L10n.starterWeb, L10n.starterWebPrompt),
            (L10n.starterFile, L10n.starterFilePrompt),
            (L10n.starterPlan, L10n.starterPlanPrompt)
        ]

        let activeFolderName = store.workspaceURL.lastPathComponent
        let activeModelName = L10n.compactModelName(store.selectedModel)

        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                Text(L10n.welcomeTitle)
                    .font(DMFont.bold(34))
                    .foregroundStyle(DMTheme.textPrimary)

                Text(L10n.t("Reasoning, vision, web, files and PDF, and shell, running on \(activeModelName).", "Razonamiento, visión, web, archivos, PDF y terminal, con \(activeModelName)."))
                    .font(DMFont.regular(13.5))
                    .foregroundStyle(DMTheme.textSecondary)
            }

            HStack(spacing: 10) {
                welcomeCard(
                    icon: "folder",
                    motion: .tilt,
                    title: L10n.t("Explore files", "Explorar archivos"),
                    subtitle: L10n.t("Look through \(activeFolderName)", "Revisa \(activeFolderName)"),
                    action: { onSelect(L10n.starterExplorePrompt) }
                )
                welcomeCard(
                    icon: "globe",
                    motion: .spin,
                    title: L10n.t("Search the web", "Buscar en la web"),
                    subtitle: L10n.t("Find current information", "Encuentra datos actuales"),
                    action: { onSelect(L10n.starterWebPrompt) }
                )
                welcomeCard(
                    icon: "doc.badge.plus",
                    motion: .grow,
                    title: L10n.t("Create a file", "Crear un archivo"),
                    subtitle: L10n.t("Draft a document or script", "Redacta un texto o script"),
                    action: { onSelect(L10n.starterFilePrompt) }
                )
                welcomeCard(
                    icon: "list.bullet.rectangle",
                    motion: .tilt,
                    title: L10n.t("Plan a project", "Planear un proyecto"),
                    subtitle: L10n.t("Break work into steps", "Divide el trabajo en pasos"),
                    action: { onSelect(L10n.starterPlanPrompt) }
                )
            }
        }
        .frame(maxWidth: 800, alignment: .leading)
        .padding(.horizontal, 24)
    }

    private func welcomeCard(icon: String, motion: HoverMotion, title: String, subtitle: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .regular))
                    .foregroundStyle(DMTheme.iconBlue)
                    .frame(height: 20)
                    .hoverMotion(motion)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(DMFont.demi(13.5))
                        .foregroundStyle(DMTheme.textPrimary)
                    Text(subtitle)
                        .font(DMFont.regular(12))
                        .foregroundStyle(DMTheme.textSecondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(DMTheme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(HoverBorder())
        }
        .buttonStyle(.motion(lift: 3))
    }

    private func capabilityIcon(_ symbol: String, label: String, active: Bool, color: Color) -> some View {
        HStack(spacing: 4.5) {
            Image(systemName: symbol)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(active ? color : DMTheme.textMuted.opacity(0.4))
            Text(label)
                .font(DMFont.regular(11))
                .foregroundStyle(active ? DMTheme.textSecondary : DMTheme.textMuted.opacity(0.45))
        }
        .help(active ? "\(label) ✓" : L10n.t("\(label) (not supported by current model)", "\(label) (no disponible en el modelo actual)"))
    }
}

// MARK: - Messages + Compact Activity & Plan

private struct MessageRow: View {
    @Binding var msg: UIMessage

    private var replyTimes: String {
        let modelName = msg.replyModelLabel ?? "Qwen / Local"
        if let end = msg.endedAt {
            return L10n.t("Started \(clock(msg.timestamp)) · Ended \(clock(end))", "Inicio \(clock(msg.timestamp)) · Fin \(clock(end))") + " · \(modelName)"
        }
        return L10n.t("Started", "Inicio") + " \(clock(msg.timestamp)) · \(modelName)"
    }

    var body: some View {
        if msg.role == .user {
            // Hybrid ChatGPT layout: user messages keep a right-aligned blue rounded bubble
            // (exact #EAF3FD in Light Mode, adapted deep blue in Dark Mode).
            HStack {
                Spacer(minLength: 96)
                VStack(alignment: .trailing, spacing: 6) {
                    Text(msg.text)
                        .textSelection(.enabled)
                        .multilineTextAlignment(.leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(DMTheme.userBubble, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .strokeBorder(DMTheme.userBubbleBorder, lineWidth: 1)
                        )
                        .frame(maxWidth: 540, alignment: .trailing)
                    MessageFooter(label: clock(msg.timestamp), copyText: msg.text)
                }
            }
        } else {
            // Assistant messages render transparently directly on the conversation canvas —
            // no bubble, no background fill, no card border (ChatGPT document aesthetic).
            VStack(alignment: .leading, spacing: 10) {
                if !msg.reasoning.isEmpty || !msg.toolCalls.isEmpty || msg.isStreaming {
                    CompactActivityView(msg: $msg)
                }

                if !msg.text.isEmpty {
                    MarkdownBlockView(text: msg.text)
                        .background(Color.clear)
                }

                if let err = msg.errorText {
                    HStack(spacing: 7) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(DMTheme.danger)
                        Text(err).font(.system(size: 12)).foregroundStyle(DMTheme.danger).textSelection(.enabled)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(DMTheme.danger.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(DMTheme.danger.opacity(0.28)))
                }

                MessageFooter(
                    label: replyTimes,
                    copyText: msg.isStreaming ? "" : [msg.text, msg.errorText ?? ""].filter { !$0.isEmpty }.joined(separator: "\n\n")
                )
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.clear)
        }
    }
}

private func clock(_ date: Date?) -> String {
    date?.formatted(date: .omitted, time: .standard) ?? ""
}

private struct MessageFooter: View {
    let label: String
    let copyText: String
    @State private var copied = false

    var body: some View {
        HStack(spacing: 8) {
            if !label.isEmpty {
                Text(label)
            }
            if !copyText.isEmpty {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(copyText, forType: .string)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copied = false }
                } label: {
                    Label(copied ? L10n.t("Copied", "Copiado") : L10n.t("Copy", "Copiar"),
                          systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(.plain)
            }
        }
        .font(DMFont.regular(11))
        .foregroundStyle(DMTheme.textMuted)
    }
}

private func formatElapsed(_ seconds: Int) -> String {
    if seconds < 60 { return "\(max(1, seconds))s" }
    let mins = seconds / 60
    let rem = seconds % 60
    return rem == 0 ? "\(mins)m" : "\(mins)m \(rem)s"
}

private struct ModelAlertBanner: View {
    let alert: ModelAlert
    let onStop: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        let tint: Color = (alert.severity == .critical) ? DMTheme.danger : DMTheme.accentOrange
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: alert.severity == .critical ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 13.5))
                .foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 1.5) {
                Text(alert.title)
                    .font(DMFont.demi(12.5))
                    .foregroundStyle(DMTheme.textPrimary)
                Text(alert.message)
                    .font(DMFont.regular(11.5))
                    .foregroundStyle(DMTheme.textSecondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            if alert.action == .stop {
                Button(L10n.t("Stop", "Detener")) {
                    onStop()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(DMTheme.textMuted)
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.plain)
            .contentShape(Circle())
            .help(L10n.t("Dismiss", "Cerrar"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(tint.opacity(0.09), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(tint.opacity(0.32), lineWidth: 1)
        )
    }
}

struct PauseButton: View {
    let isPausing: Bool
    let canPauseNow: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "pause.fill")
                    .font(.system(size: 11, weight: .bold))
                if isPausing {
                    Text(canPauseNow ? L10n.t("Pause now", "Pausar ya") : L10n.t("Pausing…", "Pausando…"))
                        .font(DMFont.medium(11.5))
                }
            }
            .foregroundStyle(isPausing ? DMTheme.accentBlue : DMTheme.textPrimary)
            .modifier(ComposerControl(fill: DMTheme.elevated, circle: !isPausing))
        }
        .buttonStyle(.motion)
        .disabled(isPausing && !canPauseNow)
        .fixedSize()
        .help(help)
        .accessibilityLabel(L10n.t("Pause", "Pausar"))
        .accessibilityHint(help)
    }

    private var help: String {
        if canPauseNow { return L10n.t("Pausing when this step ends. Click to pause now and repeat the step later.", "Se pausa al terminar este paso. Haz clic para pausar ya y repetir el paso después.") }
        if isPausing { return L10n.t("Pausing when the running tool ends", "Se pausa cuando termine la herramienta en curso") }
        return L10n.t("Pause: saves the work to continue later", "Pausar: guarda el trabajo para continuar después")
    }
}

struct FileChangesCard: View {
    let changes: FileCheckpoint.Summary
    let onToggle: () -> Void

    var body: some View {
        HStack(spacing: 11) {
            Image(systemName: changes.undone ? "arrow.uturn.backward.circle" : "doc.badge.ellipsis")
                .font(.system(size: 17))
                .foregroundStyle(DMTheme.textSecondary)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(changes.title)
                    .font(DMFont.demi(13))
                    .foregroundStyle(DMTheme.textPrimary)
                Text(changes.detail)
                    .font(DMFont.regular(11.5))
                    .foregroundStyle(changes.conflicts.isEmpty ? DMTheme.textSecondary : DMTheme.warning)
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            Button(action: onToggle) {
                Label(changes.undone ? L10n.t("Redo", "Rehacer") : L10n.t("Undo", "Deshacer"),
                      systemImage: changes.undone ? "arrow.uturn.forward" : "arrow.uturn.backward")
                    .font(DMFont.demi(12))
                    .foregroundStyle(DMTheme.textPrimary)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 7)
                    .background(DMTheme.elevated, in: Capsule())
                    .overlay(Capsule().strokeBorder(DMTheme.border))
            }
            .buttonStyle(.motion)
            .help(L10n.t("Only files the agent wrote, edited or deleted. Commands it ran are not undone.", "Solo los archivos que el agente escribió, editó o borró. Los comandos que ejecutó no se deshacen."))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(DMTheme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(DMTheme.border))
    }
}

struct PausedTaskCard: View {
    let record: PauseRecord
    let onResume: () -> Void
    let onDiscard: () -> Void

    var body: some View {
        HStack(spacing: 11) {
            Image(systemName: "pause.circle.fill")
                .font(.system(size: 20))
                .foregroundStyle(DMTheme.accentBlue)
            VStack(alignment: .leading, spacing: 2) {
                Text(record.title)
                    .font(DMFont.demi(13))
                    .foregroundStyle(DMTheme.textPrimary)
                Text(record.detail)
                    .font(DMFont.regular(11.5))
                    .foregroundStyle(DMTheme.textSecondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            Button(L10n.t("End task", "Terminar"), action: onDiscard)
                .buttonStyle(.plain)
                .font(DMFont.medium(12))
                .foregroundStyle(DMTheme.textSecondary)
                .help(L10n.t("Ends the task here. The chat and the files stay.", "Termina la tarea aquí. El chat y los archivos se quedan."))
            Button(action: onResume) {
                Label(L10n.t("Continue", "Continuar"), systemImage: "play.fill")
                    .font(DMFont.demi(12))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 7)
                    .background(DMTheme.actionBlue, in: Capsule())
            }
            .buttonStyle(.motion)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(DMTheme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(DMTheme.borderStrong))
    }
}

private struct CompactPlanCard: View {
    let steps: [PlanStep]
    var isRunning: Bool = false
    var statusText: String = ""
    var startedAt: Date? = nil
    @State private var expanded: Bool = true

    private var activeIndex: Int? {
        if let idx = steps.firstIndex(where: { $0.status == "in_progress" }) {
            return idx
        }
        guard isRunning else { return nil }
        return steps.firstIndex(where: { $0.status == "pending" })
    }

    var body: some View {
        let currentIdx = activeIndex
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                if expanded {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(steps.enumerated()), id: \.offset) { idx, step in
                            let effectiveStatus: String = {
                                if step.status == "done" || step.status == "failed" || step.status == "skipped" {
                                    return step.status
                                }
                                return (idx == currentIdx) ? "in_progress" : "pending"
                            }()
                            HStack(spacing: 11) {
                                planStepIcon(effectiveStatus, rowIndex: idx)
                                    .frame(width: 15, height: 15)
                                Text(step.title)
                                    .font(effectiveStatus == "in_progress" ? DMFont.demi(13.5) : DMFont.regular(13.5))
                                    .foregroundStyle(effectiveStatus == "done" ? DMTheme.textMuted : (effectiveStatus == "in_progress" ? DMTheme.textPrimary : DMTheme.textSecondary))
                                    .lineLimit(1)
                                Spacer()
                            }
                        }
                    }
                    .padding(.horizontal, 15)
                    .padding(.vertical, 13)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation(.easeInOut(duration: 0.14)) { expanded.toggle() }
                    }
                } else {
                    let done = steps.filter { $0.status == "done" }.count
                    HStack(spacing: 8) {
                        if isRunning {
                            FourDotSpinner()
                                .frame(width: 14, height: 14)
                        } else {
                            Image(systemName: "checklist")
                                .font(.system(size: 11))
                                .foregroundStyle(DMTheme.accentOrangeLight)
                        }
                        Text("\(L10n.activePlan) (\(done)/\(steps.count))")
                            .font(DMFont.medium(12))
                            .foregroundStyle(DMTheme.textSecondary)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(DMTheme.textMuted)
                    }
                    .padding(.horizontal, 13)
                    .padding(.vertical, 9)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation(.easeInOut(duration: 0.14)) { expanded.toggle() }
                    }
                }
            }
            .background(DMTheme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(DMTheme.border))

            // Live activity line with animated elapsed timer right beneath the card (matching Antigravity cue)
            if isRunning {
                TimelineView(.periodic(from: .now, by: 1.0)) { ctx in
                    let secs = max(0, Int(ctx.date.timeIntervalSince(startedAt ?? ctx.date)))
                    HStack(spacing: 8) {
                        Text(statusText.isEmpty ? L10n.thinking : statusText)
                            .font(DMFont.regular(12.5))
                            .foregroundStyle(DMTheme.textMuted)
                            .lineLimit(1)
                        Text(formatElapsed(secs))
                            .font(DMFont.mono(11.5))
                            .foregroundStyle(DMTheme.textMuted.opacity(0.8))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(DMTheme.textMuted.opacity(0.6))
                        Spacer()
                    }
                    .padding(.horizontal, 4)
                }
            }
        }
    }

    @ViewBuilder
    private func planStepIcon(_ status: String, rowIndex: Int) -> some View {
        switch status {
        case "in_progress":
            FourDotSpinner()
                .id("spinner-\(rowIndex)")
        case "done":
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 13.5, weight: .regular))
                .foregroundStyle(DMTheme.success)
        case "failed":
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: 13.5, weight: .regular))
                .foregroundStyle(DMTheme.danger)
        case "skipped":
            Image(systemName: "arrow.uturn.right.circle")
                .font(.system(size: 13.5, weight: .regular))
                .foregroundStyle(DMTheme.textMuted)
        default:
            Circle()
                .strokeBorder(DMTheme.textMuted.opacity(0.75), lineWidth: 1.2)
                .frame(width: 12.5, height: 12.5)
        }
    }
}

private struct CompactActivityView: View {
    @Binding var msg: UIMessage

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            TimelineView(.periodic(from: .now, by: 1.0)) { context in
                let secs = computeSeconds(now: context.date)
                Button(action: {
                    withAnimation(.easeInOut(duration: 0.14)) {
                        msg.activityExpanded.toggle()
                    }
                }) {
                    HStack(spacing: 8) {
                        Text(summaryLabel)
                            .font(DMFont.regular(12.5))
                            .foregroundStyle(msg.isStreaming ? DMTheme.textSecondary : DMTheme.textMuted)
                            .lineLimit(1)
                        if secs > 0 {
                            Text(formatElapsed(secs))
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(DMTheme.textMuted)
                        }
                        Image(systemName: msg.activityExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(DMTheme.textMuted)
                    }
                    .padding(.vertical, 2)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            if msg.activityExpanded {
                VStack(alignment: .leading, spacing: 6) {
                    if !msg.reasoning.isEmpty {
                        VStack(alignment: .leading, spacing: 0) {
                            Button(action: {
                                withAnimation(.easeInOut(duration: 0.12)) {
                                    msg.reasoningExpanded.toggle()
                                }
                            }) {
                                HStack(spacing: 6) {
                                    Image(systemName: "sparkles")
                                        .font(.system(size: 10))
                                        .foregroundStyle(DMTheme.accentOrangeLight)
                                    Text(L10n.reasoning)
                                        .font(DMFont.medium(11.5))
                                        .foregroundStyle(DMTheme.textSecondary)
                                    Spacer()
                                    Image(systemName: msg.reasoningExpanded ? "chevron.down" : "chevron.right")
                                        .font(.system(size: 8.5, weight: .semibold))
                                        .foregroundStyle(DMTheme.textMuted)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            if msg.reasoningExpanded {
                                Rectangle().fill(DMTheme.divider).frame(height: 1)
                                ScrollView {
                                    Text(msg.reasoning)
                                        .font(.system(size: 11.5, design: .monospaced))
                                        .foregroundStyle(DMTheme.textSecondary)
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(10)
                                }
                                .frame(maxHeight: 190)
                            }
                        }
                        .background(DMTheme.codeBg, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(DMTheme.border))
                    }

                    ForEach($msg.toolCalls) { $call in
                        CompactToolRow(call: $call)
                    }
                }
                .padding(.leading, 10)
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 1)
                        .fill(DMTheme.accentLineGradient.opacity(0.45))
                        .frame(width: 2)
                }
            }
        }
    }

    private func computeSeconds(now: Date) -> Int {
        if msg.isStreaming, let start = msg.startedAt {
            return max(1, Int(now.timeIntervalSince(start)))
        }
        return msg.elapsedSeconds ?? 0
    }

    private var summaryLabel: String {
        let tcCount = msg.toolCalls.count
        if msg.isStreaming {
            if let running = msg.toolCalls.last(where: { $0.ok == nil }) {
                return L10n.runningTool(running.shownName, tcCount)
            }
            if !msg.reasoning.isEmpty && msg.text.isEmpty {
                return tcCount > 0 ? L10n.preparingTools(tcCount) : L10n.thinking
            }
            return tcCount > 0 ? L10n.preparingTools(tcCount) : L10n.generating
        }
        if !msg.reasoning.isEmpty && tcCount > 0 {
            return L10n.reasonedWithTools(tcCount)
        }
        if tcCount > 0 {
            return L10n.toolCount(tcCount)
        }
        return L10n.reasoning
    }
}

private struct CompactToolRow: View {
    @Binding var call: ToolCallItem

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: { call.expanded.toggle() }) {
                HStack(spacing: 7) {
                    Image(systemName: iconName)
                        .font(.system(size: 10.5))
                        .foregroundStyle(statusColor)
                    Text(call.shownName)
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(DMTheme.textSecondary)
                    Text(call.summary)
                        .font(DMFont.regular(11.5))
                        .foregroundStyle(DMTheme.textMuted)
                        .lineLimit(1)
                    Spacer()
                    if let ms = call.durationMs {
                        Text("\(ms) ms")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(DMTheme.textMuted)
                    }
                    Image(systemName: call.expanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 8.5))
                        .foregroundStyle(DMTheme.textMuted)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5.5)
                .background(DMTheme.surface.opacity(0.75), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(DMTheme.border))
            }
            .buttonStyle(.plain)

            if call.expanded {
                VStack(alignment: .leading, spacing: 6) {
                    if let imgPath = call.imagePath, !imgPath.isEmpty, let nsImg = NSImage(contentsOfFile: imgPath) {
                        VStack(alignment: .leading, spacing: 6) {
                            Image(nsImage: nsImg)
                                .resizable()
                                .scaledToFit()
                                .frame(maxWidth: 320, maxHeight: 280)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(DMTheme.borderStrong))
                            HStack(spacing: 8) {
                                Text(URL(fileURLWithPath: imgPath).lastPathComponent)
                                    .font(DMFont.mono(10.5))
                                    .foregroundStyle(DMTheme.textSecondary)
                                    .lineLimit(1)
                                Spacer()
                                Button(L10n.open) {
                                    NSWorkspace.shared.open(URL(fileURLWithPath: imgPath))
                                }
                                .font(DMFont.demi(11))
                                .buttonStyle(.borderedProminent)
                                .tint(DMTheme.accentOrange)
                                .controlSize(.mini)
                                Button(L10n.showInFinder) {
                                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: imgPath)])
                                }
                                .font(DMFont.regular(11))
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }
                        }
                        .padding(6)
                    } else if let pdf = call.pdfPath, !pdf.isEmpty {
                        HStack(spacing: 8) {
                            Image(systemName: "doc.fill")
                                .font(.system(size: 14))
                                .foregroundStyle(DMTheme.accentOrangeLight)
                            Text(URL(fileURLWithPath: pdf).lastPathComponent)
                                .font(DMFont.demi(12))
                                .foregroundStyle(DMTheme.textPrimary)
                                .lineLimit(1)
                            Spacer()
                            Button(L10n.openPDF) {
                                NSWorkspace.shared.open(URL(fileURLWithPath: pdf))
                            }
                            .font(DMFont.demi(11))
                            .buttonStyle(.borderedProminent)
                            .tint(DMTheme.accentOrange)
                            .controlSize(.mini)
                            Button(L10n.showInFinder) {
                                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: pdf)])
                            }
                            .font(DMFont.regular(11))
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                        .padding(6)
                    } else if let diff = call.diff, !diff.isEmpty {
                        DiffView(diff: diff)
                    } else if !call.sources.isEmpty {
                        ForEach(call.sources) { src in
                            Link(destination: URL(string: src.url) ?? URL(string: "https://example.com")!) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(src.title)
                                        .font(DMFont.demi(11.5))
                                        .foregroundStyle(DMTheme.accentBlue)
                                    if !src.snippet.isEmpty {
                                        Text(src.snippet)
                                            .font(DMFont.regular(11))
                                            .foregroundStyle(DMTheme.textSecondary)
                                            .lineLimit(2)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(7)
                                .background(DMTheme.elevated, in: RoundedRectangle(cornerRadius: 7))
                            }
                        }
                    } else if let cmd = call.command {
                        Text("$ \(cmd)\n\n\(call.stdout ?? "")\((call.stderr ?? "").isEmpty ? "" : "\n[stderr]\n" + (call.stderr ?? ""))")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(DMTheme.textSecondary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Text(call.errorText ?? call.argumentsJSON)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(DMTheme.textSecondary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(10)
                .background(DMTheme.codeBg, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(DMTheme.border))
                .padding(.top, 4)
            }
        }
    }

    private var iconName: String {
        switch call.name {
        case "web_search", "fetch_url": return "globe"
        case "write_file", "edit_file": return "square.and.pencil"
        case "read_file", "list_dir", "search_files": return "doc.text.magnifyingglass"
        case "run_command": return "terminal"
        case MCPManager.findTool, MCPManager.useTool: return "powerplug"
        case "update_plan": return "checklist"
        case "save_artifact": return "doc.richtext"
        case "create_pdf": return "doc.badge.arrow.up"
        default: return "wrench"
        }
    }

    private var statusColor: Color {
        if call.ok == false { return DMTheme.danger }
        if call.ok == true { return DMTheme.accentBlue }
        return DMTheme.accentOrange
    }
}

// MARK: - Collapsible Right Panel

private struct CollapsibleRightPanel: View {
    @ObservedObject var store: AgentStore
    @ObservedObject var engine: EngineManager

    @State private var openPlan = false
    @State private var openExplorer = true
    @State private var openEditor = false
    @State private var openChanges = false
    @State private var openArtifacts = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(L10n.panel)
                    .font(DMFont.demi(12.5))
                    .foregroundStyle(DMTheme.textPrimary)
                Spacer()
                Button(action: {
                    withAnimation(.easeInOut(duration: 0.16)) { store.showInspector = false }
                }) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11))
                        .foregroundStyle(DMTheme.textMuted)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)

            Rectangle().fill(DMTheme.divider).frame(height: 1)

            ScrollView {
                VStack(spacing: 8) {
                    if !store.planSteps.isEmpty {
                        CollapsibleSection(
                            title: "\(L10n.activePlan) (\(store.planSteps.filter { $0.status == "done" }.count)/\(store.planSteps.count))",
                            icon: "checklist",
                            isExpanded: $openPlan
                        ) {
                            VStack(alignment: .leading, spacing: 5) {
                                ForEach(store.planSteps) { step in
                                    HStack(spacing: 7) {
                                        Image(systemName: step.status == "done" ? "checkmark.circle.fill" : (step.status == "in_progress" ? "circle.lefthalf.filled" : "circle"))
                                            .font(.system(size: 11))
                                            .foregroundStyle(step.status == "done" ? DMTheme.success : (step.status == "in_progress" ? DMTheme.accentOrange : DMTheme.textMuted))
                                        Text(step.title)
                                            .font(DMFont.regular(11.5))
                                            .foregroundStyle(step.status == "done" ? DMTheme.textMuted : DMTheme.textSecondary)
                                            .strikethrough(step.status == "done")
                                    }
                                }
                            }
                        }
                    }

                    CollapsibleSection(title: "\(L10n.files) (\(store.workspaceURL.lastPathComponent))", icon: "folder", isExpanded: $openExplorer) {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Button(action: { store.pickWorkspace() }) {
                                    Label(L10n.changeFolder, systemImage: "folder.badge.gearshape")
                                        .font(DMFont.medium(11))
                                        .foregroundStyle(DMTheme.textPrimary)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 5)
                                        .background(DMTheme.elevated, in: RoundedRectangle(cornerRadius: 6))
                                }
                                .buttonStyle(.plain)
                                Spacer()
                                Button(action: { store.refreshTree() }) {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.system(size: 11))
                                        .foregroundStyle(DMTheme.textSecondary)
                                }
                                .buttonStyle(.plain)
                            }
                            VStack(alignment: .leading, spacing: 1) {
                                ForEach(store.fileTree) { node in
                                    FileTreeRow(node: node, depth: 0, store: store) { openEditor = true }
                                }
                            }
                            .padding(.top, 2)
                        }
                    }

                    CollapsibleSection(
                        title: store.openFilePath.isEmpty ? L10n.editor : "\(L10n.editor) · \(URL(fileURLWithPath: store.openFilePath).lastPathComponent)",
                        icon: "doc.text",
                        isExpanded: $openEditor
                    ) {
                        if store.openFilePath.isEmpty {
                            Text(L10n.editorEmpty)
                                .font(DMFont.regular(11.5))
                                .foregroundStyle(DMTheme.textMuted)
                        } else {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    if store.openFilePath.lowercased().hasSuffix(".md") {
                                        Button(store.previewMarkdown ? L10n.edit : L10n.preview) {
                                            store.previewMarkdown.toggle()
                                        }
                                        .font(DMFont.regular(10.5))
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)
                                    }
                                    Spacer()
                                    Button(store.saveFlash ? L10n.saved : L10n.save) {
                                        store.saveOpenFile()
                                    }
                                    .font(DMFont.demi(10.5))
                                    .buttonStyle(.borderedProminent)
                                    .tint(DMTheme.accentOrange)
                                    .controlSize(.mini)
                                }
                                if store.previewMarkdown {
                                    MarkdownBlockView(text: store.openFileContent)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                } else {
                                    TextEditor(text: $store.openFileContent)
                                        .font(.system(size: 11.5, design: .monospaced))
                                        .scrollContentBackground(.hidden)
                                        .background(DMTheme.canvas)
                                        .foregroundStyle(DMTheme.textPrimary)
                                        .frame(minHeight: 200, maxHeight: 320)
                                        .clipShape(RoundedRectangle(cornerRadius: 6))
                                }
                            }
                        }
                    }

                    CollapsibleSection(
                        title: store.changes.isEmpty ? L10n.changes : "\(L10n.changes) (\(store.changes.count))",
                        icon: "square.and.pencil",
                        isExpanded: $openChanges
                    ) {
                        if store.changes.isEmpty {
                            Text(L10n.noChanges)
                                .font(DMFont.regular(11.5))
                                .foregroundStyle(DMTheme.textMuted)
                        } else {
                            VStack(spacing: 8) {
                                ForEach(store.changes) { ch in
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack {
                                            Text(ch.path)
                                                .font(.system(size: 11, weight: .medium, design: .monospaced))
                                                .foregroundStyle(DMTheme.textPrimary)
                                                .lineLimit(1)
                                            Spacer()
                                            Button(L10n.open) {
                                                store.openFile(relPath: ch.path)
                                                openEditor = true
                                            }
                                            .font(DMFont.regular(10))
                                            .buttonStyle(.plain)
                                            .foregroundStyle(DMTheme.accentBlue)
                                        }
                                        if !ch.diff.isEmpty { DiffView(diff: ch.diff) }
                                    }
                                }
                            }
                        }
                    }

                    if !store.artifacts.isEmpty {
                        CollapsibleSection(title: "\(L10n.artifacts) (\(store.artifacts.count))", icon: "doc.richtext", isExpanded: $openArtifacts) {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(store.artifacts) { art in
                                    Button(action: {
                                        store.openFile(relPath: art.path, renderMarkdown: true)
                                        openEditor = true
                                    }) {
                                        HStack {
                                            Text(art.title)
                                                .font(DMFont.regular(11.5))
                                                .foregroundStyle(DMTheme.accentBlue)
                                                .lineLimit(1)
                                            Spacer()
                                        }
                                        .padding(.vertical, 3)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
                .padding(10)
            }
        }
        .background(DMTheme.sidebar)
        .onChange(of: store.openFilePath) { _, newVal in
            if !newVal.isEmpty { openEditor = true }
        }
        .onChange(of: store.planSteps.count) { _, newCount in
            if newCount > 0 { openPlan = true }
        }
    }
}

private struct CollapsibleSection<Content: View>: View {
    let title: String
    let icon: String
    @Binding var isExpanded: Bool
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: {
                withAnimation(.easeInOut(duration: 0.14)) { isExpanded.toggle() }
            }) {
                HStack(spacing: 8) {
                    Image(systemName: icon)
                        .font(.system(size: 11))
                        .foregroundStyle(isExpanded ? DMTheme.accentOrangeLight : DMTheme.textMuted)
                    Text(title)
                        .font(DMFont.demi(12))
                        .foregroundStyle(DMTheme.textPrimary)
                        .lineLimit(1)
                    Spacer()
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(DMTheme.textMuted)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 9)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                Rectangle().fill(DMTheme.divider).frame(height: 1)
                content().padding(11)
            }
        }
        .background(DMTheme.surface, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(DMTheme.border))
    }
}

// MARK: - Floating Context Card (Screenshot 3 style)

private struct SidebarContextCard: View {
    @ObservedObject var store: AgentStore
    @ObservedObject var engine: EngineManager
    let dismissMenu: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header
            HStack(spacing: 11) {
                DarkMatterLogoBadge(size: 32)
                VStack(alignment: .leading, spacing: 1) {
                    Text("DarkMatter")
                        .font(DMFont.demi(13.5))
                        .foregroundStyle(DMTheme.textPrimary)
                    Text(engine.isConnected ? (engine.liveModels.first.map { L10n.compactModelName($0.id) } ?? L10n.activeModel) : L10n.offline)
                        .font(DMFont.regular(11.5))
                        .foregroundStyle(DMTheme.textMuted)
                        .lineLimit(1)
                }
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            Rectangle().fill(DMTheme.divider).frame(height: 1)
                .padding(.horizontal, 12)

            VStack(spacing: 2) {
                ContextMenuRow(
                    icon: "speedometer",
                    title: L10n.performanceTitle,
                    trailingText: store.lastTokPerSec > 0 ? String(format: "%.0f t/s", store.lastTokPerSec) : nil,
                    showChevron: true
                ) {
                    dismissMenu()
                    store.sidebarSection = .performance
                }

                ContextMenuRow(
                    icon: "doc.richtext",
                    title: L10n.documentsTitle,
                    trailingText: store.documentHistory.isEmpty ? nil : "\(store.documentHistory.count)",
                    showChevron: true
                ) {
                    dismissMenu()
                    store.scanWorkspaceDocuments()
                    store.sidebarSection = .documents
                }

                ContextMenuRow(
                    icon: "folder",
                    title: L10n.attachWorkspace,
                    trailingText: "⌘O",
                    showChevron: false
                ) {
                    dismissMenu()
                    store.pickWorkspace()
                }

                ContextMenuRow(
                    icon: "sidebar.right",
                    title: L10n.togglePanel,
                    trailingText: "⇧⌘I",
                    showChevron: false
                ) {
                    dismissMenu()
                    withAnimation(.easeInOut(duration: 0.16)) { store.showInspector.toggle() }
                }

                ContextMenuRow(
                    icon: "gearshape",
                    title: L10n.settings,
                    trailingText: "⌘,",
                    showChevron: false
                ) {
                    dismissMenu()
                    store.showSettings = true
                }
            }
            .padding(6)

            Rectangle().fill(DMTheme.divider).frame(height: 1)
                .padding(.horizontal, 12)

            VStack(spacing: 2) {
                ContextMenuRow(
                    icon: "arrow.clockwise",
                    title: L10n.refreshModels,
                    trailingText: nil,
                    showChevron: false
                ) {
                    dismissMenu()
                    engine.refreshSharedModels()
                }

                ContextMenuRow(
                    icon: "square.and.pencil",
                    title: L10n.newChat,
                    trailingText: "⌘N",
                    showChevron: false
                ) {
                    dismissMenu()
                    store.newChat()
                }
            }
            .padding(6)
        }
        .frame(width: 248)
        .background(
            FrostedBackground(
                material: .popover,
                blendingMode: .withinWindow,
                tintColor: DMTheme.glassTint
            )
        )
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(DMTheme.borderStrong, lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.24), radius: 22, y: 10)
    }
}

private struct SettingsSidebarButton: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: hovering ? "gearshape.fill" : "gearshape")
                .font(.system(size: 16, weight: .medium))
                .hoverMotion(.spin)
                .foregroundStyle(hovering ? AnyShapeStyle(DMTheme.brandGradient) : AnyShapeStyle(DMTheme.cloverIdle))
                .frame(width: 32, height: 32)
                .background(
                    hovering ? DMTheme.overlayTint : Color.clear,
                    in: Circle()
                )
                .contentShape(Circle())
        }
        .buttonStyle(.motion)
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.14)) { hovering = inside }
        }
        .help("\(L10n.settings) (⌘,)")
        .accessibilityLabel(L10n.settings)
    }
}

private struct ContextMenuRow: View {
    let icon: String
    let title: String
    let trailingText: String?
    let showChevron: Bool
    var badge: String? = nil
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 13.5, weight: .regular))
                    .foregroundStyle(DMTheme.textSecondary)
                    .frame(width: 18)
                Text(title)
                    .font(DMFont.regular(13))
                    .foregroundStyle(DMTheme.textPrimary)
                    .lineLimit(1)
                if let badge {
                    Text(badge)
                        .font(DMFont.demi(9.5))
                        .textCase(.uppercase)
                        .tracking(0.5)
                        .foregroundStyle(DMTheme.accentOrange)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(DMTheme.accentOrange.opacity(0.13), in: Capsule())
                }
                Spacer(minLength: 6)
                if let hint = trailingText {
                    Text(hint)
                        .font(DMFont.regular(11.5))
                        .foregroundStyle(DMTheme.textMuted)
                } else if showChevron {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(DMTheme.textMuted)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7.5)
            .background(
                hovering ? DMTheme.overlayTint : Color.clear,
                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

// MARK: - Two-Column Settings Workspace (Screenshot 2 style, technical controls at TOP)

private enum SettingsCategory: String, CaseIterable, Identifiable {
    case engine
    case imageGen
    case storage
    case skills
    case connections
    case general
    case logs

    var id: String { rawValue }

    var title: String {
        switch self {
        case .engine: return L10n.catEngineTitle
        case .imageGen: return L10n.t("Image Generation", "Crear imágenes")
        case .storage: return L10n.catStorageTitle
        case .skills: return L10n.t("Skills", "Skills")
        case .connections: return L10n.t("Connections", "Conexiones")
        case .general: return L10n.catGeneralTitle
        case .logs: return L10n.catLogsTitle
        }
    }

    var subtitle: String {
        switch self {
        case .engine: return L10n.catEngineSub
        case .imageGen: return L10n.t("Local 4-bit models inside Splash's folder (0 MB idle) and optional OpenAI / Gemini cloud APIs", "Modelos locales 4-bit en la carpeta de Splash (0 MB en reposo) y APIs opcionales de OpenAI / Gemini")
        case .storage: return L10n.catStorageSub
        case .skills: return L10n.t("Loaded SKILL.md packs (logo-design, SwiftUI/Xcode, Study & custom skills)", "Skills cargadas (logo-design, SwiftUI/Xcode, Estudio y personalizadas)")
        case .connections: return L10n.t("External tools for the agent (MCP)", "Herramientas externas para el agente (MCP)")
        case .general: return L10n.catGeneralSub
        case .logs: return L10n.catLogsSub
        }
    }

    var icon: String {
        switch self {
        case .engine: return "cpu"
        case .imageGen: return "photo.on.rectangle.angled"
        case .storage: return "externaldrive"
        case .skills: return "wand.and.stars"
        case .connections: return "powerplug"
        case .general: return "gearshape"
        case .logs: return "terminal"
        }
    }
}

private struct SettingsWorkspaceView: View {
    @ObservedObject var store: AgentStore
    @ObservedObject var engine: EngineManager
    @AppStorage("dm_appearance") private var appearanceRaw: String = AppearancePreference.system.rawValue
    @AppStorage(L10n.languageKey) private var languageRaw: String = AppLanguage.system.rawValue
    @AppStorage(AutoContinue.key) private var autoContinue: Bool = false
    @AppStorage(EngineManager.saveMemoryKey) private var saveMemory: Bool = false

    @State private var selected: SettingsCategory = .engine
    @State private var searchQuery: String = ""
    @State private var modelToDelete: SharedModelInfo? = nil

    private var filteredCategories: [SettingsCategory] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return SettingsCategory.allCases }
        return SettingsCategory.allCases.filter {
            $0.title.lowercased().contains(q) || $0.subtitle.lowercased().contains(q)
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            // Left frosted settings rail (Screenshot 2)
            VStack(alignment: .leading, spacing: 0) {
                Button(action: { store.showSettings = false }) {
                    HStack(spacing: 7) {
                        Image(systemName: "arrow.left")
                            .font(.system(size: 12, weight: .medium))
                        Text(L10n.backToApp)
                            .font(DMFont.medium(13))
                    }
                    .foregroundStyle(DMTheme.textSecondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.top, 36)
                .padding(.horizontal, 8)
                .overlay(alignment: .trailing) {
                    EmptyView()
                }

                // Search bar pill
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12))
                        .foregroundStyle(DMTheme.textMuted)
                    TextField(L10n.searchSettings, text: $searchQuery)
                        .textFieldStyle(.plain)
                        .font(DMFont.regular(12.5))
                        .foregroundStyle(DMTheme.textPrimary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6.5)
                .background(DMTheme.overlayTint, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(DMTheme.border))
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        settingsGroup(title: L10n.sectionEngine, items: [.engine, .imageGen, .storage])
                        settingsGroup(title: L10n.sectionApp, items: [.skills, .connections, .general, .logs])
                    }
                    .padding(.horizontal, 10)
                    .padding(.top, 6)
                }
                Spacer()
            }
            .frame(width: 232)
            .background(
                FrostedBackground(
                    material: .sidebar,
                    blendingMode: .behindWindow,
                    tintColor: DMTheme.sidebarTint
                )
                .ignoresSafeArea()
            )
            .overlay(alignment: .trailing) {
                Rectangle().fill(DMTheme.border).frame(width: 0.75)
                    .ignoresSafeArea()
            }

            // Right spacious pane (Screenshot 2: clean title + hairline-separated rows)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(selected.title)
                                .font(DMFont.bold(24))
                                .foregroundStyle(DMTheme.textPrimary)
                            if selected == .imageGen {
                                HStack(spacing: 8) {
                                    Text(selected.subtitle)
                                        .font(DMFont.regular(13))
                                        .foregroundStyle(DMTheme.textMuted)
                                    TagPill(text: "BETA", color: DMTheme.accentOrange)
                                }
                                .padding(.top, 4)
                            } else {
                                Text(selected.subtitle)
                                    .font(DMFont.regular(13))
                                    .foregroundStyle(DMTheme.textMuted)
                                    .padding(.top, 4)
                            }
                        }
                        Spacer()
                        DownloadsToolbarButton(downloads: store.downloads)
                    }
                    .padding(.bottom, 26)

                    switch selected {
                    case .engine:
                        engineSection
                    case .imageGen:
                        ImageGenSettingsView(store: store)
                    case .storage:
                        storageSection
                    case .skills:
                        skillsSection
                    case .connections:
                        ConnectionsSettingsView(mcp: store.mcp, workspace: store.workspaceURL)
                    case .general:
                        generalSection
                    case .logs:
                        logsSection
                    }
                }
                .frame(maxWidth: 720, alignment: .leading)
                .padding(.horizontal, 48)
                .padding(.top, 48)
                .padding(.bottom, 40)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(DMTheme.canvas)
        }
        .ignoresSafeArea(.container, edges: .top)
        .onAppear {
            if let req = store.requestedSettingsCategory, let cat = SettingsCategory(rawValue: req) {
                selected = cat
                store.requestedSettingsCategory = nil
            }
        }
        .onChange(of: store.requestedSettingsCategory) { _, newVal in
            if let req = newVal, let cat = SettingsCategory(rawValue: req) {
                selected = cat
                store.requestedSettingsCategory = nil
            }
        }
        .alert(
            L10n.t("Delete model?", "¿Eliminar modelo?"),
            isPresented: Binding(
                get: { modelToDelete != nil },
                set: { if !$0 { modelToDelete = nil } }
            ),
            presenting: modelToDelete
        ) { target in
            Button(L10n.t("Delete", "Eliminar"), role: .destructive) {
                engine.deleteSharedModel(target)
                modelToDelete = nil
            }
            Button(L10n.t("Cancel", "Cancelar"), role: .cancel) {
                modelToDelete = nil
            }
        } message: { target in
            Text(L10n.t(
                "This removes \(target.id) (\(target.sizeHuman)) from Splash's shared models folder. Blobs used by other models are kept.",
                "Esto eliminará \(target.id) (\(target.sizeHuman)) de la carpeta de modelos de Splash. Los archivos compartidos con otros modelos se conservan."
            ))
        }
    }

    @ViewBuilder
    private func settingsGroup(title: String, items: [SettingsCategory]) -> some View {
        let visible = items.filter { filteredCategories.contains($0) }
        if !visible.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(DMFont.medium(11))
                    .foregroundStyle(DMTheme.textMuted)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 2)
                ForEach(visible) { cat in
                    let isSel = selected == cat
                    Button(action: { selected = cat }) {
                        HStack(spacing: 9) {
                            Image(systemName: cat.icon)
                                .font(.system(size: 13))
                                .foregroundStyle(isSel ? DMTheme.textPrimary : DMTheme.textSecondary)
                                .frame(width: 18)
                            Text(cat.title)
                                .font(isSel ? DMFont.medium(13) : DMFont.regular(13))
                                .foregroundStyle(isSel ? DMTheme.textPrimary : DMTheme.textSecondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                            Spacer()
                            if cat == .imageGen {
                                TagPill(text: "BETA", color: DMTheme.accentOrange)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(isSel ? DMTheme.overlayTint : Color.clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(isSel ? DMTheme.accentBlue.opacity(0.85) : Color.clear, lineWidth: 1.25)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func settingsSectionHeading(_ text: String) -> some View {
        Text(text)
            .font(DMFont.demi(12.5))
            .foregroundStyle(DMTheme.textPrimary)
            .padding(.top, 18)
            .padding(.bottom, 8)
    }

    private func settingsRow<Control: View>(
        title: String,
        description: String,
        @ViewBuilder control: () -> Control
    ) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 20) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(DMFont.medium(13.5))
                        .foregroundStyle(DMTheme.textPrimary)
                    Text(description)
                        .font(DMFont.regular(12))
                        .foregroundStyle(DMTheme.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 16)
                control()
            }
            .padding(.vertical, 16)
            Rectangle().fill(DMTheme.divider).frame(height: 1)
        }
    }

    private var engineSection: some View {
        VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 0) {
                settingsSectionHeading(L10n.splashUpdates)
                SplashUpdatesSettingsBlock(updater: store.splashUpdater, engine: engine, store: store)

            settingsRow(
                title: L10n.splashEndpoint,
                description: L10n.t("Auto-connects to Splash.app if already running on port 8000.", "Se conecta automáticamente a Splash.app si ya está abierto en el puerto 8000.")
            ) {
                HStack(spacing: 8) {
                    TextField("http://127.0.0.1:8000", text: $engine.splashURL)
                        .textFieldStyle(.plain)
                        .font(DMFont.mono(11.5))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .frame(width: 210)
                        .background(DMTheme.surface, in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(DMTheme.border))
                    Button(L10n.connect) {
                        store.saveConfig()
                        Task { await engine.probe() }
                    }
                    .buttonStyle(.bordered)
                }
            }

            settingsRow(
                title: L10n.engineLauncher,
                description: L10n.t("M4 16 GB tuning profile with capped 2 GiB SSD prefix cache.", "Perfil optimizado para M4 16 GB con caché en disco limitada a 2 GiB.")
            ) {
                Picker("", selection: $store.selectedPreset) {
                    ForEach(EnginePreset.allCases) { p in
                        Text(p.label).tag(p)
                    }
                }
                .labelsHidden()
                .frame(width: 260)
                .onChange(of: store.selectedPreset) { _, _ in
                    store.saveConfig()
                }
            }

            settingsRow(
                title: L10n.t("Save memory (Qwen4)", "Ahorrar memoria (Qwen4)"),
                description: L10n.t("Keeps only the experts most likely to be used in RAM and reads the rest from the SSD. Frees about 2 GB but answers more slowly. Changing it stops the model until your next message.",
                                    "Deja en RAM solo los expertos que más probablemente se usen y lee el resto del SSD. Libera unos 2 GB, pero responde más lento. Al cambiarlo, el modelo se detiene hasta tu próximo mensaje.")
            ) {
                Toggle("", isOn: $saveMemory)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .tint(DMTheme.actionBlue)
                    .accessibilityLabel(L10n.t("Save memory", "Ahorrar memoria"))
                    .disabled(store.coordinator.anyRunning)
                    .onChange(of: saveMemory) { _, _ in
                        if engine.managedRunning { engine.stopEngine() }
                    }
            }

            if let err = engine.lastError {
                Text(err)
                    .font(DMFont.regular(12))
                    .foregroundStyle(DMTheme.danger)
                    .padding(.top, 10)
            }

            }
            .padding(0)

            CloudSettingsCard()

            HStack(spacing: 8) {
                settingsSectionHeading(L10n.installedModels)
                Spacer()
                Button(action: {
                    try? FileManager.default.createDirectory(at: EngineManager.sharedModelsDir, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(EngineManager.sharedModelsDir)
                }) {
                    Label(L10n.t("Models Folder", "Carpeta de modelos"), systemImage: "folder")
                        .font(DMFont.medium(11.5))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help(EngineManager.sharedModelsDir.path)

                if engine.managedRunning {
                    Button(L10n.stopEngine, role: .destructive) { engine.stopEngine() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                } else {
                    Button(action: { engine.refreshSharedModels() }) {
                        Label(L10n.refreshModels, systemImage: "arrow.clockwise")
                            .font(DMFont.medium(11.5))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            ForEach(engine.sharedModels) { m in
                settingsRow(
                    title: m.id,
                    description: "\(m.sizeHuman) · \(m.source)\(m.supportsNVFP4 ? " · NVFP4" : "")"
                ) {
                    HStack(spacing: 8) {
                        Button(m.ready ? L10n.start : L10n.incomplete) {
                            engine.startEngine(modelId: m.id, preset: store.selectedPreset)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(!m.ready || engine.managedRunning)

                        Menu {
                            if m.ready && !engine.managedRunning {
                                Button(action: {
                                    engine.startEngine(modelId: m.id, preset: store.selectedPreset)
                                }) {
                                    Label(L10n.start, systemImage: "play.fill")
                                }
                            }
                            Button(action: {
                                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: m.path)])
                            }) {
                                Label(L10n.revealInFinder, systemImage: "folder")
                            }
                            Button(action: {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(m.id, forType: .string)
                            }) {
                                Label(L10n.t("Copy Model ID", "Copiar ID del modelo"), systemImage: "doc.on.doc")
                            }
                            Divider()
                            Button(role: .destructive, action: {
                                modelToDelete = m
                            }) {
                                Label(L10n.t("Delete Model…", "Eliminar modelo…"), systemImage: "trash")
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .font(.system(size: 14.5))
                                .foregroundStyle(DMTheme.textSecondary)
                                .frame(width: 26, height: 26)
                                .contentShape(Rectangle())
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .help(L10n.t("Model options", "Opciones del modelo"))
                    }
                }
            }
        }
    }

    private var storageSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            settingsSectionHeading(L10n.sharedStorage)

            settingsRow(
                title: L10n.modelsLabel,
                description: EngineManager.sharedModelsDir.path
            ) {
                TagPill(text: L10n.t("ZERO DUPLICATION", "SIN DUPLICADOS"), color: DMTheme.accentBlue)
            }

            settingsRow(
                title: L10n.t("HF Cache", "Caché de HF"),
                description: EngineManager.hfCacheDir.path
            ) {
                Text(String(format: L10n.t("%.1f GiB free", "%.1f GiB libres"), engine.diskFreeGiB))
                    .font(DMFont.mono(11.5))
                    .foregroundStyle(DMTheme.accentBlue)
            }

            settingsRow(
                title: L10n.t("Chat memory on disk", "Memoria de chats en disco"),
                description: L10n.t("Lets reopened chats answer sooner. Encrypted, up to 2 GB. Deleting it stops the model until your next message; your chats stay.",
                                    "Hace que los chats reabiertos respondan antes. Cifrada, hasta 2 GB. Al borrarla, el modelo se detiene hasta tu próximo mensaje; tus chats se quedan.")
            ) {
                HStack(spacing: 10) {
                    Text(EngineManager.humanBytes(engine.promptCacheBytes))
                        .font(DMFont.mono(11.5))
                        .foregroundStyle(DMTheme.textSecondary)
                    Button(L10n.t("Delete", "Borrar")) { engine.clearPromptCache() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(engine.promptCacheBytes == 0 || store.coordinator.anyRunning)
                }
            }
            .onAppear { engine.refreshPromptCacheSize() }

            if let hit = engine.cacheHitRate {
                settingsRow(
                    title: L10n.t("Prefix Cache", "Caché de prefijos"),
                    description: L10n.t("Shareable KV/state cache reused across multi-turn prompts.", "Caché KV reutilizada entre turnos para reducir TTFT.")
                ) {
                    Text(String(format: "%.0f%%", hit * 100))
                        .font(DMFont.mono(12, weight: .semibold))
                        .foregroundStyle(DMTheme.accentOrangeLight)
                }
            }

            if !engine.memoryPressure.isEmpty {
                settingsRow(
                    title: L10n.memory,
                    description: L10n.t("Reported live by your running Splash engine.", "Reportado en vivo por el motor Splash activo.")
                ) {
                    Text(engine.memoryPressure)
                        .font(DMFont.mono(11.5))
                        .foregroundStyle(engine.memoryPressure == "nominal" ? DMTheme.success : DMTheme.warning)
                }
            }
        }
    }

    private var skillsSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                settingsSectionHeading(L10n.t("Installed Skills", "Skills instaladas"))
                Spacer()
                Button(action: { store.skillManager.reloadSkills() }) {
                    Label(L10n.t("Reload", "Recargar"), systemImage: "arrow.clockwise")
                        .font(DMFont.medium(11.5))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            ForEach(store.skillManager.skills) { sk in
                let pinned = store.pinnedSkillIds.contains(sk.id)
                settingsRow(
                    title: "\(sk.name) · \(sk.source)",
                    description: sk.description.isEmpty ? sk.directoryPath : sk.description
                ) {
                    Toggle("", isOn: Binding(
                        get: { pinned },
                        set: { on in
                            if on { store.pinnedSkillIds.insert(sk.id) }
                            else { store.pinnedSkillIds.remove(sk.id) }
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .tint(DMTheme.accentOrange)
                }
            }

            settingsRow(
                title: L10n.t("Global Skills Folder", "Carpeta global de skills"),
                description: SkillManager.globalSkillsDir.path
            ) {
                Button(L10n.openInFinder) {
                    NSWorkspace.shared.open(SkillManager.globalSkillsDir)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    private var generalSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            settingsSectionHeading(L10n.t("Appearance", "Apariencia"))

            settingsRow(
                title: L10n.t("Theme", "Tema"),
                description: L10n.t("Automatically follows macOS Light / Dark mode by default.", "Sigue automáticamente el modo Claro / Oscuro de macOS.")
            ) {
                Picker("", selection: $appearanceRaw) {
                    ForEach(AppearancePreference.allCases) { opt in
                        Text(opt.label).tag(opt.rawValue)
                    }
                }
                .labelsHidden()
                .frame(width: 140)
            }

            settingsRow(
                title: L10n.t("Language", "Idioma"),
                description: L10n.t("Changes the whole app at once. The model answers in the language you write in.", "Cambia toda la app al momento. El modelo responde en el idioma en que le escribes.")
            ) {
                Picker("", selection: Binding(
                    get: { AppLanguage(rawValue: languageRaw) ?? .system },
                    set: { new in
                        languageRaw = new.rawValue
                        // The new language rebuilds Settings: come back to this page.
                        DispatchQueue.main.async { store.requestedSettingsCategory = SettingsCategory.general.rawValue }
                    }
                )) {
                    ForEach(AppLanguage.allCases) { Text($0.name).tag($0) }
                }
                .labelsHidden()
                .frame(width: 160)
            }

            settingsSectionHeading(L10n.permissionsHeader)

            settingsRow(
                title: L10n.t("Auto-continue", "Autocontinuar"),
                description: L10n.t(
                    "If the model stops with the task half done, it goes on by itself, up to \(AutoContinue.limit) times per message. It stops if there is no progress or if it needs your answer.",
                    "Si el modelo se detiene con la tarea a medias, sigue solo, hasta \(AutoContinue.limit) veces por mensaje. Para si no hay avance o si necesita tu respuesta."
                )
            ) {
                Toggle("", isOn: $autoContinue).labelsHidden().toggleStyle(.switch).tint(DMTheme.accentBlue)
            }

            settingsRow(
                title: L10n.modeLabel(store.permissionMode),
                description: L10n.modeHint(store.permissionMode)
            ) {
                Picker("", selection: $store.permissionMode) {
                    ForEach(PermissionMode.allCases) { mode in
                        Text(L10n.modeLabel(mode)).tag(mode)
                    }
                }
                .labelsHidden()
                .frame(width: 140)
            }

            settingsRow(
                title: L10n.attachWorkspace,
                description: store.workspaceURL.path
            ) {
                Button(L10n.changeBtn) { store.pickWorkspace() }
                    .buttonStyle(.bordered)
            }

            settingsSectionHeading(L10n.t("Capabilities", "Herramientas"))

            settingsRow(
                title: L10n.webLabel,
                description: L10n.t("Allows web_search and fetch_url (never bypasses CAPTCHAs).", "Permite web_search y fetch_url (nunca evade CAPTCHAs).")
            ) {
                Toggle("", isOn: $store.enableWeb).labelsHidden().toggleStyle(.switch).tint(DMTheme.accentBlue)
            }

            settingsRow(
                title: L10n.filesLabel,
                description: L10n.t("Allows reading, writing, editing, and creating PDFs inside the workspace.", "Permite leer, escribir, editar y crear PDFs dentro del workspace.")
            ) {
                Toggle("", isOn: $store.enableFiles).labelsHidden().toggleStyle(.switch).tint(DMTheme.accentBlue)
            }

            settingsRow(
                title: L10n.shellLabel,
                description: L10n.t("Allows running local shell commands with confirmation in Ask mode.", "Permite ejecutar comandos locales con confirmación en modo Preguntar.")
            ) {
                Toggle("", isOn: $store.enableShell).labelsHidden().toggleStyle(.switch).tint(DMTheme.accentBlue)
            }

            settingsRow(
                title: L10n.thinkLabel,
                description: L10n.t("Enables expandable reasoning traces before responses.", "Activa el bloque desplegable de razonamiento antes de responder.")
            ) {
                Toggle("", isOn: $store.enableThinking).labelsHidden().toggleStyle(.switch).tint(DMTheme.accentBlue)
            }

            settingsRow(
                title: L10n.t("Welcome Guide & Model Setup", "Guía inicial y modelos"),
                description: L10n.t("Re-open the first-boot splash screen to review capabilities or download Splash models.", "Vuelve a abrir la pantalla inicial para ver funciones o descargar modelos de Splash.")
            ) {
                Button(L10n.t("Show Guide", "Abrir guía")) {
                    UserDefaults.standard.set(false, forKey: "dm_completed_onboarding")
                    store.showSettings = false
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    private var logsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            if engine.logs.isEmpty {
                Text(L10n.t("No managed engine logs yet.", "Sin registros del motor administrado todavía."))
                    .font(DMFont.regular(13))
                    .foregroundStyle(DMTheme.textMuted)
            } else {
                ScrollView {
                    Text(engine.logs.joined(separator: "\n"))
                        .font(DMFont.mono(10.5))
                        .foregroundStyle(DMTheme.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(14)
                }
                .frame(minHeight: 280, maxHeight: 460)
                .background(DMTheme.codeBg, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(DMTheme.border))
            }
        }
    }
}

// MARK: - Shared Components

private struct FileTreeRow: View {
    let node: FileNode
    let depth: Int
    @ObservedObject var store: AgentStore
    var onOpenFile: () -> Void
    @State private var expanded: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 5) {
                if node.isDirectory {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(DMTheme.textMuted)
                        .frame(width: 10)
                    Image(systemName: "folder")
                        .font(.system(size: 11))
                        .foregroundStyle(DMTheme.textMuted)
                } else {
                    Color.clear.frame(width: 10)
                    Image(systemName: "doc.text")
                        .font(.system(size: 10.5))
                        .foregroundStyle(isActive ? DMTheme.accentBlue : DMTheme.textMuted)
                }
                Text(node.name)
                    .font(DMFont.regular(11.5))
                    .foregroundStyle(isActive ? DMTheme.textPrimary : DMTheme.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if store.changedPaths.contains(node.path) {
                    Circle().fill(DMTheme.accentOrange).frame(width: 5, height: 5)
                }
            }
            .padding(.leading, CGFloat(depth) * 12 + 4)
            .padding(.trailing, 4)
            .padding(.vertical, 3)
            .background(isActive ? DMTheme.elevated : Color.clear, in: RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
            .onTapGesture {
                if node.isDirectory { expanded.toggle() }
                else { store.openFile(relPath: node.path); onOpenFile() }
            }

            if expanded, let children = node.children {
                ForEach(children) { child in
                    FileTreeRow(node: child, depth: depth + 1, store: store, onOpenFile: onOpenFile)
                }
            }
        }
    }

    private var isActive: Bool { store.openFilePath == node.path }
}

private struct CapToggle: View {
    let title: String
    let icon: String
    @Binding var isOn: Bool

    var body: some View {
        Button(action: { isOn.toggle() }) {
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 11))
                    .foregroundStyle(isOn ? DMTheme.accentOrangeLight : DMTheme.textMuted)
                Text(title).font(DMFont.medium(11.5))
                Spacer()
                Circle()
                    .fill(isOn ? DMTheme.accentBlue : DMTheme.borderStrong)
                    .frame(width: 7, height: 7)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .foregroundStyle(isOn ? DMTheme.textPrimary : DMTheme.textMuted)
            .background(isOn ? DMTheme.elevated : DMTheme.canvas, in: RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(isOn ? DMTheme.accentOrange.opacity(0.4) : DMTheme.border)
            )
        }
        .buttonStyle(.plain)
    }
}

struct MarkdownBlockView: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(Self.parse(text).enumerated()), id: \.offset) { _, block in
                switch block {
                case .heading(let level, let content):
                    let size: CGFloat = level == 1 ? 21 : (level == 2 ? 17.5 : (level == 3 ? 15.5 : 14.5))
                    let font = level <= 2 ? DMFont.bold(size) : DMFont.demi(size)
                    inlineText(content, font: font, color: DMTheme.textPrimary)
                        .padding(.top, level <= 2 ? 10 : 6)
                        .padding(.bottom, 1)

                case .divider:
                    Rectangle()
                        .fill(DMTheme.divider)
                        .frame(height: 1)
                        .padding(.vertical, 6)

                case .bullet(let indent, let content):
                    HStack(alignment: .top, spacing: 8) {
                        Circle()
                            .fill(indent == 0 ? DMTheme.textSecondary : DMTheme.textMuted)
                            .frame(width: indent == 0 ? 5 : 4, height: indent == 0 ? 5 : 4)
                            .padding(.top, 8)
                        inlineText(content, font: DMFont.regular(14.5), color: DMTheme.textPrimary)
                            .lineSpacing(4.5)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.leading, CGFloat(indent) * 16 + 4)

                case .numbered(let indent, let number, let content):
                    HStack(alignment: .top, spacing: 7) {
                        Text("\(number).")
                            .font(DMFont.medium(14))
                            .foregroundStyle(DMTheme.textSecondary)
                            .frame(minWidth: 20, alignment: .trailing)
                        inlineText(content, font: DMFont.regular(14.5), color: DMTheme.textPrimary)
                            .lineSpacing(4.5)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.leading, CGFloat(indent) * 16)

                case .quote(let content):
                    HStack(spacing: 0) {
                        Rectangle()
                            .fill(DMTheme.brandGradient)
                            .frame(width: 3)
                        inlineText(content, font: DMFont.regular(14), color: DMTheme.textSecondary)
                            .lineSpacing(4.5)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .background(DMTheme.surface.opacity(0.65), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .padding(.vertical, 2)

                case .code(let lang, let code):
                    CodeBlockView(lang: lang, code: code)
                        .padding(.vertical, 4)

                case .table(let headers, let rows):
                    if StatusTone.hasStatus(headers: headers, rows: rows) {
                        StatusTableView(headers: headers, rows: rows)
                            .padding(.vertical, 4)
                    } else {
                        MarkdownTableView(headers: headers, rows: rows)
                            .padding(.vertical, 4)
                    }

                case .options(let block):
                    OptionsCardView(block: block)
                        .padding(.vertical, 6)

                case .writing(let lang, let content):
                    WritingBoxView(lang: lang, text: content)
                        .padding(.vertical, 6)

                case .paragraph(let content):
                    inlineText(content, font: DMFont.regular(14.5), color: DMTheme.textPrimary)
                        .lineSpacing(5)
                }
            }
        }
    }

    private func inlineText(_ raw: String, font: Font, color: Color) -> some View {
        let content = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let attr = try? AttributedString(markdown: content, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
            return Text(attr)
                .font(font)
                .foregroundStyle(color)
                .textSelection(.enabled)
                .tint(DMTheme.accentBlue)
        }
        return Text(content)
            .font(font)
            .foregroundStyle(color)
            .textSelection(.enabled)
            .tint(DMTheme.accentBlue)
    }

    enum Block: Equatable {
        case heading(Int, String)
        case divider
        case bullet(Int, String)
        case numbered(Int, String, String)
        case quote(String)
        case code(String, String)
        case table([String], [[String]])
        case options(OptionsBlock)
        case writing(String, String)
        case paragraph(String)
    }

    static func parse(_ text: String) -> [Block] {
        var result: [Block] = []
        let lines = text.components(separatedBy: "\n")
        var i = 0
        var paraBuf: [String] = []

        func flushPara() {
            let joined = paraBuf.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty { result.append(.paragraph(joined)) }
            paraBuf.removeAll()
        }

        while i < lines.count {
            let raw = lines[i]
            let trimmed = raw.trimmingCharacters(in: .whitespaces)

            // 1. Fenced code block
            if trimmed.hasPrefix("```") {
                flushPara()
                let fence = ResponseFormat.readFence(lines, at: i)
                i = fence.nextLine
                if ResponseFormat.isOptions(fence.lang) {
                    // Hidden while it streams, so half-written options never flash.
                    let block = OptionsBlock.parse(fence.body)
                    if fence.closed && !block.groups.isEmpty { result.append(.options(block)) }
                } else if ResponseFormat.isWriting(fence.lang) {
                    result.append(.writing(fence.lang, fence.body))
                } else {
                    result.append(.code(fence.lang, fence.body))
                }
                continue
            }

            // 2. Empty line
            if trimmed.isEmpty {
                flushPara()
                i += 1
                continue
            }

            // 3. Horizontal rule (---, ***, ___)
            if let c = trimmed.first, "-*_".contains(c), trimmed.range(of: #"^([-*_])(?:\s*\1){2,}$"#, options: .regularExpression) != nil {
                flushPara()
                result.append(.divider)
                i += 1
                continue
            }

            // 4. ATX Heading (#, ##, ###, ####, #####, ######)
            if trimmed.hasPrefix("#"), let hashRange = trimmed.range(of: #"^#{1,6}\s+"#, options: .regularExpression) {
                flushPara()
                let level = trimmed[hashRange].filter { $0 == "#" }.count
                var headingText = String(trimmed[hashRange.upperBound...]).trimmingCharacters(in: .whitespaces)
                // Strip optional trailing closing hashes (e.g. "## Title ##")
                if let trailing = headingText.range(of: #"\s+#+$"#, options: .regularExpression) {
                    headingText = String(headingText[..<trailing.lowerBound])
                }
                result.append(.heading(level, headingText))
                i += 1
                continue
            }

            // 5. Blockquote (> ...)
            if trimmed.hasPrefix(">") {
                flushPara()
                var qLines: [String] = []
                while i < lines.count && lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(">") {
                    var ql = lines[i].trimmingCharacters(in: .whitespaces)
                    ql.removeFirst()
                    qLines.append(ql.trimmingCharacters(in: .whitespaces))
                    i += 1
                }
                result.append(.quote(qLines.joined(separator: "\n")))
                continue
            }

            // 6. Markdown table (| h1 | h2 | followed by | --- | --- |)
            if trimmed.contains("|"), i + 1 < lines.count {
                let nextTrim = lines[i + 1].trimmingCharacters(in: .whitespaces)
                if nextTrim.contains("|") && nextTrim.range(of: #"^[\|\s:\-]+$"#, options: .regularExpression) != nil {
                    flushPara()
                    let headers = parseTableRow(trimmed)
                    i += 2
                    var rows: [[String]] = []
                    while i < lines.count {
                        let rt = lines[i].trimmingCharacters(in: .whitespaces)
                        guard rt.contains("|") && !rt.isEmpty else { break }
                        rows.append(parseTableRow(rt))
                        i += 1
                    }
                    result.append(.table(headers, rows))
                    continue
                }
            }

            // 7. Bullet list (-, *, •)
            let leadingSpaces = raw.prefix(while: { $0 == " " }).count
            let indent = min(3, leadingSpaces / 2)
            if let c = trimmed.first, "-*•".contains(c), let bRange = trimmed.range(of: #"^[-*•]\s+"#, options: .regularExpression) {
                flushPara()
                let content = String(trimmed[bRange.upperBound...])
                result.append(.bullet(indent, content))
                i += 1
                continue
            }

            // 8. Numbered list (1. , 2. )
            if trimmed.first?.isNumber == true, let nRange = trimmed.range(of: #"^\d+\.\s+"#, options: .regularExpression) {
                flushPara()
                let prefix = String(trimmed[nRange])
                let num = prefix.filter(\.isNumber)
                let content = String(trimmed[nRange.upperBound...])
                result.append(.numbered(indent, num, content))
                i += 1
                continue
            }

            // 9. Regular paragraph line
            paraBuf.append(raw)
            i += 1
        }
        flushPara()
        return result
    }

    private static func parseTableRow(_ line: String) -> [String] {
        var s = line.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("|") { s.removeFirst() }
        if s.hasSuffix("|") { s.removeLast() }
        return s.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }
}

private struct MarkdownTableView: View {
    let headers: [String]
    let rows: [[String]]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    ForEach(Array(headers.enumerated()), id: \.offset) { idx, h in
                        Text((try? AttributedString(markdown: h)) ?? AttributedString(h))
                            .font(DMFont.demi(12.5))
                            .foregroundStyle(DMTheme.textPrimary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .frame(minWidth: 110, alignment: .leading)
                        if idx < headers.count - 1 {
                            Rectangle().fill(DMTheme.divider).frame(width: 1)
                        }
                    }
                }
                .background(DMTheme.elevated.opacity(0.65))

                Rectangle().fill(DMTheme.divider).frame(height: 1)

                ForEach(Array(rows.enumerated()), id: \.offset) { rIdx, row in
                    HStack(spacing: 0) {
                        ForEach(0..<headers.count, id: \.self) { cIdx in
                            let val = cIdx < row.count ? row[cIdx] : ""
                            Text((try? AttributedString(markdown: val)) ?? AttributedString(val))
                                .font(DMFont.regular(12.5))
                                .foregroundStyle(DMTheme.textSecondary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .frame(minWidth: 110, alignment: .leading)
                            if cIdx < headers.count - 1 {
                                Rectangle().fill(DMTheme.divider).frame(width: 1)
                            }
                        }
                    }
                    if rIdx < rows.count - 1 {
                        Rectangle().fill(DMTheme.divider).frame(height: 1)
                    }
                }
            }
            .background(DMTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(DMTheme.border))
        }
    }
}

private struct CodeBlockView: View {
    let lang: String
    let code: String
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(lang.isEmpty ? "code" : lang)
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(DMTheme.textMuted)
                Spacer()
                Button(copied ? L10n.copied : L10n.copy) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(code, forType: .string)
                    copied = true
                    Task {
                        try? await Task.sleep(nanoseconds: 1_200_000_000)
                        copied = false
                    }
                }
                .font(DMFont.medium(10.5))
                .foregroundStyle(DMTheme.textSecondary)
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(DMTheme.elevated)

            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(DMTheme.codeText)
                    .textSelection(.enabled)
                    .padding(12)
            }
        }
        .background(DMTheme.codeBg, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(DMTheme.border))
    }
}

private struct DiffView: View {
    let diff: String

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(diff.components(separatedBy: "\n").enumerated()), id: \.offset) { _, line in
                    let isAdd = line.hasPrefix("+") && !line.hasPrefix("+++")
                    let isDel = line.hasPrefix("-") && !line.hasPrefix("---")
                    let isHdr = line.hasPrefix("@@") || line.hasPrefix("+++") || line.hasPrefix("---")
                    Text(line)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(isAdd ? DMTheme.success : (isDel ? DMTheme.danger : (isHdr ? DMTheme.accentBlue : DMTheme.textSecondary)))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(isAdd ? DMTheme.diffAddBg : (isDel ? DMTheme.diffDelBg : (isHdr ? DMTheme.diffHdrBg : Color.clear)))
                }
            }
        }
        .frame(maxHeight: 220)
    }
}

private struct ApprovalCardView: View {
    let item: PendingApprovalItem
    @ObservedObject var store: AgentStore

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.shield.fill").foregroundStyle(DMTheme.accentOrangeLight)
                Text(L10n.permissionRequired(item.toolName))
                    .font(DMFont.demi(12.5))
                    .foregroundStyle(DMTheme.accentOrangeLight)
            }
            Text(item.argumentsJSON)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(DMTheme.textSecondary)
                .lineLimit(5)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(DMTheme.canvas, in: RoundedRectangle(cornerRadius: 6))

            HStack(spacing: 8) {
                Button(L10n.allowOnce) { store.resolveApproval(.allowOnce) }
                    .buttonStyle(.borderedProminent)
                    .tint(DMTheme.accentOrange)
                Button(L10n.allowTurn) { store.resolveApproval(.allowTurn) }
                    .buttonStyle(.bordered)
                Button(L10n.deny, role: .destructive) { store.resolveApproval(.deny) }
                    .buttonStyle(.bordered)
            }
        }
        .padding(12)
        .background(DMTheme.accentOrange.opacity(0.08), in: RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(DMTheme.accentOrange.opacity(0.35)))
    }
}

struct TagPill: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(DMFont.demi(9.5))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.12), in: Capsule())
    }
}

private struct SplashUpdateBanner: View {
    @ObservedObject var updater: SplashUpdateManager
    @ObservedObject var engine: EngineManager

    var body: some View {
        if let rel = updater.latestRelease {
            HStack(spacing: 10) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(DMTheme.accentOrange)
                VStack(alignment: .leading, spacing: 1) {
                    Text(L10n.t("Splash update available: v\(updater.installedVersion) → v\(rel.version)", "Actualización de Splash disponible: v\(updater.installedVersion) → v\(rel.version)"))
                        .font(DMFont.demi(12))
                        .foregroundStyle(DMTheme.textPrimary)
                    if updater.isInstalling && !updater.progressText.isEmpty {
                        Text(updater.progressText)
                            .font(DMFont.regular(11))
                            .foregroundStyle(DMTheme.textMuted)
                    }
                }
                Spacer()
                if updater.isInstalling {
                    ProgressView(value: updater.progressFraction)
                        .frame(width: 90)
                        .tint(DMTheme.accentOrange)
                } else {
                    Button(L10n.releaseNotes) { updater.openReleasePage() }
                        .font(DMFont.medium(11))
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    Button(L10n.installUpdate) {
                        Task {
                            await updater.installLatestUpdate { engine.stopEngine() }
                        }
                    }
                    .font(DMFont.demi(11))
                    .buttonStyle(.borderedProminent)
                    .tint(DMTheme.accentOrange)
                    .controlSize(.mini)
                    Button(action: { updater.dismissBanner() }) {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(DMTheme.textMuted)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(DMTheme.accentOrange.opacity(0.08))
            .overlay(alignment: .bottom) {
                Rectangle().fill(DMTheme.accentOrange.opacity(0.22)).frame(height: 1)
            }
        }
    }
}

private struct SplashUpdatesSettingsBlock: View {
    @ObservedObject var updater: SplashUpdateManager
    @ObservedObject var engine: EngineManager
    @ObservedObject var store: AgentStore

    /// Version of the engine shipped inside DarkMatter.app, if this copy includes one.
    private static let bundledVersion: String? = {
        guard let root = EngineManager.bundledSplashRoot else { return nil }
        let data = try? Data(contentsOf: root.appendingPathComponent("release.json"))
        let json = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        return json?["version"] as? String ?? ""
    }()

    @ViewBuilder
    private var externalSplashRows: some View {
        // Row 1: Splash.app version & status + Check now
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Splash.app \(updater.installedVersion)")
                    .font(DMFont.medium(13.5))
                    .foregroundStyle(DMTheme.textPrimary)
                Text(updater.isInstalling
                     ? updater.progressText
                     : (updater.lastError ?? (updater.statusMessage.isEmpty ? L10n.t("Up to date", "Actualizado") : updater.statusMessage)))
                    .font(DMFont.regular(13))
                    .foregroundStyle(updater.lastError != nil ? Color(hex: 0xFF6B6B) : DMTheme.textSecondary)
            }
            Spacer()
            if updater.isChecking || updater.isInstalling {
                ProgressView().controlSize(.small)
            } else {
                HStack(spacing: 8) {
                    Button(L10n.t("Check now", "Buscar ahora")) {
                        Task { await updater.checkForUpdates(silent: false) }
                    }
                    .buttonStyle(.plain)
                    .font(DMFont.demi(12.5))
                    .foregroundStyle(DMTheme.textPrimary)
                    .padding(.horizontal, 14)
                    .frame(height: 32)
                    .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                    if updater.updateAvailable {
                        Button(L10n.t("Install update", "Instalar actualización")) {
                            Task { await updater.installLatestUpdate { engine.stopEngine() } }
                        }
                        .buttonStyle(.plain)
                        .font(DMFont.demi(12.5))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .frame(height: 32)
                        .background(Color(hex: 0x3D63E0), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 56)

        if updater.isInstalling {
            ProgressView(value: updater.progressFraction)
                .tint(Color(hex: 0x3D63E0))
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
        }

        Rectangle()
            .fill(DMTheme.border.opacity(0.5))
            .frame(height: 1)

        // Row 2: Auto-check on launch
        HStack(spacing: 16) {
            Text(L10n.t("Auto-check on launch", "Buscar al abrir"))
                .font(DMFont.medium(13.5))
                .foregroundStyle(DMTheme.textPrimary)
            Spacer()
            Toggle("", isOn: $updater.autoCheck)
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(Color(hex: 0x3D63E0))
                .accessibilityLabel(L10n.t("Auto-check on launch", "Buscar al abrir"))
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 56)

        Rectangle()
            .fill(DMTheme.border.opacity(0.5))
            .frame(height: 1)

        // Row 3: Auto-install updates
        HStack(spacing: 16) {
            Text(L10n.t("Auto-install updates", "Instalar actualizaciones automáticamente"))
                .font(DMFont.medium(13.5))
                .foregroundStyle(DMTheme.textPrimary)
            Spacer()
            Toggle("", isOn: $updater.autoInstall)
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(Color(hex: 0x3D63E0))
                .accessibilityLabel(L10n.t("Auto-install updates", "Instalar actualizaciones automáticamente"))
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 56)

        Rectangle()
            .fill(DMTheme.border.opacity(0.5))
            .frame(height: 1)
    }

    var body: some View {
        VStack(spacing: 0) {
            if let version = Self.bundledVersion {
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L10n.t("Splash engine \(version), included", "Motor Splash \(version), incluido"))
                            .font(DMFont.medium(13.5))
                            .foregroundStyle(DMTheme.textPrimary)
                        Text(L10n.t("Works without Splash.app. It updates together with DarkMatter.", "Funciona sin Splash.app. Se actualiza junto con DarkMatter."))
                            .font(DMFont.regular(13))
                            .foregroundStyle(DMTheme.textSecondary)
                    }
                    Spacer()
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 56)

                Rectangle()
                    .fill(DMTheme.border.opacity(0.5))
                    .frame(height: 1)
            } else {
                externalSplashRows
            }

            // Row 4: Thinking budget limit (default 2048)
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L10n.t("Thinking budget limit", "Límite de razonamiento"))
                        .font(DMFont.medium(13.5))
                        .foregroundStyle(DMTheme.textPrimary)
                    Text(L10n.t("Max reasoning tokens sent per step (default 2048)", "Máximo de tokens de razonamiento por paso (2048 por defecto)"))
                        .font(DMFont.regular(13))
                        .foregroundStyle(DMTheme.textSecondary)
                }
                Spacer()
                Picker("", selection: Binding(
                    get: { store.thinkingBudgetLimit },
                    set: { newVal in
                        store.thinkingBudgetLimit = newVal
                        store.saveConfig()
                    }
                )) {
                    Text("512 tokens").tag(512)
                    Text("1024 tokens").tag(1024)
                    Text("2048 tokens").tag(2048)
                    Text("4096 tokens").tag(4096)
                    Text("8192 tokens").tag(8192)
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(minWidth: 160, alignment: .trailing)
                .accessibilityLabel(L10n.t("Thinking budget limit", "Límite de razonamiento"))
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 56)
        }
    }
}

private enum OrchestratorIcon {
    static func makeImage(size: CGFloat = 32) -> NSImage {
        let candidates = [
            Bundle.main.url(forResource: "dm-icon", withExtension: "png"),
            URL(fileURLWithPath: NSHomeDirectory())
                .appendingPathComponent("Desktop/Coding projects/DarkMatter/DarkMatterApp/Sources/DarkMatter/Resources/dm-icon.png"),
            URL(fileURLWithPath: NSHomeDirectory())
                .appendingPathComponent("Desktop/Coding projects/DarkMatter/DarkMatterApp/Sources/DarkMatter/Resources/orchestrator_icon.png")
        ]
        for url in candidates.compactMap({ $0 }) {
            if let img = NSImage(contentsOf: url) {
                img.size = NSSize(width: size, height: size)
                img.isTemplate = false
                return img
            }
        }
        return NSImage(systemSymbolName: "sparkles", accessibilityDescription: "DarkMatter") ?? NSImage()
    }
}

private struct LocalOrchestratorSwitch: View {
    @AppStorage(ChatProviderMode.defaultsKey) private var modeRaw: String = ChatProviderMode.local.rawValue
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isHybrid: Bool {
        modeRaw == ChatProviderMode.hybrid.rawValue
    }

    var body: some View {
        HStack(spacing: 2) {
            option(.local, label: L10n.t("Local computer mode", "Modo local"), help: L10n.t("Local mode (Splash)", "Modo local (Splash)")) {
                Image(systemName: "display")
                    .font(.system(size: 16, weight: .regular))
                    .foregroundStyle(!isHybrid ? Color.white : DMTheme.textPrimary.opacity(0.45))
                    .scaleEffect(isHybrid ? 0.88 : 1)
                    .hoverMotion(.grow)
            }
            option(.hybrid, label: L10n.t("DarkMatter orchestrator mode", "Modo híbrido de DarkMatter"), help: L10n.t("Hybrid mode (DarkMatter)", "Modo híbrido (DarkMatter)")) {
                Image(nsImage: Self.orchestratorIcon)
                    .renderingMode(.original)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 32, height: 32)
                    .opacity(isHybrid ? 1.0 : 0.45)
                    .rotationEffect(.degrees(isHybrid ? 360 : 0))
                    .scaleEffect(isHybrid ? 1 : 0.88)
                    .hoverMotion(.tilt)
            }
        }
        .background(alignment: .leading) {
            // One circle slides between both options instead of each one painting its own.
            Circle()
                .fill(DMTheme.actionBlue)
                .frame(width: 38, height: 38)
                .offset(x: isHybrid ? 40 : 0)
        }
        // Every part moves together, once per change; nothing repeats while idle.
        .animation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.72), value: isHybrid)
        .padding(3)
        .background(DMTheme.canvas, in: Capsule())
        .overlay(Capsule().strokeBorder(DMTheme.border, lineWidth: 1))
    }

    private static let orchestratorIcon = OrchestratorIcon.makeImage(size: 32)

    private func option<Icon: View>(_ mode: ChatProviderMode, label: String, help: String, @ViewBuilder icon: () -> Icon) -> some View {
        Button { modeRaw = mode.rawValue } label: { icon().frame(width: 38, height: 38) }
            .buttonStyle(.motion)
            .accessibilityLabel(label)
            .accessibilityAddTraits(modeRaw == mode.rawValue ? .isSelected : [])
            .help(help)
    }
}

private struct NewProjectSheetView: View {
    @ObservedObject var store: AgentStore
    @Environment(\.dismiss) private var dismiss
    @State private var name: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L10n.t("New Project", "Nuevo Proyecto"))
                .font(DMFont.bold(16))
                .foregroundStyle(DMTheme.textPrimary)
            Text(L10n.t(
                "Creates a dedicated folder in ~/Desktop/Coding projects/ with AGENTS.md, PLAN.md, PROGRESS.md and HANDOFF.md.",
                "Crea una carpeta dedicada en ~/Desktop/Coding projects/ con AGENTS.md, PLAN.md, PROGRESS.md y HANDOFF.md."
            ))
            .font(DMFont.regular(12))
            .foregroundStyle(DMTheme.textSecondary)

            TextField(L10n.t("Project name (e.g. GBA-Emulator)", "Nombre del proyecto"), text: $name)
                .textFieldStyle(.roundedBorder)

            HStack {
                Spacer()
                Button(L10n.t("Cancel", "Cancelar")) { dismiss() }
                Button(L10n.t("Create", "Crear")) {
                    _ = store.createProject(name: name)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}

/// The + turns into an × while its menu is open.
private struct PlusTurn: ViewModifier {
    let open: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .hoverMotion(.quarterTurn)
            .rotationEffect(.degrees(open ? 135 : 0))
            .animation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.6), value: open)
    }
}

/// Opens a menu's content upwards, once, when it appears.
private struct UnfoldIn: ViewModifier {
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .scaleEffect(x: 1, y: shown || reduceMotion ? 1 : 0.82, anchor: .bottom)
            .opacity(shown || reduceMotion ? 1 : 0)
            .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8), value: shown)
            .onAppear { shown = true }
    }
}

// MARK: - Estilo común de los controles de la barra

private struct ComposerControl: ViewModifier {
    var fill: Color = DMTheme.canvas
    var circle = false
    private let height: CGFloat = 44 // igual al switch Local/Orquesta (38 + 3 + 3)

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, circle ? 0 : 14)
            .frame(width: circle ? height : nil, height: height)
            .background(fill, in: Capsule())
            .overlay(Capsule().strokeBorder(DMTheme.border, lineWidth: 1))
            .contentShape(Capsule())
    }
}
