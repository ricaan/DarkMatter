import SwiftUI

struct CloudSettingsCard: View {
    @AppStorage(ChatProviderMode.defaultsKey) private var modeRaw = ChatProviderMode.local.rawValue
    @AppStorage(CloudProvider.plannerKey) private var plannerRaw = CloudProvider.gemini.rawValue
    @AppStorage(ClaudeCloudClient.modelKey) private var claudeModel = ClaudeCloudClient.availableModels[0].id
    @State private var geminiModel = GeminiCloudClient.selectedModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Cloud and hybrid mode")
                .font(DMFont.demi(15))
                .foregroundStyle(DMTheme.textPrimary)

            VStack(spacing: 0) {
                pickerRow("Chat mode", selection: $modeRaw) {
                    ForEach(ChatProviderMode.allCases) { mode in
                        Text(mode == .hybrid ? "Hybrid" : mode.displayName).tag(mode.rawValue)
                    }
                }
                divider
                pickerRow("Hybrid planner", selection: $plannerRaw) {
                    ForEach(CloudProvider.allCases) { Text($0.name).tag($0.rawValue) }
                }
                divider
                pickerRow("Gemini model", selection: $geminiModel) {
                    ForEach(GeminiCloudClient.availableModels, id: \.self) { Text($0).tag($0) }
                    if !GeminiCloudClient.availableModels.contains(geminiModel) {
                        Text(geminiModel).tag(geminiModel)
                    }
                }
                .onChange(of: geminiModel) { _, value in GeminiCloudClient.selectedModel = value }
                divider
                CloudKeyRow(
                    provider: "Gemini",
                    savedText: "✓ Saved on this Mac",
                    hasKey: { GeminiCloudClient.hasAPIKey },
                    save: { GeminiCloudClient.saveAPIKey($0) },
                    remove: { GeminiCloudClient.deleteAPIKey() }
                )
                divider
                pickerRow("Claude model", selection: $claudeModel) {
                    ForEach(ClaudeCloudClient.availableModels) { Text($0.name).tag($0.id) }
                }
                divider
                CloudKeyRow(
                    provider: "Claude",
                    savedText: "✓ Saved in Keychain",
                    hasKey: { SecureKeyStore.claude.hasKey },
                    save: { SecureKeyStore.claude.save($0) },
                    remove: { SecureKeyStore.claude.delete() }
                )
            }
            .background(DMTheme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(DMTheme.border.opacity(0.55), lineWidth: 1)
            )
        }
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
                Text("\(provider) API key")
                    .font(DMFont.medium(13.5))
                    .foregroundStyle(DMTheme.textPrimary)
                if failed {
                    Text("Could not update the key")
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
                SecureField(saved ? "Paste a new key to replace it" : "Paste your \(provider) API key", text: $draft)
                    .textFieldStyle(.plain)
                    .font(DMFont.regular(13))
                    .foregroundStyle(DMTheme.textPrimary)
                    .padding(.horizontal, 10)
                    .frame(width: 260, height: 32)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(DMTheme.border.opacity(0.55), lineWidth: 1)
                    )
                button("Save", color: DMTheme.textPrimary) {
                    failed = !save(draft)
                    if !failed { draft = "" }
                    saved = hasKey()
                }
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if saved {
                    button("Remove", color: DMTheme.danger) { confirmRemove = true }
                        .confirmationDialog("Remove \(provider) API key?", isPresented: $confirmRemove, titleVisibility: .visible) {
                            Button("Remove key", role: .destructive) {
                                _ = remove()
                                saved = hasKey()
                                failed = saved
                                draft = ""
                            }
                            Button("Cancel", role: .cancel) {}
                        } message: {
                            Text("This will delete your saved \(provider) API key from this Mac.")
                        }
                }
            }
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 62)
        .onAppear { saved = hasKey() }
    }

    private func button(_ title: String, color: Color, action: @escaping () -> Void) -> some View {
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
