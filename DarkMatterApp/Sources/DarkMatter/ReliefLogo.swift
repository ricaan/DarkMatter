import AppKit
import SwiftUI

/// The icon of the app in the relief look: two stacked discs and a lit dot.
/// Same measures and colors as `assets/DarkMatter.icon`, with the light from above.
struct ReliefLogo: View {
    var size: CGFloat
    var dark: Bool

    /// The icon is drawn on a canvas whose tile measures 824, with its center at 512.
    private var unit: CGFloat { size / 824 }

    var body: some View {
        let tile = RoundedRectangle(cornerRadius: size * 0.226, style: .continuous)
        ZStack {
            tile.fill(Relief.vertical(dark ? [Color(hex: 0x3A3F45), Color(hex: 0x101316)] : [.white, Color(hex: 0xE4E1DD)]))
            tile.strokeBorder(light(dark ? 0.45 : 1), lineWidth: line(8))
            tile.strokeBorder(Relief.vertical(dark ? [.white.opacity(0.1), .white.opacity(0.08)]
                                                   : [Color(hex: 0x281C14, alpha: 0.12), Color(hex: 0x281C14, alpha: 0.18)]), lineWidth: line(5))
            disc(dark ? [.white, Color(hex: 0xC9CBCE)] : [Color(hex: 0xFFE3D9), Color(hex: 0xF2AC95)], x: 512, y: 512, radius: 288, rim: dark ? 0.45 : 1)
            disc([Color(hex: 0x3A424B), Color(hex: 0x0B0D10)], x: 476, y: 548, radius: 206, rim: 0.5)
            lamp
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    /// The light on an upper edge.
    private func light(_ opacity: Double) -> LinearGradient {
        LinearGradient(colors: [.white.opacity(opacity), .clear], startPoint: .top, endPoint: .center)
    }

    private func line(_ width: CGFloat) -> CGFloat { max(0.5, width * unit) }

    private func disc(_ colors: [Color], x: CGFloat, y: CGFloat, radius: CGFloat, rim: Double) -> some View {
        let shade = Color(hex: 0x281C14, alpha: dark ? 0.55 : 0.24)
        return Circle()
            .fill(Relief.vertical(colors).shadow(.drop(color: shade, radius: 5 * unit, y: 6 * unit)).shadow(.drop(color: shade, radius: 22 * unit, y: 22 * unit)))
            .overlay(Circle().strokeBorder(light(rim), lineWidth: line(8)))
            .frame(width: radius * 2 * unit, height: radius * 2 * unit)
            .offset(x: (x - 512) * unit, y: (y - 512) * unit)
    }

    private var lamp: some View {
        let side = 104 * unit
        return Circle()
            .fill(RadialGradient(stops: [.init(color: Color(hex: 0xFFC9B6), location: 0), .init(color: Color(hex: 0xF4754F), location: 0.32), .init(color: Color(hex: 0xCF4526), location: 1)],
                                 center: UnitPoint(x: 0.36, y: 0.3), startRadius: 0, endRadius: side * 0.85))
            .overlay(Circle().strokeBorder(Color(hex: 0x7A220D, alpha: 0.45), lineWidth: 4 * unit))
            .frame(width: side, height: side)
            .background {
                // The glow blurs the smallest sizes.
                if size > 32 {
                    Circle().fill(RadialGradient(colors: [Color(hex: 0xFF7A4F, alpha: 0.55), Color(hex: 0xFF7A4F, alpha: 0)], center: .center, startRadius: 0, endRadius: side))
                        .frame(width: side * 2, height: side * 2)
                }
            }
            .offset(x: (670 - 512) * unit, y: (354 - 512) * unit)
    }
}

/// The icon in the Dock while the app is open. With the relief look off, and with the app closed, it is the one of the bundle.
@MainActor
enum DockIcon {
    private static var shown: Bool?
    private static var observers: [NSObjectProtocol] = []

    static func start() {
        observers = [
            NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { update() } },
            // macOS went light or dark.
            DistributedNotificationCenter.default().addObserver(forName: .init("AppleInterfaceThemeChangedNotification"), object: nil, queue: .main) { _ in MainActor.assumeIsolated { update() } },
        ]
        update()
    }

    private static func update() {
        let wanted: Bool? = Relief.isOn ? isDark(icons: UserDefaults.standard.string(forKey: "AppleIconAppearanceTheme"),
                                                 system: UserDefaults.standard.string(forKey: "AppleInterfaceStyle")) : nil
        guard wanted != shown else { return }
        shown = wanted
        NSApp.applicationIconImage = wanted.flatMap { image(dark: $0) }
    }

    /// The Dock has its own setting for dark icons, and they are light unless it says otherwise.
    nonisolated static func isDark(icons: String?, system: String?) -> Bool {
        guard let icons else { return false }
        return icons.hasSuffix("Dark") || (icons.hasSuffix("Automatic") && system == "Dark")
    }

    /// On the grid of macOS icons: a tile of 824 in a canvas of 1024, with its shadow.
    static func image(dark: Bool) -> NSImage? {
        let renderer = ImageRenderer(content: ReliefLogo(size: 412, dark: dark)
            .compositingGroup() // one shadow for the whole tile, none inside it
            .shadow(color: .black.opacity(0.3), radius: 5, y: 5)
            .frame(width: 512, height: 512))
        renderer.scale = 2
        return renderer.nsImage
    }
}
