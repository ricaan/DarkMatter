import SwiftUI

/// Neutral gray dot-matrix wave animation card displayed while generating raster images (`generate_image`),
/// paired with a floating percentage pill, accurate linear progress bar, and live remaining-time estimate.
struct ImageCreatingCard: View {
    let progress: Double // 0.0...1.0
    let stage: String
    let startedAt: Date?
    var etaSeconds: Int? = nil

    private let cardSize: CGFloat = 290

    var body: some View {
        let clamped = max(0.0, min(1.0, progress))
        let pct = Int((clamped * 100).rounded())

        VStack(alignment: .leading, spacing: 10) {
            Text(L10n.t("Creating image", "Creando imagen"))
                .font(DMFont.medium(14.5))
                .foregroundStyle(DMTheme.textSecondary)

            ZStack(alignment: .bottomTrailing) {
                DotWave(side: cardSize)
                .frame(width: cardSize, height: cardSize)
                .well(RoundedRectangle(cornerRadius: 24, style: .continuous), fill: DMTheme.surface.opacity(0.32), border: nil)

                // Floating neutral gray percentage pill
                Text("\(pct)%")
                    .font(DMFont.mono(13.5, weight: .semibold))
                    .foregroundStyle(DMTheme.textSecondary)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 6)
                    .look { $0.background(RaisedSurface(shape: Capsule(), height: .row)) } classic: {
                        $0.background(DMTheme.surface, in: Capsule())
                            .overlay(Capsule().strokeBorder(DMTheme.borderStrong, lineWidth: 0.8))
                            .shadow(color: .black.opacity(0.14), radius: 8, y: 2)
                    }
                    .padding(10)
            }
            .frame(width: cardSize, height: cardSize)

            // Accurate linear progress bar + live stage, elapsed & remaining-time estimate
            VStack(alignment: .leading, spacing: 5) {
                if Relief.isOn {
                    GrooveProgress(value: clamped).frame(width: cardSize)
                } else {
                    ProgressView(value: clamped)
                        .progressViewStyle(.linear)
                        .tint(DMTheme.textSecondary)
                        .frame(width: cardSize)
                        .animation(.easeOut(duration: 0.22), value: clamped)
                }

                TimelineView(.periodic(from: .now, by: 1.0)) { ctx in
                    let secs = max(0, Int(ctx.date.timeIntervalSince(startedAt ?? ctx.date)))
                    let remainingText = Self.formattedRemaining(
                        explicitETA: etaSeconds,
                        progress: clamped,
                        elapsedSeconds: secs
                    )
                    HStack(spacing: 6) {
                        Text(stage.isEmpty ? L10n.t("Preparing…", "Preparando…") : stage)
                            .font(DMFont.regular(11.5))
                            .foregroundStyle(DMTheme.textMuted)
                            .lineLimit(1)
                        Spacer(minLength: 6)
                        Text(remainingText.isEmpty ? Self.formatDuration(secs) : "\(Self.formatDuration(secs)) · \(remainingText)")
                            .font(DMFont.mono(10.5))
                            .foregroundStyle(DMTheme.textMuted.opacity(0.85))
                    }
                    .frame(width: cardSize)
                }
            }
        }
    }

    private static func formatDuration(_ totalSeconds: Int) -> String {
        let s = max(0, totalSeconds)
        if s >= 60 { return "\(s / 60)m \(String(format: "%02d", s % 60))s" }
        return "\(s)s"
    }

    private static func formattedRemaining(explicitETA: Int?, progress: Double, elapsedSeconds: Int) -> String {
        if let eta = explicitETA, eta > 0 {
            return L10n.t("~\(formatDuration(eta)) left", "~\(formatDuration(eta)) rest.")
        }
        guard progress >= 0.16, progress < 0.98, elapsedSeconds >= 3 else { return "" }
        let estTotal = Double(elapsedSeconds) / progress
        let rem = max(1, Int((estTotal - Double(elapsedSeconds)).rounded()))
        return L10n.t("~\(formatDuration(rem)) left", "~\(formatDuration(rem)) rest.")
    }
}
