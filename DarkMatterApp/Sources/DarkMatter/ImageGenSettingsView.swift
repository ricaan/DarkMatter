import AppKit
import SwiftUI

/// Dedicated Settings → Image Generation panel for:
/// - Lazy local `mflux` runtime + 1-click quantized 4-bit download directly inside Splash's models folder
/// - Draw Things local loopback API status
/// - Optional Cloud Image APIs (OpenAI / ChatGPT, Google Gemini, Custom OpenAI-compatible) backed by macOS Keychain
/// - Honest note that Anthropic Claude has no native raster image endpoint
struct ImageGenSettingsView: View {
    @ObservedObject var store: AgentStore
    @ObservedObject private var downloads: DownloadManager

    init(store: AgentStore) {
        self.store = store
        self._downloads = ObservedObject(wrappedValue: store.downloads)
    }

    @State private var mfluxInstalled: Bool = false
    @State private var drawThingsLive: Bool = false
    @State private var modelRevision: Int = 0

    @State private var openaiKeyDraft: String = ""
    @State private var geminiKeyDraft: String = ""
    @State private var customKeyDraft: String = ""
    @State private var hfTokenDraft: String = ""
    @State private var confirmInstall = false
    @State private var savedFlags: [String: Bool] = [:]

    var body: some View {
        let _ = modelRevision
        VStack(alignment: .leading, spacing: 0) {
            // Top enable & active provider selector
            row(
                title: L10n.t("On-Demand Image Generation", "Generación de imágenes bajo demanda"),
                description: L10n.t(
                    "0 MB resident while idle. Tool schema is injected ONLY when you ask to draw or generate a photo/image.",
                    "0 MB en reposo. El esquema de la tool solo se carga cuando pides generar o dibujar una foto o imagen."
                )
            ) {
                Toggle(L10n.t("On-Demand Image Generation", "Generación de imágenes bajo demanda"), isOn: $store.enableImageGen)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .tint(DMTheme.actionBlue)
                    .onChange(of: store.enableImageGen) { _, _ in store.saveConfig() }
            }

            row(
                title: L10n.t("Active Provider", "Proveedor activo"),
                description: L10n.t("Choose local Apple Silicon generation or an optional cloud image API.", "Elige generación local en Apple Silicon o una API en la nube opcional.")
            ) {
                Picker("", selection: $store.imageGenConfig.provider) {
                    ForEach(ImageGenProvider.allCases) { p in
                        Text(p.label).tag(p)
                    }
                }
                .labelsHidden()
                .frame(width: 240)
                .onChange(of: store.imageGenConfig.provider) { _, _ in store.saveConfig() }
            }

            // Local mflux & Splash models folder section
            sectionHeading(L10n.t("Local Engine · Splash Models Folder", "Motor local · Carpeta de modelos de Splash"))

            row(
                title: "mflux (4-bit MLX)",
                description: mfluxInstalled
                    ? ImageGenerator.customVenvDir.path
                    : L10n.t("Isolated Python 3.12 runtime — releases Splash RAM automatically before running.", "Entorno aislado Python 3.12 — libera la RAM de Splash automáticamente antes de correr.")
            ) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(mfluxInstalled ? DMTheme.success : DMTheme.textMuted.opacity(0.5))
                        .frame(width: 7, height: 7)
                    Text(mfluxInstalled ? L10n.t("Installed", "Instalado") : L10n.t("Missing", "No instalado"))
                        .font(DMFont.mono(11))
                        .foregroundStyle(mfluxInstalled ? DMTheme.success : DMTheme.textMuted)
                    if !mfluxInstalled {
                        let installing = downloads.isDownloading("mflux-runtime")
                        Button(installing ? L10n.t("Installing…", "Instalando…") : L10n.t("Install", "Instalar")) {
                            confirmInstall = true
                        }
                        .confirmationDialog(L10n.t("Install mflux on this Mac?", "¿Instalar mflux en esta Mac?"), isPresented: $confirmInstall) {
                            Button(L10n.t("Install", "Instalar")) { downloads.startMfluxInstall() }
                            Button(L10n.t("Cancel", "Cancelar"), role: .cancel) {}
                        } message: {
                            Text(L10n.t("DarkMatter downloads mflux, MLX and Python 3.12 from the internet into its own folder. If uv is missing, it is installed with Homebrew.",
                                        "DarkMatter descarga mflux, MLX y Python 3.12 de internet en su propia carpeta. Si falta uv, se instala con Homebrew."))
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(DMTheme.actionBlue)
                        .controlSize(.small)
                        .disabled(installing)
                    } else {
                        Button(L10n.t("Recheck", "Verificar")) { refreshState() }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                }
            }

            ForEach(LocalImageModel.allCases) { model in
                let downloaded = ImageGenerator.isModelDownloaded(model)
                let isSelected = store.imageGenConfig.localModel == model
                let sizeStr = downloaded ? EngineManager.humanBytes(ImageGenerator.modelDiskSize(model)) : ""
                let dlItem = downloads.item(for: "model:\(model.rawValue)")
                let isDownloading = dlItem?.state == .running

                VStack(alignment: .leading, spacing: 6) {
                    row(
                        title: model.displayName,
                        description: downloaded
                            ? "\(model.subtitle) · \(sizeStr)"
                            : model.subtitle,
                        badge: model.badge
                    ) {
                        HStack(spacing: 6) {
                            if isSelected {
                                Label(L10n.t("Default", "Activo"), systemImage: "checkmark")
                                    .font(DMFont.medium(12))
                                    .foregroundStyle(DMTheme.textSecondary)
                                    .padding(.trailing, 2)
                            } else {
                                Button(L10n.t("Use", "Usar")) {
                                    store.imageGenConfig.localModel = model
                                    store.imageGenConfig.provider = .local
                                    store.saveConfig()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }

                            if downloaded {
                                Menu {
                                    Button(action: {
                                        store.imageGenConfig.localModel = model
                                        store.imageGenConfig.provider = .local
                                        store.saveConfig()
                                    }) {
                                        Label(L10n.t("Set as Default", "Usar por defecto"), systemImage: "checkmark.circle")
                                    }
                                    Button(action: {
                                        NSWorkspace.shared.activateFileViewerSelecting([ImageGenerator.localModelDir(for: model)])
                                    }) {
                                        Label(L10n.revealInFinder, systemImage: "folder")
                                    }
                                    Button(action: {
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.setString(model.hfRepo, forType: .string)
                                    }) {
                                        Label(L10n.t("Copy Repo ID", "Copiar ID"), systemImage: "doc.on.doc")
                                    }
                                    Divider()
                                    Button(role: .destructive, action: {
                                        ImageGenerator.deleteModel(model)
                                        modelRevision += 1
                                    }) {
                                        Label(L10n.t("Delete Model", "Eliminar modelo"), systemImage: "trash")
                                    }
                                } label: {
                                    Image(systemName: "ellipsis.circle")
                                        .font(.system(size: 14))
                                        .foregroundStyle(DMTheme.textSecondary)
                                        .frame(width: 24, height: 24)
                                        .contentShape(Rectangle())
                                }
                                .menuStyle(.borderlessButton)
                                .menuIndicator(.hidden)
                                .fixedSize()
                                .help(L10n.t("Model options", "Opciones del modelo"))
                            } else if isDownloading {
                                Button(L10n.t("Cancel", "Cancelar")) {
                                    downloads.cancel("model:\(model.rawValue)")
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            } else {
                                Button(L10n.t("Download · \(model.expectedSizeLabel)", "Descargar · \(model.expectedSizeLabel)")) {
                                    let hfTok = KeychainHelper.load(account: ImageGenerator.keychainHF)
                                    downloads.startModelDownload(model, hfToken: hfTok)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(DMTheme.actionBlue)
                                .controlSize(.small)
                                .disabled(!mfluxInstalled || downloads.hasActive)
                            }
                        }
                    }

                    if let dlItem, dlItem.state == .running {
                        VStack(alignment: .leading, spacing: 4) {
                            if let p = dlItem.progress {
                                ProgressView(value: max(0.02, min(1.0, p)))
                                    .progressViewStyle(.linear)
                                    .tint(DMTheme.actionBlue)
                            } else {
                                ProgressView()
                                    .progressViewStyle(.linear)
                                    .tint(DMTheme.actionBlue)
                            }
                            HStack {
                                Text(dlItem.detailLine)
                                    .font(DMFont.mono(10))
                                    .foregroundStyle(DMTheme.textSecondary)
                                    .lineLimit(1)
                                Spacer()
                                if let p = dlItem.progress {
                                    Text("\(Int((p * 100).rounded()))%")
                                        .font(DMFont.mono(10, weight: .semibold))
                                        .foregroundStyle(DMTheme.textSecondary)
                                }
                            }
                        }
                        .padding(.bottom, 10)
                    }
                }
            }

            row(
                title: L10n.t("Splash Image Models Folder", "Carpeta de modelos de imagen"),
                description: ImageGenerator.splashModelsImageDir.path
            ) {
                Button(L10n.openInFinder) {
                    try? FileManager.default.createDirectory(at: ImageGenerator.splashModelsImageDir, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(ImageGenerator.splashModelsImageDir)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            row(
                title: L10n.t("Default Size & Steps", "Tamaño y pasos por defecto"),
                description: L10n.t("512×512 · 4 steps is fastest on 16GB M4 Macs.", "512×512 · 4 pasos es lo más rápido en M4 de 16GB.")
            ) {
                HStack(spacing: 8) {
                    Picker("", selection: $store.imageGenConfig.defaultSize) {
                        Text("512×512").tag(512)
                        Text("768×768").tag(768)
                        Text("1024×1024").tag(1024)
                    }
                    .labelsHidden()
                    .frame(width: 108)
                    .onChange(of: store.imageGenConfig.defaultSize) { _, _ in store.saveConfig() }

                    Picker("", selection: $store.imageGenConfig.defaultSteps) {
                        Text(L10n.t("2 steps", "2 pasos")).tag(2)
                        Text(L10n.t("4 steps", "4 pasos")).tag(4)
                        Text(L10n.t("6 steps", "6 pasos")).tag(6)
                    }
                    .labelsHidden()
                    .frame(width: 92)
                    .onChange(of: store.imageGenConfig.defaultSteps) { _, _ in store.saveConfig() }
                }
            }

            keychainRow(
                title: L10n.t("Hugging Face Token (optional)", "Token Hugging Face (opcional)"),
                description: L10n.t("Only needed for gated models like FLUX.1-schnell. Stored in macOS Keychain.", "Solo necesario para modelos con licencia como FLUX.1-schnell. Guardado en Keychain."),
                account: ImageGenerator.keychainHF,
                draft: $hfTokenDraft,
                placeholder: "hf_…"
            )

            row(
                title: "Draw Things API (127.0.0.1:7860)",
                description: drawThingsLive
                    ? L10n.t("Detected live local API server on port 7860.", "API local activa detectada en el puerto 7860.")
                    : L10n.t("Optional GUI fallback. Open Draw Things and enable Local API Server.", "Respaldo gráfico opcional. Abre Draw Things y activa Local API Server.")
            ) {
                Button(L10n.t("Check", "Comprobar")) {
                    Task {
                        let live = await ImageGenerator.isLocalHTTPListening(port: 7860)
                        await MainActor.run { drawThingsLive = live }
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            // Cloud APIs (optional, stored securely in macOS Keychain)
            sectionHeading(L10n.t("Cloud Image APIs (Optional · macOS Keychain)", "APIs en la nube (Opcional · macOS Keychain)"))

            keychainRow(
                title: "OpenAI / ChatGPT",
                description: L10n.t("Uses /v1/images/generations (gpt-image-1). Key never written to config.json.", "Usa /v1/images/generations (gpt-image-1). La clave nunca se guarda en texto plano."),
                account: ImageGenerator.keychainOpenAI,
                draft: $openaiKeyDraft,
                placeholder: "sk-…"
            )

            row(
                title: L10n.t("OpenAI Image Model", "Modelo de imagen OpenAI"),
                description: L10n.t("Default: gpt-image-1", "Por defecto: gpt-image-1")
            ) {
                TextField("gpt-image-1", text: $store.imageGenConfig.openaiModel)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 210)
                    .onChange(of: store.imageGenConfig.openaiModel) { _, _ in store.saveConfig() }
            }

            keychainRow(
                title: "Google Gemini",
                description: L10n.t("Uses Gemini generateContent with IMAGE modality (gemini-2.5-flash-image).", "Usa Gemini generateContent con salida IMAGE (gemini-2.5-flash-image)."),
                account: ImageGenerator.keychainGemini,
                draft: $geminiKeyDraft,
                placeholder: "AIza…"
            )

            row(
                title: L10n.t("Gemini Image Model", "Modelo de imagen Gemini"),
                description: L10n.t("Default: gemini-2.5-flash-image", "Por defecto: gemini-2.5-flash-image")
            ) {
                TextField("gemini-2.5-flash-image", text: $store.imageGenConfig.geminiModel)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 210)
                    .onChange(of: store.imageGenConfig.geminiModel) { _, _ in store.saveConfig() }
            }

            keychainRow(
                title: L10n.t("Custom OpenAI-Compatible API", "API compatible con OpenAI"),
                description: L10n.t("Works with Together, xAI, OpenRouter proxies, or self-hosted gateways.", "Compatible con Together, xAI, proxies u otros servidores."),
                account: ImageGenerator.keychainCustom,
                draft: $customKeyDraft,
                placeholder: "API key"
            )

            row(
                title: L10n.t("Custom Base URL & Model", "URL base y modelo"),
                description: L10n.t("Appends /images/generations automatically.", "Agrega /images/generations automáticamente.")
            ) {
                HStack(spacing: 6) {
                    TextField("https://api.example.com/v1", text: $store.imageGenConfig.customBaseURL)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 195)
                        .onChange(of: store.imageGenConfig.customBaseURL) { _, _ in store.saveConfig() }
                    TextField("model", text: $store.imageGenConfig.customModel)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 110)
                        .onChange(of: store.imageGenConfig.customModel) { _, _ in store.saveConfig() }
                }
            }

            row(
                title: "Anthropic Claude",
                description: L10n.t(
                    "Note: Claude does not provide a native raster image generation API. Use SVG/HTML natively or pair with Local mflux, OpenAI, or Gemini above.",
                    "Nota: Claude no ofrece una API nativa para generar fotos/PNG. Usa SVG/HTML nativamente o combínalo con mflux local, OpenAI o Gemini."
                )
            ) {
                Text(L10n.t("SVG / Code only", "Solo SVG / Código"))
                    .font(DMFont.mono(10.5))
                    .foregroundStyle(DMTheme.textMuted)
            }
        }
        .onAppear {
            downloads.onStateChange = {
                refreshState()
                store.engine.refreshSharedModels()
            }
            refreshState()
        }
    }

    private func refreshState() {
        mfluxInstalled = ImageGenerator.findMfluxBinary(named: "mflux-generate-flux2") != nil
        savedFlags = [
            ImageGenerator.keychainOpenAI: KeychainHelper.hasKey(account: ImageGenerator.keychainOpenAI),
            ImageGenerator.keychainGemini: KeychainHelper.hasKey(account: ImageGenerator.keychainGemini),
            ImageGenerator.keychainCustom: KeychainHelper.hasKey(account: ImageGenerator.keychainCustom),
            ImageGenerator.keychainHF: KeychainHelper.hasKey(account: ImageGenerator.keychainHF)
        ]
        modelRevision += 1
    }

    private func sectionHeading(_ title: String) -> some View {
        Text(title)
            .font(DMFont.demi(12))
            .foregroundStyle(DMTheme.textMuted)
            .padding(.top, 24)
            .padding(.bottom, 6)
    }

    private func row<Accessory: View>(
        title: String,
        description: String,
        badge: String? = nil,
        @ViewBuilder accessory: () -> Accessory
    ) -> some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(DMFont.medium(13.5))
                        .foregroundStyle(DMTheme.textPrimary)
                    if let badge { TagPill(text: badge) }
                }
                Text(description)
                    .font(DMFont.regular(11.5))
                    .foregroundStyle(DMTheme.textMuted)
            }
            Spacer(minLength: 16)
            accessory()
        }
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) {
            Rectangle().fill(DMTheme.divider).frame(height: 1)
        }
    }

    private func keychainRow(
        title: String,
        description: String,
        account: String,
        draft: Binding<String>,
        placeholder: String
    ) -> some View {
        let isSaved = savedFlags[account] == true
        return row(title: title, description: description, badge: isSaved ? L10n.t("Saved", "Guardada") : nil) {
            HStack(spacing: 6) {
                SecureField(isSaved ? "••••••••••••" : placeholder, text: draft)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 155)
                Button(L10n.t("Save", "Guardar")) {
                    if KeychainHelper.save(account: account, value: draft.wrappedValue) {
                        draft.wrappedValue = ""
                        savedFlags[account] = true
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(DMTheme.actionBlue)
                .controlSize(.small)
                .disabled(draft.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                if isSaved {
                    Button(role: .destructive, action: {
                        KeychainHelper.delete(account: account)
                        savedFlags[account] = false
                    }) {
                        Image(systemName: "trash")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
    }
}
