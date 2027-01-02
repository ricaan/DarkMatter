import AppKit
import SwiftUI
import XCTest
@testable import DarkMatter

/// Tests for Phase 0.5: keep-alive policy, quit confirmation, menu bar VoiceOver accessibility,
/// draft persistence without a window, and Light/Dark + ES/EN renders.
final class MenuBarKeepAliveTests: XCTestCase {
    func testKeepAliveOptionIsOffByDefault() {
        let suite = UserDefaults(suiteName: "dm.test.keepalive.\(UUID().uuidString)")!
        XCTAssertFalse(KeepAliveSettings.isEnabled(defaults: suite))
        KeepAliveSettings.setEnabled(true, defaults: suite)
        XCTAssertTrue(KeepAliveSettings.isEnabled(defaults: suite))
    }

    func testWindowCloseAndQuitConfirmationPolicy() {
        // Off (default): closes app on last window closed, never asks before quitting.
        XCTAssertTrue(KeepAlivePolicy.shouldTerminateAfterLastWindowClosed(keepAliveEnabled: false))
        var asked = false
        let offReply = KeepAlivePolicy.terminationReply(keepAliveEnabled: false, hasRunningTask: true) {
            asked = true
            return false
        }
        XCTAssertEqual(offReply, .terminateNow)
        XCTAssertFalse(asked, "When option is off, quitting must behave exactly like today without prompting")

        // On + idle: stays alive on window close, quits immediately when user chooses Quit.
        XCTAssertFalse(KeepAlivePolicy.shouldTerminateAfterLastWindowClosed(keepAliveEnabled: true))
        let idleReply = KeepAlivePolicy.terminationReply(keepAliveEnabled: true, hasRunningTask: false) {
            asked = true
            return false
        }
        XCTAssertEqual(idleReply, .terminateNow)
        XCTAssertFalse(asked)

        // On + running task: asks before quitting and respects Cancel vs Quit Anyway.
        let cancelReply = KeepAlivePolicy.terminationReply(keepAliveEnabled: true, hasRunningTask: true) {
            asked = true
            return false
        }
        XCTAssertTrue(asked)
        XCTAssertEqual(cancelReply, .terminateCancel)

        let confirmReply = KeepAlivePolicy.terminationReply(keepAliveEnabled: true, hasRunningTask: true) {
            true
        }
        XCTAssertEqual(confirmReply, .terminateNow)
    }

    func testMenuBarStatusHasDistinctVoiceOverLabelsInSpanishAndEnglish() {
        let original = UserDefaults.standard.string(forKey: L10n.languageKey)
        defer {
            if let original {
                UserDefaults.standard.set(original, forKey: L10n.languageKey)
            } else {
                UserDefaults.standard.removeObject(forKey: L10n.languageKey)
            }
        }

        let all: [MenuBarStatus] = [.ready, .working, .needsApproval, .paused]
        for lang in [AppLanguage.spanish, AppLanguage.english] {
            UserDefaults.standard.set(lang.rawValue, forKey: L10n.languageKey)
            let values = Set(all.map(\.accessibilityValue))
            XCTAssertEqual(values.count, all.count, "Every status must have a distinct VoiceOver value in \(lang.rawValue)")
            for status in all {
                XCTAssertFalse(status.accessibilityLabel.isEmpty)
                XCTAssertFalse(status.accessibilityValue.isEmpty)
                XCTAssertFalse(status.menuTitle.isEmpty)
            }
        }

        let icon = MenuBarIcon.templateImage()
        XCTAssertTrue(icon.isTemplate)
        XCTAssertEqual(icon.size.width, 18)
        XCTAssertEqual(icon.size.height, 18)
    }

    @MainActor
    func testComposerDraftAndReturnedDraftSurviveWithoutWindow() {
        let store = AgentStore()
        store.composerDraft = "Borrador en curso"
        store.returnedDraft = "Mensaje devuelto sin ventana"
        store.absorbReturnedDraft()
        XCTAssertNil(store.returnedDraft)
        XCTAssertEqual(store.composerDraft, "Mensaje devuelto sin ventana\n\nBorrador en curso")
    }

    @MainActor
    func testMenuBarStatusDetectsPausedBackgroundSessionAndPriorityOrder() {
        let store = AgentStore()
        XCTAssertEqual(MenuBarStatus.current(for: store), .ready)

        // Background paused session (not open on screen) still reports `.paused`.
        let bgID = "bg-paused-\(UUID().uuidString.prefix(6))"
        store.coordinator.ensureSession(id: bgID, title: "BG", workspaceURL: store.workspaceURL)
        store.coordinator.updateSession(bgID) { s in
            s.paused = PauseRecord(
                request: "algo", plan: [], planWritten: false, step: 1, maxSteps: 10,
                graceGranted: false, continuations: 0, hasNewWork: false, hybridGuide: nil, files: [:]
            )
        }
        XCTAssertNil(store.paused)
        XCTAssertEqual(MenuBarStatus.current(for: store), .paused)

        // Working takes precedence over paused, and needsApproval takes precedence over working.
        store.coordinator.updateSession(bgID) { s in s.isRunning = true }
        XCTAssertEqual(MenuBarStatus.current(for: store), .working)
        store.coordinator.updateSession(bgID) { s in
            s.pendingApproval = PendingApprovalItem(id: "ap-1", callId: "c-1", toolName: "write_file", argumentsJSON: "{}")
        }
        XCTAssertEqual(MenuBarStatus.current(for: store), .needsApproval)
        store.coordinator.removeSession(bgID)
        XCTAssertEqual(MenuBarStatus.current(for: store), .ready)
    }

    @MainActor
    func testRenderMenuBarAndKeepAliveSettings() throws {
        guard let dir = ProcessInfo.processInfo.environment["DM_RENDER_DIR"], !dir.isEmpty else {
            throw XCTSkip("Set DM_RENDER_DIR")
        }
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)

        let originalLang = UserDefaults.standard.string(forKey: L10n.languageKey)
        let originalKeepAlive = KeepAliveSettings.isEnabled()
        defer {
            if let originalLang {
                UserDefaults.standard.set(originalLang, forKey: L10n.languageKey)
            } else {
                UserDefaults.standard.removeObject(forKey: L10n.languageKey)
            }
            KeepAliveSettings.setEnabled(originalKeepAlive)
        }
        KeepAliveSettings.setEnabled(true)

        func render<V: View>(_ view: V, size: CGSize, appearance: NSAppearance.Name, filename: String) throws {
            let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
            hosting.frame = NSRect(origin: .zero, size: size)
            hosting.appearance = NSAppearance(named: appearance)
            hosting.layoutSubtreeIfNeeded()
            let rep = try XCTUnwrap(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
            hosting.cacheDisplay(in: hosting.bounds, to: rep)
            let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            try data.write(to: URL(fileURLWithPath: "\(dir)/\(filename)"))
        }

        let store = AgentStore()
        store.requestedSettingsCategory = "general"

        for (lang, code) in [(AppLanguage.spanish, "es"), (AppLanguage.english, "en")] {
            UserDefaults.standard.set(lang.rawValue, forKey: L10n.languageKey)
            for (appearance, scheme, theme) in [
                (NSAppearance.Name.aqua, ColorScheme.light, "light"),
                (NSAppearance.Name.darkAqua, ColorScheme.dark, "dark")
            ] {
                let menuView = VStack(spacing: 12) {
                    MenuBarMenuRenderCard(status: .ready)
                    MenuBarMenuRenderCard(status: .working)
                    MenuBarMenuRenderCard(status: .needsApproval)
                }
                .background(DMTheme.canvas)
                .environment(\.colorScheme, scheme)
                try render(menuView, size: CGSize(width: 320, height: 680), appearance: appearance, filename: "menubar-\(code)-\(theme).png")

                let settingsView = SettingsWorkspaceView(store: store, engine: store.engine)
                    .environment(\.colorScheme, scheme)
                try render(settingsView, size: CGSize(width: 880, height: 640), appearance: appearance, filename: "settings-general-\(code)-\(theme).png")
            }
        }
    }
}
