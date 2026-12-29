import SwiftUI

/// Scalloped cloud/clover silhouette with rounded play cutout, matching OpenAI's Skydive icon.
struct FreefallCloverShape: Shape {
    func path(in rect: CGRect) -> Path {
        let cx = rect.midX
        let cy = rect.midY
        let r = min(rect.width, rect.height) * 0.48
        let lobes = 6
        let steps = 96

        var path = Path()
        for i in 0...steps {
            let theta = Double(i) / Double(steps) * 2.0 * .pi
            // Gentle scalloped clover edge matching Skydive's organic silhouette
            let radius = r * (0.90 + 0.11 * cos(Double(lobes) * theta))
            let pt = CGPoint(x: cx + CGFloat(cos(theta) * Double(radius)), y: cy + CGFloat(sin(theta) * Double(radius)))
            if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
        }
        path.closeSubpath()

        // Rounded play triangle cutout centered optically (shifted slightly right)
        let pr = r * 0.42
        let ox = cx + r * 0.06
        let p1 = CGPoint(x: ox - pr * 0.58, y: cy - pr * 0.68)
        let p2 = CGPoint(x: ox + pr * 0.82, y: cy)
        let p3 = CGPoint(x: ox - pr * 0.58, y: cy + pr * 0.68)
        path.move(to: p1)
        path.addLine(to: p2)
        path.addLine(to: p3)
        path.closeSubpath()
        return path
    }
}

/// Integrated Freefall launcher matching OpenAI Skydive placement in the sidebar footer,
/// rendered in high-contrast silver/gradient with a floating dark "Open Freefall" pill on hover.
struct FreefallSidebarButton: View {
    let isActive: Bool
    let action: () -> Void
    @State private var hovering = false

    init(isActive: Bool = false, action: @escaping () -> Void) {
        self.isActive = isActive
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            ZStack {
                if hovering || isActive {
                    Circle()
                        .fill(DMTheme.brandGradient.opacity(0.22))
                        .frame(width: 34, height: 34)
                        .blur(radius: 4)
                }
                FreefallCloverShape()
                    .fill(
                        (hovering || isActive)
                            ? AnyShapeStyle(DMTheme.brandGradient)
                            : AnyShapeStyle(DMTheme.cloverIdle),
                        style: FillStyle(eoFill: true)
                    )
                    .frame(width: 24, height: 24)
            }
            .frame(width: 32, height: 32)
            .contentShape(Circle())
            .scaleEffect(hovering ? 1.07 : 1.0)
        }
        .buttonStyle(.plain)
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.14)) { hovering = inside }
        }
        .overlay(alignment: .top) {
            if hovering {
                Text(L10n.openFreefall)
                    .font(DMFont.medium(12))
                    .foregroundStyle(.white)
                    .fixedSize()
                    .padding(.horizontal, 13)
                    .padding(.vertical, 6.5)
                    .background(
                        FrostedBackground(material: .popover, blendingMode: .withinWindow, tintColor: DMTheme.tooltipTint)
                    )
                    .clipShape(Capsule())
                    .overlay(Capsule().strokeBorder(DMTheme.borderStrong, lineWidth: 1))
                    .shadow(color: .black.opacity(0.5), radius: 12, y: 5)
                    .offset(y: -42)
                    .allowsHitTesting(false)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .help(L10n.openFreefall)
        .accessibilityLabel(L10n.openFreefall)
    }
}

/// Clean Freefall companion sheet: lazy permissions, Dry Run / Guide / Drive modes,
/// voice dictation toggle, live action log, and guaranteed cleanup on dismiss.
struct FreefallSheetView: View {
    @ObservedObject var store: AgentStore
    @ObservedObject var engine: EngineManager
    @ObservedObject var freefall: FreefallController
    @Environment(\.dismiss) private var dismiss

    private var activeModel: LiveModelInfo? {
        engine.liveModels.first { $0.id == store.selectedModel } ?? engine.liveModels.first
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(DMTheme.brandGradient)
                        .frame(width: 26, height: 26)
                    Image(systemName: "play.fill")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(.black.opacity(0.9))
                        .offset(x: 1)
                }
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text("Freefall")
                            .font(DMFont.bold(15.5))
                            .foregroundStyle(DMTheme.textPrimary)
                        TagBadge(text: L10n.t("Beta", "Beta"), color: DMTheme.accentOrange)
                    }
                    Text(L10n.freefallSubtitle)
                        .font(DMFont.regular(11))
                        .foregroundStyle(DMTheme.textMuted)
                }
                Spacer()
                if let m = activeModel {
                    TagBadge(
                        text: m.vision ? L10n.freefallVisionActive : L10n.freefallAXOnly,
                        color: m.vision ? DMTheme.accentBlue : DMTheme.accentOrangeLight
                    )
                }
                Button(L10n.done) {
                    freefall.shutdownAll()
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .tint(DMTheme.accentOrange)
                .controlSize(.small)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 13)
            .background(DMTheme.sidebar)

            Rectangle().fill(DMTheme.divider).frame(height: 1)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    // Mode selector (Dry Run / Guide / Drive)
                    Picker("", selection: $freefall.mode) {
                        ForEach(FreefallMode.allCases) { m in
                            Text(m.label).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)

                    // Command box with lazy voice button
                    HStack(alignment: .bottom, spacing: 8) {
                        TextField(L10n.freefallPlaceholder, text: $freefall.prompt, axis: .vertical)
                            .textFieldStyle(.plain)
                            .font(DMFont.regular(13.5))
                            .foregroundStyle(DMTheme.textPrimary)
                            .lineLimit(2...5)
                            .padding(.vertical, 6)
                            .onSubmit {
                                freefall.start(engine: engine, selectedModel: store.selectedModel, reasoningLevel: store.reasoningLevel)
                            }

                        Button(action: { freefall.toggleVoice() }) {
                            Image(systemName: freefall.isListening ? "waveform" : "mic")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(freefall.isListening ? .white : DMTheme.textSecondary)
                                .frame(width: 30, height: 30)
                                .background(freefall.isListening ? DMTheme.accentOrange : DMTheme.elevated, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .help(L10n.freefallMic)

                        if freefall.isRunning {
                            Button(L10n.freefallStop) {
                                freefall.stopRun()
                            }
                            .font(DMFont.demi(12))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .foregroundStyle(.white)
                            .background(DMTheme.danger, in: Capsule())
                            .buttonStyle(.plain)
                        } else {
                            Button(L10n.freefallRun) {
                                freefall.start(engine: engine, selectedModel: store.selectedModel, reasoningLevel: store.reasoningLevel)
                            }
                            .font(DMFont.demi(12))
                            .padding(.horizontal, 13)
                            .padding(.vertical, 7)
                            .foregroundStyle(Color.black.opacity(0.92))
                            .background(DMTheme.brandGradient, in: Capsule())
                            .buttonStyle(.plain)
                            .disabled(!engine.isConnected || freefall.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            .opacity(!engine.isConnected || freefall.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.4 : 1)
                        }
                    }
                    .padding(.horizontal, 13)
                    .padding(.vertical, 8)
                    .background(DMTheme.surface, in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(DMTheme.borderStrong))

                    HStack(spacing: 6) {
                        Image(systemName: "shield.lefthalf.filled")
                            .font(.system(size: 10.5))
                            .foregroundStyle(DMTheme.accentOrangeLight)
                        Text(L10n.freefallKillHint)
                            .font(DMFont.regular(11))
                            .foregroundStyle(DMTheme.textMuted)
                        Spacer()
                        if freefall.isRunning && !freefall.statusText.isEmpty {
                            Text(freefall.statusText)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(DMTheme.accentBlue)
                        }
                    }

                    if let err = freefall.lastError {
                        Text(err)
                            .font(DMFont.regular(11.5))
                            .foregroundStyle(DMTheme.danger)
                            .padding(9)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(DMTheme.danger.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                    }

                    // Lazy Permissions Card (ZERO prompts until clicked)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            EditorialMicroLabel(text: L10n.freefallPermissions, color: DMTheme.textSecondary, size: 9.5)
                            Spacer()
                            Button(action: { freefall.refreshPermissionStatus() }) {
                                Image(systemName: "arrow.clockwise").font(.system(size: 10.5))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(DMTheme.textMuted)
                        }

                        PermissionRow(
                            title: L10n.freefallAccessibility,
                            desc: L10n.freefallAccessibilityDesc,
                            granted: freefall.hasAccessibility,
                            onGrant: { freefall.requestAccessibility() }
                        )
                        PermissionRow(
                            title: L10n.freefallScreen,
                            desc: L10n.freefallScreenDesc,
                            granted: freefall.hasScreenRecording,
                            onGrant: { freefall.requestScreenRecording() }
                        )
                        PermissionRow(
                            title: L10n.freefallMic,
                            desc: L10n.freefallMicDesc,
                            granted: freefall.hasMicrophone,
                            onGrant: { freefall.requestMicrophone() }
                        )
                    }
                    .padding(12)
                    .background(DMTheme.surface, in: RoundedRectangle(cornerRadius: 11))
                    .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(DMTheme.border))

                    // Action Log
                    if !freefall.steps.isEmpty {
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(freefall.steps.reversed()) { s in
                                HStack(spacing: 8) {
                                    Circle()
                                        .fill(s.ok ? DMTheme.accentBlue : DMTheme.danger)
                                        .frame(width: 6, height: 6)
                                    Text(s.action)
                                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(DMTheme.accentOrangeLight)
                                    Text(s.detail)
                                        .font(DMFont.regular(11.5))
                                        .foregroundStyle(DMTheme.textSecondary)
                                        .lineLimit(2)
                                    Spacer()
                                }
                            }
                        }
                        .padding(11)
                        .background(DMTheme.codeBg, in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(DMTheme.border))
                    }

                    Text(L10n.freefallCredit)
                        .font(DMFont.regular(10.5))
                        .foregroundStyle(DMTheme.textMuted)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.top, 2)
                }
                .padding(18)
            }
        }
        .background(DMTheme.canvas)
        .frame(width: 540, height: 540)
        .onAppear {
            // Read-only status check when the user explicitly opens Freefall (never prompts!).
            freefall.refreshPermissionStatus()
        }
        .onDisappear {
            // Release mic, overlay, and Esc monitors as soon as Freefall closes.
            freefall.shutdownAll()
        }
    }
}

private struct PermissionRow: View {
    let title: String
    let desc: String
    let granted: Bool
    let onGrant: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: granted ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 12.5))
                .foregroundStyle(granted ? DMTheme.success : DMTheme.textMuted)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(DMFont.demi(12))
                    .foregroundStyle(DMTheme.textPrimary)
                Text(desc)
                    .font(DMFont.regular(10.5))
                    .foregroundStyle(DMTheme.textMuted)
            }
            Spacer()
            if granted {
                Text(L10n.freefallGranted)
                    .font(DMFont.demi(10.5))
                    .foregroundStyle(DMTheme.success)
            } else {
                Button(L10n.freefallGrant, action: onGrant)
                    .font(DMFont.demi(11))
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
            }
        }
    }
}

private struct TagBadge: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(DMFont.demi(10))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.12), in: Capsule())
    }
}
