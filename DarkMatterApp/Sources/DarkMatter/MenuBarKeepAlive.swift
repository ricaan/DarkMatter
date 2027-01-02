import AppKit
import SwiftUI

enum DarkMatterWindowID {
    static let main = "darkmatter.main"
}

enum KeepAliveSettings {
    static let key = "dm_keep_alive_menu_bar"

    static func isEnabled(defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: key)
    }

    static func setEnabled(_ value: Bool, defaults: UserDefaults = .standard) {
        defaults.set(value, forKey: key)
    }
}

/// Pure, testable lifecycle policy for closing windows and quitting DarkMatter.
enum KeepAlivePolicy {
    static func shouldTerminateAfterLastWindowClosed(keepAliveEnabled: Bool) -> Bool {
        !keepAliveEnabled
    }

    static func shouldConfirmQuit(keepAliveEnabled: Bool, hasRunningTask: Bool) -> Bool {
        keepAliveEnabled && hasRunningTask
    }

    static func terminationReply(
        keepAliveEnabled: Bool,
        hasRunningTask: Bool,
        confirmQuit: () -> Bool
    ) -> NSApplication.TerminateReply {
        guard shouldConfirmQuit(keepAliveEnabled: keepAliveEnabled, hasRunningTask: hasRunningTask) else {
            return .terminateNow
        }
        return confirmQuit() ? .terminateNow : .terminateCancel
    }

    static func confirmQuitAlertTitle() -> String {
        L10n.t("Quit DarkMatter while a task is running?", "¿Salir de DarkMatter con una tarea en marcha?")
    }

    static func confirmQuitAlertMessage() -> String {
        L10n.t(
            "Quitting now will stop the active task. You can cancel and keep DarkMatter running in the menu bar.",
            "Si sales ahora, se detendrá la tarea en marcha. Puedes cancelar y dejar DarkMatter abierta en la barra de menús."
        )
    }

    static func confirmQuitButtonTitle() -> String {
        L10n.t("Quit Anyway", "Salir igualmente")
    }

    static func cancelQuitButtonTitle() -> String {
        L10n.t("Cancel", "Cancelar")
    }
}

/// High-level status displayed in the menu bar and announced by VoiceOver (never color-only).
enum MenuBarStatus: Equatable {
    case ready
    case working
    case needsApproval
    case paused

    /// Status rule across all sessions (not just the open chat):
    /// 1. Any session waiting for approval -> `.needsApproval`
    /// 2. Any session running or generating an image -> `.working`
    /// 3. Any loaded session paused (open or background) -> `.paused`
    /// 4. Otherwise -> `.ready`
    @MainActor
    static func current(for store: AgentStore) -> MenuBarStatus {
        if !store.coordinator.approvalPendingIDs.isEmpty {
            return .needsApproval
        }
        if store.coordinator.anyRunning || store.isGeneratingImage {
            return .working
        }
        if store.paused != nil || store.coordinator.hasAnyPausedSession {
            return .paused
        }
        return .ready
    }

    var shortLabel: String {
        switch self {
        case .ready: L10n.t("Ready", "Listo")
        case .working: L10n.t("Working…", "Trabajando…")
        case .needsApproval: L10n.t("Needs permission", "Esperando permiso")
        case .paused: L10n.t("Paused", "En pausa")
        }
    }

    var menuTitle: String {
        "DarkMatter · \(shortLabel)"
    }

    /// Full VoiceOver label so status is never conveyed by dot color alone.
    var accessibilityLabel: String {
        L10n.t("DarkMatter status", "Estado de DarkMatter")
    }

    var accessibilityValue: String {
        switch self {
        case .ready: L10n.t("Ready", "Listo")
        case .working: L10n.t("Working on a task", "Trabajando en una tarea")
        case .needsApproval: L10n.t("Waiting for your permission", "Esperando tu permiso")
        case .paused: L10n.t("Task paused", "Tarea en pausa")
        }
    }

    var symbolName: String {
        switch self {
        case .ready: "circle.fill"
        case .working: "sparkles"
        case .needsApproval: "hand.raised.fill"
        case .paused: "pause.circle.fill"
        }
    }

    var dotColor: Color {
        switch self {
        case .ready: DMTheme.success
        case .working: DMTheme.warning
        case .needsApproval: DMTheme.accent
        case .paused: DMTheme.textSecondary
        }
    }
}

/// Monochrome template eclipse icon for the macOS menu bar (automatically adapts to Light/Dark menu bars).
enum MenuBarIcon {
    static func templateImage(size: CGFloat = 18) -> NSImage {
        let img = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            NSColor.labelColor.setFill()
            let outer = rect.insetBy(dx: 2, dy: 2)
            let path = NSBezierPath(ovalIn: outer)
            let cut = NSRect(
                x: outer.minX + outer.width * 0.28,
                y: outer.minY + outer.height * 0.16,
                width: outer.width * 0.64,
                height: outer.height * 0.64
            )
            path.appendOval(in: cut)
            path.windingRule = .evenOdd
            path.fill()
            return true
        }
        img.isTemplate = true
        return img
    }
}

/// Configures the exact main `NSWindow` hosting `ContentView` (never `NSApp.windows.first`,
/// which can be the `MenuBarExtra` status window). Also registers the reopen handler.
struct MainWindowConfigurator: NSViewRepresentable {
    let onWindowReady: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            if let window = view.window {
                Self.configure(window)
                onWindowReady(window)
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            if let window = nsView.window {
                Self.configure(window)
                onWindowReady(window)
            }
        }
    }

    static func configure(_ window: NSWindow) {
        window.identifier = NSUserInterfaceItemIdentifier(DarkMatterWindowID.main)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.styleMask.insert(.fullSizeContentView)
        window.isMovableByWindowBackground = true
    }
}

/// Menu content shown inside `MenuBarExtra` when keep-alive is enabled.
struct DarkMatterMenuBarContent: View {
    @ObservedObject var store: AgentStore
    @ObservedObject var coordinator: ChatGenerationCoordinator
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    let appDelegate: AppDelegate

    private var status: MenuBarStatus { MenuBarStatus.current(for: store) }

    var body: some View {
        Text(status.menuTitle)
            .accessibilityLabel(status.accessibilityLabel)
            .accessibilityValue(status.accessibilityValue)
        Divider()
        Button(L10n.t("Open DarkMatter", "Abrir DarkMatter")) {
            bringMainWindowToFront()
        }
        Button(L10n.newChat) {
            store.startNew()
            bringMainWindowToFront()
        }
        Divider()
        Button(L10n.t("Settings…", "Ajustes…")) {
            NSApp.activate(ignoringOtherApps: true)
            openSettings()
        }
        .keyboardShortcut(",", modifiers: .command)
        Divider()
        Button(L10n.t("Quit DarkMatter", "Salir de DarkMatter")) {
            NSApp.terminate(nil)
        }
        .keyboardShortcut("q", modifiers: .command)
    }

    private func bringMainWindowToFront() {
        appDelegate.openMainWindow = { [openWindow] in
            NSApp.activate(ignoringOtherApps: true)
            if let existing = appDelegate.mainWindow {
                existing.makeKeyAndOrderFront(nil)
            } else {
                openWindow(id: DarkMatterWindowID.main)
            }
        }
        appDelegate.showMainWindow()
    }
}

/// Menu bar icon label that observes BOTH `store` and `coordinator` so VoiceOver status
/// updates immediately even when a background chat starts, finishes, or asks for permission.
struct DarkMatterMenuBarLabel: View {
    @ObservedObject var store: AgentStore
    @ObservedObject var coordinator: ChatGenerationCoordinator

    var body: some View {
        let status = MenuBarStatus.current(for: store)
        Image(nsImage: MenuBarIcon.templateImage())
            .accessibilityLabel(status.accessibilityLabel)
            .accessibilityValue(status.accessibilityValue)
    }
}

/// Visual preview matching the exact native `DarkMatterMenuBarContent` (no colored dot, no `⌘N`).
struct MenuBarMenuRenderCard: View {
    let status: MenuBarStatus

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(nsImage: MenuBarIcon.templateImage(size: 16))
                    .renderingMode(.template)
                    .foregroundStyle(DMTheme.textPrimary)
                    .accessibilityHidden(true)
                Text(status.menuTitle)
                    .font(DMFont.medium(13))
                    .foregroundStyle(DMTheme.textSecondary)
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(status.accessibilityLabel)
            .accessibilityValue(status.accessibilityValue)

            Divider().overlay(DMTheme.border)

            menuRow(L10n.t("Open DarkMatter", "Abrir DarkMatter"), shortcut: nil)
            menuRow(L10n.newChat, shortcut: nil)

            Divider().overlay(DMTheme.border)

            menuRow(L10n.t("Settings…", "Ajustes…"), shortcut: "⌘,")

            Divider().overlay(DMTheme.border)

            menuRow(L10n.t("Quit DarkMatter", "Salir de DarkMatter"), shortcut: "⌘Q")
        }
        .frame(width: 264)
        .background(DMTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(DMTheme.borderStrong))
        .shadow(color: .black.opacity(0.16), radius: 14, y: 6)
        .padding(20)
        .background(DMTheme.canvas)
    }

    private func menuRow(_ title: String, shortcut: String?) -> some View {
        HStack {
            Text(title)
                .font(DMFont.regular(13))
                .foregroundStyle(DMTheme.textPrimary)
            Spacer()
            if let shortcut {
                Text(shortcut)
                    .font(DMFont.regular(12))
                    .foregroundStyle(DMTheme.textMuted)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
    }
}
