import SwiftUI

/// Small icon movements shown while the pointer is over a button.
/// `MotionButtonStyle` tracks the hover; icons inside its label opt in with `.hoverMotion(_:)`.
enum HoverMotion {
    case spin, quarterTurn, tilt, grow
    case nudge(x: CGFloat, y: CGFloat)

    var angle: Double {
        switch self {
        case .spin: return 180
        case .quarterTurn: return 90
        case .tilt: return -14
        case .grow, .nudge: return 0
        }
    }

    var scale: CGFloat {
        switch self {
        case .tilt: return 1.12
        case .grow: return 1.2
        case .spin, .quarterTurn, .nudge: return 1
        }
    }

    var offset: CGSize {
        if case .nudge(let x, let y) = self { return CGSize(width: x, height: y) }
        return .zero
    }
}

private struct ButtonHoverKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var isButtonHovered: Bool {
        get { self[ButtonHoverKey.self] }
        set { self[ButtonHoverKey.self] = newValue }
    }
}

private struct HoverMotionModifier: ViewModifier {
    let motion: HoverMotion
    @Environment(\.isButtonHovered) private var hovered
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let active = hovered && !reduceMotion
        content
            .rotationEffect(.degrees(active ? motion.angle : 0))
            .scaleEffect(active ? motion.scale : 1)
            .offset(active ? motion.offset : .zero)
            .animation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.62), value: active)
    }
}

extension View {
    func hoverMotion(_ motion: HoverMotion) -> some View {
        modifier(HoverMotionModifier(motion: motion))
    }
}

/// Plain-looking button that shares its hover state with the label, shrinks slightly on press and can lift.
struct MotionButtonStyle: ButtonStyle {
    var lift: CGFloat = 0

    func makeBody(configuration: Configuration) -> some View {
        MotionButtonBody(configuration: configuration, lift: lift)
    }
}

extension ButtonStyle where Self == MotionButtonStyle {
    static var motion: MotionButtonStyle { MotionButtonStyle() }
    static func motion(lift: CGFloat) -> MotionButtonStyle { MotionButtonStyle(lift: lift) }
}

private struct MotionButtonBody: View {
    let configuration: ButtonStyle.Configuration
    let lift: CGFloat
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let hovered = hovering && isEnabled
        configuration.label
            .environment(\.isButtonHovered, hovered)
            .environment(\.isButtonPressed, configuration.isPressed)
            .opacity(isEnabled ? (configuration.isPressed && !Relief.isOn ? 0.8 : 1) : 0.5)
            // In relief a key goes down instead.
            .scaleEffect(configuration.isPressed && !reduceMotion && !Relief.isOn ? 0.97 : 1)
            .offset(y: hovered && !reduceMotion && !(Relief.isOn && configuration.isPressed) ? -lift : 0)
            .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.7), value: hovered)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
            // Outside the offset, so a lifted button does not slip away from the pointer and flicker.
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }
}

/// Border that turns blue while its button is hovered.
struct HoverBorder: View {
    var cornerRadius: CGFloat = 12
    @Environment(\.isButtonHovered) private var hovered

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .strokeBorder(hovered ? DMTheme.accent : Relief.isOn ? .clear : DMTheme.border.opacity(0.55), lineWidth: 1)
    }
}
