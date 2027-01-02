import AppKit
import SwiftUI

/// The optional look with depth: one light from above and four heights (sunken, flat, raised, floating).
/// Off by default. Every modifier here draws exactly the classic look while it is off.
enum Relief {
    static let key = "dm_relief_theme"
    /// Read again when the windows are rebuilt, which changing the setting does.
    static var isOn: Bool { UserDefaults.standard.bool(forKey: key) }

    // Surfaces
    static let canvas = DMTheme.adaptive(light: 0xF8F7F6, dark: 0x1B1B1C)
    static let sidebar = DMTheme.adaptive(light: 0xE9E7E4, dark: 0x282727)
    static let sidebarTint = DMTheme.adaptive(light: 0xE9E7E4, lightAlpha: 0.86, dark: 0x282727)
    static let surface = DMTheme.adaptive(light: 0xFDFCFC, dark: 0x2B2A2A)
    static let floating = DMTheme.adaptive(light: 0xFCFBFA, dark: 0x2A2929)
    static let elevated = DMTheme.adaptive(light: 0xF1EFEE, dark: 0x403F3E)
    static let hover = DMTheme.adaptive(light: 0xE8E5E3, dark: 0x454443)
    static let selection = DMTheme.adaptive(light: 0xE3DFDC, dark: 0x454443)
    static let rowHover = DMTheme.adaptive(light: 0x281C14, lightAlpha: 0.05, dark: 0xFFFFFF, darkAlpha: 0.055)
    static let overlayTint = DMTheme.adaptive(light: 0x281C14, lightAlpha: 0.055, dark: 0xFFFFFF, darkAlpha: 0.08)
    static let code = DMTheme.adaptive(light: 0xF1EFED, dark: 0x171717)

    // Lines and text
    static let border = DMTheme.adaptive(light: 0x281C14, lightAlpha: 0.13, dark: 0xFFFFFF, darkAlpha: 0.11, strongLight: 0x6E6E76, strongDark: 0x9A9A9A)
    static let borderStrong = DMTheme.adaptive(light: 0x281C14, lightAlpha: 0.2, dark: 0xFFFFFF, darkAlpha: 0.17, strongLight: 0x55555C, strongDark: 0xB0B0B0)
    static let divider = DMTheme.adaptive(light: 0x281C14, lightAlpha: 0.085, dark: 0xFFFFFF, darkAlpha: 0.075, strongLight: 0x6E6E76, strongDark: 0x9A9A9A)
    static let textSecondary = DMTheme.adaptive(light: 0x4C4C54, dark: 0xC4C4C4, strongLight: 0x2C2C32, strongDark: 0xECECEC)
    static let textMuted = DMTheme.adaptive(light: 0x5D5D66, dark: 0xA9A9A9, strongLight: 0x3A3A41, strongDark: 0xDADADA)

    // Light and shade
    fileprivate static let card = [DMTheme.adaptive(light: 0xFFFFFF, dark: 0x2E2D2D), DMTheme.adaptive(light: 0xFBFAF9, dark: 0x282727)]
    fileprivate static let keyTop = [DMTheme.adaptive(light: 0xFFFFFF, dark: 0x474645), DMTheme.adaptive(light: 0xF1EFEE, dark: 0x3A3938)]
    fileprivate static let keyHover = DMTheme.adaptive(light: 0x281C14, lightAlpha: 0.03, dark: 0xFFFFFF, darkAlpha: 0.06)
    fileprivate static let well = DMTheme.adaptive(light: 0x281C14, lightAlpha: 0.055, dark: 0x000000, darkAlpha: 0.28)
    fileprivate static let wellShade = DMTheme.adaptive(light: 0x281C14, lightAlpha: 0.2, dark: 0x000000, darkAlpha: 0.6)
    fileprivate static let lip = DMTheme.adaptive(light: 0xFFFFFF, lightAlpha: 0.95, dark: 0xFFFFFF, darkAlpha: 0.08)
    fileprivate static let highlight = DMTheme.adaptive(light: 0xFFFFFF, dark: 0xFFFFFF, darkAlpha: 0.12)
    fileprivate static let edge = DMTheme.adaptive(light: 0x281C14, lightAlpha: 0.2, dark: 0x000000, darkAlpha: 0.55, strongLight: 0x55555C, strongDark: 0xB0B0B0)
    fileprivate static let near = DMTheme.adaptive(light: 0x322218, lightAlpha: 0.11, dark: 0x000000, darkAlpha: 0.42)
    fileprivate static let far = DMTheme.adaptive(light: 0x322218, lightAlpha: 0.09, dark: 0x000000, darkAlpha: 0.34)
    fileprivate static let farStrong = DMTheme.adaptive(light: 0x322218, lightAlpha: 0.17, dark: 0x000000, darkAlpha: 0.55)
    static let knob = [Color(hex: 0xFFFFFF), DMTheme.adaptive(light: 0xE9E5E2, dark: 0xC9C4C0)]
    static let thinking = [DMTheme.adaptive(light: 0x9A5200, dark: 0xF08A40), DMTheme.adaptive(light: 0xC8741A, dark: 0xFFB079)]

    /// The accent as a lit key: from the palette, so blue and orange both work.
    static var isOrange: Bool { DMTheme.palette.fillHex == DMTheme.Palette.orange.fillHex }
    fileprivate static var primary: [Color] { isOrange ? [Color(hex: 0xFCE0D6), Color(hex: 0xF3BCA8)] : [Color(hex: 0xD9EBFE), Color(hex: 0xA6CFF7)] }
    fileprivate static var primaryEdge: Color { isOrange ? Color(hex: 0x963E14, alpha: 0.45) : Color(hex: 0x1B508C, alpha: 0.45) }
    static var bubble: [Color] {
        isOrange ? [DMTheme.adaptive(light: 0xFEF5F1, dark: 0x4A3A34), DMTheme.adaptive(light: 0xFBE7DF, dark: 0x3F322D)]
                 : [DMTheme.adaptive(light: 0xF2F8FE, dark: 0x35404C), DMTheme.adaptive(light: 0xDFEDFC, dark: 0x2D3742)]
    }

    static func vertical(_ colors: [Color]) -> LinearGradient { LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom) }

    /// The outline, a little lighter at the top. Never one solid color: a capsule would get small ticks at its sides.
    fileprivate static func line(_ color: Color) -> LinearGradient { vertical([color.opacity(0.85), color]) }

    /// How far a raised surface stands from the canvas.
    enum Height { case bubble, row, card, box }
    enum KeyKind { case plain, primary, danger, thinking }
}

// MARK: - Surfaces

/// A lit surface above the canvas.
struct RaisedSurface<S: InsettableShape>: View {
    let shape: S
    var height = Relief.Height.card
    var colors: [Color]? = nil
    @Environment(\.colorSchemeContrast) private var contrast
    /// Only a card that is a button: it comes closer under the pointer, and goes back down when it is pressed.
    @Environment(\.isButtonHovered) private var hovered
    @Environment(\.isButtonPressed) private var pressed

    var body: some View {
        let far: CGFloat = height == .box ? 14 : height == .card ? 6 : 0
        let fill = Relief.vertical(colors ?? (height == .row ? Relief.keyTop : Relief.card))
        ZStack {
            if height == .card {
                shape.fill(Relief.surface.shadow(.drop(color: Relief.farStrong, radius: 11, y: 7))).opacity(hovered && !pressed ? 1 : 0)
            }
            if far > 0 {
                shape.fill(fill.shadow(.drop(color: Relief.near, radius: 1, y: 1))
                    .shadow(.drop(color: height == .box ? Relief.farStrong : Relief.far, radius: far, y: height == .box ? 9 : 3)))
            } else {
                shape.fill(fill.shadow(.drop(color: Relief.near, radius: height == .row ? 1.5 : 0.5, y: 1)))
            }
            shape.strokeBorder(LinearGradient(colors: [Relief.highlight, .clear], startPoint: .top, endPoint: .center), lineWidth: 1)
            shape.fill(.black.opacity(pressed ? 0.05 : 0))
            shape.strokeBorder(Relief.line(Relief.edge), lineWidth: contrast == .increased ? 1 : 0.5)
        }
    }
}

/// A hollow: fields, code, tracks and data that is only read.
struct WellSurface<S: InsettableShape>: View {
    let shape: S
    var fill: Color? = nil
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        ZStack {
            shape.fill((fill ?? Relief.well).shadow(.inner(color: Relief.wellShade, radius: 1.5, y: 1)))
            shape.strokeBorder(Relief.line(contrast == .increased ? Relief.borderStrong : Relief.border), lineWidth: contrast == .increased ? 1 : 0.5)
            // The lower edge catches the light.
            shape.inset(by: -0.5).strokeBorder(LinearGradient(colors: [.clear, Relief.lip], startPoint: .center, endPoint: .bottom), lineWidth: 0.5)
        }
    }
}

/// A key that goes down when it is pressed.
struct KeySurface<S: InsettableShape>: View {
    let shape: S
    var kind = Relief.KeyKind.plain
    @Environment(\.isButtonPressed) private var pressed
    @Environment(\.isButtonHovered) private var hovered
    @Environment(\.colorSchemeContrast) private var contrast

    private var colors: [Color] {
        switch kind {
        case .plain: Relief.keyTop
        case .primary: Relief.primary
        case .danger: [Color(hex: 0xD03636), Color(hex: 0xB71F1F)]
        case .thinking: Relief.thinking.reversed()
        }
    }
    private var edge: Color {
        if contrast == .increased { return Relief.borderStrong }
        switch kind {
        case .plain, .thinking: return Relief.edge
        case .primary: return Relief.primaryEdge
        case .danger: return Color(hex: 0x8E1414)
        }
    }

    var body: some View {
        let fill = Relief.vertical(colors)
        // Every layer stays in place and only fades, so the way down and back is one continuous move.
        ZStack {
            shape.fill(fill.shadow(.drop(color: .black.opacity(0.2), radius: 2.5, y: 2))).opacity(hovered && !pressed ? 1 : 0)
            shape.fill(fill.shadow(.drop(color: .black.opacity(0.18), radius: 1, y: 1))).opacity(pressed ? 0 : 1)
            shape.fill(fill.shadow(.inner(color: .black.opacity(0.3), radius: 1.5, y: 1))).opacity(pressed ? 1 : 0)
            shape.fill(pressed ? .black.opacity(0.07) : Relief.keyHover.opacity(hovered ? 1 : 0))
            shape.strokeBorder(LinearGradient(colors: [kind == .plain ? Relief.highlight : .white.opacity(kind == .primary ? 0.8 : 0.35), .clear],
                                              startPoint: .top, endPoint: .center), lineWidth: 1)
                .opacity(pressed ? 0 : 1)
            shape.strokeBorder(Relief.line(edge), lineWidth: contrast == .increased ? 1 : 0.5)
        }
    }
}

/// A key goes down at once, under the finger, and comes back with a short spring.
private struct KeyMotion: ViewModifier {
    @Environment(\.isButtonPressed) private var pressed
    @Environment(\.isButtonHovered) private var hovered
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: hovered)
            .animation(reduceMotion ? nil : pressed ? .easeOut(duration: 0.06) : .spring(response: 0.26, dampingFraction: 0.6), value: pressed)
    }
}

private struct PressedKey<S: InsettableShape>: ViewModifier {
    let shape: S
    let kind: Relief.KeyKind
    @Environment(\.isButtonPressed) private var pressed
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.background(KeySurface(shape: shape, kind: kind).animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: kind))
            .offset(y: pressed && !reduceMotion ? 1 : 0)
            .modifier(KeyMotion())
    }
}

extension View {
    @ViewBuilder fileprivate func classicSurface<S: InsettableShape>(_ shape: S, _ fill: Color, _ border: Color?, _ lineWidth: CGFloat) -> some View {
        if let border {
            background(fill, in: shape).overlay(shape.strokeBorder(border, lineWidth: lineWidth))
        } else {
            background(fill, in: shape)
        }
    }

    /// A card over the canvas.
    @ViewBuilder func card<S: InsettableShape>(_ shape: S, fill: Color = DMTheme.surface, border: Color? = DMTheme.border, lineWidth: CGFloat = 1,
                                               height: Relief.Height = .card) -> some View {
        if Relief.isOn { background(RaisedSurface(shape: shape, height: height)) } else { classicSurface(shape, fill, border, lineWidth) }
    }

    /// Something to write in or to read, sunk into its card. `tint` replaces the shade of the hollow.
    @ViewBuilder func well<S: InsettableShape>(_ shape: S, fill: Color = DMTheme.surface, border: Color? = DMTheme.border, lineWidth: CGFloat = 1,
                                               tint: Color? = nil) -> some View {
        if Relief.isOn { background(WellSurface(shape: shape, fill: tint)) } else { classicSurface(shape, fill, border, lineWidth) }
    }

    /// The face of a button.
    @ViewBuilder func key<S: InsettableShape>(_ shape: S, kind: Relief.KeyKind = .plain, fill: Color, border: Color? = nil, lineWidth: CGFloat = 1) -> some View {
        if Relief.isOn { modifier(PressedKey(shape: shape, kind: kind)) } else { classicSurface(shape, fill, border, lineWidth) }
    }

    /// A row or tab that stands out while it is chosen.
    @ViewBuilder func chosen<S: InsettableShape>(_ shape: S, _ isChosen: Bool, fill: Color) -> some View {
        if Relief.isOn {
            background {
                ZStack {
                    shape.fill(isChosen ? .clear : fill)
                    RaisedSurface(shape: shape, height: .row).opacity(isChosen ? 1 : 0)
                }
                .animation(.easeOut(duration: 0.14), value: isChosen)
            }
        } else {
            background(fill, in: shape)
        }
    }

    /// For buttons that draw their own face: plain in the classic look, and with a press state for the keys.
    @ViewBuilder func plainKey() -> some View {
        if Relief.isOn { buttonStyle(PressReportingStyle()) } else { buttonStyle(.plain) }
    }

    /// A secondary button: the system one, or a key.
    @ViewBuilder func borderedKey() -> some View {
        if Relief.isOn { buttonStyle(ReliefButtonStyle()) } else { buttonStyle(.bordered) }
    }

    /// The background of a sheet and, in relief, the style of its buttons.
    @ViewBuilder func sheetSurface(_ classic: Color?) -> some View {
        if Relief.isOn { buttonStyle(ReliefButtonStyle()).background(Relief.floating) }
        else if let classic { background(classic) } else { self }
    }

    /// Two drawings of the same part, where no other modifier fits.
    @ViewBuilder func look<A: View, B: View>(relief: (Self) -> A, classic: (Self) -> B) -> some View {
        if Relief.isOn { relief(self) } else { classic(self) }
    }

    /// A row of Settings. In relief, the rows that touch share one card: see `settingsCards()`.
    @ViewBuilder func settingsItem(vertical: CGFloat = 0) -> some View {
        if Relief.isOn {
            padding(.horizontal, 16).padding(.vertical, vertical).anchorPreference(key: SettingsItems.self, value: .bounds) { [$0] }
        } else {
            self
        }
    }

    /// Draws the cards behind the rows of a page, so the pages keep their rows as they are.
    @ViewBuilder func settingsCards() -> some View {
        if Relief.isOn {
            buttonStyle(ReliefButtonStyle()).backgroundPreferenceValue(SettingsItems.self) { items in
                GeometryReader { geo in
                    let rows = items.map { geo[$0] }.sorted { $0.minY < $1.minY }
                    let groups = SettingsItems.groups(rows)
                    ForEach(groups.indices, id: \.self) { i in
                        let card = groups[i].reduce(groups[i][0]) { $0.union($1) }
                        RaisedSurface(shape: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .frame(width: card.width, height: card.height).offset(x: card.minX, y: card.minY)
                        ForEach(groups[i].dropFirst().map(\.minY), id: \.self) { y in
                            Rectangle().fill(DMTheme.divider).frame(width: max(0, card.width - 32), height: 1).offset(x: card.minX + 16, y: y - 0.5)
                        }
                    }
                }
            }
        } else {
            self
        }
    }

    /// The single shadow of what floats over the window. Only for the relief look.
    func floatingShadow() -> some View {
        shadow(color: .black.opacity(0.1), radius: 3, y: 2).shadow(color: .black.opacity(0.26), radius: 22, y: 12)
    }
}

struct SettingsItems: PreferenceKey {
    static let defaultValue: [Anchor<CGRect>] = []
    static func reduce(value: inout [Anchor<CGRect>], nextValue: () -> [Anchor<CGRect>]) { value += nextValue() }

    /// Rows one under the other, without a heading or a gap between them.
    static func groups(_ rows: [CGRect]) -> [[CGRect]] {
        rows.reduce(into: []) { groups, row in
            if let last = groups.last?.last, row.minY - last.maxY < 2 { groups[groups.count - 1].append(row) } else { groups.append([row]) }
        }
    }
}

/// The line under a row. In relief the card draws it, and not under its last row.
struct RowLine: View {
    var body: some View { Rectangle().fill(Relief.isOn ? .clear : DMTheme.divider).frame(height: 1) }
}

/// The text of a menu item, with its icon in relief, where every item of a menu has one.
struct MenuText: View {
    let title: String
    let icon: String
    init(_ title: String, _ icon: String) { self.title = title; self.icon = icon }

    var body: some View { if Relief.isOn { Label(title, systemImage: icon) } else { Text(title) } }
}

// MARK: - Buttons

private struct ButtonPressedKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// The button around this view is being pressed. Only keys in relief use it.
    var isButtonPressed: Bool {
        get { self[ButtonPressedKey.self] }
        set { self[ButtonPressedKey.self] = newValue }
    }
}

/// Tells the surfaces inside a button that it is under the pointer or pressed.
private struct ReportsTouch: ViewModifier {
    let pressed: Bool
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content
            .environment(\.isButtonPressed, pressed)
            .environment(\.isButtonHovered, hovering && isEnabled)
            .opacity(isEnabled ? 1 : 0.5)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }
}

private struct PressReportingStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.modifier(ReportsTouch(pressed: configuration.isPressed))
    }
}

/// The push button of the relief look, in the sizes of the system.
struct ReliefButtonStyle: ButtonStyle {
    var kind = Relief.KeyKind.plain
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, kind: kind) }

    private struct Face: View {
        let configuration: ButtonStyle.Configuration
        let kind: Relief.KeyKind
        @Environment(\.controlSize) private var size

        var body: some View {
            let small = size == .small || size == .mini
            configuration.label
                .font(.system(size: small ? 11.5 : 13, weight: .medium))
                .lineLimit(1)
                .foregroundStyle(kind == .primary ? DMTheme.onAccent : configuration.role == .destructive ? DMTheme.danger : DMTheme.textPrimary)
                .padding(.horizontal, small ? 10 : 13)
                .frame(minHeight: small ? 23 : size == .large ? 34 : 28)
                .modifier(PressedKey(shape: RoundedRectangle(cornerRadius: small ? 6 : 7, style: .continuous), kind: kind))
                .modifier(ReportsTouch(pressed: configuration.isPressed))
        }
    }
}

// MARK: - Small parts

/// A pilot light. It always goes beside a word or a sign that says the same.
struct Lamp: View {
    /// Nil when it is off.
    let color: Color?
    var size: CGFloat = 8

    var body: some View {
        let base = color ?? Color(hex: 0x9A9794)
        Circle()
            .fill(base)
            .overlay(Circle().fill(RadialGradient(colors: [.white.opacity(color == nil ? 0.25 : 0.95), .white.opacity(0)],
                                                  center: UnitPoint(x: 0.36, y: 0.3), startRadius: 0, endRadius: size * 0.55)))
            .overlay(Circle().strokeBorder(.black.opacity(0.28), lineWidth: 0.5))
            .frame(width: size, height: size)
            .shadow(color: color?.opacity(0.6) ?? .clear, radius: 2.5)
            .animation(.easeInOut(duration: 0.25), value: color)
            .accessibilityHidden(true)
    }

    static let on = DMTheme.adaptive(light: 0x19A974, dark: 0x34D399)
    static let busy = Color(hex: 0xE8842A)
}

/// Progress that fills a groove.
struct GrooveProgress: View {
    let value: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                WellSurface(shape: Capsule())
                Capsule().fill(Relief.vertical([DMTheme.accent.opacity(0.8), DMTheme.accent]))
                    .frame(width: max(geo.size.height, geo.size.width * min(1, max(0, value))))
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: value)
            }
        }
        .frame(height: 7)
        .accessibilityElement()
        .accessibilityLabel(L10n.t("Progress", "Progreso"))
        .accessibilityValue("\(Int((value * 100).rounded())) %")
    }
}

/// The speed of the last answer on a dial. The figure is written beside it.
struct SpeedGauge: View {
    let value: Double
    /// The fastest answer kept: the dial grows with it.
    let fastest: Double
    /// The needle rises once when the dial appears, and again only when the figure changes.
    @State private var risen = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// A round number above the fastest answer.
    static func scale(for fastest: Double) -> Double {
        [20, 40, 60, 100, 150, 200, 300, 500].first { $0 >= fastest * 1.15 } ?? (fastest * 1.15 / 100).rounded(.up) * 100
    }

    private var fraction: Double { min(1, max(0, value / Self.scale(for: max(value, fastest)))) }

    var body: some View {
        let shown = risen || reduceMotion ? fraction : 0
        ZStack(alignment: .bottom) {
            Dial(mark: .arc, part: 1).stroke(DMTheme.selection, lineWidth: 5)
            Dial(mark: .arc, part: shown).stroke(DMTheme.accent, lineWidth: 5)
            Dial(mark: .ticks, part: 1).stroke(DMTheme.textMuted.opacity(0.7), lineWidth: 1)
            Dial(mark: .needle, part: shown).stroke(DMTheme.textPrimary, style: StrokeStyle(lineWidth: 1.75, lineCap: .round))
            Circle().fill(Relief.vertical(Relief.knob)).overlay(Circle().strokeBorder(.black.opacity(0.3), lineWidth: 0.5))
                .frame(width: 8, height: 8).padding(.bottom, 3)
        }
        .frame(width: 72, height: 42)
        .animation(reduceMotion ? nil : .spring(response: 0.6, dampingFraction: 0.75), value: shown)
        .onAppear { risen = true }
        .accessibilityHidden(true)
    }

    private struct Dial: Shape {
        enum Mark { case arc, ticks, needle }
        let mark: Mark
        var part: Double
        var animatableData: Double {
            get { part }
            set { part = newValue }
        }

        func path(in rect: CGRect) -> Path {
            let radius = rect.width / 2 - 4, center = CGPoint(x: rect.midX, y: rect.maxY - 7)
            func point(_ r: CGFloat, _ part: Double) -> CGPoint {
                let angle = Double.pi * (1 + part)
                return CGPoint(x: center.x + r * cos(angle), y: center.y + r * sin(angle))
            }
            return Path { path in
                switch mark {
                case .arc:
                    path.addArc(center: center, radius: radius, startAngle: .degrees(180), endAngle: .degrees(180 + 180 * part), clockwise: false)
                case .ticks:
                    for i in 0...10 {
                        path.move(to: point(radius - 6, Double(i) / 10))
                        path.addLine(to: point(radius - (i % 5 == 0 ? 11 : 8.5), Double(i) / 10))
                    }
                case .needle:
                    path.move(to: center)
                    path.addLine(to: point(radius - 11, part))
                }
            }
        }
    }
}

/// Soft shade where the sidebar meets the canvas. Over everything, so the pinned headings get it too.
struct SidebarShade: View {
    var body: some View {
        if Relief.isOn {
            ZStack(alignment: .trailing) {
                LinearGradient(colors: [.clear, .black.opacity(0.035)], startPoint: .top, endPoint: .bottom)
                LinearGradient(colors: [.clear, Relief.near.opacity(0.6)], startPoint: .leading, endPoint: .trailing).frame(width: 10)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

/// An icon in a small hollow, for the start cards.
struct IconWell: ViewModifier {
    func body(content: Content) -> some View {
        if Relief.isOn {
            content.frame(width: 32, height: 32).background(WellSurface(shape: RoundedRectangle(cornerRadius: 8, style: .continuous)))
        } else {
            content
        }
    }
}

/// An icon on a small key, for the rows of a popover.
struct IconChip: ViewModifier {
    func body(content: Content) -> some View {
        if Relief.isOn {
            content.font(.system(size: 12)).frame(width: 24, height: 24)
                .background(RaisedSurface(shape: RoundedRectangle(cornerRadius: 6.5, style: .continuous), height: .row))
        } else {
            content
        }
    }
}
