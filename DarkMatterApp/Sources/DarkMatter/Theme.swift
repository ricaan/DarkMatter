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
    /// The classic look. `Relief` holds the same tokens for the optional look with depth.
    private enum Classic {
        static let canvas        = adaptive(light: 0xFFFFFF, dark: 0x1F1F1F) // Fondo principal
        static let sidebar       = adaptive(light: 0xF3F3F5, dark: 0x2A2929) // Sidebar
        static let surface       = adaptive(light: 0xF7F7F8, dark: 0x292929) // Tarjetas, popover
        static let elevated      = adaptive(light: 0xECECEF, dark: 0x3A3A3A) // Relleno controles
        static let hover         = adaptive(light: 0xE5E5EA, dark: 0x434343)
        static let selection     = adaptive(light: 0xE2E2E6, dark: 0x484848) // Fila o control activo
        static let rowHover      = adaptive(light: 0x000000, lightAlpha: 0.045, dark: 0x343333)
        static let codeBg        = adaptive(light: 0xF5F5F7, dark: 0x191919)
        static let overlayTint   = adaptive(light: 0x000000, lightAlpha: 0.055, dark: 0x3A3A3A, darkAlpha: 1.0)
        static let sidebarTint   = adaptive(light: 0xF5F5F7, lightAlpha: 0.42, dark: 0x2A2929, darkAlpha: 1.0)
        static let border        = adaptive(light: 0x000000, lightAlpha: 0.10, dark: 0x3C3C3C, strongLight: 0x6E6E76, strongDark: 0x9A9A9A)
        static let borderStrong  = adaptive(light: 0x000000, lightAlpha: 0.16, dark: 0x4A4A4A, strongLight: 0x55555C, strongDark: 0xB0B0B0)
        static let divider       = adaptive(light: 0x000000, lightAlpha: 0.07, dark: 0x383838, strongLight: 0x6E6E76, strongDark: 0x9A9A9A)
        static let textSecondary = adaptive(light: 0x52525B, dark: 0xC4C4C4, strongLight: 0x2C2C32, strongDark: 0xECECEC)
        static let textMuted     = adaptive(light: 0x62626B, dark: 0xA3A3A3, strongLight: 0x3A3A41, strongDark: 0xDADADA) // Terciario
    }

    static var canvas: Color { Relief.isOn ? Relief.canvas : Classic.canvas }
    static var sidebar: Color { Relief.isOn ? Relief.sidebar : Classic.sidebar }
    static let dock          = adaptive(light: 0xF5F5F7, dark: 0x2A2929)
    static var surface: Color { Relief.isOn ? Relief.surface : Classic.surface }
    /// Message box: a tint over the canvas, so part of the light under it shows through.
    static let composerGlass = adaptive(light: 0x000000, lightAlpha: 0.03, dark: 0xFFFFFF, darkAlpha: 0.12)
    static var elevated: Color { Relief.isOn ? Relief.elevated : Classic.elevated }
    static var hover: Color { Relief.isOn ? Relief.hover : Classic.hover }
    static var selection: Color { Relief.isOn ? Relief.selection : Classic.selection }
    static var rowHover: Color { Relief.isOn ? Relief.rowHover : Classic.rowHover }

    // Burbuja de usuario
    static let userBubbleLightHex: UInt32 = 0xEAF3FD
    static let userBubbleDarkHex: UInt32  = 0x3A3A3A
    static var userBubble: Color { palette.bubble }
    static var userBubbleBorder: Color { palette.bubbleBorder }

    static var codeBg: Color { Relief.isOn ? Relief.code : Classic.codeBg }
    static let codeText     = adaptive(light: 0x1D1D22, dark: 0xECECEC)
    static var overlayTint: Color { Relief.isOn ? Relief.overlayTint : Classic.overlayTint }
    static var sidebarTint: Color { Relief.isOn ? Relief.sidebarTint : Classic.sidebarTint }
    static let glassTint    = adaptive(light: 0xFFFFFF, lightAlpha: 0.82, dark: 0x2C2C2C, darkAlpha: 0.97)
    static let tooltipTint  = adaptive(light: 0x18181B, lightAlpha: 0.90, dark: 0x2C2C2C, darkAlpha: 0.97)
    static let cloverIdle   = adaptive(light: 0x5E5E68, dark: 0xA3A3A3)

    static let borderSidebar = adaptive(light: 0x000000, lightAlpha: 0.08, dark: 0x383838)
    static var border: Color { Relief.isOn ? Relief.border : Classic.border }
    static var borderStrong: Color { Relief.isOn ? Relief.borderStrong : Classic.borderStrong }
    static let borderFocused = adaptive(light: 0x000000, lightAlpha: 0.22, dark: 0x626262, strongLight: 0x2C2C32, strongDark: 0xECECEC)
    static var divider: Color { Relief.isOn ? Relief.divider : Classic.divider }

    static let textPrimary   = adaptive(light: 0x141416, dark: 0xECECEC)
    static var textSecondary: Color { Relief.isOn ? Relief.textSecondary : Classic.textSecondary }
    static var textMuted: Color { Relief.isOn ? Relief.textMuted : Classic.textMuted }

    /// The accent of the whole app: light blue, or the orange of the icon. Solid colours, never violet.
    struct Palette {
        static let orangeKey = "dm_orange_accent"
        /// Under text or an icon in `inkHex`. It is pale, so it never carries meaning alone.
        let fillHex, inkHex: UInt32
        /// Icons, links, outlines and switches: the same hue, dark enough to be seen on white.
        let lineLightHex, lineDarkHex: UInt32
        let fill, ink, line, bubble, bubbleBorder, glow, glowSecond: Color

        init(fill: UInt32, ink: UInt32, lineLight: UInt32, lineDark: UInt32, bubble: UInt32, glow: UInt32, glowSecond: UInt32) {
            (fillHex, inkHex, lineLightHex, lineDarkHex) = (fill, ink, lineLight, lineDark)
            self.fill = Color(hex: fill)
            self.ink = Color(hex: ink)
            line = adaptive(light: lineLight, dark: lineDark)
            self.bubble = adaptive(light: bubble, dark: userBubbleDarkHex)
            bubbleBorder = adaptive(light: lineLight, lightAlpha: 0.16, dark: 0x3A3A3A, darkAlpha: 0)
            self.glow = adaptive(light: glow, lightAlpha: 0.38, dark: glow, darkAlpha: 0.44)
            self.glowSecond = adaptive(light: glowSecond, lightAlpha: 0.42, dark: glowSecond, darkAlpha: 0.34)
        }

        static let blue = Palette(fill: 0xB9DAFB, ink: 0x132647, lineLight: 0x1B69B6, lineDark: 0x9CCBFA,
                                  bubble: userBubbleLightHex, glow: 0x5AABF2, glowSecond: 0x9CCBFA)
        static let orange = Palette(fill: 0xF7CEBF, ink: 0x14171A, lineLight: 0xB5480F, lineDark: 0xFFB199,
                                    bubble: 0xFDF0EB, glow: 0xF0916F, glowSecond: 0xF7CEBF)
    }

    /// Read again when the windows are rebuilt, which changing the setting does.
    static var palette: Palette { UserDefaults.standard.bool(forKey: Palette.orangeKey) ? .orange : .blue }
    static var accent: Color { palette.line }
    static var accentFill: Color { palette.fill }
    static var onAccent: Color { palette.ink }
    /// Over the main action of a card: dark in the classic look, the accent in relief.
    static var onMainKey: Color { Relief.isOn ? onAccent : canvas }

    static let thinkingOrange    = adaptive(light: 0xA85A00, dark: 0xFF9D57) // Reservado para thinking
    static let thinkingOrangeBg  = adaptive(light: 0xFBE9DA, dark: 0x2E1E18) // Fondo círculo cerebrito
    static let thinkingInk       = adaptive(light: 0xFFFFFF, dark: 0x1C0F06) // Texto sobre Auto activo

    // Alias compatibles para no romper vistas existentes
    static let accentOrange      = thinkingOrange
    static let accentOrangeLight = thinkingOrange

    /// Behind the message box: the accent and a lighter neighbor.
    static var glow: Color { palette.glow }
    static var glowSecond: Color { palette.glowSecond }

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

extension View {
    /// The main action of a screen: the system button in the accent, with dark text because the accent is light.
    @ViewBuilder func accentButton() -> some View {
        if Relief.isOn {
            buttonStyle(ReliefButtonStyle(kind: .primary))
        } else {
            buttonStyle(.borderedProminent).tint(DMTheme.accentFill).foregroundStyle(DMTheme.onAccent)
        }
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

/// El ícono de la app (`assets/DarkMatter.icon`) dibujado en la interfaz: mismas medidas y los mismos
/// colores en modo claro y oscuro.
struct DarkMatterLogoBadge: View {
    var size: CGFloat = 26
    @Environment(\.colorScheme) private var scheme

    private static let ink = Color(hex: 0x14171A)

    var body: some View {
        if Relief.isOn { ReliefLogo(size: size, dark: scheme == .dark) } else { classic }
    }

    private var classic: some View {
        let dark = scheme == .dark
        let tile = RoundedRectangle(cornerRadius: size * 0.226, style: .continuous)
        return ZStack {
            tile.fill(dark ? AnyShapeStyle(Self.ink)
                           : AnyShapeStyle(LinearGradient(colors: [.white, Color(hex: 0xEDEDEB)], startPoint: .top, endPoint: .bottom)))
            disc(dark ? .white : Color(hex: 0xFFCDBD), x: 512, y: 512, radius: 288)
            disc(Self.ink, x: 476, y: 548, radius: 206)
            disc(Color(hex: 0xE85D3F), x: 670, y: 354, radius: 52)
            tile.strokeBorder(dark ? Color.white.opacity(0.14) : Color.black.opacity(0.1), lineWidth: 1)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    /// Posición y radio en el lienzo del ícono, cuyo cuadro mide 824 y tiene el centro en 512.
    private func disc(_ color: Color, x: CGFloat, y: CGFloat, radius: CGFloat) -> some View {
        let unit = size / 824
        return Circle()
            .fill(color)
            .frame(width: radius * 2 * unit, height: radius * 2 * unit)
            .offset(x: (x - 512) * unit, y: (y - 512) * unit)
    }
}
