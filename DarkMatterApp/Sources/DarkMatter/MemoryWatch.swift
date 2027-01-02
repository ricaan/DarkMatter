import Combine
import Dispatch
import SwiftUI

/// Offers "Save memory" when macOS says it is running out of RAM and the setting would help.
@MainActor
final class MemoryWatch: ObservableObject {
    static let neverAskKey = "dm_save_memory_never_ask"

    /// What can help: the limit of Qwen4, or taking the model out of memory until the next message.
    enum Help { case saveMemory, release }

    @Published var isOffering = false
    @Published private(set) var help = Help.saveMemory
    /// Accepted while a task was running: it waits for the pause.
    @Published private(set) var isApplying = false

    private var source: DispatchSourceMemoryPressure?
    private var bag: Set<AnyCancellable> = []
    private var snoozedUntil = Date.distantPast

    /// The engine only supports the limit with Qwen4.
    nonisolated static func shouldOffer(model: String, running: Bool, alreadySaving: Bool, neverAsk: Bool, snoozedUntil: Date, now: Date = Date()) -> Bool {
        running && model.lowercased().contains("qwen4") && !alreadySaving && !neverAsk && now >= snoozedUntil
    }

    /// Any other model, or Qwen4 already saving, can still leave memory.
    nonisolated static func shouldOfferRelease(model: String, running: Bool, neverAsk: Bool, snoozedUntil: Date, now: Date = Date()) -> Bool {
        running && !model.isEmpty && !neverAsk && now >= snoozedUntil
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
        guard !isOffering, !isApplying else { return }
        let d = UserDefaults.standard, never = d.bool(forKey: Self.neverAskKey)
        let model = store.engine.activeManagedModel, running = store.engine.managedRunning
        if Self.shouldOffer(model: model, running: running, alreadySaving: d.bool(forKey: EngineManager.saveMemoryKey), neverAsk: never, snoozedUntil: snoozedUntil) {
            help = .saveMemory
        } else if store.engine.isConnected, Self.shouldOfferRelease(model: model, running: running, neverAsk: never, snoozedUntil: snoozedUntil) {
            help = .release
        } else {
            return
        }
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
        whenQuiet(store) { store, paused in
            store.engine.stopEngine()
            if let paused, store.currentConvId == paused, store.paused != nil { store.resumePaused() }
        }
    }

    /// The model leaves memory. A running task stays paused: going on at once would load it again.
    func release(_ store: AgentStore) {
        isOffering = false
        snoozedUntil = Date().addingTimeInterval(30 * 60)
        whenQuiet(store) { store, _ in Task { await store.engine.releaseMemory() } }
    }

    private func whenQuiet(_ store: AgentStore, then act: @escaping @MainActor (AgentStore, String?) -> Void) {
        guard store.coordinator.anyRunning else { return act(store, nil) }
        isApplying = true
        let chat = store.isRunning && store.canPause ? store.currentConvId : nil
        if chat != nil { store.pauseGeneration() }
        Task { @MainActor [weak self, weak store] in
            // Without a task that can pause, the change waits until everything ends.
            while let store, store.coordinator.anyRunning { try? await Task.sleep(nanoseconds: 300_000_000) }
            self?.isApplying = false
            if let store { act(store, chat) }
        }
    }
}

struct MemoryOffer: ViewModifier {
    @ObservedObject var watch: MemoryWatch
    let store: AgentStore

    func body(content: Content) -> some View {
        content.alert(L10n.t("Your Mac is running low on memory", "Tu Mac se está quedando sin memoria"), isPresented: $watch.isOffering) {
            if watch.help == .saveMemory {
                Button(L10n.t("Save memory", "Ahorrar memoria")) { watch.accept(store) }
            } else {
                Button(L10n.t("Free memory", "Liberar memoria")) { watch.release(store) }
            }
            Button(L10n.t("Not now", "Ahora no"), role: .cancel) { watch.notNow() }
            Button(L10n.t("Don't ask again", "No volver a preguntar")) { watch.neverAsk() }
        } message: {
            Text(watch.help == .release ? L10n.t(
                "The model leaves memory now and loads again with your next message. If a task is running, it pauses and you continue it when you want.",
                "El modelo sale de la memoria ahora y se vuelve a cargar con tu próximo mensaje. Si hay una tarea en marcha, se pausa y la continúas cuando quieras."
            ) : L10n.t(
                "Save memory frees \(SplashCatalog.hostMemoryGB < 32 ? "about 2 GB" : "several GB"), but Qwen4 answers more slowly. The model restarts; if a task is running, it pauses and then goes on by itself. You can turn it off in Settings.",
                "Ahorrar memoria libera \(SplashCatalog.hostMemoryGB < 32 ? "unos 2 GB" : "varios GB"), pero Qwen4 responde más lento. El modelo se reinicia; si hay una tarea en marcha, se pausa y luego sigue sola. Puedes apagarlo en Ajustes."
            ))
        }
    }
}

/// The first time Qwen4 loads on a Mac with little memory: what "Save memory" does, before macOS runs out of it.
struct SaveMemoryTip: View {
    static let seenKey = "dm_save_memory_explained"
    @ObservedObject var engine: EngineManager
    let store: AgentStore
    @AppStorage(seenKey) private var seen = false
    @AppStorage(EngineManager.saveMemoryKey) private var saving = false
    @AppStorage(MemoryWatch.neverAskKey) private var neverAsk = false

    nonisolated static func applies(model: String, running: Bool, memoryGB: Int) -> Bool {
        running && memoryGB < 24 && model.lowercased().contains("qwen4")
    }

    var body: some View {
        if !seen, !saving, !neverAsk, Self.applies(model: engine.activeManagedModel, running: engine.managedRunning, memoryGB: SplashCatalog.hostMemoryGB) {
            HStack(spacing: 10) {
                Image(systemName: "memorychip").foregroundStyle(DMTheme.textSecondary).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.t("Qwen4 uses about 10 GB of this Mac's memory", "Qwen4 usa unos 10 GB de la memoria de esta Mac"))
                        .font(DMFont.demi(12.5))
                        .foregroundStyle(DMTheme.textPrimary)
                    Text(L10n.t("Save memory leaves about 2 GB more for your other apps, but it answers more slowly. You can change it in Settings.",
                                "Ahorrar memoria deja unos 2 GB más para tus otras apps, pero responde más lento. Puedes cambiarlo en Ajustes."))
                        .font(DMFont.regular(12))
                        .foregroundStyle(DMTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                Button(L10n.t("Not Now", "Ahora no")) { seen = true }
                Button(L10n.t("Save Memory", "Ahorrar memoria")) {
                    seen = true
                    store.memoryWatch.accept(store)
                }
            }
            .look { $0.buttonStyle(ReliefButtonStyle()) } classic: { $0 }
            .controlSize(.small)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(DMTheme.surface)
            .overlay(alignment: .bottom) { Rectangle().fill(DMTheme.divider).frame(height: 1) }
            .accessibilityElement(children: .contain)
        }
    }
}
