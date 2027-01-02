import AppKit
import SwiftUI

/// Popover de Thinking effort rediseñado con valores reales del motor.
struct ThinkingLevelPopoverView: View {
    @ObservedObject var store: AgentStore
    @ObservedObject var engine: EngineManager
    let dismiss: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
              // Compared with what was asked: the engine may serve less if the memory does not hold it.
              let asked = ContextBudget.parseLabel(engine.activeManagedContext) else { return false }
        return abs(asked - store.contextTokens(level)) > 4096
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Encabezado
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(DMTheme.thinkingOrangeBg)
                        .frame(width: 46, height: 46)
                    Image(systemName: "brain")
                        .font(.system(size: 24, weight: .regular))
                        .foregroundStyle(DMTheme.thinkingOrange)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.effortTitle)
                        .font(DMFont.bold(18))
                        .foregroundStyle(DMTheme.textPrimary)
                    Text(tierDescription)
                        .font(DMFont.regular(13))
                        .foregroundStyle(DMTheme.textMuted)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                // Botón Auto (sólido naranja cuando está activo, sin destello ni degradado)
                Button(action: {
                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
                        store.toggleAutoThinking(!store.autoThinking)
                    }
                }) {
                    HStack(spacing: 7) {
                        if Relief.isOn { Lamp(color: store.autoThinking ? Lamp.busy : nil) }
                        Text("Auto")
                            .font(DMFont.demi(13))
                            .foregroundStyle(Relief.isOn ? DMTheme.textPrimary : store.autoThinking ? DMTheme.thinkingInk : DMTheme.textMuted)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 32)
                    .key(Capsule(), fill: store.autoThinking ? DMTheme.thinkingOrange : DMTheme.elevated)
                }
                .plainKey()
                .accessibilityAddTraits(store.autoThinking ? .isSelected : [])
                .help(L10n.t("Automatically scale level up/down per task", "Ajusta el nivel automáticamente según la tarea"))
            }

            // Slider de 6 pasos (Off, Min, Low, Med, High, Max)
            MagneticLevelSlider(selection: Binding(
                get: { store.reasoningLevel },
                set: { newLevel in
                    store.setReasoningLevel(newLevel, manual: true)
                }
            ))

            // Cuadrícula 2 x 2 con valores reales
            LazyVGrid(columns: [
                GridItem(.flexible(), spacing: 8),
                GridItem(.flexible(), spacing: 8)
            ], spacing: 8) {
                specTile(label: L10n.t("Effort", "Esfuerzo"), value: level.apiValue)
                specTile(label: L10n.t("Think budget", "Presupuesto"), value: level.budgetLabel)
                specTile(label: L10n.t("Output max", "Salida máx"), value: level.outputLabel)
                specTile(label: L10n.t("Context", "Contexto"), value: store.contextLabel(level), highlight: needsServerResize)
            }

            // Pie
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(level.preserveThinking ? DMTheme.thinkingOrange : DMTheme.textMuted.opacity(0.5))
                        .frame(width: 7, height: 7)
                    Text(level.preserveThinking
                         ? L10n.t("Keep thinking: On", "Keep thinking: On")
                         : L10n.t("Keep thinking: Compact", "Keep thinking: Compact"))
                        .font(DMFont.regular(13))
                        .foregroundStyle(DMTheme.textMuted)
                }
                Spacer()
                if needsServerResize, let liveLbl = liveContextLabel {
                    Button(action: {
                        store.applyContextTierForCurrentLevel()
                        dismiss()
                    }) {
                        Text("\(liveLbl) → \(store.contextLabel(level))")
                            .font(DMFont.demi(11.5))
                            .foregroundStyle(DMTheme.thinkingInk)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .key(Capsule(), kind: .thinking, fill: DMTheme.thinkingOrange)
                    }
                    .plainKey()
                } else {
                    Text(L10n.t("Auto-scales on start", "Auto-scales on start"))
                        .font(DMFont.regular(13))
                        .foregroundStyle(DMTheme.textMuted)
                }
            }
        }
        .padding(18)
        .frame(width: 380)
        .modifier(OwnFrame())
    }

    /// The classic card inside the popover. In relief the popover itself is the surface.
    private struct OwnFrame: ViewModifier {
        @ViewBuilder func body(content: Content) -> some View {
            if Relief.isOn {
                content
            } else {
                content
                    .background(DMTheme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(DMTheme.border, lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
            }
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
                .font(DMFont.regular(13))
                .foregroundStyle(DMTheme.textMuted)
            Spacer()
            Text(value)
                .font(DMFont.mono(13.5, weight: .bold))
                .foregroundStyle(highlight ? DMTheme.thinkingOrange : DMTheme.textPrimary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .well(RoundedRectangle(cornerRadius: 14, style: .continuous), fill: DMTheme.elevated, border: nil)
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(highlight ? DMTheme.thinkingOrange.opacity(0.55) : Color.clear, lineWidth: 1)
        )
    }
}

/// Slider de 6 pasos discretos con etiquetas centradas bajo cada punto.
private struct MagneticLevelSlider: View {
    @Binding var selection: ReasoningLevel
    @State private var isDragging: Bool = false
    @State private var visualFraction: CGFloat? = nil
    @State private var lastDetent: Int = -1

    private let levels = ReasoningLevel.allCases
    private let labels = ["Off", "Min", "Low", "Med", "High", "Max"]
    private let relief = Relief.isOn
    private var thumbSize: CGFloat { relief ? 26 : 18 }
    private var trackHeight: CGFloat { relief ? 8 : 6 }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var activeFraction: CGFloat {
        if let f = visualFraction { return f }
        guard levels.count > 1 else { return 0 }
        return CGFloat(selection.stepIndex) / CGFloat(levels.count - 1)
    }

    var body: some View {
        VStack(spacing: 8) {
            GeometryReader { geo in
                let usable = max(1, geo.size.width - thumbSize)
                let thumbX = thumbSize * 0.5 + activeFraction * usable

                ZStack(alignment: .leading) {
                    if relief {
                        groove(thumbX: thumbX, usable: usable, height: geo.size.height)
                    } else {
                    // Pista base
                    Capsule()
                        .fill(DMTheme.elevated)
                        .frame(height: trackHeight)
                        .padding(.horizontal, thumbSize * 0.5)

                    // Pista rellena naranja sólido
                    Capsule()
                        .fill(DMTheme.thinkingOrange)
                        .frame(width: max(0, thumbX - thumbSize * 0.5), height: trackHeight)
                        .padding(.leading, thumbSize * 0.5)

                    // Puntos en cada paso
                    ForEach(Array(levels.enumerated()), id: \.element.id) { idx, _ in
                        let frac = CGFloat(idx) / CGFloat(max(1, levels.count - 1))
                        let x = thumbSize * 0.5 + frac * usable
                        Circle()
                            .fill(idx <= selection.stepIndex ? DMTheme.thinkingInk.opacity(0.35) : DMTheme.textMuted.opacity(0.45))
                            .frame(width: idx == selection.stepIndex ? 0 : 4.5, height: idx == selection.stepIndex ? 0 : 4.5)
                            .position(x: x, y: geo.size.height * 0.5)
                            .accessibilityHidden(true)
                    }

                    // Perilla circular naranja sólido
                    Circle()
                        .fill(DMTheme.thinkingOrange)
                        .frame(width: thumbSize, height: thumbSize)
                        .overlay(
                            Circle()
                                .strokeBorder(Color.black.opacity(0.25), lineWidth: 0.5)
                        )
                        .position(x: thumbX, y: geo.size.height * 0.5)
                    }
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
                            let clamped = min(max(raw, 0), 1)
                            visualFraction = clamped
                            let idx = Int((clamped * CGFloat(max(1, levels.count - 1))).rounded())
                            if idx != lastDetent && idx >= 0 && idx < levels.count {
                                lastDetent = idx
                                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                                selection = levels[idx]
                            }
                        }
                        .onEnded { _ in
                            isDragging = false
                            visualFraction = nil
                        }
                )
            }
            .frame(height: relief ? 34 : 22)

            // Etiquetas centradas bajo cada punto
            GeometryReader { geo in
                let usable = max(1, geo.size.width - thumbSize)
                ForEach(Array(levels.enumerated()), id: \.element.id) { idx, lvl in
                    let frac = CGFloat(idx) / CGFloat(max(1, levels.count - 1))
                    let x = thumbSize * 0.5 + frac * usable
                    let isSelected = idx == selection.stepIndex
                    Button {
                        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                        selection = lvl
                    } label: {
                        Text(idx < labels.count ? labels[idx] : L10n.effortLabel(lvl))
                            .font(isSelected ? DMFont.bold(12) : DMFont.regular(12))
                            .foregroundStyle(isSelected ? DMTheme.textPrimary : DMTheme.textMuted)
                            .fixedSize()
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                    .position(x: x, y: geo.size.height * 0.5)
                }
            }
            .frame(height: 18)
        }
    }

    /// Relief: a groove with its tick marks below and a knob that is picked up while it is dragged.
    private func groove(thumbX: CGFloat, usable: CGFloat, height: CGFloat) -> some View {
        let y = thumbSize * 0.5 + 1
        return ZStack(alignment: .topLeading) {
            ForEach(levels.indices, id: \.self) { idx in
                Rectangle()
                    .fill(DMTheme.textMuted.opacity(idx <= selection.stepIndex ? 0.9 : 0.5))
                    .frame(width: 1, height: 5)
                    .position(x: thumbSize * 0.5 + CGFloat(idx) / CGFloat(max(1, levels.count - 1)) * usable, y: height - 2.5)
            }
            WellSurface(shape: Capsule())
                .frame(height: trackHeight)
                .padding(.horizontal, thumbSize * 0.5 - trackHeight * 0.5)
                .offset(y: y - trackHeight * 0.5)
            Capsule()
                .fill(Relief.vertical(Relief.thinking).shadow(.inner(color: .black.opacity(0.3), radius: 1, y: 1)))
                .frame(width: max(trackHeight, thumbX - thumbSize * 0.5 + trackHeight), height: trackHeight)
                .offset(x: thumbSize * 0.5 - trackHeight * 0.5, y: y - trackHeight * 0.5)
            Circle()
                .fill(Relief.vertical(Relief.knob).shadow(.drop(color: .black.opacity(0.3), radius: isDragging ? 5 : 2.5, y: isDragging ? 3 : 1.5)))
                .overlay(Circle().strokeBorder(.black.opacity(0.28), lineWidth: 0.5))
                .overlay(Circle().fill(Relief.vertical(Relief.thinking)).frame(width: 8, height: 8))
                .frame(width: thumbSize, height: thumbSize)
                .position(x: thumbX, y: y)
        }
        .accessibilityHidden(true)
        // It follows the pointer as it is, and glides to its step when it is let go or the level changes by itself.
        .animation(reduceMotion || isDragging ? nil : .spring(response: 0.3, dampingFraction: 0.8), value: activeFraction)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: isDragging)
    }
}
