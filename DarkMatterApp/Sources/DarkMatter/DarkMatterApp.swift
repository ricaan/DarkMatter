import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var store: AgentStore?
    weak var mainWindow: NSWindow?
    var openMainWindow: (() -> Void)?
    private var signalSources: [DispatchSourceSignal] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        // Follow macOS system appearance (Light / Dark) automatically.
        NSApp.appearance = nil
        NSApp.activate(ignoringOtherApps: true)
        installTerminationSignals()
        DockIcon.start()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        KeepAlivePolicy.shouldTerminateAfterLastWindowClosed(
            keepAliveEnabled: KeepAliveSettings.isEnabled()
        )
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            showMainWindow()
        }
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let hasRunning = MainActor.assumeIsolated {
            (store?.coordinator.anyRunning ?? false) || (store?.isGeneratingImage ?? false)
        }
        return KeepAlivePolicy.terminationReply(
            keepAliveEnabled: KeepAliveSettings.isEnabled(),
            hasRunningTask: hasRunning,
            confirmQuit: {
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = KeepAlivePolicy.confirmQuitAlertTitle()
                alert.informativeText = KeepAlivePolicy.confirmQuitAlertMessage()
                alert.addButton(withTitle: KeepAlivePolicy.cancelQuitButtonTitle())
                alert.addButton(withTitle: KeepAlivePolicy.confirmQuitButtonTitle())
                NSApp.activate(ignoringOtherApps: true)
                return alert.runModal() == .alertSecondButtonReturn
            }
        )
    }

    func showMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        if let existing = mainWindow, existing.identifier?.rawValue == DarkMatterWindowID.main {
            existing.makeKeyAndOrderFront(nil)
            return
        }
        if let existing = NSApp.windows.first(where: { $0.identifier?.rawValue == DarkMatterWindowID.main }) {
            mainWindow = existing
            existing.makeKeyAndOrderFront(nil)
            return
        }
        openMainWindow?()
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
    @AppStorage(WindowLayout.sidebarHiddenKey) private var sidebarHidden = false
    @AppStorage(L10n.languageKey) private var languageRaw: String = AppLanguage.system.rawValue
    @AppStorage(KeepAliveSettings.key) private var keepAliveMenuBar = false
    @Environment(\.openWindow) private var openWindow

    init() { PrivateNetwork.start() }

    var body: some Scene {
        Window("DarkMatter", id: DarkMatterWindowID.main) {
            ContentView(store: store)
                .font(DMFont.regular(13.5))
                .background(MainWindowConfigurator { window in
                    appDelegate.store = store
                    appDelegate.mainWindow = window
                    appDelegate.openMainWindow = { [openWindow] in
                        openWindow(id: DarkMatterWindowID.main)
                    }
                })
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1320, height: 820)
        .commands {
            // "Settings…" (⌘,) comes from the Settings scene below; adding one here shows it twice.
            CommandGroup(replacing: .newItem) {
                Button(L10n.newChat) {
                    store.startNew()
                    appDelegate.showMainWindow()
                }
                .keyboardShortcut("n", modifiers: .command)
                Button(L10n.t("New Work Chat", "Nuevo chat de trabajo")) {
                    store.startKind = .work
                    store.startNew()
                    appDelegate.showMainWindow()
                }
                .keyboardShortcut("n", modifiers: [.command, .option])
                Button(L10n.t("New Project…", "Nuevo proyecto…")) {
                    appDelegate.showMainWindow()
                    store.showNewProjectSheet = true
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                Button("\(L10n.attachWorkspace)…") {
                    appDelegate.showMainWindow()
                    store.pickWorkspace()
                }
                .keyboardShortcut("o", modifiers: .command)
            }
            CommandGroup(replacing: .saveItem) {
                Button(L10n.save) { store.saveOpenFile() }
                    .keyboardShortcut("s", modifiers: .command)
                    .disabled(store.openFilePath.isEmpty)
            }
            CommandGroup(replacing: .sidebar) {
                Button(sidebarHidden ? L10n.t("Show Sidebar", "Mostrar barra lateral") : L10n.t("Hide Sidebar", "Ocultar barra lateral")) { sidebarHidden.toggle() }
                    .keyboardShortcut("s", modifiers: [.command, .control])
                Button(store.showInspector ? L10n.t("Hide Panel", "Ocultar panel") : L10n.t("Show Panel", "Mostrar panel")) { store.showInspector.toggle() }
                    .keyboardShortcut("i", modifiers: [.command, .shift])
                Divider()
                Button(L10n.t("Bigger Chat Text", "Texto del chat más grande")) { DMFont.zoomChat(1) }
                    .keyboardShortcut("+", modifiers: .command)
                Button(L10n.t("Smaller Chat Text", "Texto del chat más pequeño")) { DMFont.zoomChat(-1) }
                    .keyboardShortcut("-", modifiers: .command)
                Button(L10n.t("Actual Size", "Tamaño original")) { DMFont.zoomChat(0) }
                    .keyboardShortcut("0", modifiers: .command)
                Divider()
            }
            CommandMenu(L10n.t("Chat", "Chat")) { ChatCommands(store: store) }
        }

        // SwiftUI writes this value on every update. Saving an equal one would count as a change of the
        // settings, redraw the window and start again without end.
        MenuBarExtra(isInserted: .init(get: { keepAliveMenuBar }, set: { if $0 != keepAliveMenuBar { keepAliveMenuBar = $0 } })) {
            DarkMatterMenuBarContent(store: store, coordinator: store.coordinator, appDelegate: appDelegate)
        } label: {
            DarkMatterMenuBarLabel(store: store, coordinator: store.coordinator)
        }

        Settings {
            SettingsWindow(store: store)
        }
    }
}

/// Everything the agent's buttons do, reachable from the menu bar.
private struct ChatCommands: View {
    @ObservedObject var store: AgentStore
    @AppStorage(AutoContinue.key) private var autoContinue = false
    @AppStorage(WindowLayout.sidebarHiddenKey) private var sidebarHidden = false

    var body: some View {
        Button(L10n.t("Search Chats", "Buscar chats")) { sidebarHidden = false; store.searchRequests += 1 }
            .keyboardShortcut("f", modifiers: [.command, .shift])
        Menu(L10n.t("Remove Project", "Quitar proyecto")) {
            ForEach(store.projects) { project in Button(project.name) { store.removeProject(project) } }
        }
        .disabled(store.projects.isEmpty)
        Divider()
        if store.paused != nil, !store.isRunning {
            Button(L10n.t("Continue Task", "Continuar tarea")) { store.resumePaused() }
                .keyboardShortcut(".", modifiers: .command)
        } else {
            Button(L10n.t("Pause", "Pausar")) { store.pauseGeneration() }
                .keyboardShortcut(".", modifiers: .command)
                .disabled(!store.isRunning || !store.canPause)
        }
        Button(L10n.t("Stop", "Detener")) { store.stopGeneration() }
            .keyboardShortcut(".", modifiers: [.command, .shift])
            .disabled(!store.isRunning)
        Divider()
        Menu(L10n.t("Model", "Modelo")) {
            ForEach(store.engine.sharedModels.filter(\.ready)) { model in
                Toggle(L10n.shortModelName(model.id), isOn: .init(get: { store.selectedModel == model.id }, set: { _ in
                    store.selectedModel = model.id
                    store.saveConfig()
                }))
            }
        }
        .disabled(store.isRunning)
        Picker(L10n.t("Permissions", "Permisos"), selection: $store.permissionMode) {
            ForEach(PermissionMode.allCases) { Text(L10n.modeLabel($0)).tag($0) }
        }
        Toggle(L10n.t("Auto-continue", "Autocontinuar"), isOn: $autoContinue)
        Toggle(L10n.t("Tutor Mode", "Modo tutor"), isOn: $store.tutorMode).disabled(store.isRunning)
        Button(L10n.t("Checks…", "Comprobaciones…")) { store.showChecks = true }
        Divider()
        Button(L10n.t("Move to Trash", "Mover a la Papelera")) { if let id = store.currentConvId { store.deleteConversation(id) } }
            .keyboardShortcut(.delete, modifiers: .command)
            .disabled(store.currentConvId == nil || store.sidebarSection != .chat)
    }
}

struct SettingsWindow: View {
    @ObservedObject var store: AgentStore
    @AppStorage("dm_appearance") private var appearanceRaw = AppearancePreference.system.rawValue
    @AppStorage(L10n.languageKey) private var languageRaw = AppLanguage.system.rawValue
    @AppStorage(DMTheme.Palette.orangeKey) private var orangeAccent = false
    @AppStorage(Relief.key) private var relief = false

    var body: some View {
        SettingsWorkspaceView(store: store, engine: store.engine)
            .id("\(languageRaw) \(orangeAccent) \(relief)")
            .environment(\.locale, L10n.locale)
            .preferredColorScheme((AppearancePreference(rawValue: appearanceRaw) ?? .system).colorScheme)
            .frame(width: 880, height: 640)
    }
}
