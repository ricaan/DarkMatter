import AppKit
import SwiftUI

/// Sleek 2-step first-boot onboarding splash screen summarizing DarkMatter capabilities
/// and letting new users download official Splash models directly inside the app.
struct FirstBootOnboardingView: View {
    @ObservedObject var store: AgentStore
    @ObservedObject var engine: EngineManager
    @ObservedObject var downloads: DownloadManager
    let onFinish: () -> Void

    @State private var step: Int = 0
    @State private var showAllModels: Bool = false
    @State private var catalog: [SplashCatalogEntry] = []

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
                    welcomeStep
                } else {
                    modelsStep
                }
            }
            .frame(width: 720, height: 520)
            .background(
                FrostedBackground(
                    material: .hudWindow,
                    blendingMode: .withinWindow,
                    tintColor: DMTheme.canvas.opacity(0.76)
                )
                .allowsHitTesting(false)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(DMTheme.borderStrong, lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.38), radius: 32, y: 12)
        }
        .onAppear {
            if catalog.isEmpty {
                catalog = SplashCatalog.loadEntries()
            }
        }
    }

    // MARK: - Step 1: Welcome & Capabilities Overview

    private var welcomeStep: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 24)

            DarkMatterLogoBadge(size: 62)
                .shadow(color: DMTheme.accentOrange.opacity(0.35), radius: 22)

            Text(L10n.t("Welcome to DarkMatter", "Bienvenido a DarkMatter"))
                .font(DMFont.bold(26))
                .foregroundStyle(DMTheme.textPrimary)
                .padding(.top, 14)

            Text(L10n.t(
                "Your native, private agentic workspace on Apple Silicon — powered by Splash.",
                "Tu espacio agéntico nativo y privado en Apple Silicon, impulsado por Splash."
            ))
            .font(DMFont.regular(13.5))
            .foregroundStyle(DMTheme.textSecondary)
            .multilineTextAlignment(.center)
            .padding(.top, 4)

            LazyVGrid(columns: [
                GridItem(.flexible(), spacing: 12),
                GridItem(.flexible(), spacing: 12),
                GridItem(.flexible(), spacing: 12)
            ], spacing: 12) {
                featureCard(icon: "eye", color: DMTheme.accentBlue, title: L10n.t("Smart Vision", "Visión inteligente"), body: L10n.t("Reads images, photos & PDFs directly with zero cloud tokens.", "Lee fotos, capturas y PDFs directamente en tu Mac."))
                featureCard(icon: "brain", color: DMTheme.accentOrange, title: L10n.t("Auto-Thinking", "Thinking automático"), body: L10n.t("6 magnetic haptic tiers that scale up & cool down automatically.", "6 niveles con slider magnético háptico y cooldown."))
                featureCard(icon: "hammer", color: DMTheme.accentOrangeLight, title: L10n.t("Files, PDFs & SwiftUI", "PDFs y SwiftUI"), body: L10n.t("Builds Xcode/SwiftUI apps, reports, and styled PDFs in 1 call.", "Crea proyectos Xcode/SwiftUI y PDFs en una sola llamada."))
                featureCard(icon: "globe", color: DMTheme.accentBlue, title: L10n.t("Web & Classes", "Web y Clases"), body: L10n.t("Live web search with citations plus nested class folders.", "Búsqueda web con fuentes y carpetas de clases."))
                featureCard(icon: "photo.on.rectangle.angled", color: DMTheme.accentOrange, title: L10n.t("Image Generation", "Generar imágenes"), body: L10n.t("On-demand local 4-bit MLX (0 MB idle) or OpenAI/Gemini APIs.", "4-bit MLX local (0 MB en reposo) o APIs OpenAI/Gemini."))
                featureCard(icon: "lock.shield", color: DMTheme.success, title: L10n.t("Private & Clean", "Privado y limpio"), body: L10n.t("Shares Splash's model folder and closes every task on quit.", "Comparte modelos con Splash y cierra todo al salir."))
            }
            .padding(.horizontal, 36)
            .padding(.top, 24)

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
                .buttonStyle(.plain)
                .font(DMFont.medium(12.5))
                .foregroundStyle(DMTheme.textMuted)
                .padding(.trailing, 10)

                Button(action: {
                    withAnimation(.easeInOut(duration: 0.2)) { step = 1 }
                }) {
                    HStack(spacing: 6) {
                        Text(L10n.t("Download Models", "Descargar modelos"))
                            .font(DMFont.demi(13))
                        Image(systemName: "arrow.right")
                            .font(.system(size: 11, weight: .bold))
                    }
                    .foregroundStyle(.black.opacity(0.9))
                    .padding(.horizontal, 18)
                    .padding(.vertical, 9)
                    .background(DMTheme.brandGradient, in: Capsule())
                }
                .buttonStyle(.plain)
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
                        "Detected \(hostGB) GB unified memory · Stored in Splash's shared folder.",
                        "\(hostGB) GB de memoria unificada detectados · Se guardan en la carpeta de Splash."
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
                        "Splash.app is not installed in /Applications yet. Install it first to run or download models.",
                        "Splash.app aún no está en /Applications. Instálalo primero para descargar o correr modelos."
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
                Button(action: { withAnimation(.easeInOut(duration: 0.2)) { step = 0 } }) {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold))
                        Text(L10n.t("Back", "Atrás")).font(DMFont.medium(12.5))
                    }
                    .foregroundStyle(DMTheme.textSecondary)
                }
                .buttonStyle(.plain)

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
                        .foregroundStyle(.black.opacity(0.9))
                        .padding(.horizontal, 18)
                        .padding(.vertical, 9)
                        .background(DMTheme.brandGradient, in: Capsule())
                }
                .buttonStyle(.plain)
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
                    Text("\(entry.about) · \(entry.modelId)")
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

    private func featureCard(icon: String, color: Color, title: String, body: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(color.opacity(0.14))
                    .frame(width: 28, height: 28)
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(color)
            }
            Text(title)
                .font(DMFont.demi(12.5))
                .foregroundStyle(DMTheme.textPrimary)
            Text(body)
                .font(DMFont.regular(11))
                .foregroundStyle(DMTheme.textSecondary)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DMTheme.surface.opacity(0.56), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(DMTheme.border))
    }
}
