import SwiftUI

/// Neutral gray dot-matrix wave animation card displayed while generating raster images (`generate_image`),
/// paired with a floating percentage pill, accurate linear progress bar, and live remaining-time estimate.
struct ImageCreatingCard: View {
    let progress: Double // 0.0...1.0
    let stage: String
    let startedAt: Date?
    var etaSeconds: Int? = nil

    private let gridCount = 22
    private let cardSize: CGFloat = 290

    var body: some View {
        let clamped = max(0.0, min(1.0, progress))
        let pct = Int((clamped * 100).rounded())

        VStack(alignment: .leading, spacing: 10) {
            Text(L10n.t("Creating image", "Creando imagen"))
                .font(DMFont.medium(14.5))
                .foregroundStyle(DMTheme.textSecondary)

            ZStack(alignment: .bottomTrailing) {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { ctx in
                    let t = ctx.date.timeIntervalSinceReferenceDate
                    Canvas { gc, size in
                        let pad: CGFloat = 14
                        let usableW = max(1, size.width - pad * 2)
                        let usableH = max(1, size.height - pad * 2)
                        let stepX = usableW / CGFloat(max(1, gridCount - 1))
                        let stepY = usableH / CGFloat(max(1, gridCount - 1))
                        let center = Double(gridCount - 1) * 0.5

                        for row in 0..<gridCount {
                            for col in 0..<gridCount {
                                let nx = Double(col)
                                let ny = Double(row)
                                // Soft corner falloff matching the rounded dot matrix aesthetic
                                let dxCorner = max(0, abs(nx - center) - (center - 2.2))
                                let dyCorner = max(0, abs(ny - center) - (center - 2.2))
                                let cornerDist = sqrt(dxCorner * dxCorner + dyCorner * dyCorner)
                                if cornerDist > 2.4 { continue }
                                let cornerFade = max(0.0, min(1.0, 1.0 - max(0.0, cornerDist - 1.2) / 1.2))

                                // Dual gentle diagonal shimmer waves
                                let wave1 = sin(nx * 0.38 + ny * 0.32 - t * 2.2)
                                let wave2 = cos(nx * 0.24 - ny * 0.41 + t * 1.5)
                                let energy = max(0.0, min(1.0, 0.48 + 0.34 * wave1 + 0.18 * wave2))

                                let radius = 0.85 + energy * 1.15
                                let alpha = (0.12 + energy * 0.56) * cornerFade
                                let x = pad + CGFloat(col) * stepX
                                let y = pad + CGFloat(row) * stepY
                                let rect = CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)
                                gc.fill(Path(ellipseIn: rect), with: .color(DMTheme.textSecondary.opacity(alpha)))
                            }
                        }
                    }
                }
                .frame(width: cardSize, height: cardSize)
                .background(
                    DMTheme.surface.opacity(0.32),
                    in: RoundedRectangle(cornerRadius: 24, style: .continuous)
                )

                // Floating neutral gray percentage pill
                Text("\(pct)%")
                    .font(DMFont.mono(13.5, weight: .semibold))
                    .foregroundStyle(DMTheme.textSecondary)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 6)
                    .background(DMTheme.surface, in: Capsule())
                    .overlay(Capsule().strokeBorder(DMTheme.borderStrong, lineWidth: 0.8))
                    .shadow(color: .black.opacity(0.14), radius: 8, y: 2)
                    .padding(10)
            }
            .frame(width: cardSize, height: cardSize)

            // Accurate linear progress bar + live stage, elapsed & remaining-time estimate
            VStack(alignment: .leading, spacing: 5) {
                ProgressView(value: clamped)
                    .progressViewStyle(.linear)
                    .tint(DMTheme.textSecondary)
                    .frame(width: cardSize)
                    .animation(.easeOut(duration: 0.22), value: clamped)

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
