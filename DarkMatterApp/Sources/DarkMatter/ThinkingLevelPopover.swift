import AppKit
import SwiftUI

/// Compact magnetic-detent Thinking Level popover with Force Touch trackpad haptic feedback
/// and live dynamic scaling of reasoning effort, thinking token budget, output cap, and context window.
struct ThinkingLevelPopoverView: View {
    @ObservedObject var store: AgentStore
    @ObservedObject var engine: EngineManager
    let dismiss: () -> Void

    private var level: ReasoningLevel { store.reasoningLevel }

    private var liveContextTokens: Int? {
        if let m = engine.liveModels.first(where: { $0.id == store.selectedModel }) ?? engine.liveModels.first,
           let len = m.maxModelLen, len > 0 {
            return len
        }
        return nil
    }

    private var liveContextLabel: String? {
        guard let live = liveContextTokens else { return nil }
        return "\(max(1, Int((Double(live) / 1024.0).rounded())))K"
    }

    private var needsServerResize: Bool {
        guard engine.isConnected, engine.managedRunning, store.selectedPreset != .m4Fast,
              let live = liveContextTokens else { return false }
        return abs(live - level.serverContextTokens) > 4096
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Header
            HStack(spacing: 8) {
                ZStack {
                    Circle()
                        .fill(accentColor.opacity(0.16))
                        .frame(width: 26, height: 26)
                    Image(systemName: level.symbol)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(accentColor)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(L10n.effortTitle)
                        .font(DMFont.demi(12.5))
                        .foregroundStyle(DMTheme.textPrimary)
                    Text(tierDescription)
                        .font(DMFont.regular(10.5))
                        .foregroundStyle(DMTheme.textMuted)
                }
                Spacer()
                Button(action: {
                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                    store.toggleAutoThinking(!store.autoThinking)
                }) {
                    HStack(spacing: 4) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text("Auto")
                            .font(DMFont.demi(10.5))
                    }
                    .foregroundStyle(store.autoThinking ? .white : DMTheme.textSecondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        store.autoThinking ? AnyShapeStyle(DMTheme.brandGradient) : AnyShapeStyle(DMTheme.overlayTint),
                        in: Capsule()
                    )
                    .overlay(
                        Capsule().strokeBorder(store.autoThinking ? Color.clear : DMTheme.borderStrong, lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
                .help(L10n.t("Automatically scale level up/down per task and cool down after finishing", "Ajusta el nivel automáticamente según la tarea y vuelve a bajar al terminar"))

                Text(L10n.effortLabel(level))
                    .font(DMFont.demi(11.5))
                    .foregroundStyle(accentColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(accentColor.opacity(0.14), in: Capsule())
            }

            // Magnetic haptic snap slider
            MagneticLevelSlider(selection: Binding(
                get: { store.reasoningLevel },
                set: { newLevel in
                    store.setReasoningLevel(newLevel, manual: true)
                }
            ))

            if store.autoThinking && !store.lastAutoReason.isEmpty {
                HStack(spacing: 5) {
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: 9.5))
                        .foregroundStyle(DMTheme.accentBlue)
                    Text(store.lastAutoReason)
                        .font(DMFont.regular(10.5))
                        .foregroundStyle(DMTheme.textSecondary)
                        .lineLimit(1)
                    Spacer()
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4.5)
                .background(DMTheme.accentBlue.opacity(0.09), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }

            // Dynamic parameter readout grid
            LazyVGrid(columns: [
                GridItem(.flexible(), spacing: 8),
                GridItem(.flexible(), spacing: 8)
            ], spacing: 8) {
                specTile(label: L10n.t("Effort", "Esfuerzo"), value: level.apiValue)
                specTile(label: L10n.t("Think budget", "Presupuesto"), value: level.budgetLabel)
                specTile(label: L10n.t("Output max", "Salida máx"), value: level.outputLabel)
                specTile(label: L10n.t("Context", "Contexto"), value: level.serverContextLabel, highlight: needsServerResize)
            }

            // Keep prior thinking & live context sync status
            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    Circle()
                        .fill(level.preserveThinking ? DMTheme.accentOrange : DMTheme.textMuted.opacity(0.5))
                        .frame(width: 5.5, height: 5.5)
                    Text(level.preserveThinking
                         ? L10n.t("Keep thinking: On", "Retener ideas: Sí")
                         : L10n.t("Keep thinking: Compact", "Retener ideas: Compacto"))
                        .font(DMFont.regular(10.5))
                        .foregroundStyle(DMTheme.textSecondary)
                }
                Spacer()
                if needsServerResize, let liveLbl = liveContextLabel {
                    Button(action: {
                        store.applyContextTierForCurrentLevel()
                        dismiss()
                    }) {
                        Text("\(liveLbl) → \(level.serverContextLabel)")
                            .font(DMFont.demi(10.5))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(DMTheme.accentOrange, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(L10n.t("Restart Splash with \(level.serverContextLabel) context window", "Reiniciar Splash con ventana de \(level.serverContextLabel)"))
                } else if let liveLbl = liveContextLabel {
                    Text(L10n.t("Live \(liveLbl)", "Activo \(liveLbl)"))
                        .font(DMFont.mono(10))
                        .foregroundStyle(DMTheme.textMuted)
                } else {
                    Text(L10n.t("Auto-scales on start", "Auto-escala al iniciar"))
                        .font(DMFont.regular(10))
                        .foregroundStyle(DMTheme.textMuted)
                }
            }
        }
        .padding(14)
        .frame(width: 304)
        .background(DMTheme.canvas)
    }

    private var accentColor: Color {
        switch level {
        case .off:     return DMTheme.accentBlue
        case .minimal: return DMTheme.success
        case .low:     return DMTheme.accentOrangeLight
        case .medium:  return DMTheme.accentOrange
        case .high:    return DMTheme.accentOrange
        case .xhigh:   return DMTheme.accentBlue
        }
    }

    private var tierDescription: String {
        switch level {
        case .off:     return L10n.t("Instant reply · no thinking", "Instantáneo · sin razonamiento")
        case .minimal: return L10n.t("Quick sanity check · fastest", "Revisión rápida · máxima fluidez")
        case .low:     return L10n.t("Balanced chat & daily tasks", "Equilibrado para chat diario")
        case .medium:  return L10n.t("Multi-step tools & coding", "Código y herramientas multi-paso")
        case .high:    return L10n.t("Deep debugging & architecture", "Depuración y arquitectura")
        case .xhigh:   return L10n.t("Full depth · 96K + auto-compact", "Profundidad máxima · 96K")
        }
    }

    private func specTile(label: String, value: String, highlight: Bool = false) -> some View {
        HStack {
            Text(label)
                .font(DMFont.regular(10.5))
                .foregroundStyle(DMTheme.textMuted)
            Spacer()
            Text(value)
                .font(DMFont.mono(11, weight: .semibold))
                .foregroundStyle(highlight ? DMTheme.accentOrange : DMTheme.textPrimary)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(DMTheme.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(highlight ? DMTheme.accentOrange.opacity(0.45) : DMTheme.border)
        )
    }
}

/// Custom magnetic snap slider with 6 discrete detents and Force Touch trackpad haptics.
private struct MagneticLevelSlider: View {
    @Binding var selection: ReasoningLevel
    @State private var isDragging: Bool = false
    @State private var visualFraction: CGFloat? = nil
    @State private var lastDetent: Int = -1

    private let levels = ReasoningLevel.allCases
    private let thumbSize: CGFloat = 18
    private let trackHeight: CGFloat = 6

    private var activeFraction: CGFloat {
        if let f = visualFraction { return f }
        guard levels.count > 1 else { return 0 }
        return CGFloat(selection.stepIndex) / CGFloat(levels.count - 1)
    }

    var body: some View {
        VStack(spacing: 7) {
            GeometryReader { geo in
                let usable = max(1, geo.size.width - thumbSize)
                let thumbX = thumbSize * 0.5 + activeFraction * usable

                ZStack(alignment: .leading) {
                    // Base rail
                    Capsule()
                        .fill(DMTheme.elevated)
                        .frame(height: trackHeight)
                        .padding(.horizontal, thumbSize * 0.5)

                    // Gradient fill up to thumb
                    Capsule()
                        .fill(LinearGradient(
                            colors: [DMTheme.accentBlue, DMTheme.accentOrangeLight, DMTheme.accentOrange],
                            startPoint: .leading,
                            endPoint: .trailing
                        ))
                        .frame(width: max(0, thumbX - thumbSize * 0.5), height: trackHeight)
                        .padding(.leading, thumbSize * 0.5)

                    // Magnetic detent dots
                    ForEach(Array(levels.enumerated()), id: \.element.id) { idx, lvl in
                        let frac = CGFloat(idx) / CGFloat(max(1, levels.count - 1))
                        let x = thumbSize * 0.5 + frac * usable
                        let passed = idx <= selection.stepIndex
                        Circle()
                            .fill(passed ? Color.white.opacity(0.92) : DMTheme.textMuted.opacity(0.45))
                            .frame(width: idx == selection.stepIndex ? 0 : 5, height: idx == selection.stepIndex ? 0 : 5)
                            .position(x: x, y: geo.size.height * 0.5)
                            .accessibilityHidden(true)
                    }

                    // Magnetic thumb
                    ZStack {
                        Circle()
                            .fill(DMTheme.accentOrange.opacity(isDragging ? 0.25 : 0.14))
                            .frame(width: isDragging ? thumbSize + 12 : thumbSize + 6, height: isDragging ? thumbSize + 12 : thumbSize + 6)
                        Circle()
                            .fill(DMTheme.brandGradient)
                            .frame(width: thumbSize, height: thumbSize)
                            .shadow(color: .black.opacity(0.28), radius: 3, y: 1)
                        Circle()
                            .fill(Color.white.opacity(0.9))
                            .frame(width: 6, height: 6)
                    }
                    .position(x: thumbX, y: geo.size.height * 0.5)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            if !isDragging {
                                isDragging = true
                                lastDetent = selection.stepIndex
                            }
                            let raw = (value.location.x - thumbSize * 0.5) / usable
                            let clamped = max(0, min(1, raw))
                            let stepFloat = clamped * CGFloat(levels.count - 1)
                            let nearestIdx = Int(stepFloat.rounded())
                            let detentFrac = CGFloat(nearestIdx) / CGFloat(max(1, levels.count - 1))

                            // Magnetic pull toward nearest detent when close
                            let delta = stepFloat - CGFloat(nearestIdx)
                            let magnetized: CGFloat
                            if abs(delta) < 0.28 {
                                magnetized = detentFrac
                            } else {
                                magnetized = detentFrac + (delta * 0.35) / CGFloat(max(1, levels.count - 1))
                            }
                            withAnimation(.interactiveSpring(response: 0.14, dampingFraction: 0.78)) {
                                visualFraction = max(0, min(1, magnetized))
                            }

                            if nearestIdx != lastDetent {
                                lastDetent = nearestIdx
                                let newLvl = ReasoningLevel.fromStepIndex(nearestIdx)
                                selection = newLvl
                                triggerHaptic(for: nearestIdx)
                            }
                        }
                        .onEnded { _ in
                            let snapped = ReasoningLevel.fromStepIndex(selection.stepIndex)
                            withAnimation(.spring(response: 0.22, dampingFraction: 0.72)) {
                                visualFraction = nil
                                isDragging = false
                                selection = snapped
                            }
                        }
                )
            }
            .frame(height: 28)

            // Tappable detent labels
            HStack(spacing: 0) {
                ForEach(Array(levels.enumerated()), id: \.element.id) { idx, lvl in
                    let isActive = lvl == selection
                    Button(action: {
                        guard lvl != selection else { return }
                        withAnimation(.spring(response: 0.22, dampingFraction: 0.72)) {
                            selection = lvl
                            visualFraction = nil
                        }
                        lastDetent = idx
                        triggerHaptic(for: idx)
                    }) {
                        Text(L10n.effortLabel(lvl))
                            .font(isActive ? DMFont.demi(10) : DMFont.regular(9.5))
                            .foregroundStyle(isActive ? DMTheme.textPrimary : DMTheme.textMuted)
                            .frame(maxWidth: .infinity)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func triggerHaptic(for idx: Int) {
        let isEndpoint = (idx == 0 || idx == levels.count - 1)
        let pattern: NSHapticFeedbackManager.FeedbackPattern = isEndpoint ? .levelChange : .alignment
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
    }
}
