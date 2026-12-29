import AppKit
import SwiftUI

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
    @State private var draft: String = ""
    @State private var showProfileMenu: Bool = false
    @FocusState private var composerFocused: Bool

    private var preferredScheme: ColorScheme? {
        (AppearancePreference(rawValue: appearanceRaw) ?? .system).colorScheme
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if store.showSettings {
                // Full two-column ChatGPT macOS-style Settings (Screenshot 2)
                SettingsWorkspaceView(store: store, engine: store.engine)
                    .transition(.opacity)
            } else {
                HStack(spacing: 0) {
                    ChatSidebarView(
                        store: store,
                        engine: store.engine,
                        showProfileMenu: $showProfileMenu
                    )
                    .frame(width: 236)
                    .overlay(alignment: .trailing) {
                        Rectangle().fill(DMTheme.border).frame(width: 0.75)
                            .ignoresSafeArea()
                    }
                    .zIndex(10)

                    ChatMainView(store: store, engine: store.engine, draft: $draft, composerFocused: $composerFocused)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    if store.showInspector {
                        CollapsibleRightPanel(store: store, engine: store.engine)
                            .frame(width: 328)
                            .overlay(alignment: .leading) {
                                Rectangle().fill(DMTheme.border).frame(width: 0.75)
                                    .ignoresSafeArea()
                            }
                    }
                }
                .ignoresSafeArea(.container, edges: .top)
                .transition(.opacity)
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
        }
        .animation(.easeInOut(duration: 0.16), value: store.showSettings)
        .preferredColorScheme(preferredScheme)
        .frame(minWidth: 920, minHeight: 620)
        .sheet(isPresented: $store.showFreefall) {
            FreefallSheetView(store: store, engine: store.engine, freefall: store.freefall)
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
    @Binding var showProfileMenu: Bool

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

            // New Chat row (flat ChatGPT style)
            Button(action: { store.newChat() }) {
                HStack(spacing: 9) {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 13))
                        .foregroundStyle(DMTheme.accentOrangeLight)
                    Text(L10n.newChat)
                        .font(DMFont.medium(13.5))
                        .foregroundStyle(DMTheme.textPrimary)
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 8)
            .padding(.bottom, 14)

            // Recents header
            HStack {
                Text(L10n.recents)
                    .font(DMFont.medium(11.5))
                    .foregroundStyle(DMTheme.textMuted)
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
                        ForEach(store.conversations) { conv in
                            let isActive = conv.id == store.currentConvId
                            HStack(spacing: 8) {
                                Text(conv.title)
                                    .font(isActive ? DMFont.medium(12.5) : DMFont.regular(12.5))
                                    .foregroundStyle(isActive ? DMTheme.textPrimary : DMTheme.textSecondary)
                                    .lineLimit(1)
                                Spacer()
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(
                                isActive ? DMTheme.elevated : Color.clear,
                                in: RoundedRectangle(cornerRadius: 8)
                            )
                            .contentShape(Rectangle())
                            .onTapGesture { store.loadConversation(conv.id) }
                            .contextMenu {
                                Button(L10n.deleteChat, role: .destructive) {
                                    store.deleteConversation(conv.id)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 8)
            }
            .frame(maxHeight: .infinity)

            Rectangle().fill(DMTheme.divider).frame(height: 1)

            // Minimal footer matching OpenAI Skydive placement: profile/context card trigger left + clover Freefall icon right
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

                // Quick Settings gear button replacing the Freefall clover icon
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

// MARK: - Center Chat View (ChatGPT-clean + Antigravity composer bar)

private struct ChatMainView: View {
    @ObservedObject var store: AgentStore
    @ObservedObject var engine: EngineManager
    @Binding var draft: String
    var composerFocused: FocusState<Bool>.Binding

    var body: some View {
        VStack(spacing: 0) {
            // Ultra-minimal top bar (ChatGPT macOS cue: session title + minimal right icons)
            HStack(spacing: 10) {
                Menu {
                    Button(action: { store.newChat() }) {
                        Label(L10n.newChat, systemImage: "square.and.pencil")
                    }
                    if store.currentConvId != nil {
                        Button(role: .destructive, action: {
                            if let id = store.currentConvId { store.deleteConversation(id) }
                        }) {
                            Label(L10n.deleteChat, systemImage: "trash")
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(store.messages.isEmpty ? "DarkMatter" : store.currentConvTitle)
                            .font(DMFont.demi(14))
                            .foregroundStyle(DMTheme.textPrimary)
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(DMTheme.textMuted)
                    }
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()

                Spacer()

                Button(action: { store.showSettings = true }) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 13))
                        .foregroundStyle(DMTheme.textSecondary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("\(L10n.settings) (⌘,)")

                Button(action: {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        store.showInspector.toggle()
                    }
                }) {
                    Image(systemName: "sidebar.right")
                        .font(.system(size: 13))
                        .foregroundStyle(store.showInspector ? DMTheme.accentOrange : DMTheme.textSecondary)
                        .frame(width: 28, height: 28)
                        .background(
                            store.showInspector ? DMTheme.accentOrange.opacity(0.14) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 7)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L10n.togglePanel)
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)
            .padding(.bottom, 10)
            .background(DMTheme.canvas)

            // Messages stream
            ScrollViewReader { proxy in
                ScrollView {
                    if store.messages.isEmpty {
                        MinimalWelcomeView { starter in
                            draft = starter
                            send()
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 118)
                    } else {
                        LazyVStack(alignment: .leading, spacing: 22) {
                            ForEach($store.messages) { $msg in
                                MessageRow(msg: $msg)
                                    .frame(maxWidth: 740, alignment: msg.role == .user ? .trailing : .leading)
                                    .frame(maxWidth: .infinity)
                            }
                            if !store.planSteps.isEmpty {
                                CompactPlanCard(steps: store.planSteps)
                                    .frame(maxWidth: 740, alignment: .leading)
                                    .frame(maxWidth: .infinity)
                            }
                            if let apr = store.pendingApproval {
                                ApprovalCardView(item: apr, store: store)
                                    .frame(maxWidth: 740)
                                    .frame(maxWidth: .infinity)
                            }
                            if store.isRunning && (store.messages.last?.isStreaming != true) {
                                HStack(spacing: 7) {
                                    ProgressView().controlSize(.mini).tint(DMTheme.accentOrange)
                                    Text(store.statusText)
                                        .font(DMFont.regular(12))
                                        .foregroundStyle(DMTheme.textMuted)
                                }
                                .frame(maxWidth: 740, alignment: .leading)
                                .frame(maxWidth: .infinity)
                            }
                            Color.clear.frame(height: 12).id("bottom")
                        }
                        .padding(.horizontal, 28)
                        .padding(.vertical, 18)
                    }
                }
                .onChange(of: store.messages.count) { _, _ in
                    withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo("bottom", anchor: .bottom) }
                }
            }

            // Antigravity-style compact composer bubble WITH model picker & permission pill inside
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 6) {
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
                        Button(action: { store.pickWorkspace() }) {
                            Image(systemName: "plus")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(DMTheme.textSecondary)
                                .frame(width: 26, height: 26)
                                .background(DMTheme.elevated.opacity(0.75), in: Circle())
                        }
                        .buttonStyle(.plain)
                        .help(L10n.attachWorkspace)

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
                                                engine.switchToModel(m.id, preset: store.selectedPreset)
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
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(DMTheme.overlayTint, in: Capsule())
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()

                        // Compact always-visible reasoning effort selector inside the chat bubble
                        Menu {
                            Section(L10n.effortTitle) {
                                ForEach(ReasoningLevel.allCases) { level in
                                    Button(action: {
                                        store.reasoningLevel = level
                                        store.enableThinking = (level != .off)
                                        store.saveConfig()
                                    }) {
                                        if store.reasoningLevel == level {
                                            Label(L10n.effortLabel(level), systemImage: "checkmark")
                                        } else {
                                            Text(L10n.effortLabel(level))
                                        }
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: store.reasoningLevel == .off ? "bolt.fill" : "brain")
                                    .font(.system(size: 10))
                                    .foregroundStyle(store.reasoningLevel == .off ? DMTheme.accentBlue : DMTheme.accentOrangeLight)
                                Text(L10n.effortLabel(store.reasoningLevel))
                                    .font(DMFont.medium(11.5))
                                    .foregroundStyle(DMTheme.textSecondary)
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 8, weight: .semibold))
                                    .foregroundStyle(DMTheme.textMuted)
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(DMTheme.overlayTint, in: Capsule())
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .help(L10n.effortTitle)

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
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()

                        // Send / Stop circular button
                        if store.isRunning {
                            Button(action: { store.stopGeneration() }) {
                                Image(systemName: "stop.fill")
                                    .font(.system(size: 10.5, weight: .bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 28, height: 28)
                                    .background(DMTheme.danger, in: Circle())
                            }
                            .buttonStyle(.plain)
                        } else {
                            let empty = draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            Button(action: send) {
                                Image(systemName: "arrow.up")
                                    .font(.system(size: 12.5, weight: .bold))
                                    .foregroundStyle(Color.black.opacity(0.92))
                                    .frame(width: 28, height: 28)
                                    .background(DMTheme.brandGradient, in: Circle())
                            }
                            .buttonStyle(.plain)
                            .disabled(empty)
                            .opacity(empty ? 0.35 : 1)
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
                .frame(maxWidth: 740)
            }
            .padding(.horizontal, 28)
            .padding(.top, 6)
            .padding(.bottom, 18)
            .background(DMTheme.canvas)
        }
        .background(DMTheme.canvas)
    }

    private var compactDisplayModel: String {
        if engine.managedRunning && !engine.isConnected {
            let loading = L10n.compactModelName(engine.activeManagedModel)
            return loading.isEmpty ? L10n.loadingEngine : loading
        }
        let raw = store.selectedModel.isEmpty ? (engine.liveModels.first?.id ?? "") : store.selectedModel
        return raw.isEmpty ? L10n.chooseModel : L10n.compactModelName(raw)
    }

    private func send() {
        let text = draft
        draft = ""
        store.sendPrompt(text)
    }
}

private struct MinimalWelcomeView: View {
    let onSelect: (String) -> Void

    var body: some View {
        let starters = [
            (L10n.starterExplore, L10n.starterExplorePrompt),
            (L10n.starterWeb, L10n.starterWebPrompt),
            (L10n.starterFile, L10n.starterFilePrompt),
            (L10n.starterPlan, L10n.starterPlanPrompt)
        ]

        VStack(spacing: 18) {
            DarkMatterLogoBadge(size: 54)
                .shadow(color: DMTheme.accentOrange.opacity(0.26), radius: 22)

            Text(L10n.welcomeTitle)
                .font(DMFont.medium(28))
                .foregroundStyle(DMTheme.textPrimary)

            HStack(spacing: 8) {
                ForEach(starters, id: \.0) { item in
                    Button(action: { onSelect(item.1) }) {
                        Text(item.0)
                            .font(DMFont.medium(12.5))
                            .foregroundStyle(DMTheme.textSecondary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(DMTheme.surface, in: Capsule())
                            .overlay(Capsule().strokeBorder(DMTheme.border))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, 4)
        }
        .padding(.horizontal, 24)
    }
}

// MARK: - Messages + Compact Activity & Plan

private struct MessageRow: View {
    @Binding var msg: UIMessage

    var body: some View {
        if msg.role == .user {
            HStack {
                Spacer(minLength: 90)
                Text(msg.text)
                    .font(DMFont.regular(14.5))
                    .foregroundStyle(DMTheme.textPrimary)
                    .textSelection(.enabled)
                    .padding(.horizontal, 15)
                    .padding(.vertical, 10)
                    .background(DMTheme.userBubble, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(DMTheme.border))
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                if !msg.reasoning.isEmpty || !msg.toolCalls.isEmpty || msg.isStreaming {
                    CompactActivityView(msg: $msg)
                }

                if !msg.text.isEmpty {
                    MarkdownBlockView(text: msg.text)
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
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private func formatElapsed(_ seconds: Int) -> String {
    if seconds < 60 { return "\(max(1, seconds))s" }
    let mins = seconds / 60
    let rem = seconds % 60
    return rem == 0 ? "\(mins)m" : "\(mins)m \(rem)s"
}

private struct CompactPlanCard: View {
    let steps: [PlanStep]
    @State private var expanded: Bool = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if expanded {
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(steps) { step in
                        HStack(spacing: 10) {
                            planStepIcon(step.status)
                                .frame(width: 14, height: 14)
                            Text(step.title)
                                .font(.system(size: 13, weight: step.status == "in_progress" ? .medium : .regular))
                                .foregroundStyle(step.status == "done" ? DMTheme.textMuted : (step.status == "in_progress" ? DMTheme.textPrimary : DMTheme.textSecondary))
                                .strikethrough(step.status == "done")
                                .lineLimit(1)
                            Spacer()
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .contentShape(Rectangle())
                .onTapGesture {
                    withAnimation(.easeInOut(duration: 0.14)) { expanded.toggle() }
                }
            } else {
                let done = steps.filter { $0.status == "done" }.count
                HStack(spacing: 8) {
                    Image(systemName: "checklist")
                        .font(.system(size: 11))
                        .foregroundStyle(DMTheme.accentOrangeLight)
                    Text("\(L10n.activePlan) (\(done)/\(steps.count))")
                        .font(DMFont.medium(12))
                        .foregroundStyle(DMTheme.textSecondary)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(DMTheme.textMuted)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
                .onTapGesture {
                    withAnimation(.easeInOut(duration: 0.14)) { expanded.toggle() }
                }
            }
        }
        .background(DMTheme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(DMTheme.border))
    }

    @ViewBuilder
    private func planStepIcon(_ status: String) -> some View {
        switch status {
        case "in_progress":
            Image(systemName: "circle.grid.2x2.fill")
                .font(.system(size: 10.5))
                .foregroundStyle(DMTheme.brandGradient)
        case "done":
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 12.5))
                .foregroundStyle(DMTheme.success)
        case "failed":
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: 12.5))
                .foregroundStyle(DMTheme.danger)
        default:
            Circle()
                .strokeBorder(DMTheme.textMuted.opacity(0.65), lineWidth: 1.2)
                .frame(width: 11.5, height: 11.5)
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
                return L10n.runningTool(running.name, tcCount)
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
                    Text(call.name)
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
                    if let pdf = call.pdfPath, !pdf.isEmpty {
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

    @State private var openMetrics = true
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
                    CollapsibleSection(title: L10n.livePerformance, icon: "speedometer", isExpanded: $openMetrics) {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(store.latestMetrics)
                                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(engine.isConnected ? DMTheme.accentBlue : DMTheme.textMuted)
                                Spacer()
                            }
                            if let hit = engine.cacheHitRate {
                                HStack {
                                    Text("Prefix Cache")
                                        .font(DMFont.regular(11))
                                        .foregroundStyle(DMTheme.textMuted)
                                    Spacer()
                                    Text(String(format: "%.0f%%", hit * 100))
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(DMTheme.accentOrangeLight)
                                }
                            }
                            if !engine.memoryPressure.isEmpty {
                                HStack {
                                    Text(L10n.memory)
                                        .font(DMFont.regular(11))
                                        .foregroundStyle(DMTheme.textMuted)
                                    Spacer()
                                    Text(engine.memoryPressure)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(engine.memoryPressure == "nominal" ? DMTheme.success : DMTheme.warning)
                                }
                            }
                        }
                    }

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
                    title: L10n.livePerformance,
                    trailingText: nil,
                    showChevron: true
                ) {
                    dismissMenu()
                    withAnimation(.easeInOut(duration: 0.16)) { store.showInspector = true }
                }

                ContextMenuRow(
                    icon: "play.circle",
                    title: "Freefall",
                    trailingText: nil,
                    showChevron: false,
                    badge: L10n.t("Beta Integration", "Integración Beta")
                ) {
                    dismissMenu()
                    store.showFreefall = true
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
                .foregroundStyle(hovering ? AnyShapeStyle(DMTheme.brandGradient) : AnyShapeStyle(DMTheme.cloverIdle))
                .frame(width: 32, height: 32)
                .background(
                    hovering ? DMTheme.overlayTint : Color.clear,
                    in: Circle()
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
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
    case storage
    case general
    case freefall
    case logs

    var id: String { rawValue }

    var title: String {
        switch self {
        case .engine: return L10n.catEngineTitle
        case .storage: return L10n.catStorageTitle
        case .general: return L10n.catGeneralTitle
        case .freefall: return L10n.catFreefallTitle
        case .logs: return L10n.catLogsTitle
        }
    }

    var subtitle: String {
        switch self {
        case .engine: return L10n.catEngineSub
        case .storage: return L10n.catStorageSub
        case .general: return L10n.catGeneralSub
        case .freefall: return L10n.catFreefallSub
        case .logs: return L10n.catLogsSub
        }
    }

    var icon: String {
        switch self {
        case .engine: return "cpu"
        case .storage: return "externaldrive"
        case .general: return "gearshape"
        case .freefall: return "play.circle"
        case .logs: return "terminal"
        }
    }
}

private struct SettingsWorkspaceView: View {
    @ObservedObject var store: AgentStore
    @ObservedObject var engine: EngineManager
    @AppStorage("dm_appearance") private var appearanceRaw: String = AppearancePreference.system.rawValue

    @State private var selected: SettingsCategory = .engine
    @State private var searchQuery: String = ""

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
                        settingsGroup(title: L10n.sectionEngine, items: [.engine, .storage])
                        settingsGroup(title: L10n.sectionApp, items: [.general, .freefall, .logs])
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
                    Text(selected.title)
                        .font(DMFont.bold(24))
                        .foregroundStyle(DMTheme.textPrimary)
                    Text(selected.subtitle)
                        .font(DMFont.regular(13))
                        .foregroundStyle(DMTheme.textMuted)
                        .padding(.top, 4)
                        .padding(.bottom, 26)

                    switch selected {
                    case .engine:
                        engineSection
                    case .storage:
                        storageSection
                    case .general:
                        generalSection
                    case .freefall:
                        freefallSection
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
                            Spacer()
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
        VStack(alignment: .leading, spacing: 0) {
            settingsSectionHeading(L10n.splashEndpoint)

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
                .frame(width: 240)
            }

            if let err = engine.lastError {
                Text(err)
                    .font(DMFont.regular(12))
                    .foregroundStyle(DMTheme.danger)
                    .padding(.top, 10)
            }

            HStack {
                settingsSectionHeading(L10n.installedModels)
                Spacer()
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
                    Button(m.ready ? L10n.start : L10n.incomplete) {
                        engine.startEngine(modelId: m.id, preset: store.selectedPreset)
                    }
                    .font(DMFont.demi(12))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .foregroundStyle(m.ready ? Color.black.opacity(0.92) : DMTheme.textMuted)
                    .background(m.ready ? AnyShapeStyle(DMTheme.brandGradient) : AnyShapeStyle(DMTheme.elevated), in: RoundedRectangle(cornerRadius: 7))
                    .buttonStyle(.plain)
                    .disabled(!m.ready || engine.managedRunning)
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
                TagPill(text: "ZERO DUPLICATION", color: DMTheme.accentBlue)
            }

            settingsRow(
                title: "HF Cache",
                description: EngineManager.hfCacheDir.path
            ) {
                Text(String(format: "%.1f GiB free", engine.diskFreeGiB))
                    .font(DMFont.mono(11.5))
                    .foregroundStyle(DMTheme.accentBlue)
            }

            if let hit = engine.cacheHitRate {
                settingsRow(
                    title: "Prefix Cache",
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

            settingsSectionHeading(L10n.permissionsHeader)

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
                description: L10n.t("Allows running local shell commands with confirmation in Ask mode.", "Permite ejecutar comandos locales con confirmación en modo Ask.")
            ) {
                Toggle("", isOn: $store.enableShell).labelsHidden().toggleStyle(.switch).tint(DMTheme.accentBlue)
            }

            settingsRow(
                title: L10n.thinkLabel,
                description: L10n.t("Enables expandable reasoning traces before responses.", "Activa el bloque desplegable de razonamiento antes de responder.")
            ) {
                Toggle("", isOn: $store.enableThinking).labelsHidden().toggleStyle(.switch).tint(DMTheme.accentBlue)
            }
        }
    }

    private var freefallSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            settingsRow(
                title: L10n.t("Freefall (Beta Integration)", "Freefall (Integración Beta)"),
                description: L10n.t("Runs locally with zero permission prompts until you click inside Freefall. Stops completely on quit.", "Corre localmente sin pedir permisos hasta que presiones dentro de Freefall. Se cierra totalmente al salir.")
            ) {
                HStack(spacing: 8) {
                    TagPill(text: "BETA", color: DMTheme.accentOrange)
                    Button(L10n.open) {
                        store.showSettings = false
                        store.showFreefall = true
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(DMTheme.accentOrange)
                }
            }

            settingsRow(
                title: L10n.freefallKillHint,
                description: L10n.t("Installed only while Freefall is actively running.", "Se instala únicamente mientras Freefall está ejecutándose.")
            ) {
                TagPill(text: "Esc × 2", color: DMTheme.accentOrangeLight)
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

private struct MarkdownBlockView: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(segments.enumerated()), id: \.offset) { _, seg in
                if seg.isCode {
                    CodeBlockView(lang: seg.lang, code: seg.content)
                } else {
                    if let attr = try? AttributedString(markdown: seg.content, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
                        Text(attr)
                            .font(DMFont.regular(14.5))
                            .foregroundStyle(DMTheme.textPrimary)
                            .lineSpacing(5)
                            .textSelection(.enabled)
                            .tint(DMTheme.accentBlue)
                    } else {
                        Text(seg.content)
                            .font(DMFont.regular(14.5))
                            .foregroundStyle(DMTheme.textPrimary)
                            .textSelection(.enabled)
                    }
                }
            }
        }
    }

    private struct Seg { let isCode: Bool; let lang: String; let content: String }

    private var segments: [Seg] {
        var result: [Seg] = []
        let lines = text.components(separatedBy: "\n")
        var buf: [String] = []
        var inCode = false
        var lang = ""
        for line in lines {
            if line.hasPrefix("```") {
                if inCode {
                    result.append(Seg(isCode: true, lang: lang, content: buf.joined(separator: "\n")))
                    buf = []; inCode = false; lang = ""
                } else {
                    if !buf.isEmpty {
                        result.append(Seg(isCode: false, lang: "", content: buf.joined(separator: "\n")))
                        buf = []
                    }
                    lang = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                    inCode = true
                }
            } else {
                buf.append(line)
            }
        }
        if !buf.isEmpty {
            result.append(Seg(isCode: inCode, lang: lang, content: buf.joined(separator: "\n")))
        }
        return result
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

private struct TagPill: View {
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
