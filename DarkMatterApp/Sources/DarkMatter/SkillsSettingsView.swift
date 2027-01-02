import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Skills that match what the user types after "/".
struct SkillSuggestions: View {
    @ObservedObject var skills: SkillManager
    @Binding var draft: String

    static func matches(_ draft: String, in skills: [DarkMatterSkill]) -> [DarkMatterSkill] {
        guard draft.hasPrefix("/"), !draft.contains(where: \.isWhitespace) else { return [] }
        let typed = draft.dropFirst().lowercased()
        return Array(skills.filter { typed.isEmpty || $0.id.contains(typed) }.prefix(6))
    }

    var body: some View {
        let found = Self.matches(draft, in: skills.enabled)
        if !found.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(found) { skill in
                    Button { draft = "/\(skill.name) " } label: {
                        HStack(spacing: 10) {
                            Text("/\(skill.name)").font(DMFont.medium(12.5)).foregroundStyle(DMTheme.textPrimary).fixedSize()
                            Text(skill.description).font(DMFont.regular(12)).foregroundStyle(DMTheme.textMuted).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 6)
                        .frame(height: 28)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Rectangle().fill(DMTheme.divider).frame(height: 1).padding(.top, 4)
            }
        }
    }
}

struct SkillsSettingsView: View {
    @ObservedObject var skills: SkillManager
    let store: AgentStore
    @State private var problem: String?
    @State private var creating = false
    @State private var name = ""
    @State private var about = ""
    @State private var toDelete: DarkMatterSkill?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                Text(L10n.t("The agent picks a skill when the task fits. You can also write / and its name in the chat.",
                            "El agente elige una skill cuando sirve para la tarea. También puedes escribir / y su nombre en el chat."))
                    .font(DMFont.regular(12.5))
                    .foregroundStyle(DMTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 12)
                Menu {
                    Button(action: pick) { MenuText(L10n.t("Install folder or ZIP…", "Instalar carpeta o ZIP…"), "square.and.arrow.down") }
                    Button { name = ""; about = ""; creating = true } label: { MenuText(L10n.t("Create a skill…", "Crear una skill…"), "plus") }
                    Divider()
                    Button { NSWorkspace.shared.open(SkillManager.localSkillsDir) } label: { MenuText(L10n.t("Open skills folder", "Abrir carpeta de skills"), "folder") }
                    Button { skills.reloadSkills() } label: { MenuText(L10n.t("Reload", "Recargar"), "arrow.clockwise") }
                } label: {
                    Label(L10n.t("Add", "Agregar"), systemImage: "plus")
                }
                .fixedSize()
            }
            .padding(.bottom, 14)
            line
            if !skills.untrusted.isEmpty { projectNotice }
            ForEach(skills.skills) { row($0) }
        }
        .onAppear { skills.reloadSkills() }
        .alert(L10n.t("The skill was not added", "No se agregó la skill"), isPresented: .init(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK") {}
        } message: { Text(problem ?? "") }
        .alert(L10n.t("Delete skill?", "¿Eliminar la skill?"), isPresented: .init(get: { toDelete != nil }, set: { if !$0 { toDelete = nil } }), presenting: toDelete) { skill in
            Button(L10n.t("Move to Trash", "Mover a la papelera"), role: .destructive) { skills.delete(skill) }
            Button(L10n.t("Cancel", "Cancelar"), role: .cancel) {}
        } message: { Text($0.name) }
        .sheet(isPresented: $creating) { form }
    }

    private var line: some View { RowLine() }

    /// Skills of a project stay off until the user accepts them.
    private var projectNotice: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L10n.t("This project has \(skills.untrusted.count) skills", "Este proyecto trae \(skills.untrusted.count) skills"))
                        .font(DMFont.medium(13.5))
                        .foregroundStyle(DMTheme.textPrimary)
                    Text(skills.untrusted.map(\.name).joined(separator: ", ") + ". "
                         + L10n.t("They give orders to the agent: use them only if you trust the project.", "Le dan instrucciones al agente: úsalas solo si confías en el proyecto."))
                        .font(DMFont.regular(12))
                        .foregroundStyle(DMTheme.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                Button(L10n.t("Trust and use", "Confiar y usar")) { skills.trustProject() }.borderedKey()
            }
            .padding(.vertical, 14)
            line
        }
        .settingsItem()
    }

    private func row(_ skill: DarkMatterSkill) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 7) {
                        Text(skill.name).font(DMFont.medium(13.5)).foregroundStyle(DMTheme.textPrimary)
                        Text(skill.source).font(DMFont.regular(11.5)).foregroundStyle(DMTheme.textMuted)
                    }
                    Text(skill.problem ?? skill.description)
                        .font(DMFont.regular(12))
                        .foregroundStyle(skill.problem == nil ? DMTheme.textMuted : DMTheme.warning)
                        .lineLimit(2)
                        .help(skill.description)
                }
                Spacer(minLength: 12)
                if !skill.directoryPath.isEmpty {
                    Menu {
                        Button { NSWorkspace.shared.open(URL(fileURLWithPath: skill.skillFilePath)) } label: { MenuText(L10n.t("Edit SKILL.md", "Editar SKILL.md"), "pencil") }
                        Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: skill.skillFilePath)]) } label: { MenuText(L10n.showInFinder, "folder") }
                        if skill.origin == .darkMatter {
                            Divider()
                            Button(role: .destructive) { toDelete = skill } label: { MenuText(L10n.t("Delete…", "Eliminar…"), "trash") }
                        }
                    } label: {
                        Image(systemName: "ellipsis").frame(width: 24, height: 24).contentShape(Rectangle())
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .accessibilityLabel(L10n.t("Options for \(skill.name)", "Opciones de \(skill.name)"))
                }
                Toggle("", isOn: .init(get: { !skills.disabled.contains(skill.id) }, set: { skills.setEnabled(skill.id, $0) }))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .tint(DMTheme.accent)
                    .accessibilityLabel(skill.name)
            }
            .padding(.vertical, 13)
            line
        }
        .settingsItem()
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.t("New skill", "Nueva skill")).font(DMFont.demi(15))
            TextField(L10n.t("Name, for example weekly-report", "Nombre, por ejemplo informe-semanal"), text: $name)
            TextField(L10n.t("What it does and when to use it", "Qué hace y cuándo usarla"), text: $about, axis: .vertical).lineLimit(2...4)
            HStack {
                Spacer()
                Button(L10n.t("Cancel", "Cancelar"), role: .cancel) { creating = false }.keyboardShortcut(.cancelAction)
                Button(L10n.t("Create and edit", "Crear y editar")) {
                    creating = false
                    attempt { NSWorkspace.shared.open(try skills.create(name: name, description: about)) }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(name.isEmpty || about.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(20)
        .frame(width: 400)
        .sheetSurface(nil)
    }

    private func pick() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.allowedContentTypes = [.zip, .folder] + (UTType(filenameExtension: "skill").map { [$0] } ?? [])
        panel.prompt = L10n.t("Install", "Instalar")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { do { try await skills.installInBackground(from: url) } catch { problem = error.localizedDescription } }
    }

    private func attempt(_ work: () throws -> Void) {
        do { try work() } catch {
            // Shown after the sheet or the panel closes.
            DispatchQueue.main.async { problem = error.localizedDescription }
        }
    }
}
