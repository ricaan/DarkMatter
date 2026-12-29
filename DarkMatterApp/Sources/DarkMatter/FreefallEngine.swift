import AppKit
import ApplicationServices
import AVFoundation
import CoreGraphics
import Foundation
import ScreenCaptureKit
import Speech
import SwiftUI

enum FreefallMode: String, CaseIterable, Identifiable {
    case dryRun = "dry_run"
    case guide = "guide"
    case drive = "drive"

    var id: String { rawValue }
    var label: String { L10n.freefallModeLabel(rawValue) }
}

struct FreefallStepLog: Identifiable, Equatable {
    let id = UUID()
    let time: Date
    let action: String
    let detail: String
    let ok: Bool
}

struct FreefallUIElement: Equatable {
    let index: Int
    let role: String
    let title: String
    let x: Double
    let y: Double
    let w: Double
    let h: Double

    var center: CGPoint { CGPoint(x: x + w / 2, y: y + h / 2) }
    var compactLine: String {
        let label = title.isEmpty ? "" : " \"\(title.prefix(48))\""
        return "[\(index)] \(role)\(label) @(\(Int(center.x)),\(Int(center.y)))"
    }
}

struct FreefallAction: Equatable {
    let type: String // click, double_click, type_text, press_key, scroll, open_app, point, done
    let x: Double?
    let y: Double?
    let elementIndex: Int?
    let text: String?
    let key: String?
    let modifiers: [String]
    let deltaY: Int?
    let appName: String?
    let message: String
}

/// Click-through floating highlight ring used in Dry Run, Guide, and Drive modes.
@MainActor
final class FreefallOverlayController {
    private var panel: NSPanel?
    private var hideWorkItem: DispatchWorkItem?

    func showHighlight(at quartzPoint: CGPoint, label: String, duration: TimeInterval = 2.6) {
        hideWorkItem?.cancel()
        let appKitPt = Self.quartzToAppKit(quartzPoint)
        let boxSize: CGFloat = 220
        let frame = NSRect(x: appKitPt.x - boxSize / 2, y: appKitPt.y - boxSize / 2, width: boxSize, height: boxSize)

        let p: NSPanel
        if let existing = panel {
            p = existing
        } else {
            p = NSPanel(
                contentRect: frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = false
            p.level = .floating
            p.ignoresMouseEvents = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            panel = p
        }

        let host = NSHostingView(rootView: FreefallTargetRing(label: label))
        p.contentView = host
        p.setFrame(frame, display: true)
        p.orderFrontRegardless()

        let work = DispatchWorkItem { [weak self] in
            self?.dismiss()
        }
        hideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    func dismiss() {
        hideWorkItem?.cancel()
        hideWorkItem = nil
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
    }

    static func quartzToAppKit(_ p: CGPoint) -> CGPoint {
        let mainH = CGDisplayBounds(CGMainDisplayID()).height
        return CGPoint(x: p.x, y: mainH - p.y)
    }
}

private struct FreefallTargetRing: View {
    let label: String
    @State private var pulse = false

    var body: some View {
        ZStack {
            Circle()
                .stroke(DMTheme.brandGradient, lineWidth: 3)
                .frame(width: pulse ? 64 : 42, height: pulse ? 64 : 42)
                .opacity(pulse ? 0.95 : 0.65)
            Circle()
                .fill(DMTheme.accentOrange.opacity(0.22))
                .frame(width: 24, height: 24)
            Circle()
                .fill(Color.white)
                .frame(width: 7, height: 7)
            if !label.isEmpty {
                Text(label)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color(hex: 0x09090D).opacity(0.94), in: Capsule())
                    .overlay(Capsule().strokeBorder(DMTheme.brandGradient.opacity(0.7), lineWidth: 1))
                    .lineLimit(2)
                    .frame(maxWidth: 200)
                    .offset(y: 52)
            }
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 0.65).repeatForever(autoreverses: true)) {
                pulse = true
            }
        }
    }
}

/// Native Swift Freefall controller: lazy permissions, local Splash inference, double-Esc kill switch, and full teardown.
@MainActor
final class FreefallController: ObservableObject {
    @Published var mode: FreefallMode = .dryRun
    @Published var prompt: String = ""
    @Published var isRunning: Bool = false
    @Published var isListening: Bool = false
    @Published var statusText: String = ""
    @Published var steps: [FreefallStepLog] = []
    @Published var lastError: String? = nil

    // Read-only permission states (never trigger prompts until the user clicks Allow inside Freefall)
    @Published var hasAccessibility: Bool = false
    @Published var hasScreenRecording: Bool = false
    @Published var hasMicrophone: Bool = false

    private let overlay = FreefallOverlayController()
    private var runTask: Task<Void, Never>? = nil
    private var activeRunID: UUID? = nil
    private var globalKeyMonitor: Any? = nil
    private var localKeyMonitor: Any? = nil
    private var lastEscTime: Date? = nil

    // Optional voice capture — instantiated ONLY when user taps the mic inside Freefall.
    private var audioEngine: AVAudioEngine? = nil
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest? = nil
    private var recognitionTask: SFSpeechRecognitionTask? = nil

    // MARK: - Lazy Permission Checks (read-only, zero prompts on launch!)

    func refreshPermissionStatus() {
        hasAccessibility = AXIsProcessTrusted()
        hasScreenRecording = CGPreflightScreenCaptureAccess()
        let micStatus = AVCaptureDevice.authorizationStatus(for: .audio)
        hasMicrophone = (micStatus == .authorized)
    }

    func requestAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [key: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            self?.refreshPermissionStatus()
        }
    }

    func requestScreenRecording() {
        _ = CGRequestScreenCaptureAccess()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            self?.refreshPermissionStatus()
        }
    }

    func requestMicrophone() {
        AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
            SFSpeechRecognizer.requestAuthorization { _ in
                Task { @MainActor in
                    self?.hasMicrophone = granted
                    self?.refreshPermissionStatus()
                }
            }
        }
    }

    // MARK: - Voice Dictation (lazy, only active while user holds/toggles mic)

    func toggleVoice() {
        if isListening {
            stopVoice()
        } else {
            startVoice()
        }
    }

    private func startVoice() {
        refreshPermissionStatus()
        guard hasMicrophone else {
            requestMicrophone()
            return
        }
        let speechStatus = SFSpeechRecognizer.authorizationStatus()
        guard speechStatus == .authorized else {
            SFSpeechRecognizer.requestAuthorization { [weak self] status in
                Task { @MainActor in
                    if status == .authorized { self?.startVoice() }
                    else { self?.lastError = L10n.t("Speech recognition permission not granted.", "Permiso de reconocimiento de voz no concedido.") }
                }
            }
            return
        }

        let locale = L10n.isSpanish ? Locale(identifier: "es-ES") : Locale(identifier: "en-US")
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable else {
            lastError = L10n.t("Speech recognizer unavailable.", "Reconocimiento de voz no disponible.")
            return
        }

        stopVoice()
        let ae = AVAudioEngine()
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition {
            req.requiresOnDeviceRecognition = true
        }

        let input = ae.inputNode
        let fmt = input.outputFormat(forBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: fmt) { buffer, _ in
            req.append(buffer)
        }

        ae.prepare()
        do {
            try ae.start()
        } catch {
            input.removeTap(onBus: 0)
            lastError = error.localizedDescription
            return
        }

        audioEngine = ae
        recognitionRequest = req
        isListening = true
        lastError = nil

        recognitionTask = recognizer.recognitionTask(with: req) { [weak self] result, error in
            Task { @MainActor in
                if let text = result?.bestTranscription.formattedString {
                    self?.prompt = text
                }
                if error != nil || (result?.isFinal ?? false) {
                    self?.stopVoice()
                }
            }
        }
    }

    func stopVoice() {
        if let ae = audioEngine {
            if ae.isRunning { ae.stop() }
            ae.inputNode.removeTap(onBus: 0)
        }
        audioEngine = nil
        recognitionRequest?.endAudio()
        recognitionRequest = nil
        recognitionTask?.cancel()
        recognitionTask = nil
        isListening = false
    }

    // MARK: - Kill-switch (double-Esc only installed while Freefall runs!)

    private func installKillSwitch() {
        removeKillSwitch()
        let handler: (NSEvent) -> Void = { [weak self] event in
            guard event.keyCode == 53 else { return } // Esc
            Task { @MainActor in
                guard let self else { return }
                let now = Date()
                if let prev = self.lastEscTime, now.timeIntervalSince(prev) < 0.7 {
                    self.lastEscTime = nil
                    self.stopRun()
                    self.appendStep("stop", L10n.t("Stopped by double-Esc kill switch", "Detenido con doble Esc"), ok: true)
                } else {
                    self.lastEscTime = now
                }
            }
        }
        globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: handler)
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            handler(event)
            return event
        }
    }

    private func removeKillSwitch() {
        if let g = globalKeyMonitor { NSEvent.removeMonitor(g); globalKeyMonitor = nil }
        if let l = localKeyMonitor { NSEvent.removeMonitor(l); localKeyMonitor = nil }
        lastEscTime = nil
    }

    // MARK: - Start / Stop / Complete Teardown

    func start(engine: EngineManager, selectedModel: String, reasoningLevel: ReasoningLevel) {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isRunning else { return }
        guard engine.isConnected else {
            lastError = L10n.freefallNoModel
            return
        }
        refreshPermissionStatus()
        stopVoice()
        lastError = nil
        isRunning = true
        statusText = L10n.t("Reading active app…", "Leyendo app activa…")
        installKillSwitch()

        let baseURL = engine.splashURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let liveModel = engine.liveModels.first { $0.id == selectedModel } ?? engine.liveModels.first
        let modelId = liveModel?.id ?? selectedModel
        let useVision = (liveModel?.vision ?? false) && hasScreenRecording
        let activeMode = mode

        let runID = UUID()
        activeRunID = runID
        runTask = Task { [weak self] in
            await self?.runLoop(
                runID: runID,
                goal: trimmed,
                baseURL: baseURL,
                modelId: modelId,
                useVision: useVision,
                mode: activeMode,
                reasoningEffort: reasoningLevel.apiValue
            )
        }
    }

    func stopRun() {
        activeRunID = nil
        runTask?.cancel()
        runTask = nil
        removeKillSwitch()
        overlay.dismiss()
        isRunning = false
        statusText = ""
    }

    /// Guaranteed total cleanup when closing the Freefall panel or quitting DarkMatter.
    func shutdownAll() {
        stopRun()
        stopVoice()
        overlay.dismiss()
        removeKillSwitch()
    }

    private func appendStep(_ action: String, _ detail: String, ok: Bool) {
        steps.append(FreefallStepLog(time: Date(), action: action, detail: detail, ok: ok))
        if steps.count > 40 { steps = Array(steps.suffix(40)) }
    }

    // MARK: - Local Splash Computer-Use Loop

    private func runLoop(
        runID: UUID,
        goal: String,
        baseURL: String,
        modelId: String,
        useVision: Bool,
        mode: FreefallMode,
        reasoningEffort: String
    ) async {
        defer {
            if self.activeRunID == runID {
                self.activeRunID = nil
                self.isRunning = false
                self.removeKillSwitch()
                self.statusText = ""
            }
        }

        guard let endpoint = URL(string: "\(baseURL)/v1/chat/completions") else {
            lastError = "Invalid Splash endpoint."
            return
        }

        var history: [String] = []
        let maxSteps = 8

        for step in 1...maxSteps {
            if Task.isCancelled { return }
            let frontApp = NSWorkspace.shared.frontmostApplication
            let appName = frontApp?.localizedName ?? "Desktop"
            let elements = (hasAccessibility && frontApp?.bundleIdentifier != Bundle.main.bundleIdentifier)
                ? Self.readFrontmostElements(pid: frontApp?.processIdentifier ?? 0, limit: 60)
                : []
            let screenshotB64 = useVision ? await Self.captureMainDisplayJPEG() : nil

            statusText = L10n.t("Step \(step): Planning…", "Paso \(step): Planificando…")
            let elementTable = elements.isEmpty
                ? "(Accessibility not granted or current window is DarkMatter — use open_app or grant Accessibility.)"
                : elements.map(\.compactLine).joined(separator: "\n")

            let sys = """
            You are Freefall inside DarkMatter, a local macOS computer-use assistant running on Apple Silicon.
            Mode: \(mode.rawValue).
            Return ONLY a single JSON object (no markdown fences) describing the next action:
            {"type":"click|double_click|type_text|press_key|scroll|open_app|point|done","element_index":null,"x":null,"y":null,"text":null,"key":null,"modifiers":[],"delta_y":null,"app_name":null,"message":"short user-facing explanation"}
            Valid keys: return, escape, tab, space, delete, up, down, left, right, or single letter/digit.
            Valid modifiers: cmd, shift, option, control.
            Use element_index from the list when possible. Finish with {"type":"done","message":"..."} once done or if in dry_run/guide after pointing.
            """

            let userText = """
            Goal: \(goal)
            Active app: \(appName)
            Previous steps:
            \(history.isEmpty ? "(none)" : history.joined(separator: "\n"))
            Interactive elements:
            \(elementTable)
            """

            let userContent: Any
            if let b64 = screenshotB64 {
                userContent = [
                    ["type": "text", "text": userText],
                    ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64,\(b64)"]]
                ]
            } else {
                userContent = userText
            }

            let payload: [String: Any] = [
                "model": modelId,
                "messages": [
                    ["role": "system", "content": sys],
                    ["role": "user", "content": userContent]
                ],
                "temperature": 0.1,
                "max_tokens": 512,
                "reasoning_effort": reasoningEffort == "high" ? "low" : reasoningEffort
            ]

            var req = URLRequest(url: endpoint, timeoutInterval: 120)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue("Bearer darkmatter-local", forHTTPHeaderField: "Authorization")
            req.httpBody = try? JSONSerialization.data(withJSONObject: payload)

            guard let (data, resp) = try? await URLSession.shared.data(for: req),
                  !Task.isCancelled, self.activeRunID == runID,
                  let http = resp as? HTTPURLResponse, http.statusCode == 200,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let choices = json["choices"] as? [[String: Any]],
                  let msg = choices.first?["message"] as? [String: Any],
                  let rawText = msg["content"] as? String else {
                if !Task.isCancelled && self.activeRunID == runID {
                    lastError = L10n.t("Local model request failed.", "Falló la solicitud al modelo local.")
                }
                return
            }

            guard let action = Self.parseAction(from: rawText) else {
                appendStep("parse", rawText.prefix(120).description, ok: false)
                lastError = L10n.t("Model did not return a valid action JSON.", "El modelo no devolvió una acción JSON válida.")
                return
            }

            let targetPoint = Self.resolvePoint(for: action, elements: elements)

            if action.type == "done" {
                appendStep("done", action.message, ok: true)
                return
            }

            if mode == .dryRun || mode == .guide || action.type == "point" {
                if let pt = targetPoint {
                    overlay.showHighlight(at: pt, label: action.message, duration: 3.5)
                }
                appendStep("\(mode.rawValue):\(action.type)", action.message, ok: true)
                return
            }

            // DRIVE mode: execute real action safely
            if let pt = targetPoint {
                overlay.showHighlight(at: pt, label: action.message, duration: 1.6)
            }
            let executed = Self.executeDriveAction(action, point: targetPoint)
            appendStep(action.type, action.message, ok: executed)
            history.append("Step \(step): \(action.type) — \(action.message) (ok=\(executed))")
            try? await Task.sleep(nanoseconds: 550_000_000)
        }
    }

    // MARK: - Action Parsing & Execution (unit-testable!)

    nonisolated static func parseAction(from raw: String) -> FreefallAction? {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // Strip <think>...</think> blocks emitted by local reasoning models before extracting JSON.
        if let thinkRegex = try? NSRegularExpression(pattern: "<think>[\\s\\S]*?</think>", options: [.caseInsensitive]) {
            let range = NSRange(cleaned.startIndex..., in: cleaned)
            cleaned = thinkRegex.stringByReplacingMatches(in: cleaned, options: [], range: range, withTemplate: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let start = cleaned.firstIndex(of: "{"), let end = cleaned.lastIndex(of: "}") {
            cleaned = String(cleaned[start...end])
        }
        guard let data = cleaned.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = obj["type"] as? String else { return nil }
        return FreefallAction(
            type: type.lowercased(),
            x: obj["x"] as? Double ?? (obj["x"] as? Int).map(Double.init),
            y: obj["y"] as? Double ?? (obj["y"] as? Int).map(Double.init),
            elementIndex: obj["element_index"] as? Int,
            text: obj["text"] as? String,
            key: obj["key"] as? String,
            modifiers: (obj["modifiers"] as? [String]) ?? [],
            deltaY: obj["delta_y"] as? Int,
            appName: obj["app_name"] as? String,
            message: (obj["message"] as? String) ?? type
        )
    }

    nonisolated static func resolvePoint(for action: FreefallAction, elements: [FreefallUIElement]) -> CGPoint? {
        if let idx = action.elementIndex, let el = elements.first(where: { $0.index == idx }) {
            return el.center
        }
        if let x = action.x, let y = action.y {
            return CGPoint(x: x, y: y)
        }
        return nil
    }

    private static func executeDriveAction(_ action: FreefallAction, point: CGPoint?) -> Bool {
        switch action.type {
        case "open_app":
            guard let name = action.appName, !name.isEmpty else { return false }
            let searchDirs = [
                "/Applications",
                "/System/Applications",
                "/System/Applications/Utilities",
                FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path
            ]
            let appFile = name.hasSuffix(".app") ? name : "\(name).app"
            for dir in searchDirs {
                let candidate = URL(fileURLWithPath: dir).appendingPathComponent(appFile)
                if FileManager.default.fileExists(atPath: candidate.path) {
                    NSWorkspace.shared.openApplication(at: candidate, configuration: NSWorkspace.OpenConfiguration())
                    return true
                }
            }
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: name) {
                NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
                return true
            }
            return false

        case "click", "double_click":
            guard let pt = point, AXIsProcessTrusted() else { return false }
            let count = action.type == "double_click" ? 2 : 1
            for c in 1...count {
                let down = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: pt, mouseButton: .left)
                let up = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: pt, mouseButton: .left)
                down?.setIntegerValueField(.mouseEventClickState, value: Int64(c))
                up?.setIntegerValueField(.mouseEventClickState, value: Int64(c))
                down?.post(tap: .cghidEventTap)
                up?.post(tap: .cghidEventTap)
            }
            return true

        case "type_text":
            guard let text = action.text, !text.isEmpty, AXIsProcessTrusted() else { return false }
            let src = CGEventSource(stateID: .hidSystemState)
            for ch in text {
                let utf16 = Array(String(ch).utf16)
                let down = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: true)
                let up = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: false)
                down?.keyboardSetUnicodeString(stringLength: utf16.count, unicodeString: utf16)
                up?.keyboardSetUnicodeString(stringLength: utf16.count, unicodeString: utf16)
                down?.post(tap: .cghidEventTap)
                up?.post(tap: .cghidEventTap)
            }
            return true

        case "press_key":
            guard let key = action.key?.lowercased(), let code = keyCode(for: key), AXIsProcessTrusted() else { return false }
            var flags: CGEventFlags = []
            for m in action.modifiers {
                switch m.lowercased() {
                case "cmd", "command": flags.insert(.maskCommand)
                case "shift": flags.insert(.maskShift)
                case "option", "alt": flags.insert(.maskAlternate)
                case "control", "ctrl": flags.insert(.maskControl)
                default: break
                }
            }
            let src = CGEventSource(stateID: .hidSystemState)
            let down = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: true)
            let up = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: false)
            down?.flags = flags
            up?.flags = flags
            down?.post(tap: .cghidEventTap)
            up?.post(tap: .cghidEventTap)
            return true

        case "scroll":
            guard AXIsProcessTrusted() else { return false }
            let dy = Int32(action.deltaY ?? -5)
            let ev = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: dy, wheel2: 0, wheel3: 0)
            ev?.post(tap: .cghidEventTap)
            return true

        default:
            return false
        }
    }

    private static func keyCode(for key: String) -> CGKeyCode? {
        switch key {
        case "return", "enter": return 36
        case "tab": return 48
        case "space": return 49
        case "delete", "backspace": return 51
        case "escape", "esc": return 53
        case "left": return 123
        case "right": return 124
        case "down": return 125
        case "up": return 126
        case "a": return 0; case "b": return 11; case "c": return 8; case "d": return 2; case "e": return 14
        case "f": return 3; case "g": return 5; case "h": return 4; case "i": return 34; case "j": return 38
        case "k": return 40; case "l": return 37; case "m": return 46; case "n": return 45; case "o": return 31
        case "p": return 35; case "q": return 12; case "r": return 15; case "s": return 1; case "t": return 17
        case "u": return 32; case "v": return 9; case "w": return 13; case "x": return 7; case "y": return 16
        case "z": return 6
        case "0": return 29; case "1": return 18; case "2": return 19; case "3": return 20; case "4": return 21
        case "5": return 23; case "6": return 22; case "7": return 26; case "8": return 28; case "9": return 25
        default: return nil
        }
    }

    // MARK: - Accessibility Tree Reader (works even with text-only Splash models!)

    private static func readFrontmostElements(pid: pid_t, limit: Int) -> [FreefallUIElement] {
        guard pid > 0, AXIsProcessTrusted() else { return [] }
        let appEl = AXUIElementCreateApplication(pid)
        var out: [FreefallUIElement] = []
        let interestingRoles: Set<String> = [
            "AXButton", "AXTextField", "AXTextArea", "AXSearchField", "AXLink",
            "AXMenuItem", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXTab", "AXComboBox"
        ]

        func walk(_ el: AXUIElement, depth: Int) {
            if out.count >= limit || depth > 5 { return }
            var roleRef: CFTypeRef?
            AXUIElementCopyAttributeValue(el, kAXRoleAttribute as CFString, &roleRef)
            let role = (roleRef as? String) ?? ""

            if interestingRoles.contains(role) {
                var posRef: CFTypeRef?
                var sizeRef: CFTypeRef?
                AXUIElementCopyAttributeValue(el, kAXPositionAttribute as CFString, &posRef)
                AXUIElementCopyAttributeValue(el, kAXSizeAttribute as CFString, &sizeRef)
                var pos = CGPoint.zero
                var size = CGSize.zero
                if let pr = posRef { AXValueGetValue(pr as! AXValue, .cgPoint, &pos) }
                if let sr = sizeRef { AXValueGetValue(sr as! AXValue, .cgSize, &size) }
                if size.width > 4 && size.height > 4 {
                    var titleRef: CFTypeRef?
                    AXUIElementCopyAttributeValue(el, kAXTitleAttribute as CFString, &titleRef)
                    var descRef: CFTypeRef?
                    AXUIElementCopyAttributeValue(el, kAXDescriptionAttribute as CFString, &descRef)
                    let title = ((titleRef as? String) ?? (descRef as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    out.append(FreefallUIElement(index: out.count, role: role.replacingOccurrences(of: "AX", with: ""), title: title, x: pos.x, y: pos.y, w: size.width, h: size.height))
                }
            }

            var childrenRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &childrenRef) == .success,
               let kids = childrenRef as? [AXUIElement] {
                for kid in kids.prefix(40) { walk(kid, depth: depth + 1) }
            }
        }

        var winRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(appEl, kAXFocusedWindowAttribute as CFString, &winRef) == .success, let win = winRef {
            walk(win as! AXUIElement, depth: 0)
        } else {
            walk(appEl, depth: 0)
        }
        return out
    }

    // MARK: - Optional Screen Capture (ONLY when user grants Screen Recording + model has vision)

    private static func captureMainDisplayJPEG(maxEdge: CGFloat = 1280) async -> String? {
        guard CGPreflightScreenCaptureAccess() else { return nil }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first else { return nil }
            let filter = SCContentFilter(display: display, excludingWindows: [])
            let cfg = SCStreamConfiguration()
            let scale = min(1.0, maxEdge / max(CGFloat(display.width), CGFloat(display.height)))
            cfg.width = Int(CGFloat(display.width) * scale)
            cfg.height = Int(CGFloat(display.height) * scale)
            cfg.showsCursor = true
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)
            let rep = NSBitmapImageRep(cgImage: image)
            guard let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.68]) else { return nil }
            return jpeg.base64EncodedString()
        } catch {
            return nil
        }
    }
}
