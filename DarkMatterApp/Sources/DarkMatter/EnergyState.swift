import Combine
import Foundation
import Network

/// How much room the Mac has for work that can wait.
struct EnergyConditions: Equatable {
    var lowPower = false
    var thermal: ProcessInfo.ThermalState = .nominal

    /// Running a model warms any Mac up, so "fair" is normal. From "serious" on macOS is already slowing things down.
    var isHot: Bool { thermal == .serious || thermal == .critical }
    /// Hold decoration and work nobody asked for.
    var shouldSave: Bool { lowPower || isHot }

    static var current: EnergyConditions {
        EnergyConditions(lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled, thermal: ProcessInfo.processInfo.thermalState)
    }
}

/// Follows Low Power Mode and the temperature as macOS announces them, without asking on a timer.
@MainActor
final class EnergyMonitor: ObservableObject {
    static let shared = EnergyMonitor()
    @Published private(set) var conditions: EnergyConditions
    private var watches: Set<AnyCancellable> = []

    init(conditions: EnergyConditions = .current) {
        self.conditions = conditions
        // macOS may send these from any thread.
        for name in [Notification.Name.NSProcessInfoPowerStateDidChange, ProcessInfo.thermalStateDidChangeNotification] {
            NotificationCenter.default.publisher(for: name).receive(on: DispatchQueue.main)
                .sink { [weak self] _ in MainActor.assumeIsolated { self?.update(.current) } }
                .store(in: &watches)
        }
    }

    func update(_ new: EnergyConditions) {
        if new != conditions { conditions = new }
    }
}

/// Waits for a good moment for the automatic update check: no metered network or Low Data Mode, and no need to save energy.
enum QuietMoment {
    static func allows(expensive: Bool, constrained: Bool, online: Bool, energy: EnergyConditions) -> Bool {
        online && !expensive && !constrained && !energy.shouldSave
    }

    /// True when it was already a good moment, false when it had to wait.
    @MainActor static func wait() async -> Bool {
        let monitor = NWPathMonitor()
        let moments = AsyncStream<Bool> { stream in
            // Both sources report on the main queue, so the last path is never read from two threads.
            nonisolated(unsafe) var path: NWPath?
            let report: @MainActor (EnergyConditions) -> Void = { energy in
                guard let path else { return }
                stream.yield(allows(expensive: path.isExpensive, constrained: path.isConstrained, online: path.status == .satisfied, energy: energy))
            }
            let energy = EnergyMonitor.shared.$conditions.sink { new in MainActor.assumeIsolated { report(new) } }
            monitor.pathUpdateHandler = { new in
                MainActor.assumeIsolated { path = new; report(EnergyMonitor.shared.conditions) }
            }
            stream.onTermination = { _ in monitor.cancel(); energy.cancel() }
            monitor.start(queue: .main)
        }
        var waited = false
        for await good in moments {
            if good { return !waited }
            waited = true
        }
        return false
    }
}
