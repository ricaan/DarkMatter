import SwiftUI

/// Settings → Connections: services and programs the agent can use through MCP.
struct ConnectionsSettingsView: View {
    @ObservedObject var mcp: MCPManager
    let workspace: URL
    @State private var adding = false
    @State private var toolsOf: String? = nil
    @State private var removing: MCPServerConfig? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center) {
                Text(L10n.t("Results from a service can contain hidden instructions. The agent asks you before changing anything outside this Mac.",
                            "Los resultados de un servicio pueden traer instrucciones escondidas. El agente te pregunta antes de cambiar algo fuera de tu Mac."))
                    .font(DMFont.regular(12))
                    .foregroundStyle(DMTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 20)
                Button(action: { adding = true }) {
                    HStack(spacing: 6) {
                        Image(systemName: "plus").font(.system(size: 11, weight: .semibold)).hoverMotion(.quarterTurn)
                        Text(L10n.t("Add", "Agregar")).font(DMFont.demi(12.5))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .frame(height: 32)
                    .background(DMTheme.actionBlue, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.motion)
            }
            .padding(.bottom, 16)
            line
            if mcp.servers.isEmpty {
                Text(L10n.t("No connections yet. Add GitHub, a web service or a program on this Mac.", "Aún no hay conexiones. Agrega GitHub, un servicio web o un programa de tu Mac."))
                    .font(DMFont.regular(13))
                    .foregroundStyle(DMTheme.textMuted)
                    .padding(.vertical, 22)
            }
            ForEach(mcp.servers) { server in
                row(server)
                line
            }
            Text(L10n.t("In hybrid mode, the cloud chooses the tools and this Mac runs them with your permissions. The cloud receives their names and descriptions, your message and earlier answers in the chat, which may quote results. It does not receive your keys or the results themselves.",
                        "En modo híbrido, la nube elige las herramientas y tu Mac las ejecuta con tus permisos. La nube recibe sus nombres y descripciones, tu mensaje y las respuestas anteriores del chat, que pueden citar resultados. No recibe tus claves ni los resultados directos."))
                .font(DMFont.regular(11.5))
                .foregroundStyle(DMTheme.textMuted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 16)
        }
        .sheet(isPresented: $adding) { AddConnectionSheet(mcp: mcp, workspace: workspace) }
        .sheet(item: Binding(get: { mcp.servers.first { $0.id == toolsOf } }, set: { toolsOf = $0?.id })) { server in
            ConnectionToolsSheet(mcp: mcp, serverId: server.id)
        }
        .alert(L10n.t("Remove connection?", "¿Quitar conexión?"), isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { server in
            Button(L10n.t("Remove", "Quitar"), role: .destructive) { mcp.remove(server.id) }
            Button(L10n.t("Cancel", "Cancelar"), role: .cancel) {}
        } message: { server in
            Text(L10n.t("\(server.name), its keys and its permissions will be deleted from this Mac.", "Se borrarán de tu Mac \(server.name), sus claves y sus permisos."))
        }
    }

    private var line: some View { Rectangle().fill(DMTheme.divider).frame(height: 1) }

    private func row(_ server: MCPServerConfig) -> some View {
        HStack(spacing: 12) {
            Image(systemName: server.kind == .web ? "globe" : "desktopcomputer")
                .font(.system(size: 16))
                .foregroundStyle(DMTheme.textSecondary)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 3) {
                Text(server.name).font(DMFont.medium(13.5)).foregroundStyle(DMTheme.textPrimary)
                Text(detail(server))
                    .font(DMFont.regular(12))
                    .foregroundStyle(failed(server) == nil ? DMTheme.textMuted : DMTheme.warning)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            if mcp.status[server.id] == .connecting { ProgressView().controlSize(.small) }
            if failed(server) != nil {
                Button(L10n.t("Retry", "Reintentar")) { Task { await mcp.refresh(server.id, workspace: workspace) } }.controlSize(.small)
            }
            Button(L10n.t("Tools", "Herramientas")) { toolsOf = server.id }.controlSize(.small)
            Toggle("", isOn: Binding(get: { server.enabled }, set: { on in mcp.update(server.id) { $0.enabled = on } }))
                .labelsHidden().toggleStyle(.switch).controlSize(.small).tint(DMTheme.actionBlue)
                .accessibilityLabel(server.name)
            Button(action: { removing = server }) { Image(systemName: "trash") }
                .buttonStyle(.borderless)
                .help(L10n.t("Remove", "Quitar"))
                .accessibilityLabel(L10n.t("Remove \(server.name)", "Quitar \(server.name)"))
        }
        .buttonStyle(.bordered)
        .padding(.vertical, 14)
    }

    private func failed(_ server: MCPServerConfig) -> String? {
        if case .failed(let text) = mcp.status[server.id], server.enabled { return text }
        return nil
    }

    private func detail(_ server: MCPServerConfig) -> String {
        if let text = failed(server) { return text }
        let place = server.kind == .web ? L10n.t("Internet", "Internet") : L10n.t("On this Mac", "En tu Mac")
        let state: String
        if !server.enabled { state = L10n.t("off", "apagada") }
        else {
            switch mcp.status[server.id] {
            case .connected: state = L10n.t("connected", "conectada")
            case .connecting: state = L10n.t("connecting…", "conectando…")
            default: state = L10n.t("starts when used", "arranca al usarla")
            }
        }
        let on = server.tools.filter(\.enabled).count
        return "\(place) · \(state) · " + L10n.t("\(on) of \(server.tools.count) tools on", "\(on) de \(server.tools.count) herramientas activas")
    }
}

struct AddConnectionSheet: View {
    enum Preset: CaseIterable { case github, web, local }

    @ObservedObject var mcp: MCPManager
    let workspace: URL
    @Environment(\.dismiss) private var dismiss
    @State var preset: Preset = .github
    @State var name = "GitHub"
    @State var target = "https://api.githubcopilot.com/mcp/"
    @State private var webKey = ""
    @State private var limited = true
    @State var localKeys: [(name: String, value: String)] = []
    @State private var work: Task<Void, Never>? = nil
    @State private var errorText: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L10n.t("Add connection", "Agregar conexión")).font(DMFont.bold(16)).foregroundStyle(DMTheme.textPrimary)
            Picker("", selection: $preset) {
                Text("GitHub").tag(Preset.github)
                Text(L10n.t("Web address", "Dirección web")).tag(Preset.web)
                Text(L10n.t("Program on this Mac", "Programa en mi Mac")).tag(Preset.local)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .onChange(of: preset) { _, new in
                errorText = nil
                name = new == .github ? "GitHub" : ""
                target = new == .github ? "https://api.githubcopilot.com/mcp/" : ""
                webKey = ""
                localKeys = []
            }
            Group {
                if preset != .github {
                    field(L10n.t("Name", "Nombre")) { TextField(L10n.t("For example, Database", "Por ejemplo, Base de datos"), text: $name) }
                }
                if preset == .local {
                    field(L10n.t("Command that will run on this Mac", "Comando que se ejecutará en tu Mac")) {
                        TextField("npx -y …", text: $target).font(DMFont.mono(12))
                    }
                    note("exclamationmark.triangle", L10n.t("This may download and run someone else's code. It can read many of your files and use the internet, so add it only if you trust its author.",
                                                            "Puede descargar y ejecutar código de otra persona. Podrá leer muchos de tus archivos y usar internet, así que agrégalo solo si confías en su autor."))
                    Toggle(L10n.t("Let it write only in the project folder and its own folder", "Dejar que escriba solo en la carpeta del proyecto y en la suya"), isOn: $limited)
                        .font(DMFont.regular(12.5))
                    ForEach(localKeys.indices, id: \.self) { i in
                        HStack {
                            TextField(L10n.t("VARIABLE", "VARIABLE"), text: $localKeys[i].name).font(DMFont.mono(12)).frame(width: 170)
                            SecureField(L10n.t("Key", "Clave"), text: $localKeys[i].value)
                            Button(action: { localKeys.remove(at: i) }) { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                                .accessibilityLabel(L10n.t("Remove key", "Quitar clave"))
                        }
                    }
                    Button(L10n.t("Add a key it needs", "Agregar una clave que necesita")) { localKeys.append((name: "", value: "")) }.controlSize(.small)
                } else {
                    if preset == .web {
                        field(L10n.t("Address", "Dirección")) { TextField("https://", text: $target).font(DMFont.mono(12)) }
                    }
                    field(preset == .github ? L10n.t("GitHub access token", "Token de acceso de GitHub") : L10n.t("Key (optional)", "Clave (opcional)")) {
                        SecureField("", text: $webKey)
                    }
                    if preset == .github {
                        note("info.circle", L10n.t("Create it on github.com → Settings → Developer settings, with only the permissions you want to give.",
                                                   "Créalo en github.com → Settings → Developer settings, solo con los permisos que quieras dar."))
                    }
                }
                note("lock", L10n.t("Keys are saved in the Keychain, never in the chat.", "Las claves se guardan en el Llavero, nunca en el chat."))
            }
            .disabled(work != nil)
            if let errorText {
                Text(errorText).font(DMFont.regular(12)).foregroundStyle(DMTheme.danger).textSelection(.enabled)
                    .lineLimit(8).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if work != nil {
                    ProgressView().controlSize(.small)
                    Text(preset == .local ? L10n.t("Starting. The first time can take a minute…", "Arrancando. La primera vez puede tardar un minuto…") : L10n.t("Connecting…", "Conectando…"))
                        .font(DMFont.regular(12)).foregroundStyle(DMTheme.textSecondary)
                }
                Spacer()
                Button(L10n.t("Cancel", "Cancelar")) { work?.cancel(); dismiss() }.keyboardShortcut(.cancelAction)
                Button(L10n.t("Test and add", "Probar y agregar"), action: add)
                    .buttonStyle(.borderedProminent).tint(DMTheme.actionBlue).disabled(work != nil)
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(22)
        .frame(width: 500)
        .background(DMTheme.surface)
        .onDisappear { work?.cancel() }
    }

    private func field<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(DMFont.medium(12)).foregroundStyle(DMTheme.textSecondary)
            content().accessibilityLabel(title)
        }
    }

    private func note(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: icon).font(.system(size: 11))
            Text(text).font(DMFont.regular(11.5)).fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(icon == "exclamationmark.triangle" ? DMTheme.warning : DMTheme.textMuted)
    }

    private func add() {
        errorText = nil
        var keys: [String: String] = [:]
        if preset == .local {
            for key in localKeys where !key.name.isEmpty || !key.value.isEmpty {
                guard key.name.range(of: "^[A-Za-z_][A-Za-z0-9_]*$", options: .regularExpression) != nil, !key.value.isEmpty else {
                    errorText = L10n.t("Each key needs a variable name, without spaces, and a value.", "Cada clave necesita un nombre de variable, sin espacios, y un valor.")
                    return
                }
                keys[key.name] = key.value
            }
        } else {
            let value = webKey.trimmingCharacters(in: .whitespacesAndNewlines)
            if preset == .github, value.isEmpty {
                errorText = L10n.t("Paste your GitHub token.", "Pega tu token de GitHub.")
                return
            }
            if !value.isEmpty { keys[MCPServerConfig.webKeyName] = value }
        }
        let config = MCPServerConfig(name: name.trimmingCharacters(in: .whitespacesAndNewlines), kind: preset == .local ? .local : .web,
                                     target: target.trimmingCharacters(in: .whitespacesAndNewlines), limited: limited)
        work = Task {
            do {
                try await mcp.add(config, keys: keys, workspace: workspace)
                dismiss()
            } catch {
                if !Task.isCancelled { errorText = MCPManager.explain(error) }
            }
            work = nil
        }
    }
}

struct ConnectionToolsSheet: View {
    @ObservedObject var mcp: MCPManager
    let serverId: String
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var keyName: String? = nil
    @State private var keyValue = ""

    var body: some View {
        if let server = mcp.servers.first(where: { $0.id == serverId }) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(server.name).font(DMFont.bold(16)).foregroundStyle(DMTheme.textPrimary)
                    Spacer()
                    ForEach(server.secretNames, id: \.self) { name in
                        Button(L10n.t("Change key", "Cambiar clave") + (server.kind == .local ? " \(name)" : "")) { keyValue = ""; keyName = name }.controlSize(.small)
                    }
                }
                Text(server.target).font(DMFont.mono(11)).foregroundStyle(DMTheme.textMuted).textSelection(.enabled).lineLimit(2)
                Text(L10n.t("The service says which tools only read. Correct it here if it is wrong.", "El servicio dice qué herramientas solo consultan. Corrígelo aquí si se equivoca."))
                    .font(DMFont.regular(12)).foregroundStyle(DMTheme.textSecondary)
                TextField(L10n.t("Search tools", "Buscar herramientas"), text: $search).textFieldStyle(.roundedBorder)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(server.tools.filter { search.isEmpty || ($0.name + $0.title + $0.summary).localizedCaseInsensitiveContains(search) }) { tool in
                            row(server, tool)
                            Rectangle().fill(DMTheme.divider).frame(height: 1)
                        }
                    }
                }
                .frame(height: 320)
                HStack { Spacer(); Button(L10n.t("Done", "Listo")) { dismiss() }.keyboardShortcut(.defaultAction) }
            }
            .padding(22)
            .frame(width: 600)
            .background(DMTheme.surface)
            .alert(L10n.t("New key", "Clave nueva"), isPresented: Binding(get: { keyName != nil }, set: { if !$0 { keyName = nil } })) {
                SecureField(L10n.t("Key", "Clave"), text: $keyValue)
                Button(L10n.t("Save", "Guardar")) {
                    if let keyName, !keyValue.isEmpty { _ = mcp.setKey(keyValue, server: serverId, name: keyName) }
                    keyValue = ""
                }
                Button(L10n.t("Cancel", "Cancelar"), role: .cancel) { keyValue = "" }
            }
        }
    }

    private func row(_ server: MCPServerConfig, _ tool: MCPToolInfo) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(tool.title).font(DMFont.medium(12.5)).foregroundStyle(DMTheme.textPrimary)
                Text(tool.summary).font(DMFont.regular(11.5)).foregroundStyle(DMTheme.textMuted).lineLimit(2)
            }
            Spacer(minLength: 8)
            Picker("", selection: Binding(get: { tool.isReadOnly }, set: { value in
                mcp.updateTool(server.id, tool.name) { $0.readOnlyOverride = value; $0.alwaysAllow = false }
            })) {
                Text(L10n.t("Only reads", "Solo consulta")).tag(true)
                Text(L10n.t("Can change things", "Puede cambiar cosas")).tag(false)
            }
            .labelsHidden().frame(width: 150).controlSize(.small)
            Picker("", selection: Binding(get: { tool.alwaysAllow }, set: { value in mcp.updateTool(server.id, tool.name) { $0.alwaysAllow = value } })) {
                Text(L10n.t("By mode", "Según el modo")).tag(false)
                Text(L10n.t("Always allow", "Permitir siempre")).tag(true)
            }
            .labelsHidden().frame(width: 130).controlSize(.small)
            Toggle("", isOn: Binding(get: { tool.enabled }, set: { value in mcp.updateTool(server.id, tool.name) { $0.enabled = value } }))
                .labelsHidden().toggleStyle(.switch).controlSize(.mini).tint(DMTheme.actionBlue)
                .accessibilityLabel(tool.title)
        }
        .padding(.vertical, 9)
    }
}

/// Permission card for a connected tool: who, what, and exactly which data is sent.
struct ConnectedApprovalCard: View {
    let call: MCPCallInfo
    let resolve: (ApprovalDecision) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.shield.fill")
                Text(L10n.t("\(call.serverName) wants to run: \(call.toolTitle)", "\(call.serverName) quiere usar: \(call.toolTitle)")).font(DMFont.demi(12.5))
            }
            .foregroundStyle(DMTheme.accentOrangeLight)
            Text(explanation).font(DMFont.regular(12)).foregroundStyle(DMTheme.textSecondary)
            if !call.argumentsText.isEmpty {
                ScrollView {
                    Text(call.argumentsText)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(DMTheme.textSecondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                }
                .frame(height: min(160, 18 + 14 * CGFloat(call.argumentsText.reduce(1) { $1 == "\n" ? $0 + 1 : $0 } + call.argumentsText.count / 95)))
                .background(DMTheme.canvas, in: RoundedRectangle(cornerRadius: 6))
            }
            HStack(spacing: 8) {
                Button(L10n.allowOnce) { resolve(.allowOnce) }.buttonStyle(.borderedProminent).tint(DMTheme.accentOrange)
                Button(L10n.t("Always allow this action", "Permitir siempre esta acción")) { resolve(.allowAlways) }.buttonStyle(.bordered)
                Button(L10n.deny, role: .destructive) { resolve(.deny) }.buttonStyle(.bordered)
            }
        }
        .padding(12)
        .background(DMTheme.accentOrange.opacity(0.08), in: RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(DMTheme.accentOrange.opacity(0.35)))
    }

    private var explanation: String {
        switch (call.isWeb, call.isReadOnly) {
        case (true, true): return L10n.t("These details leave this Mac. The service says it only reads.", "Estos datos salen de tu Mac. El servicio dice que solo consulta.")
        case (true, false): return L10n.t("This leaves this Mac and other people might see it.", "Esto sale de tu Mac y otras personas podrían verlo.")
        case (false, true): return L10n.t("A program on this Mac will run it. It says it only reads.", "Lo hará un programa de tu Mac. Dice que solo consulta.")
        case (false, false): return L10n.t("A program on this Mac will run it and may change something.", "Lo hará un programa de tu Mac y puede cambiar algo.")
        }
    }
}
