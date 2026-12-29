import SwiftUI

enum DMTheme {
    // Negro puro / obsidiana minimalista estilo ChatGPT macOS
    static let canvas       = Color(hex: 0x050507)
    static let sidebar      = Color(hex: 0x0A0A0D)
    static let surface      = Color(hex: 0x111116)
    static let elevated     = Color(hex: 0x18181F)
    static let hover        = Color(hex: 0x1F1F28)
    static let userBubble   = Color(hex: 0x1B1B23)

    static let border       = Color.white.opacity(0.08)
    static let borderStrong = Color.white.opacity(0.14)
    static let divider      = Color.white.opacity(0.06)

    static let textPrimary   = Color(hex: 0xF5F5F7)
    static let textSecondary = Color(hex: 0xA1A1AA)
    static let textMuted     = Color(hex: 0x6B6B76)

    // Esquema principal: anaranjado neón claro → azul eléctrico
    static let accentOrange      = Color(hex: 0xFF8A3D)
    static let accentOrangeLight = Color(hex: 0xFFA861)
    static let accentBlue        = Color(hex: 0x38BDF8)
    static let accentBlueDeep    = Color(hex: 0x2563EB)

    static let success = Color(hex: 0x34D399)
    static let warning = Color(hex: 0xFBBF24)
    static let danger  = Color(hex: 0xF87171)

    static let brandGradient = LinearGradient(
        colors: [accentOrangeLight, accentOrange, accentBlue],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let accentLineGradient = LinearGradient(
        colors: [accentOrange.opacity(0.85), accentBlue.opacity(0.85)],
        startPoint: .leading,
        endPoint: .trailing
    )

    static let diffAddBg = Color(hex: 0x34D399).opacity(0.12)
    static let diffDelBg = Color(hex: 0xF87171).opacity(0.12)
    static let diffHdrBg = Color(hex: 0x38BDF8).opacity(0.09)
}

extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: alpha
        )
    }
}

/// Vector exacto del logo Gravitational D de DarkMatter.
struct GravitationalDShape: Shape {
    func path(in rect: CGRect) -> Path {
        let sx = rect.width / 256.0
        let sy = rect.height / 256.0
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * sx, y: rect.minY + y * sy)
        }

        var path = Path()
        path.move(to: pt(48, 66))
        path.addQuadCurve(to: pt(68, 46), control: pt(48, 46))
        path.addLine(to: pt(126, 46))
        path.addArc(
            center: pt(126, 128),
            radius: 82 * min(sx, sy),
            startAngle: .degrees(-90),
            endAngle: .degrees(90),
            clockwise: false
        )
        path.addLine(to: pt(68, 210))
        path.addQuadCurve(to: pt(48, 190), control: pt(48, 210))
        path.closeSubpath()

        let voidRect = CGRect(
            x: rect.minX + (140 - 48) * sx,
            y: rect.minY + (128 - 48) * sy,
            width: 96 * sx,
            height: 96 * sy
        )
        path.addEllipse(in: voidRect)
        return path
    }
}

struct DarkMatterLogoBadge: View {
    var size: CGFloat = 26

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .fill(Color(hex: 0x050507))
                .overlay(
                    RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                        .strokeBorder(DMTheme.brandGradient.opacity(0.45), lineWidth: 1)
                )
            GravitationalDShape()
                .fill(DMTheme.brandGradient, style: FillStyle(eoFill: true))
                .frame(width: size, height: size)
        }
        .frame(width: size, height: size)
    }
}
