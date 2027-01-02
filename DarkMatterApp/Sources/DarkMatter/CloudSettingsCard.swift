import SwiftUI

struct CloudSettingsCard: View {
    @ObservedObject var consent: CloudConsent
    @AppStorage(ChatProviderMode.defaultsKey) private var modeRaw = ChatProviderMode.local.rawValue
    @AppStorage(CloudProvider.plannerKey) private var plannerRaw = CloudProvider.gemini.rawValue
    @AppStorage(ClaudeCloudClient.modelKey) private var claudeModel = ClaudeCloudClient.availableModels[0].id
    @State private var geminiModel = GeminiCloudClient.selectedModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L10n.t("Cloud and hybrid mode", "Nube y modo híbrido"))
                .font(DMFont.demi(15))
                .foregroundStyle(DMTheme.textPrimary)

            VStack(spacing: 0) {
                pickerRow(L10n.t("Chat mode", "Modo del chat"), selection: $modeRaw) {
                    ForEach(ChatProviderMode.allCases) { mode in
                        Text(mode.displayName).tag(mode.rawValue)
                    }
                }
                divider
                pickerRow(L10n.t("Hybrid planner", "Planificador híbrido"), selection: $plannerRaw) {
                    ForEach(CloudProvider.allCases) { Text($0.name).tag($0.rawValue) }
                }
                divider
                pickerRow(L10n.t("Gemini model", "Modelo de Gemini"), selection: $geminiModel) {
                    ForEach(GeminiCloudClient.availableModels, id: \.self) { Text($0).tag($0) }
                    if !GeminiCloudClient.availableModels.contains(geminiModel) {
                        Text(geminiModel).tag(geminiModel)
                    }
                }
                .onChange(of: geminiModel) { _, value in GeminiCloudClient.selectedModel = value }
                divider
                CloudKeyRow(
                    provider: "Gemini",
                    savedText: L10n.t("✓ Saved in Keychain", "✓ Guardada en el Llavero"),
                    hasKey: { GeminiCloudClient.hasAPIKey },
                    save: { GeminiCloudClient.saveAPIKey($0) },
                    remove: { GeminiCloudClient.deleteAPIKey() }
                )
                divider
                pickerRow(L10n.t("Claude model", "Modelo de Claude"), selection: $claudeModel) {
                    ForEach(ClaudeCloudClient.availableModels) { Text($0.name).tag($0.id) }
                }
                divider
                CloudKeyRow(
                    provider: "Claude",
                    savedText: L10n.t("✓ Saved in Keychain", "✓ Guardada en el Llavero"),
                    hasKey: { SecureKeyStore.claude.hasKey },
                    save: { SecureKeyStore.claude.save($0) },
                    remove: { SecureKeyStore.claude.delete() }
                )
                divider
                permissionRow
            }
            .card(RoundedRectangle(cornerRadius: 12, style: .continuous), border: DMTheme.border.opacity(0.55))
        }
    }

    /// What was allowed in the notice shown before the first message, and how to take it back.
    private var permissionRow: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.t("Permission to send", "Permiso para enviar"))
                    .font(DMFont.medium(13.5))
                    .foregroundStyle(DMTheme.textPrimary)
                Text(consent.allowed.isEmpty
                     ? L10n.t("DarkMatter asks before the first message to each service.", "DarkMatter pregunta antes del primer mensaje a cada servicio.")
                     : L10n.t("Allowed: \(consent.allowedText)", "Permitido: \(consent.allowedText)"))
                    .font(DMFont.regular(12.5))
                    .foregroundStyle(DMTheme.textSecondary)
            }
            Spacer()
            if !consent.allowed.isEmpty {
                Button(L10n.t("Withdraw", "Retirar")) { consent.withdraw() }
                    .help(L10n.t("DarkMatter asks again before sending anything", "DarkMatter vuelve a preguntar antes de enviar algo"))
            }
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 62)
    }

    private var divider: some View {
        Rectangle().fill(DMTheme.border.opacity(0.5)).frame(height: 1)
    }

    private func pickerRow<Options: View>(
        _ title: String, selection: Binding<String>, @ViewBuilder options: () -> Options
    ) -> some View {
        HStack(spacing: 16) {
            Text(title)
                .font(DMFont.medium(13.5))
                .foregroundStyle(DMTheme.textPrimary)
            Spacer()
            Picker("", selection: selection, content: options)
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: 260, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 56)
    }
}

private struct CloudKeyRow: View {
    let provider: String
    let savedText: String
    let hasKey: () -> Bool
    let save: (String) -> Bool
    let remove: () -> Bool

    @State private var draft = ""
    @State private var saved = false
    @State private var failed = false
    @State private var confirmRemove = false

    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.t("\(provider) API key", "API key de \(provider)"))
                    .font(DMFont.medium(13.5))
                    .foregroundStyle(DMTheme.textPrimary)
                if failed {
                    Text(L10n.t("Could not update the key", "No se pudo actualizar la clave"))
                        .font(DMFont.regular(12.5))
                        .foregroundStyle(DMTheme.danger)
                } else if saved {
                    Text(savedText)
                        .font(DMFont.regular(12.5))
                        .foregroundStyle(DMTheme.success)
                }
            }
            Spacer()
            HStack(spacing: 8) {
                SecureField(saved ? L10n.t("Paste a new key to replace it", "Pega una clave nueva para reemplazarla") : L10n.t("Paste your \(provider) API key", "Pega tu API key de \(provider)"), text: $draft)
                    .textFieldStyle(.plain)
                    .font(DMFont.regular(13))
                    .foregroundStyle(DMTheme.textPrimary)
                    .padding(.horizontal, 10)
                    .frame(width: 260, height: 32)
                    .well(RoundedRectangle(cornerRadius: 8, style: .continuous), fill: Color(nsColor: .textBackgroundColor), border: DMTheme.border.opacity(0.55))
                button(L10n.t("Save", "Guardar"), color: DMTheme.textPrimary) {
                    failed = !save(draft)
                    if !failed { draft = "" }
                    saved = hasKey()
                }
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if saved {
                    button(L10n.t("Remove", "Quitar"), color: DMTheme.danger) { confirmRemove = true }
                        .confirmationDialog(L10n.t("Remove \(provider) API key?", "¿Quitar la API key de \(provider)?"), isPresented: $confirmRemove, titleVisibility: .visible) {
                            Button(L10n.t("Remove key", "Quitar clave"), role: .destructive) {
                                _ = remove()
                                saved = hasKey()
                                failed = saved
                                draft = ""
                            }
                            Button(L10n.t("Cancel", "Cancelar"), role: .cancel) {}
                        } message: {
                            Text(L10n.t("This will delete your saved \(provider) API key from this Mac.", "Se borrará de esta Mac tu API key de \(provider)."))
                        }
                }
            }
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 62)
        .onAppear { saved = hasKey() }
    }

    @ViewBuilder private func button(_ title: String, color: Color, action: @escaping () -> Void) -> some View {
        if Relief.isOn {
            Button(title, role: color == DMTheme.danger ? .destructive : nil, action: action).buttonStyle(ReliefButtonStyle()).fixedSize()
        } else {
            classicButton(title, color: color, action: action)
        }
    }

    private func classicButton(_ title: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.plain)
            .font(DMFont.demi(12.5))
            .foregroundStyle(color)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}
