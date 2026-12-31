import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var store: AgentStore?
    private var signalSources: [DispatchSourceSignal] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        // Follow macOS system appearance (Light / Dark) automatically.
        NSApp.appearance = nil
        NSApp.activate(ignoringOtherApps: true)
        installTerminationSignals()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationWillTerminate(_ notification: Notification) {
        store?.shutdownAll()
    }

    private func installTerminationSignals() {
        for sig in [SIGTERM, SIGINT] {
            signal(sig, SIG_IGN)
            let src = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            src.setEventHandler { [weak self] in
                MainActor.assumeIsolated {
                    self?.store?.shutdownAll()
                }
                exit(0)
            }
            src.resume()
            signalSources.append(src)
        }
    }
}

@main
struct DarkMatterApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var store = AgentStore()
    /// Observed so that the menu bar changes language too.
    @AppStorage(L10n.languageKey) private var languageRaw: String = AppLanguage.system.rawValue

    var body: some Scene {
        WindowGroup("DarkMatter") {
            ContentView(store: store)
                .font(DMFont.regular(13.5))
                .onAppear {
                    appDelegate.store = store
                    if let window = NSApp.windows.first {
                        window.isOpaque = false
                        window.backgroundColor = .clear
                        window.titlebarAppearsTransparent = true
                        window.titleVisibility = .hidden
                        window.styleMask.insert(.fullSizeContentView)
                        window.isMovableByWindowBackground = true
                    }
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1320, height: 820)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("\(L10n.settings)…") { store.showSettings = true }
                    .keyboardShortcut(",", modifiers: .command)
            }
            CommandGroup(replacing: .newItem) {
                Button(L10n.newChat) { store.newChat() }
                    .keyboardShortcut("n", modifiers: .command)
                Button("\(L10n.attachWorkspace)…") { store.pickWorkspace() }
                    .keyboardShortcut("o", modifiers: .command)
            }
            CommandGroup(after: .sidebar) {
                Button(L10n.togglePanel) {
                    store.showInspector.toggle()
                }
                .keyboardShortcut("i", modifiers: [.command, .shift])
                Button(L10n.save) { store.saveOpenFile() }
                    .keyboardShortcut("s", modifiers: .command)
            }
        }
    }
}
