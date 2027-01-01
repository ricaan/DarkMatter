import AppKit
import SwiftUI

enum DMTheme {
    private static func isDark(_ appearance: NSAppearance) -> Bool {
        [.darkAqua, .accessibilityHighContrastDarkAqua].contains(
            appearance.bestMatch(from: [.darkAqua, .aqua, .accessibilityHighContrastDarkAqua, .accessibilityHighContrastAqua]) ?? .aqua)
    }

    static func adaptive(
        light: UInt32, lightAlpha: Double = 1.0,
        dark: UInt32, darkAlpha: Double = 1.0,
        strongLight: UInt32? = nil, strongDark: UInt32? = nil
    ) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            // "Increase contrast" in System Settings.
            switch appearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua]) {
            case .accessibilityHighContrastAqua?: if let strongLight { return NSColor(hex: strongLight) }
            case .accessibilityHighContrastDarkAqua?: if let strongDark { return NSColor(hex: strongDark) }
            default: break
            }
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
    /// Message box: a tint over the canvas, so part of the light under it shows through.
    static let composerGlass = adaptive(light: 0x000000, lightAlpha: 0.03, dark: 0xFFFFFF, darkAlpha: 0.12)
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
    static let border        = adaptive(light: 0x000000, lightAlpha: 0.10, dark: 0x3C3C3C, strongLight: 0x6E6E76, strongDark: 0x9A9A9A)
    static let borderStrong  = adaptive(light: 0x000000, lightAlpha: 0.16, dark: 0x4A4A4A, strongLight: 0x55555C, strongDark: 0xB0B0B0)
    static let borderFocused = adaptive(light: 0x000000, lightAlpha: 0.22, dark: 0x626262, strongLight: 0x2C2C32, strongDark: 0xECECEC)
    static let divider       = adaptive(light: 0x000000, lightAlpha: 0.07, dark: 0x383838, strongLight: 0x6E6E76, strongDark: 0x9A9A9A)

    static let textPrimary   = adaptive(light: 0x141416, dark: 0xECECEC)
    static let textSecondary = adaptive(light: 0x52525B, dark: 0xC4C4C4, strongLight: 0x2C2C32, strongDark: 0xECECEC)
    static let textMuted     = adaptive(light: 0x62626B, dark: 0xA3A3A3, strongLight: 0x3A3A41, strongDark: 0xDADADA) // Terciario

    // Acentos sólidos (sin degradados decorativos ni violeta)
    static let actionBlue        = Color(hex: 0x3D63E0) // Azul de acción
    static let iconBlue          = adaptive(light: 0x3D63E0, dark: 0x8CA6FF) // Azul para íconos
    static let thinkingOrange    = adaptive(light: 0xA85A00, dark: 0xFF9D57) // Reservado para thinking
    static let thinkingOrangeBg  = adaptive(light: 0xFBE9DA, dark: 0x2E1E18) // Fondo círculo cerebrito
    static let thinkingInk       = adaptive(light: 0xFFFFFF, dark: 0x1C0F06) // Texto sobre Auto activo

    // Alias compatibles para no romper vistas existentes
    static let accentOrange      = thinkingOrange
    static let accentOrangeLight = thinkingOrange
    static let accentBlue        = iconBlue
    static let accentBlueDeep    = actionBlue

    /// Under the message box while writing: the action blue and a cooler neighbor.
    static let glow       = adaptive(light: 0x3D63E0, lightAlpha: 0.34, dark: 0x5B7CF0, darkAlpha: 0.50)
    static let glowSecond = adaptive(light: 0x6C8BEB, lightAlpha: 0.30, dark: 0x7A8FD8, darkAlpha: 0.38)

    static let success = adaptive(light: 0x04704F, dark: 0x34D399)
    static let warning = adaptive(light: 0xA85A00, dark: 0xFBBF24)
    static let danger  = adaptive(light: 0xC62828, dark: 0xFF8080) // Error / offline
    static let dangerFill = Color(hex: 0xC62828) // Under white text

    /// WCAG contrast between two colours.
    static func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        func luminance(_ hex: UInt32) -> Double {
            zip([16, 8, 0], [0.2126, 0.7152, 0.0722]).reduce(0) { sum, part in
                let c = Double((hex >> UInt32(part.0)) & 0xFF) / 255
                return sum + part.1 * (c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4))
            }
        }
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    /// A class colour, darkened in light mode until it can be read on white.
    static func classColor(_ hex: UInt32) -> Color { adaptive(light: readable(hex), dark: hex) }

    static func readable(_ hex: UInt32) -> UInt32 {
        var out = hex
        while contrast(out, 0xF3F3F5) < 4.5 {
            out = [16, 8, 0].reduce(0) { $0 | (((out >> UInt32($1)) & 0xFF) * 94 / 100) << UInt32($1) }
        }
        return out
    }

    // Sin degradados decorativos: planos con el azul de acción
    static let brandGradient = LinearGradient(
        colors: [actionBlue, actionBlue],
        startPoint: .top,
        endPoint: .bottom
    )

    static let diffAddBg = Color(hex: 0x34D399).opacity(0.14)
    static let diffDelBg = Color(hex: 0xF87171).opacity(0.14)
    static let diffHdrBg = Color(hex: 0x38BDF8).opacity(0.11)
}

/// Tipografía nativa limpia estilo ChatGPT macOS (Apple SF Pro).
enum DMFont {
    static let chatScaleKey = "dm_chat_text_scale"
    static let chatScales: [Double] = [0.85, 1, 1.15, 1.3, 1.5, 1.75]
    /// Size of the conversation text, changed with ⌘+ and ⌘−.
    static var chatScale: Double {
        let saved = UserDefaults.standard.double(forKey: chatScaleKey)
        return saved > 0 ? saved : 1
    }
    static func zoomChat(_ steps: Int) {
        let now = chatScales.firstIndex { $0 >= chatScale - 0.01 } ?? 1
        let next = steps == 0 ? 1 : chatScales[min(max(now + steps, 0), chatScales.count - 1)]
        UserDefaults.standard.set(next, forKey: chatScaleKey)
    }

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
        if NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
            NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
                overlay.layer?.backgroundColor = NSColor(DMTheme.sidebar).withAlphaComponent(1).cgColor
            }
            return
        }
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
