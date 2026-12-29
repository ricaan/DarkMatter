import AppKit
import SwiftUI

struct ContentView: View {
    @ObservedObject var store: AgentStore
    @State private var draft: String = ""
    @FocusState private var composerFocused: Bool

    var body: some View {
        HStack(spacing: 0) {
            ChatSidebarView(store: store, engine: store.engine)
                .frame(width: 232)
            dividerLine
            ChatMainView(store: store, engine: store.engine, draft: $draft, composerFocused: $composerFocused)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if store.showInspector {
                dividerLine
                CollapsibleRightPanel(store: store, engine: store.engine)
                    .frame(width: 328)
            }
        }
        .background(DMTheme.canvas)
        .preferredColorScheme(.dark)
        .frame(minWidth: 920, minHeight: 620)
        .sheet(isPresented: $store.showSettings) {
            SettingsSheetView(store: store, engine: store.engine)
                .preferredColorScheme(.dark)
        }
    }

    private var dividerLine: some View {
        Rectangle().fill(DMTheme.border).frame(width: 1)
    }
}

// MARK: - Left Sidebar (ChatGPT macOS minimal style)

private struct ChatSidebarView: View {
    @ObservedObject var store: AgentStore
    @ObservedObject var engine: EngineManager

    var body: some View {
        VStack(spacing: 0) {
            // Brand header
            HStack(spacing: 9) {
                DarkMatterLogoBadge(size: 26)
                Text("DarkMatter")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(DMTheme.textPrimary)
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.top, 14)
            .padding(.bottom, 12)

            // New Chat row (flat ChatGPT style)
            Button(action: { store.newChat() }) {
                HStack(spacing: 9) {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 13))
                        .foregroundStyle(DMTheme.accentOrangeLight)
                    Text(L10n.newChat)
                        .font(.system(size: 13, weight: .medium))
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
                    .font(.system(size: 11.5, weight: .medium))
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
                            .font(.system(size: 11.5))
                            .foregroundStyle(DMTheme.textMuted)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        ForEach(store.conversations) { conv in
                            let isActive = conv.id == store.currentConvId
                            HStack(spacing: 8) {
                                Text(conv.title)
                                    .font(.system(size: 12.5, weight: isActive ? .medium : .regular))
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

            // Minimal footer: status dot + Settings
            Button(action: { store.showSettings = true }) {
                HStack(spacing: 9) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 7, height: 7)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(L10n.settings)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(DMTheme.textPrimary)
                        Text(statusLabel)
                            .font(.system(size: 10.5))
                            .foregroundStyle(DMTheme.textMuted)
                            .lineLimit(1)
                    }
                    Spacer()
                    Image(systemName: "gearshape")
                        .font(.system(size: 12.5))
                        .foregroundStyle(DMTheme.textSecondary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .background(DMTheme.sidebar)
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
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(DMTheme.textPrimary)
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(DMTheme.textMuted)
                    }
                }
                .menuStyle(.borderlessButton)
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
            .padding(.vertical, 10)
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
                                        .font(.system(size: 12))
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
                        .font(.system(size: 14))
                        .foregroundStyle(DMTheme.textPrimary)
                        .lineLimit(1...7)
                        .focused(composerFocused)
                        .padding(.horizontal, 6)
                        .padding(.top, 4)
                        .onSubmit {
                            if !NSEvent.modifierFlags.contains(.shift) { send() }
                        }

                    // Bottom toolbar inside bubble (like image 2)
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
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(DMTheme.textSecondary)
                                    .lineLimit(1)
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 8.5, weight: .semibold))
                                    .foregroundStyle(DMTheme.textMuted)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.white.opacity(0.04), in: Capsule())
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
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(DMTheme.textSecondary)
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 8, weight: .semibold))
                                    .foregroundStyle(DMTheme.textMuted)
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(Color.white.opacity(0.04), in: Capsule())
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
                                    .font(.system(size: 11.5, weight: .medium))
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
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(DMTheme.textPrimary)

            HStack(spacing: 8) {
                ForEach(starters, id: \.0) { item in
                    Button(action: { onSelect(item.1) }) {
                        Text(item.0)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(DMTheme.textSecondary)
                            .padding(.horizontal, 13)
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
                    .font(.system(size: 14))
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
                        .font(.system(size: 12, weight: .medium))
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
        .background(Color(hex: 0x0A0A0C), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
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
                            .font(.system(size: 12.5))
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
                                        .font(.system(size: 11.5, weight: .medium))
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
                        .background(Color(hex: 0x0A0A0D), in: RoundedRectangle(cornerRadius: 8))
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
                        .font(.system(size: 11.5))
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
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(DMTheme.textPrimary)
                                .lineLimit(1)
                            Spacer()
                            Button(L10n.openPDF) {
                                NSWorkspace.shared.open(URL(fileURLWithPath: pdf))
                            }
                            .font(.system(size: 11, weight: .semibold))
                            .buttonStyle(.borderedProminent)
                            .tint(DMTheme.accentOrange)
                            .controlSize(.mini)
                            Button(L10n.showInFinder) {
                                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: pdf)])
                            }
                            .font(.system(size: 11))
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
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(DMTheme.accentBlue)
                                    if !src.snippet.isEmpty {
                                        Text(src.snippet)
                                            .font(.system(size: 11))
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
                .background(Color(hex: 0x08080B), in: RoundedRectangle(cornerRadius: 8))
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
                    .font(.system(size: 12.5, weight: .semibold))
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
                                        .font(.system(size: 11))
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
                                        .font(.system(size: 11))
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
                                            .font(.system(size: 11.5))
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
                                        .font(.system(size: 11, weight: .medium))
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
                                .font(.system(size: 11.5))
                                .foregroundStyle(DMTheme.textMuted)
                        } else {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    if store.openFilePath.lowercased().hasSuffix(".md") {
                                        Button(store.previewMarkdown ? L10n.edit : L10n.preview) {
                                            store.previewMarkdown.toggle()
                                        }
                                        .font(.system(size: 10.5))
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)
                                    }
                                    Spacer()
                                    Button(store.saveFlash ? L10n.saved : L10n.save) {
                                        store.saveOpenFile()
                                    }
                                    .font(.system(size: 10.5, weight: .semibold))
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
                                .font(.system(size: 11.5))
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
                                            .font(.system(size: 10))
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
                                                .font(.system(size: 11.5))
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
                        .font(.system(size: 12, weight: .semibold))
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

// MARK: - Settings Sheet (ALL technical controls at the TOP)

private struct SettingsSheetView: View {
    @ObservedObject var store: AgentStore
    @ObservedObject var engine: EngineManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                DarkMatterLogoBadge(size: 24)
                Text(L10n.settings)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(DMTheme.textPrimary)
                Spacer()
                Button(L10n.done) { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .tint(DMTheme.accentOrange)
                    .controlSize(.small)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .background(DMTheme.sidebar)

            Rectangle().fill(DMTheme.divider).frame(height: 1)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(L10n.techHeader)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(DMTheme.accentOrangeLight)
                        .tracking(0.8)

                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(L10n.sharedStorage)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(DMTheme.textPrimary)
                            Spacer()
                            Text("ZERO DUPLICATION")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(DMTheme.accentBlue)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(DMTheme.accentBlue.opacity(0.12), in: Capsule())
                        }
                        Text("\(L10n.modelsLabel): \(EngineManager.sharedModelsDir.path)")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(DMTheme.textSecondary)
                            .textSelection(.enabled)
                        Text("HF Cache: \(EngineManager.hfCacheDir.path)")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(DMTheme.textSecondary)
                            .textSelection(.enabled)
                        HStack(spacing: 14) {
                            Text(String(format: "\(L10n.freeDisk): %.1f GiB", engine.diskFreeGiB))
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(DMTheme.accentBlue)
                            if let hit = engine.cacheHitRate {
                                Text(String(format: "Cache hit: %.0f%%", hit * 100))
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(DMTheme.accentOrangeLight)
                            }
                            if !engine.memoryPressure.isEmpty {
                                Text("\(L10n.memory): \(engine.memoryPressure)")
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(engine.memoryPressure == "nominal" ? DMTheme.success : DMTheme.warning)
                            }
                        }
                    }
                    .padding(13)
                    .background(DMTheme.surface, in: RoundedRectangle(cornerRadius: 11))
                    .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(DMTheme.border))

                    VStack(alignment: .leading, spacing: 7) {
                        Text(L10n.splashEndpoint)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(DMTheme.textPrimary)
                        HStack {
                            TextField("http://127.0.0.1:8000", text: $engine.splashURL)
                                .textFieldStyle(.plain)
                                .font(.system(size: 12, design: .monospaced))
                                .padding(7)
                                .background(DMTheme.canvas, in: RoundedRectangle(cornerRadius: 7))
                                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(DMTheme.border))
                            Button(L10n.connect) {
                                store.saveConfig()
                                Task { await engine.probe() }
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    .padding(13)
                    .background(DMTheme.surface, in: RoundedRectangle(cornerRadius: 11))
                    .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(DMTheme.border))

                    VStack(alignment: .leading, spacing: 9) {
                        HStack {
                            Text(L10n.engineLauncher)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(DMTheme.textPrimary)
                            Spacer()
                            if engine.managedRunning {
                                Button(L10n.stopEngine, role: .destructive) { engine.stopEngine() }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                            } else {
                                Button(action: { engine.refreshSharedModels() }) {
                                    Image(systemName: "arrow.clockwise").font(.system(size: 11.5))
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(DMTheme.textSecondary)
                            }
                        }

                        Picker("Preset", selection: $store.selectedPreset) {
                            ForEach(EnginePreset.allCases) { p in
                                Text(p.label).tag(p)
                            }
                        }
                        .labelsHidden()

                        if let err = engine.lastError {
                            Text(err).font(.system(size: 11)).foregroundStyle(DMTheme.danger)
                        }

                        ForEach(engine.sharedModels) { m in
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(m.id)
                                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(DMTheme.textPrimary)
                                        .lineLimit(1)
                                    HStack(spacing: 5) {
                                        TagPill(text: m.sizeHuman, color: DMTheme.textSecondary)
                                        TagPill(text: m.source, color: m.source == "Splash Ready" ? DMTheme.success : DMTheme.accentBlue)
                                        if m.supportsNVFP4 { TagPill(text: "NVFP4", color: DMTheme.accentOrangeLight) }
                                    }
                                }
                                Spacer()
                                Button(m.ready ? L10n.start : L10n.incomplete) {
                                    engine.startEngine(modelId: m.id, preset: store.selectedPreset)
                                }
                                .font(.system(size: 11.5, weight: .semibold))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 6)
                                .foregroundStyle(m.ready ? Color.black.opacity(0.92) : DMTheme.textMuted)
                                .background(m.ready ? AnyShapeStyle(DMTheme.brandGradient) : AnyShapeStyle(DMTheme.elevated), in: RoundedRectangle(cornerRadius: 7))
                                .buttonStyle(.plain)
                                .disabled(!m.ready || engine.managedRunning)
                            }
                            .padding(10)
                            .background(DMTheme.canvas, in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(DMTheme.border))
                        }

                        if !engine.logs.isEmpty {
                            ScrollView {
                                Text(engine.logs.joined(separator: "\n"))
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(DMTheme.textSecondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .textSelection(.enabled)
                                    .padding(8)
                            }
                            .frame(maxHeight: 150)
                            .background(Color.black, in: RoundedRectangle(cornerRadius: 7))
                            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(DMTheme.border))
                        }
                    }
                    .padding(13)
                    .background(DMTheme.surface, in: RoundedRectangle(cornerRadius: 11))
                    .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(DMTheme.border))

                    Text(L10n.permissionsHeader)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(DMTheme.textMuted)
                        .tracking(0.8)
                        .padding(.top, 4)

                    VStack(alignment: .leading, spacing: 10) {
                        Picker("", selection: $store.permissionMode) {
                            ForEach(PermissionMode.allCases) { mode in
                                Text(L10n.modeLabel(mode)).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)

                        Text(L10n.modeHint(store.permissionMode))
                            .font(.system(size: 11))
                            .foregroundStyle(DMTheme.textMuted)

                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                            CapToggle(title: L10n.webLabel, icon: "globe", isOn: $store.enableWeb)
                            CapToggle(title: L10n.filesLabel, icon: "doc.text", isOn: $store.enableFiles)
                            CapToggle(title: L10n.shellLabel, icon: "terminal", isOn: $store.enableShell)
                            CapToggle(title: L10n.thinkLabel, icon: "sparkles", isOn: $store.enableThinking)
                        }
                    }
                    .padding(13)
                    .background(DMTheme.surface, in: RoundedRectangle(cornerRadius: 11))
                    .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(DMTheme.border))
                }
                .padding(20)
            }
        }
        .background(DMTheme.canvas)
        .frame(width: 580, height: 640)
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
                    .font(.system(size: 11.5))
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
                Text(title).font(.system(size: 11.5, weight: .medium))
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
                            .font(.system(size: 14.5))
                            .foregroundStyle(DMTheme.textPrimary)
                            .lineSpacing(4.5)
                            .textSelection(.enabled)
                            .tint(DMTheme.accentBlue)
                    } else {
                        Text(seg.content)
                            .font(.system(size: 14.5))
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
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(DMTheme.textSecondary)
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(DMTheme.elevated)

            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(Color(hex: 0xE5E7EB))
                    .textSelection(.enabled)
                    .padding(12)
            }
        }
        .background(Color(hex: 0x0A0A0E), in: RoundedRectangle(cornerRadius: 10))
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
                    .font(.system(size: 12.5, weight: .semibold))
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
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.12), in: Capsule())
    }
}
