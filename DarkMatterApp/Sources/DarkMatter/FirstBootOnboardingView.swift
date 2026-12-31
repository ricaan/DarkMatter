import AppKit
import SwiftUI

/// Sleek 2-step first-boot onboarding splash screen summarizing DarkMatter capabilities
/// and letting new users download official Splash models directly inside the app.
struct FirstBootOnboardingView: View {
    @ObservedObject var store: AgentStore
    @ObservedObject var engine: EngineManager
    @ObservedObject var downloads: DownloadManager
    let onFinish: () -> Void

    @State private var step: Int
    @State private var showAllModels: Bool = false
    @State private var catalog: [SplashCatalogEntry] = []
    @State private var shown: Bool
    @AppStorage(L10n.languageKey) private var languageRaw: String = AppLanguage.system.rawValue
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(store: AgentStore, engine: EngineManager, downloads: DownloadManager, step: Int = 0, shown: Bool = false, onFinish: @escaping () -> Void) {
        self.store = store
        self.engine = engine
        self.downloads = downloads
        self.onFinish = onFinish
        _step = State(initialValue: step)
        _shown = State(initialValue: shown)
    }

    private var hostGB: Int { SplashCatalog.hostMemoryGB }

    private var visibleModels: [SplashCatalogEntry] {
        let base = showAllModels
            ? catalog
            : SplashCatalog.bestVariantPerModel(entries: catalog, memoryGB: hostGB)
        return base.isEmpty ? SplashCatalog.fallbackEntries : base
    }

    var body: some View {
        ZStack {
            // Subtle backdrop scrim
            Color.black.opacity(0.32)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                if step == 0 {
                    welcomeStep.transition(.opacity)
                } else {
                    modelsStep.transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .frame(width: 760, height: 544)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .background(
                // The shadow belongs to this still shape: on the whole card it would be blurred again on every frame.
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(DMTheme.canvas)
                    .shadow(color: .black.opacity(0.38), radius: 32, y: 12)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(DMTheme.borderStrong, lineWidth: 1)
            )
        }
        .onAppear {
            if catalog.isEmpty {
                catalog = SplashCatalog.loadEntries()
            }
            shown = true
        }
    }

    // MARK: - Step 1: Welcome & Capabilities Overview

    private var welcomeStep: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Picker("", selection: Binding(
                    get: { AppLanguage(rawValue: languageRaw) ?? .system },
                    set: { languageRaw = $0.rawValue }
                )) {
                    ForEach(AppLanguage.allCases) { Text($0.name).tag($0) }
                }
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
                .accessibilityLabel(L10n.t("Language", "Idioma"))
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)

            DarkMatterLogoBadge(size: 60)
                .shadow(color: DMTheme.accentOrange.opacity(0.35), radius: 18)
                .scaleEffect(shown ? 1 : 0.7)
                .rotationEffect(.degrees(shown ? 0 : -25))
                .opacity(shown ? 1 : 0)
                .animation(entrance(0), value: shown)

            Group {
                Text(L10n.t("Welcome to DarkMatter", "Bienvenido a DarkMatter"))
                    .font(DMFont.bold(26))
                    .foregroundStyle(DMTheme.textPrimary)
                    .padding(.top, 12)

                Text(L10n.t(
                    "An agent that works on your Mac, with the Splash engine included.",
                    "Un agente que trabaja en tu Mac, con el motor Splash incluido."
                ))
                .font(DMFont.regular(13.5))
                .foregroundStyle(DMTheme.textSecondary)
                .padding(.top, 4)
            }
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 8)
            .animation(entrance(1), value: shown)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                ForEach(Array(Self.features.enumerated()), id: \.offset) { i, feature in
                    FeatureCard(feature: feature)
                        .opacity(shown ? 1 : 0)
                        .offset(y: shown ? 0 : 14)
                        .animation(entrance(2 + i), value: shown)
                }
            }
            .padding(.horizontal, 28)
            .padding(.top, 20)

            Spacer(minLength: 16)

            Rectangle().fill(DMTheme.divider).frame(height: 1)

            HStack {
                HStack(spacing: 6) {
                    Circle().fill(DMTheme.accentOrange).frame(width: 6, height: 6)
                    Circle().fill(DMTheme.textMuted.opacity(0.35)).frame(width: 6, height: 6)
                }
                Spacer()
                Button(L10n.t("Skip", "Omitir")) {
                    onFinish()
                }
                .buttonStyle(.motion)
                .font(DMFont.medium(12.5))
                .foregroundStyle(DMTheme.textMuted)
                .padding(.trailing, 10)

                Button(action: {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) { step = 1 }
                }) {
                    HStack(spacing: 6) {
                        Text(L10n.t("Download Models", "Descargar modelos"))
                            .font(DMFont.demi(13))
                        Image(systemName: "arrow.right")
                            .font(.system(size: 11, weight: .bold))
                            .hoverMotion(.nudge(x: 3, y: 0))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 9)
                    .background(DMTheme.brandGradient, in: Capsule())
                }
                .buttonStyle(.motion)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 16)
        }
    }

    // MARK: - Step 2: Official Splash Model Downloader

    private var modelsStep: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.t("Choose your Splash models", "Elige tus modelos de Splash"))
                        .font(DMFont.bold(20))
                        .foregroundStyle(DMTheme.textPrimary)
                    Text(L10n.t(
                        "Detected \(hostGB) GB unified memory · Downloads resume if they are cut off.",
                        "\(hostGB) GB de memoria unificada detectados · Las descargas continúan si se cortan."
                    ))
                    .font(DMFont.regular(12))
                    .foregroundStyle(DMTheme.textMuted)
                }
                Spacer()
                Picker("", selection: $showAllModels) {
                    Text(L10n.t("For \(hostGB) GB", "Para \(hostGB) GB")).tag(false)
                    Text(L10n.t("All", "Todos")).tag(true)
                }
                .pickerStyle(.segmented)
                .frame(width: 170)
            }
            .padding(.horizontal, 28)
            .padding(.top, 24)
            .padding(.bottom, 14)

            if !engine.runtimeAvailable {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(DMTheme.warning)
                    Text(L10n.t(
                        "The Splash engine was not found. Install Splash.app to run or download models.",
                        "No se encontró el motor Splash. Instala Splash.app para usar o descargar modelos."
                    ))
                    .font(DMFont.regular(11.5))
                    .foregroundStyle(DMTheme.textPrimary)
                    Spacer()
                    Button(L10n.t("Get Splash", "Obtener Splash")) {
                        if let u = URL(string: "https://github.com/incoai/splash/releases/latest") {
                            NSWorkspace.shared.open(u)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(DMTheme.accentOrange)
                    .controlSize(.small)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(DMTheme.warning.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .padding(.horizontal, 28)
                .padding(.bottom, 10)
            }

            Rectangle().fill(DMTheme.divider).frame(height: 1)

            ScrollView {
                VStack(spacing: 8) {
                    ForEach(visibleModels) { entry in
                        splashModelRow(entry)
                    }
                }
                .padding(.horizontal, 28)
                .padding(.vertical, 14)
            }

            Rectangle().fill(DMTheme.divider).frame(height: 1)

            HStack {
                Button(action: { withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) { step = 0 } }) {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold))
                            .hoverMotion(.nudge(x: -3, y: 0))
                        Text(L10n.t("Back", "Atrás")).font(DMFont.medium(12.5))
                    }
                    .foregroundStyle(DMTheme.textSecondary)
                }
                .buttonStyle(.motion)

                Spacer()

                HStack(spacing: 6) {
                    Circle().fill(DMTheme.textMuted.opacity(0.35)).frame(width: 6, height: 6)
                    Circle().fill(DMTheme.accentOrange).frame(width: 6, height: 6)
                }

                Spacer()

                Button(action: {
                    engine.refreshSharedModels()
                    onFinish()
                }) {
                    Text(L10n.t("Start with DarkMatter", "Comenzar con DarkMatter"))
                        .font(DMFont.demi(13))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 9)
                        .background(DMTheme.brandGradient, in: Capsule())
                }
                .buttonStyle(.motion)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 16)
        }
    }

    private func splashModelRow(_ entry: SplashCatalogEntry) -> some View {
        let installed = engine.sharedModels.contains { $0.id == entry.modelId && $0.ready }
        let dlItem = downloads.item(for: "splash:\(entry.modelId)")
        let isDownloading = dlItem?.state == .running

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 7) {
                        Text(entry.name)
                            .font(DMFont.demi(13.5))
                            .foregroundStyle(DMTheme.textPrimary)
                        Text("\(entry.minMemoryGB) GB+")
                            .font(DMFont.mono(9.5, weight: .semibold))
                            .foregroundStyle(entry.isRecommendedForThisMac ? DMTheme.accentBlue : DMTheme.textMuted)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(
                                (entry.isRecommendedForThisMac ? DMTheme.accentBlue : DMTheme.textMuted).opacity(0.12),
                                in: Capsule()
                            )
                    }
                    Text("\(entry.localizedAbout) · \(entry.modelId)")
                        .font(DMFont.regular(11))
                        .foregroundStyle(DMTheme.textMuted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 10)

                if installed {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(DMTheme.success)
                        Text(L10n.t("Installed", "Instalado"))
                            .font(DMFont.demi(11.5))
                            .foregroundStyle(DMTheme.success)
                    }
                } else if isDownloading {
                    Button(L10n.t("Cancel", "Cancelar")) {
                        downloads.cancel("splash:\(entry.modelId)")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                } else {
                    Button(L10n.t("Download · \(entry.downloadGB) GB", "Descargar · \(entry.downloadGB) GB")) {
                        downloads.startSplashModelDownload(entry)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(DMTheme.accentBlue)
                    .controlSize(.small)
                    .disabled(!engine.runtimeAvailable || downloads.hasActive)
                }
            }

            if let dlItem, dlItem.state == .running {
                ProgressView(value: max(0.01, min(1.0, dlItem.progress ?? 0.02)))
                    .progressViewStyle(.linear)
                    .tint(DMTheme.accentOrange)
                HStack {
                    Text(dlItem.detailLine)
                        .font(DMFont.mono(10))
                        .foregroundStyle(DMTheme.textSecondary)
                    Spacer()
                    if let p = dlItem.progress {
                        Text("\(Int((p * 100).rounded()))%")
                            .font(DMFont.mono(10, weight: .semibold))
                            .foregroundStyle(DMTheme.accentOrange)
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(DMTheme.surface.opacity(0.62), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(DMTheme.border))
    }

    /// Each piece enters once, one after another. Nothing keeps moving afterwards, so it costs nothing at rest.
    private func entrance(_ order: Int) -> Animation? {
        reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.78).delay(Double(order) * 0.045)
    }

    fileprivate struct Feature {
        let icon: String
        let motion: HoverMotion
        let color: Color
        let title: String
        let body: String
    }

    private static var features: [Feature] {
        [
            Feature(icon: "hammer", motion: .tilt, color: DMTheme.accentOrange,
                    title: L10n.t("Works in your project", "Trabaja en tu proyecto"),
                    body: L10n.t("Reads, writes and runs commands, and creates PDFs and SwiftUI apps.", "Lee, escribe y ejecuta comandos, y crea PDF y apps SwiftUI.")),
            Feature(icon: "forward.end", motion: .nudge(x: 3, y: 0), color: DMTheme.accentBlue,
                    title: L10n.t("Goes on by itself", "Sigue solo"),
                    body: L10n.t("Auto-continue picks up tasks left half done. Turn it on in Settings.", "Autocontinuar retoma tareas a medias. Actívalo en Ajustes.")),
            Feature(icon: "cloud", motion: .nudge(x: 0, y: -3), color: DMTheme.accentOrangeLight,
                    title: L10n.t("Hybrid with Claude or Gemini", "Híbrido con Claude o Gemini"),
                    body: L10n.t("The cloud plans and your Mac does the work. Optional, with your key.", "La nube planea y tu Mac trabaja. Opcional, con tu clave.")),
            Feature(icon: "tablecells", motion: .grow, color: DMTheme.accentBlue,
                    title: L10n.t("Clear results", "Resultados claros"),
                    body: L10n.t("Status tables, options to go on and texts ready to copy.", "Tablas con estados, opciones para seguir y textos para copiar.")),
            Feature(icon: "eye", motion: .grow, color: DMTheme.accentOrange,
                    title: L10n.t("Sees and thinks", "Ve y razona"),
                    body: L10n.t("Understands photos and PDFs, and adjusts how much it thinks.", "Entiende fotos y PDF, y ajusta cuánto piensa.")),
            Feature(icon: "globe", motion: .spin, color: DMTheme.accentBlue,
                    title: L10n.t("Web and classes", "Web y clases"),
                    body: L10n.t("Searches with sources and studies your class materials.", "Busca con fuentes y estudia tus materiales de clase.")),
            Feature(icon: "photo.on.rectangle.angled", motion: .tilt, color: DMTheme.accentOrangeLight,
                    title: L10n.t("Creates images", "Crea imágenes"),
                    body: L10n.t("On your Mac, or with OpenAI or Gemini.", "En tu Mac, o con OpenAI o Gemini.")),
            Feature(icon: "arrow.down.circle", motion: .nudge(x: 0, y: 3), color: DMTheme.accentBlue,
                    title: L10n.t("Downloads that resume", "Descargas que continúan"),
                    body: L10n.t("If the connection drops, they go on from where they were.", "Si se corta la conexión, siguen donde quedaron.")),
            Feature(icon: "lock.shield", motion: .grow, color: DMTheme.success,
                    title: L10n.t("Private", "Privado"),
                    body: L10n.t("In local mode your chats and files stay on this Mac.", "En modo local, tus chats y archivos se quedan en esta Mac."))
        ]
    }
}

private struct FeatureCard: View {
    let feature: FirstBootOnboardingView.Feature
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Image(systemName: feature.icon)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(feature.color)
                    .hoverMotion(feature.motion)
                    .frame(width: 26, height: 26)
                    .background(feature.color.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                Text(feature.title)
                    .font(DMFont.demi(12.5))
                    .foregroundStyle(DMTheme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            Text(feature.body)
                .font(DMFont.regular(11))
                .foregroundStyle(DMTheme.textSecondary)
                .lineLimit(2, reservesSpace: true)
        }
        .padding(11)
        .frame(maxWidth: .infinity, minHeight: 80, maxHeight: .infinity, alignment: .topLeading)
        .background(DMTheme.surface.opacity(0.56), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(HoverBorder())
        .environment(\.isButtonHovered, hovering)
        .onHover { hovering = $0 }
    }
}
