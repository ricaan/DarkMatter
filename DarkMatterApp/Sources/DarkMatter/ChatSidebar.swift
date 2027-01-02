import SwiftUI

/// Chats under the project whose folder they work in; the rest have no project.
struct ChatGroup: Identifiable, Equatable {
    var project: ProjectRecord?
    var chats: [ConversationSummary]
    var id: String { project?.id ?? "none" }

    /// Every project is listed, even without chats. A search keeps only the groups with a match.
    /// - Parameter general: folders that are not a project. When given, chats in any other existing folder get a group too.
    static func make(chats: [ConversationSummary], projects: [ProjectRecord], search: String = "", general: Set<String>? = nil) -> [ChatGroup] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        func key(_ path: String) -> String { URL(fileURLWithPath: path).standardizedFileURL.path }
        let found = query.isEmpty ? chats : chats.filter { $0.title.localizedStandardContains(query) }
        // The closest project that contains the folder, so chats in its subfolders count too.
        let roots = projects.map { (id: $0.id, path: key($0.path)) }.sorted { $0.path.count > $1.path.count }
        var byProject: [String: [ConversationSummary]] = [:]
        var byFolder: [(path: String, chats: [ConversationSummary])] = []
        var rest: [ConversationSummary] = []
        for chat in found {
            let path = key(chat.workspacePath)
            if let root = roots.first(where: { path == $0.path || path.hasPrefix($0.path + "/") }) {
                byProject[root.id, default: []].append(chat)
            } else if let general, !chat.workspacePath.isEmpty, !general.contains(path), FileManager.default.fileExists(atPath: path) {
                if let i = byFolder.firstIndex(where: { $0.path == path }) { byFolder[i].chats.append(chat) } else { byFolder.append((path, [chat])) }
            } else {
                rest.append(chat)
            }
        }
        let groups = projects.map { ChatGroup(project: $0, chats: byProject[$0.id] ?? []) }
            + byFolder.map { ChatGroup(project: .folder($0.path), chats: $0.chats) }
            + [ChatGroup(project: nil, chats: rest)]
        return query.isEmpty ? groups : groups.filter { !$0.chats.isEmpty }
    }
}

struct ChatSidebarView: View {
    @ObservedObject var store: AgentStore
    @ObservedObject var engine: EngineManager
    @ObservedObject var coordinator: ChatGenerationCoordinator
    @ObservedObject var study: StudyStore
    @Binding var showProfileMenu: Bool
    /// Collapsed sections, kept when Settings opens or the app restarts.
    @AppStorage("dm_sidebar_collapsed") private var collapsedRaw = ""
    @AppStorage(ClassesFeature.key) private var usesClasses = true
    @State private var searching = false
    @State private var search = ""
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            navigation
                .padding(.horizontal, 8)
                .padding(.top, 42) // clear of the window buttons
                .padding(.bottom, 4)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1, pinnedViews: .sectionHeaders) {
                    if search.isEmpty, usesClasses { classes }
                    chats
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 10)
            }
            .frame(maxHeight: .infinity)
            Rectangle().fill(DMTheme.border).frame(height: 0.75)
            footer
        }
        .onChange(of: store.searchRequests, initial: true) { _, count in
            if count > 0 { searching = true; searchFocused = true; store.searchRequests = 0 }
        }
        .background(
            FrostedBackground(material: .sidebar, blendingMode: .behindWindow, tintColor: DMTheme.sidebarTint)
                .ignoresSafeArea()
        )
    }

    // MARK: Navigation

    @ViewBuilder private var navigation: some View {
        VStack(spacing: 1) {
            SidebarRow(icon: "plus", title: L10n.t("New", "Nuevo"), motion: .quarterTurn) {
                store.startNew()
            }
            if searching {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").font(.system(size: 13)).frame(width: 18)
                    TextField(L10n.t("Search chats", "Buscar chats"), text: $search)
                        .textFieldStyle(.plain)
                        .font(DMFont.regular(13))
                        .foregroundStyle(DMTheme.textPrimary)
                        .focused($searchFocused)
                        .onExitCommand(perform: endSearch)
                    Button(action: endSearch) {
                        Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).frame(width: 18, height: 18)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L10n.t("Close search", "Cerrar búsqueda"))
                }
                .foregroundStyle(DMTheme.textMuted)
                .padding(.horizontal, 10)
                .frame(height: 30)
                .well(RoundedRectangle(cornerRadius: 8, style: .continuous), fill: DMTheme.selection, border: nil)
                .onAppear { searchFocused = true }
            } else {
                SidebarRow(icon: "magnifyingglass", title: L10n.t("Search", "Buscar")) { searching = true }
            }
            SidebarRow(icon: "doc.text", title: L10n.documentsTitle, selected: store.sidebarSection == .documents) {
                store.scanWorkspaceDocuments()
                store.sidebarSection = .documents
            }
            SidebarRow(icon: "powerplug", title: L10n.t("Connections", "Conexiones")) {
                store.requestedSettingsCategory = SettingsCategory.connections.rawValue
                store.showSettings = true
            }
            SidebarRow(
                icon: "gauge.with.dots.needle.50percent", title: L10n.performanceTitle,
                detail: store.lastTokPerSec > 0 ? String(format: "%.0f t/s", store.lastTokPerSec) : nil,
                selected: store.sidebarSection == .performance
            ) { store.sidebarSection = .performance }
        }
    }

    private func endSearch() {
        search = ""
        searching = false
    }

    // MARK: Sections

    private func isOpen(_ id: String) -> Bool { !collapsedRaw.split(separator: ",").contains(Substring(id)) }

    private func toggle(_ id: String) {
        var ids = collapsedRaw.split(separator: ",").map(String.init)
        if let i = ids.firstIndex(of: id) { ids.remove(at: i) } else { ids.append(id) }
        withAnimation(.easeInOut(duration: 0.14)) { collapsedRaw = ids.joined(separator: ",") }
    }

    @ViewBuilder private var classes: some View {
        SidebarHeading(title: L10n.classesSection, isOpen: isOpen("classes"), toggle: { toggle("classes") },
                       addIcon: "plus", addHelp: L10n.newClass) { store.showNewClassSheet = true }
        if isOpen("classes") {
            ForEach(store.classes) { cls in
                let current = store.sidebarSection == .classes && store.selectedClassId == cls.id
                let due = study.due(cls).count
                SidebarRow(
                    icon: current ? "folder.fill" : "folder", title: cls.name,
                    detail: due == 0 ? nil : L10n.t("\(due) due", "\(due) por repasar"),
                    selected: current && store.selectedClassSubfolder.isEmpty,
                    dot: store.activeClassId == cls.id ? DMTheme.classColor(cls.colorHex) : nil
                ) { open(cls) }
                .contextMenu {
                    if Relief.isOn {
                        Button { store.startChatWithClass(cls) } label: { Label(L10n.chatWithClass, systemImage: "bubble.left") }
                        Button { open(cls) } label: { Label(L10n.newFolder, systemImage: "folder.badge.plus") }
                        Button { store.revealClassFolder(cls) } label: { Label(L10n.revealInFinder, systemImage: "folder") }
                        Divider()
                        Button(role: .destructive) { store.requestDeleteClass(cls) } label: { Label(L10n.deleteClass, systemImage: "trash") }
                    } else {
                        Button(L10n.newFolder) { open(cls) }
                        Button(L10n.chatWithClass) { store.startChatWithClass(cls) }
                        Button(L10n.revealInFinder) { store.revealClassFolder(cls) }
                        Button(L10n.deleteClass, role: .destructive) { store.requestDeleteClass(cls) }
                    }
                }
                if current {
                    ForEach(cls.subfolders.filter { !$0.contains("/") }, id: \.self) { folder in
                        SidebarRow(
                            title: folder,
                            selected: store.selectedClassSubfolder == folder || store.selectedClassSubfolder.hasPrefix(folder + "/"),
                            indent: 38
                        ) { open(cls, folder) }
                    }
                }
            }
        }
    }

    private func open(_ cls: ClassFolder, _ subfolder: String = "") {
        store.selectedClassId = cls.id
        store.selectedClassSubfolder = subfolder
        store.sidebarSection = .classes
    }

    /// Projects first, then the chats that belong to none. Both titles are always there and stay in sight while scrolling.
    @ViewBuilder private var chats: some View {
        let groups = ChatGroup.make(chats: store.sidebarChats, projects: store.projects, search: search, general: store.generalFolders.union(store.removedFolders))
        let inProjects = groups.filter { $0.project != nil }
        let general = groups.first { $0.project == nil }?.chats ?? []
        let searches = !search.isEmpty
        if groups.isEmpty { note(L10n.t("No chats found", "No se encontraron chats")) }

        if !searches || !inProjects.isEmpty {
            Color.clear.frame(height: 8)
            Section {
                if searches || isOpen("projects") {
                    if inProjects.isEmpty {
                        SidebarRow(icon: "plus", title: L10n.t("Add a project", "Agregar un proyecto"), quiet: true) { store.showNewProjectSheet = true }
                    }
                    ForEach(inProjects) { group in
                        if let project = group.project { projectRows(project, group.chats, open: searches || isOpen(group.id)) }
                    }
                }
            } header: {
                SidebarHeading(title: L10n.t("Projects", "Proyectos"), isOpen: searches || isOpen("projects"), isPinned: true, toggle: { toggle("projects") },
                               addIcon: "folder.badge.plus", addHelp: L10n.t("New project", "Nuevo proyecto")) {
                    store.showNewProjectSheet = true
                }
            }
        }
        if !searches || !general.isEmpty {
            Color.clear.frame(height: 8)
            Section {
                if searches || isOpen("none") {
                    if general.isEmpty {
                        SidebarRow(icon: "plus", title: L10n.newChat, quiet: true, action: store.newGeneralChat)
                    }
                    ForEach(general) { row($0) }
                }
            } header: {
                SidebarHeading(title: L10n.t("Chats", "Chats"), isOpen: searches || isOpen("none"), isPinned: true, toggle: { toggle("none") },
                               addIcon: "plus", addHelp: L10n.t("New chat without a project", "Nuevo chat sin proyecto"), add: store.newGeneralChat)
            }
        }
    }

    @ViewBuilder private func projectRows(_ project: ProjectRecord, _ chats: [ConversationSummary], open: Bool) -> some View {
        let newChat = {
            store.sidebarSection = .chat
            store.newChat()
            store.openProject(project)
        }
        SidebarHeading(title: project.name, isOpen: open, isSub: true, toggle: { toggle(project.id) },
                       addIcon: "plus", addHelp: L10n.t("New chat in this project", "Nuevo chat en este proyecto"), add: newChat)
            .contextMenu {
                Button(action: newChat) { Label(L10n.newChat, systemImage: "plus") }
                Button { NSWorkspace.shared.activateFileViewerSelecting([project.url]) } label: { Label(L10n.revealInFinder, systemImage: "folder") }
                Divider()
                Button { store.removeProject(project) } label: {
                    Label(L10n.t("Remove Project", "Quitar proyecto"), systemImage: "folder.badge.minus")
                }
                if !chats.isEmpty {
                    Button(role: .destructive) { store.removeProject(project, deletingChats: true) } label: {
                        Label(L10n.t("Remove Project and Delete Chats", "Quitar proyecto y eliminar chats"), systemImage: "trash")
                    }
                }
            }
        if open {
            if chats.isEmpty {
                SidebarRow(icon: "plus", title: L10n.newChat, quiet: true, indent: 25, action: newChat)
            }
            ForEach(chats) { row($0, indent: Self.chatIndent) }
        }
    }

    /// Under the name of the project, not under its icon.
    private static let chatIndent: CGFloat = 29

    private func note(_ text: String) -> some View {
        Text(text)
            .font(DMFont.regular(12))
            .foregroundStyle(DMTheme.textMuted)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
    }

    private func row(_ chat: ConversationSummary, indent: CGFloat = 10) -> some View {
        SidebarRow(
            title: L10n.chatTitle(chat.title),
            selected: store.sidebarSection == .chat && store.chainKey(chat.id) == store.chainKey(store.currentConvId ?? ""),
            indent: indent,
            state: state(of: chat)
        ) {
            store.sidebarSection = .chat
            store.loadConversation(chat.id)
        }
        .contextMenu {
            Button(role: .destructive) { store.deleteConversation(chat.id) } label: {
                Label(L10n.t("Move to Trash", "Mover a la Papelera"), systemImage: "trash")
            }
        }
    }

    private func state(of chat: ConversationSummary) -> SidebarRow.ChatState? {
        if coordinator.hasPendingApproval(chat.id) { return .approval }
        if coordinator.isQueued(chat.id) { return .queued }
        if coordinator.isRunning(chat.id) { return .running }
        return chat.isPaused ? .paused : nil
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 6) {
            Button {
                withAnimation(.easeOut(duration: 0.14)) { showProfileMenu.toggle() }
            } label: {
                HStack(spacing: 5) {
                    if Relief.isOn {
                        Lamp(color: engine.isConnected ? Lamp.on : engine.managedRunning ? Lamp.busy : nil).padding(.trailing, 2)
                    }
                    Text(modelName)
                        .foregroundStyle(DMTheme.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text("· \(engineState)")
                        .foregroundStyle(DMTheme.textMuted)
                        .fixedSize()
                    Spacer(minLength: 0)
                }
                .font(DMFont.regular(12.5))
                .padding(.horizontal, 8)
                .frame(height: 30)
                .chosen(RoundedRectangle(cornerRadius: 8, style: .continuous), showProfileMenu, fill: showProfileMenu ? DMTheme.selection : .clear)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            SettingsSidebarButton {
                showProfileMenu = false
                store.showSettings = true
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 9) // the gear, under the add buttons
        .padding(.vertical, 8)
    }

    private var modelName: String {
        let id = engine.liveModels.first?.id ?? (engine.managedRunning ? engine.activeManagedModel : store.selectedModel)
        return id.isEmpty ? "DarkMatter" : L10n.shortModelName(id)
    }

    private var engineState: String {
        if engine.isConnected { return L10n.t("On", "Encendido") }
        return engine.managedRunning ? L10n.t("Loading", "Cargando") : L10n.t("Off", "Apagado")
    }
}

// MARK: - Pieces

private struct SidebarHeading: View {
    let title: String
    /// Nil when the section does not fold.
    let isOpen: Bool?
    /// A project, under the "Projects" heading.
    var isSub = false
    /// Stays at the top while its section scrolls, over the rows that pass under it.
    var isPinned = false
    let toggle: () -> Void
    let addIcon: String
    let addHelp: String
    let add: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Button(action: toggle) {
                HStack(spacing: 5) {
                    if isSub { Image(systemName: "folder").font(.system(size: 11)) }
                    Text(title).font(isSub ? DMFont.medium(12.5) : DMFont.regular(12)).lineLimit(1)
                        .foregroundStyle(isSub ? DMTheme.textSecondary : DMTheme.textMuted)
                    if let isOpen {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                            .rotationEffect(.degrees(isOpen ? 0 : -90))
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .accessibilityValue(isOpen == nil ? "" : isOpen == true ? L10n.t("Expanded", "Abierta") : L10n.t("Collapsed", "Cerrada"))
            Button(action: add) {
                // The badge widens the folder to its right.
                Image(systemName: addIcon).font(.system(size: 11)).offset(x: addIcon == "plus" ? 0 : -1).frame(width: 20, height: 20).contentShape(Rectangle())
            }
            .help(addHelp)
            .accessibilityLabel(addHelp)
        }
        .buttonStyle(.plain)
        .foregroundStyle(DMTheme.textMuted)
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .padding(.top, isSub ? 4 : isPinned ? 9 : 14)
        .padding(.bottom, isPinned ? 5 : 3)
        .background {
            if isPinned {
                FrostedBackground(material: .sidebar, blendingMode: .behindWindow, tintColor: DMTheme.sidebarTint)
                    .padding(.horizontal, -8)
            }
        }
    }
}

private struct SidebarRow: View {
    enum ChatState { case approval, queued, running, paused }

    var icon: String? = nil
    let title: String
    var detail: String? = nil
    var selected = false
    /// An offer to add something, where a section is empty.
    var quiet = false
    var indent: CGFloat = 10
    var dot: Color? = nil
    var state: ChatState? = nil
    var motion: HoverMotion = .tilt
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if let icon {
                    Image(systemName: icon).font(.system(size: 13)).hoverMotion(motion).frame(width: 18)
                }
                Text(title).font(DMFont.regular(13)).lineLimit(1)
                Spacer(minLength: 4)
                if let dot { Circle().fill(dot).frame(width: 6, height: 6) }
                if let detail { Text(detail).font(DMFont.regular(11.5)).foregroundStyle(DMTheme.textMuted) }
                // As wide as needed to share its center with the add buttons of the headings.
                if let state { mark(state).frame(width: 12) }
            }
            .foregroundStyle(selected ? DMTheme.textPrimary : quiet ? DMTheme.textMuted : DMTheme.textSecondary)
            .padding(.leading, indent)
            .padding(.trailing, 10)
            .frame(height: 30)
            .chosen(RoundedRectangle(cornerRadius: 8, style: .continuous), selected,
                    fill: selected ? DMTheme.selection : hovering ? DMTheme.rowHover : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.motion)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private func mark(_ state: ChatState) -> some View {
        switch state {
        case .approval:
            Circle().fill(DMTheme.accentOrange).frame(width: 7, height: 7)
                .help(L10n.t("Waiting for approval", "Esperando aprobación"))
        case .queued:
            Image(systemName: "clock").font(.system(size: 10)).foregroundStyle(DMTheme.textMuted)
                .help(L10n.t("Queued", "En cola"))
        case .running:
            ProgressView().controlSize(.mini).help(L10n.t("Generating…", "Generando…"))
        case .paused:
            Image(systemName: "pause").font(.system(size: 11))
                .help(L10n.t("Paused", "En pausa"))
        }
    }
}

/// The only gear in the window.
private struct SettingsSidebarButton: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: hovering ? "gearshape.fill" : "gearshape")
                .font(.system(size: 15, weight: .medium))
                .hoverMotion(.spin)
                .foregroundStyle(hovering ? DMTheme.textPrimary : DMTheme.textSecondary)
                .frame(width: 30, height: 30)
                .background(hovering ? DMTheme.overlayTint : .clear, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.motion)
        .onHover { hovering = $0 }
        .help("\(L10n.settings) (⌘,)")
        .accessibilityLabel(L10n.settings)
    }
}
