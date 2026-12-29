import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.appearance = NSAppearance(named: .darkAqua)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

@main
struct DarkMatterApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var store = AgentStore()

    var body: some Scene {
        WindowGroup("DarkMatter") {
            ContentView(store: store)
                .onDisappear {
                    store.engine.shutdown()
                }
        }
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unifiedCompact(showsTitle: false))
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
