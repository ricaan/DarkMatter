import AppKit
import SwiftUI

enum DMTheme {
    private static func isDark(_ appearance: NSAppearance) -> Bool {
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    static func adaptive(
        light: UInt32, lightAlpha: Double = 1.0,
        dark: UInt32, darkAlpha: Double = 1.0
    ) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            if isDark(appearance) {
                return NSColor(hex: dark, alpha: darkAlpha)
            } else {
                return NSColor(hex: light, alpha: lightAlpha)
            }
        })
    }

    // Tokens centralizados DarkMatter (rediseño)
    static let canvas        = adaptive(light: 0xFFFFFF, dark: 0x1F1F1F) // Fondo principal
    static let sidebar       = adaptive(light: 0xF3F3F5, dark: 0x2A2929) // Sidebar
    static let dock          = adaptive(light: 0xF5F5F7, dark: 0x2A2929)
    static let surface       = adaptive(light: 0xF7F7F8, dark: 0x292929) // Tarjetas, popover
    static let composer      = adaptive(light: 0xF7F7F8, dark: 0x3A3A3A) // Barra de chat
    static let elevated      = adaptive(light: 0xECECEF, dark: 0x3A3A3A) // Relleno controles
    static let hover         = adaptive(light: 0xE5E5EA, dark: 0x434343)
    static let selection     = adaptive(light: 0xE2E2E6, dark: 0x484848) // Fila o control activo
    static let rowHover      = adaptive(light: 0x000000, lightAlpha: 0.045, dark: 0x343333)

    // Burbuja de usuario
    static let userBubbleLightHex: UInt32 = 0xEAF3FD
    static let userBubbleDarkHex: UInt32  = 0x3A3A3A
    static let userBubble       = adaptive(light: userBubbleLightHex, dark: userBubbleDarkHex)
    static let userBubbleBorder = adaptive(light: 0x3D63E0, lightAlpha: 0.16, dark: 0x3A3A3A, darkAlpha: 0)

    static let codeBg       = adaptive(light: 0xF5F5F7, dark: 0x191919)
    static let codeText     = adaptive(light: 0x1D1D22, dark: 0xECECEC)
    static let overlayTint  = adaptive(light: 0x000000, lightAlpha: 0.055, dark: 0x3A3A3A, darkAlpha: 1.0)
    static let sidebarTint  = adaptive(light: 0xF5F5F7, lightAlpha: 0.42, dark: 0x2A2929, darkAlpha: 1.0)
    static let glassTint    = adaptive(light: 0xFFFFFF, lightAlpha: 0.82, dark: 0x2C2C2C, darkAlpha: 0.97)
    static let tooltipTint  = adaptive(light: 0x18181B, lightAlpha: 0.90, dark: 0x2C2C2C, darkAlpha: 0.97)
    static let cloverIdle   = adaptive(light: 0x5E5E68, dark: 0xA3A3A3)

    static let borderSidebar = adaptive(light: 0x000000, lightAlpha: 0.08, dark: 0x383838)
    static let border        = adaptive(light: 0x000000, lightAlpha: 0.10, dark: 0x3C3C3C)
    static let borderStrong  = adaptive(light: 0x000000, lightAlpha: 0.16, dark: 0x4A4A4A)
    static let divider       = adaptive(light: 0x000000, lightAlpha: 0.07, dark: 0x383838)

    static let textPrimary   = adaptive(light: 0x141416, dark: 0xECECEC)
    static let textSecondary = adaptive(light: 0x52525B, dark: 0xC4C4C4)
    static let textMuted     = adaptive(light: 0x7A7A85, dark: 0xA3A3A3) // Terciario

    // Acentos sólidos (sin degradados decorativos ni violeta)
    static let actionBlue        = Color(hex: 0x3D63E0) // Azul de acción
    static let iconBlue          = Color(hex: 0x8CA6FF) // Azul para íconos
    static let thinkingOrange    = Color(hex: 0xFF9D57) // Reservado para thinking
    static let thinkingOrangeBg  = Color(hex: 0x2E1E18) // Fondo círculo cerebrito
    static let thinkingInk       = Color(hex: 0x1C0F06) // Texto sobre Auto activo

    // Alias compatibles para no romper vistas existentes
    static let accentOrange      = thinkingOrange
    static let accentOrangeLight = thinkingOrange
    static let accentBlue        = iconBlue
    static let accentBlueDeep    = actionBlue

    static let success = adaptive(light: 0x059669, dark: 0x34D399)
    static let warning = adaptive(light: 0xD97706, dark: 0xFBBF24)
    static let danger  = Color(hex: 0xFF6B6B) // Error / offline

    // Sin degradados decorativos: planos con el azul de acción
    static let brandGradient = LinearGradient(
        colors: [actionBlue, actionBlue],
        startPoint: .top,
        endPoint: .bottom
    )

    static let accentLineGradient = LinearGradient(
        colors: [actionBlue, actionBlue],
        startPoint: .leading,
        endPoint: .trailing
    )

    static let diffAddBg = Color(hex: 0x34D399).opacity(0.14)
    static let diffDelBg = Color(hex: 0xF87171).opacity(0.14)
    static let diffHdrBg = Color(hex: 0x38BDF8).opacity(0.11)
}

/// Tipografía nativa limpia estilo ChatGPT macOS (Apple SF Pro).
enum DMFont {
    static func heavy(_ size: CGFloat) -> Font { .system(size: size, weight: .bold, design: .default) }
    static func bold(_ size: CGFloat) -> Font { .system(size: size, weight: .bold, design: .default) }
    static func demi(_ size: CGFloat) -> Font { .system(size: size, weight: .semibold, design: .default) }
    static func medium(_ size: CGFloat) -> Font { .system(size: size, weight: .medium, design: .default) }
    static func regular(_ size: CGFloat) -> Font { .system(size: size, weight: .regular, design: .default) }
    static func micro(_ size: CGFloat = 10) -> Font { .system(size: size, weight: .semibold, design: .default) }
    static func mono(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}

/// Fondo translúcido nativo de macOS (se adapta automáticamente a Light y Dark Mode).
struct FrostedBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .sidebar
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow
    var state: NSVisualEffectView.State = .active
    var tintColor: Color = DMTheme.sidebarTint

    @Environment(\.colorScheme) private var colorScheme

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = state
        let overlay = NSView()
        overlay.wantsLayer = true
        overlay.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(overlay)
        NSLayoutConstraint.activate([
            overlay.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            overlay.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            overlay.topAnchor.constraint(equalTo: view.topAnchor),
            overlay.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        applyTint(to: overlay, in: view)
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = state
        if let overlay = nsView.subviews.first {
            applyTint(to: overlay, in: nsView)
        }
    }

    private func applyTint(to overlay: NSView, in view: NSVisualEffectView) {
        let targetAppearance = NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua)
        if let app = targetAppearance {
            app.performAsCurrentDrawingAppearance {
                overlay.layer?.backgroundColor = NSColor(tintColor).cgColor
            }
        } else {
            overlay.layer?.backgroundColor = NSColor(tintColor).cgColor
        }
    }
}

extension NSColor {
    convenience init(hex: UInt32, alpha: Double = 1.0) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255.0,
            green: CGFloat((hex >> 8) & 0xFF) / 255.0,
            blue: CGFloat(hex & 0xFF) / 255.0,
            alpha: CGFloat(alpha)
        )
    }
}

struct EditorialMicroLabel: View {
    let text: String
    var color: Color = DMTheme.textMuted
    var size: CGFloat = 10

    var body: some View {
        Text(text)
            .font(DMFont.micro(size))
            .textCase(.uppercase)
            .tracking(1.1)
            .foregroundStyle(color)
    }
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
                .fill(Color(hex: 0x09090C))
                .overlay(
                    RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                        .strokeBorder(DMTheme.brandGradient.opacity(0.55), lineWidth: 1)
                )
            GravitationalDShape()
                .fill(DMTheme.brandGradient, style: FillStyle(eoFill: true))
                .frame(width: size, height: size)
        }
        .frame(width: size, height: size)
    }
}
