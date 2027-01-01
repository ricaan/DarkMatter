import Combine
import Dispatch
import SwiftUI

/// Offers "Save memory" when macOS says it is running out of RAM and the setting would help.
@MainActor
final class MemoryWatch: ObservableObject {
    static let neverAskKey = "dm_save_memory_never_ask"

    @Published var isOffering = false
    /// Accepted while a task was running: it waits for the pause.
    @Published private(set) var isApplying = false

    private var source: DispatchSourceMemoryPressure?
    private var bag: Set<AnyCancellable> = []
    private var snoozedUntil = Date.distantPast

    /// The engine only supports the limit with Qwen4.
    nonisolated static func shouldOffer(model: String, running: Bool, alreadySaving: Bool, neverAsk: Bool, snoozedUntil: Date, now: Date = Date()) -> Bool {
        running && model.lowercased().contains("qwen4") && !alreadySaving && !neverAsk && now >= snoozedUntil
    }

    func start(_ store: AgentStore) {
        guard source == nil else { return }
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self, weak store] in
            MainActor.assumeIsolated { if let store { self?.pressureRose(store) } }
        }
        source.resume()
        self.source = source
        store.engine.$memoryPressure
            .removeDuplicates()
            .filter { ["warning", "warn", "critical"].contains($0.lowercased()) }
            .sink { [weak self, weak store] _ in if let store { self?.pressureRose(store) } }
            .store(in: &bag)
    }

    func pressureRose(_ store: AgentStore) {
        let d = UserDefaults.standard
        guard !isOffering, !isApplying, Self.shouldOffer(
            model: store.engine.activeManagedModel, running: store.engine.managedRunning,
            alreadySaving: d.bool(forKey: EngineManager.saveMemoryKey), neverAsk: d.bool(forKey: Self.neverAskKey),
            snoozedUntil: snoozedUntil
        ) else { return }
        isOffering = true
    }

    func notNow() {
        isOffering = false
        snoozedUntil = Date().addingTimeInterval(30 * 60)
    }

    func neverAsk() {
        isOffering = false
        UserDefaults.standard.set(true, forKey: Self.neverAskKey)
    }

    /// Restarts the engine with the limit. A running task is paused first and then goes on by itself.
    func accept(_ store: AgentStore) {
        isOffering = false
        UserDefaults.standard.set(true, forKey: EngineManager.saveMemoryKey)
        guard store.coordinator.anyRunning else {
            store.engine.stopEngine()
            return
        }
        isApplying = true
        let chat = store.isRunning && store.canPause ? store.currentConvId : nil
        if chat != nil { store.pauseGeneration() }
        Task { @MainActor [weak self, weak store] in
            // Without a task that can pause, the change waits until everything ends.
            while let store, store.coordinator.anyRunning { try? await Task.sleep(nanoseconds: 300_000_000) }
            self?.isApplying = false
            guard let store else { return }
            store.engine.stopEngine()
            if let chat, store.currentConvId == chat, store.paused != nil { store.resumePaused() }
        }
    }
}

struct MemoryOffer: ViewModifier {
    @ObservedObject var watch: MemoryWatch
    let store: AgentStore

    func body(content: Content) -> some View {
        content.alert(L10n.t("Your Mac is running low on memory", "Tu Mac se está quedando sin memoria"), isPresented: $watch.isOffering) {
            Button(L10n.t("Save memory", "Ahorrar memoria")) { watch.accept(store) }
            Button(L10n.t("Not now", "Ahora no"), role: .cancel) { watch.notNow() }
            Button(L10n.t("Don't ask again", "No volver a preguntar")) { watch.neverAsk() }
        } message: {
            Text(L10n.t(
                "Save memory frees \(SplashCatalog.hostMemoryGB < 32 ? "about 2 GB" : "several GB"), but Qwen4 answers more slowly. The model restarts; if a task is running, it pauses and then goes on by itself. You can turn it off in Settings.",
                "Ahorrar memoria libera \(SplashCatalog.hostMemoryGB < 32 ? "unos 2 GB" : "varios GB"), pero Qwen4 responde más lento. El modelo se reinicia; si hay una tarea en marcha, se pausa y luego sigue sola. Puedes apagarlo en Ajustes."
            ))
        }
    }
}
