import SwiftUI

/// "Chat" is for questions and belongs to no project. "Work" is a task for the agent, always in a project.
enum StartKind: String, CaseIterable {
    case chat, work
    static let key = "dm_new_chat_kind"

    /// One short movement per change, or only a fade with Reduce Motion.
    static func change(_ reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeInOut(duration: 0.18) : .spring(response: 0.34, dampingFraction: 0.86)
    }

    var title: String { self == .chat ? L10n.t("Chat", "Chat") : L10n.t("Work", "Trabajo") }

    private static let openers: Set<String> = [
        "please", "can", "could", "you", "i", "want", "need", "to", "help", "me", "make", "create", "build", "write", "a", "an", "the", "my", "plan", "and",
        "por", "favor", "puedes", "podrías", "quiero", "necesito", "que", "ayúdame", "ayudame", "haz", "hazme", "crea", "créame", "creame", "construye",
        "escribe", "un", "una", "el", "la", "los", "las", "mi", "plan", "y", "hey", "hola", "oye"
    ]
    private static let joiners: Set<String> = ["a", "an", "the", "for", "with", "and", "of", "in", "to", "that", "un", "una", "el", "la", "los", "las", "de", "del", "para", "con", "y", "en", "que", "por"]

    /// A short folder name from the first request: "Crea una app de notas para iPhone" → "App de notas para iPhone".
    static func projectName(from request: String) -> String {
        let line = request.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let trim = CharacterSet.alphanumerics.inverted
        let all = line.split(separator: " ").map { $0.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-").trimmingCharacters(in: trim) }
            .filter { !$0.isEmpty }
        var words = Array(all.drop { openers.contains($0.lowercased()) })
        if words.isEmpty { words = all }
        words = Array(words.prefix(5))
        while words.count > 1, words.joined(separator: " ").count > 36 || joiners.contains(words.last!.lowercased()) { words.removeLast() }
        let name = String(words.joined(separator: " ").prefix(36))
        guard let first = name.first else { return L10n.t("Project", "Proyecto") }
        return first.uppercased() + name.dropFirst()
    }
}

/// Same shape as the local/hybrid switch: one fill slides between both options.
struct StartKindSwitch: View {
    @ObservedObject var store: AgentStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let width: CGFloat = 92, height: CGFloat = 28

    var body: some View {
        HStack(spacing: 0) {
            ForEach(StartKind.allCases, id: \.self) { kind in
                let selected = store.startKind == kind
                Button { store.chooseStart(kind) } label: {
                    Text(kind.title)
                        .font(DMFont.medium(13))
                        .foregroundStyle(selected ? DMTheme.textPrimary : DMTheme.textSecondary)
                        .frame(width: width, height: height)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .help(kind == .chat ? L10n.t("Ask and talk, without a project", "Pregunta y conversa, sin proyecto")
                                    : L10n.t("Give the agent a task in its own project", "Dale al agente una tarea en su propio proyecto"))
            }
        }
        .background(alignment: .leading) {
            Group {
                if Relief.isOn { RaisedSurface(shape: Capsule(), height: .row) } else { Capsule().fill(DMTheme.selection) }
            }
            .frame(width: width, height: height).offset(x: store.startKind == .work ? width : 0)
        }
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.8), value: store.startKind)
        .padding(3)
        .well(Capsule())
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.t("Type of chat", "Tipo de chat"))
    }
}

/// The empty chat. Suggestions start the message and the user finishes it; nothing is sent by itself.
struct NewChatView: View {
    @ObservedObject var store: AgentStore
    @ObservedObject var engine: EngineManager
    let onSelect: (String) -> Void
    @AppStorage(UnfinishedWork.hiddenKey) private var hidden = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Card: Identifiable {
        let icon: String, motion: HoverMotion, title: String, subtitle: String
        var starter = ""
        var action: (() -> Void)?
        var id: String { icon }
    }

    private var cards: [Card] { store.startKind == .chat ? Self.chatCards(store) : Self.workCards(store) }

    private static func chatCards(_ store: AgentStore?) -> [Card] {
        [
            Card(icon: "pencil.line", motion: .tilt, title: L10n.t("Write", "Escribir"),
                 subtitle: L10n.t("An email, a post, a letter", "Un correo o una carta"), starter: L10n.t("Help me write ", "Ayúdame a escribir ")),
            Card(icon: "lightbulb", motion: .grow, title: L10n.t("Understand a topic", "Entender un tema"),
                 subtitle: L10n.t("Explained step by step", "Explicado paso a paso"), starter: L10n.t("Explain in simple words ", "Explícame con palabras simples ")),
            Card(icon: "doc.text.magnifyingglass", motion: .tilt, title: L10n.t("Summarize a file", "Resumir un archivo"),
                 subtitle: L10n.t("PDF, Word, slides, images", "PDF, Word, diapositivas"), starter: L10n.t("Summarize the attached file", "Resume el archivo adjunto"),
                 action: { store?.pickChatAttachments() }),
            Card(icon: "globe", motion: .spin, title: L10n.t("Search the web", "Buscar en la web"),
                 subtitle: L10n.t("Current facts, with links", "Datos actuales, con enlaces"), starter: L10n.t("Search the web and give me links about ", "Busca en la web y dame enlaces sobre "))
        ]
    }

    private static func workCards(_ store: AgentStore?) -> [Card] {
        [
            Card(icon: "list.bullet.rectangle", motion: .tilt, title: L10n.t("Plan and build", "Planear y construir"),
                 subtitle: L10n.t("Follow it step by step", "Síguelo paso a paso"), starter: L10n.t("Make a plan and build ", "Haz un plan y construye ")),
            Card(icon: "checkmark.seal", motion: .grow, title: L10n.t("Fix until it passes", "Corregir hasta que pase"),
                 subtitle: L10n.t("It runs the tests itself", "Ejecuta las pruebas solo"),
                 starter: L10n.t("Find the cause, fix it and run the tests until they pass: ", "Encuentra la causa, corrígela y ejecuta las pruebas hasta que pasen: ")),
            Card(icon: "person.2", motion: .grow, title: L10n.t("Use helpers", "Usar ayudantes"),
                 subtitle: L10n.t("They research and report", "Investigan y te informan"),
                 starter: L10n.t("Delegate the research to helpers and give me one report about ", "Delega la investigación en ayudantes y dame un solo informe sobre ")),
            Card(icon: "calendar.badge.clock", motion: .tilt, title: L10n.t("Schedule a task", "Programar una tarea"),
                 subtitle: L10n.t("Every day or every week", "Cada día o cada semana"), action: { store?.openSettings(.schedule) })
        ]
    }

    /// Changing suggestion replaces the previous one and keeps what the user wrote.
    static func fill(_ starter: String, over draft: String) -> String {
        let all = (chatCards(nil) + workCards(nil)).map(\.starter).filter { !$0.isEmpty } + [UnfinishedWork.request]
        let own = all.first { draft.hasPrefix($0) }.map { String(draft.dropFirst($0.count)) } ?? draft
        return own.isEmpty ? starter : starter.trimmingCharacters(in: .whitespaces) + " " + own
    }

    private var subtitle: String {
        guard store.startKind == .work else {
            return L10n.t("Ask anything. \(L10n.compactModelName(store.selectedModel)) answers.", "Pregunta lo que quieras. Responde \(L10n.compactModelName(store.selectedModel)).")
        }
        return L10n.t("Each task has its project. If the chat fills up, it continues in a linked one.",
                      "Cada tarea tiene su proyecto. Si el chat se llena, sigue en otro enlazado.")
    }

    var body: some View {
        // The page follows the switch: Work comes in from the right and Chat from the left.
        ZStack(alignment: .topLeading) {
            page.id(store.startKind)
                .transition(Self.turn(x: reduceMotion ? 0 : store.startKind == .work ? 28 : -28))
        }
        .animation(StartKind.change(reduceMotion), value: store.startKind)
        .frame(maxWidth: 800, alignment: .leading)
        .padding(.horizontal, 24)
    }

    /// The old page is gone before the new one is readable, so their texts never mix.
    private static func turn(x: CGFloat) -> AnyTransition {
        .asymmetric(insertion: .opacity.combined(with: .offset(x: x)).animation(.spring(response: 0.34, dampingFraction: 0.86).delay(0.07)),
                    removal: .opacity.animation(.easeOut(duration: 0.08)))
    }

    private var page: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                Text(store.startKind == .chat ? L10n.t("How can I help?", "¿En qué te puedo ayudar?") : L10n.t("What are we working on?", "¿En qué trabajamos?"))
                    .font(DMFont.bold(34))
                    .foregroundStyle(DMTheme.textPrimary)
                if store.selectedModel.isEmpty, engine.liveModels.isEmpty {
                    HStack(spacing: 10) {
                        Text(L10n.t("Choose a model to start.", "Elige un modelo para empezar."))
                            .font(DMFont.regular(13.5))
                            .foregroundStyle(DMTheme.textSecondary)
                        Button(L10n.t("Choose model…", "Elegir modelo…")) { store.openSettings(.engine) }
                    }
                } else {
                    Text(subtitle)
                        .font(DMFont.regular(13.5))
                        .foregroundStyle(DMTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            // Four in a row or two by two, never one alone.
            ViewThatFits(in: .horizontal) {
                grid(columns: 4).frame(minWidth: 710)
                grid(columns: 2)
            }
            // Projects belong to Work; a Chat has none.
            if store.startKind == .work {
                let left = store.unfinishedWork(hidden: hidden)
                if left.isEmpty { FeatureTip(store: store) } else { unfinished(left) }
            }
        }
        .frame(maxWidth: 800, alignment: .leading)
    }

    private func unfinished(_ items: [UnfinishedWork]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.t("Pick up where you left off", "Sigue donde te quedaste"))
                .font(DMFont.demi(13.5))
                .foregroundStyle(DMTheme.textPrimary)
                .accessibilityAddTraits(.isHeader)
            ForEach(items) { item in
                UnfinishedRow(item: item) {
                    store.loadConversation(item.chat.id)
                    // A paused task has its own Continue button. The rest gets the message ready to send.
                    if !item.chat.isPaused { onSelect(UnfinishedWork.request) }
                } hide: {
                    hidden = UnfinishedWork.hide(item, in: hidden)
                }
            }
        }
        .padding(.top, 6)
    }

    private func grid(columns: Int) -> some View {
        Grid(horizontalSpacing: 10, verticalSpacing: 10) {
            ForEach(Array(stride(from: 0, to: cards.count, by: columns)), id: \.self) { start in
                GridRow {
                    ForEach(cards[start..<min(start + columns, cards.count)]) { card in
                        Button {
                            if !card.starter.isEmpty { onSelect(card.starter) }
                            card.action?()
                        } label: { label(card) }
                            .buttonStyle(.motion(lift: 3))
                    }
                }
            }
        }
    }

    private func label(_ card: Card) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: card.icon)
                .font(.system(size: 16, weight: .regular))
                .foregroundStyle(DMTheme.accent)
                .frame(height: 20)
                .hoverMotion(card.motion)
                .modifier(IconWell())
            VStack(alignment: .leading, spacing: 3) {
                Text(card.title).font(DMFont.demi(13.5)).foregroundStyle(DMTheme.textPrimary).lineLimit(1)
                Text(card.subtitle).font(DMFont.regular(12)).foregroundStyle(DMTheme.textSecondary).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .card(RoundedRectangle(cornerRadius: 12, style: .continuous), border: nil)
        .overlay(HoverBorder())
    }
}

/// Under the composer in "Work": the project of the task and what the agent can use in it.
struct WorkBar: View {
    @ObservedObject var store: AgentStore
    @ObservedObject var skills: SkillManager
    @ObservedObject var mcp: MCPManager

    private var isNew: Bool { store.isGeneralFolder }

    var body: some View {
        HStack(spacing: 4) {
            projectMenu
            item("checkmark.seal", L10n.t("Checks", "Comprobaciones"), count: isNew ? 0 : store.checks.count) { store.showChecks = true }
                .disabled(isNew)
                .help(isNew ? L10n.t("Choose a project to set its checks", "Elige un proyecto para poner sus comprobaciones")
                            : L10n.t("Commands that run before the agent finishes", "Comandos que se ejecutan antes de que el agente termine"))
            item("wand.and.stars", "Skills", count: skills.enabled.count) { store.openSettings(.skills) }
            item("powerplug", L10n.t("Connections", "Conexiones"), count: mcp.servers.filter(\.enabled).count) { store.openSettings(.connections) }
        }
    }

    /// A long name would push the row out of a narrow window. The full path is in the help tag.
    static func short(_ name: String) -> String { name.count > 24 ? name.prefix(23).trimmingCharacters(in: .whitespaces) + "…" : name }

    private var projectMenu: some View {
        Menu {
            choice(L10n.t("New project", "Proyecto nuevo"), selected: isNew) { store.startNewProject() }
            if !store.projects.isEmpty {
                Divider()
                ForEach(store.projects) { project in
                    choice(project.name, selected: project.url.standardizedFileURL == store.workspaceURL.standardizedFileURL) { store.openProject(project) }
                }
            }
            Divider()
            Button(L10n.t("Other folder…", "Otra carpeta…")) { store.pickTemporaryFolder() }
        } label: {
            content("folder", isNew ? L10n.t("New project", "Proyecto nuevo") : Self.short(store.workspaceURL.lastPathComponent), trailing: "chevron.down")
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(isNew ? L10n.t("It is created in \(store.projectsFolder.lastPathComponent) when you send the message", "Se crea en \(store.projectsFolder.lastPathComponent) al enviar el mensaje") : store.workspaceURL.path)
        .accessibilityLabel(L10n.t("Project", "Proyecto"))
    }

    @ViewBuilder private func choice(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { if selected { Label(title, systemImage: "checkmark") } else { Text(title) } }
    }

    private func item(_ icon: String, _ title: String, count: Int, action: @escaping () -> Void) -> some View {
        Button(action: action) { content(icon, count == 0 ? title : "\(title) · \(count)") }
            .buttonStyle(.motion)
    }

    private func content(_ icon: String, _ title: String, trailing: String? = nil) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 12))
            Text(title).font(DMFont.medium(12)).lineLimit(1)
            if let trailing { Image(systemName: trailing).font(.system(size: 10, weight: .semibold)).foregroundStyle(DMTheme.textMuted) }
        }
        .foregroundStyle(DMTheme.textSecondary)
        .padding(.horizontal, 10)
        .frame(height: 28)
        .contentShape(Capsule())
    }
}

extension AgentStore {
    func openSettings(_ page: SettingsCategory) {
        requestedSettingsCategory = page.rawValue
        showSettings = true
    }

    /// The task goes to a project of its own instead of the one chosen.
    func startNewProject() {
        workspaceBeforeTemp = nil
        useGeneralFolder()
    }
}
