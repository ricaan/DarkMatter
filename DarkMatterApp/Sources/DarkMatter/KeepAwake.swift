import Foundation

/// Abstraction over `ProcessInfo.beginActivity` / `endActivity` so tests stay deterministic
/// without holding real macOS sleep assertions during `swift test`.
protocol SleepActivityProvider: AnyObject {
    func begin(reason: String) -> NSObjectProtocol
    func end(_ token: NSObjectProtocol)
}

final class ProcessInfoSleepActivityProvider: SleepActivityProvider {
    func begin(reason: String) -> NSObjectProtocol {
        ProcessInfo.processInfo.beginActivity(
            options: [.idleSystemSleepDisabled, .suddenTerminationDisabled],
            reason: reason
        )
    }

    func end(_ token: NSObjectProtocol) {
        ProcessInfo.processInfo.endActivity(token)
    }
}

final class NoOpSleepActivityProvider: SleepActivityProvider {
    func begin(reason: String) -> NSObjectProtocol { NSObject() }
    func end(_ token: NSObjectProtocol) {}
}

/// Keeps the Mac awake only while DarkMatter has active or queued work.
/// If all running tasks are blocked waiting for user approval, releases the assertion
/// after `approvalTimeout` (default 10 minutes) and re-acquires it once the user responds.
@MainActor
final class KeepAwakeManager {
    nonisolated static let defaultApprovalTimeout: TimeInterval = 600 // 10 minutes

    private let provider: SleepActivityProvider
    private let approvalTimeout: TimeInterval
    private var token: NSObjectProtocol?
    private var approvalTimerTask: Task<Void, Never>?

    private(set) var isAwake: Bool = false

    init(
        provider: SleepActivityProvider = ProcessInfoSleepActivityProvider(),
        approvalTimeout: TimeInterval = defaultApprovalTimeout
    ) {
        self.provider = provider
        self.approvalTimeout = approvalTimeout
    }

    deinit {
        approvalTimerTask?.cancel()
        if let token {
            provider.end(token)
        }
    }

    /// Reconciles the sleep assertion with the current coordinator and image generation state.
    func reconcile(
        runningCount: Int,
        queuedCount: Int,
        approvalPendingCount: Int,
        generatingImage: Bool
    ) {
        let hasActiveWork = runningCount > 0 || queuedCount > 0 || generatingImage
        guard hasActiveWork else {
            release()
            return
        }

        // A queued chat only keeps the Mac awake when the active slot holder can actually make progress.
        // If every non-queued running task is blocked waiting for user approval (even with other chats queued behind it),
        // nothing can progress, so apply the approval-wait timeout.
        let runnableCount = max(0, runningCount - queuedCount)
        let canProgress = generatingImage || (runnableCount > approvalPendingCount)

        if !canProgress {
            if approvalTimerTask == nil {
                acquire()
                let delay = approvalTimeout
                approvalTimerTask = Task { @MainActor [weak self] in
                    let ns = UInt64(max(0, delay) * 1_000_000_000)
                    try? await Task.sleep(nanoseconds: ns)
                    guard !Task.isCancelled, let self else { return }
                    self.releaseTokenOnly()
                }
            }
        } else {
            approvalTimerTask?.cancel()
            approvalTimerTask = nil
            acquire()
        }
    }

    func release() {
        approvalTimerTask?.cancel()
        approvalTimerTask = nil
        releaseTokenOnly()
    }

    private func acquire() {
        guard token == nil else { return }
        token = provider.begin(reason: "DarkMatter active agent task")
        isAwake = true
    }

    private func releaseTokenOnly() {
        guard let current = token else { return }
        provider.end(current)
        token = nil
        isAwake = false
    }
}
