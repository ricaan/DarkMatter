import Foundation

/// Writes chats one at a time, away from the interface. Several saves of the same chat in a row write only the latest.
final class ConversationWriter: @unchecked Sendable {
    struct Job {
        let record: ConversationRecord
        let file: URL
        /// Readable copy inside the project, if the chat belongs to one.
        let transcript: URL?
    }

    private let queue = DispatchQueue(label: "darkmatter.conversations", qos: .utility)
    private let lock = NSLock()
    private var pending: [String: Job] = [:]

    private func take(_ id: String) -> Job? {
        lock.lock()
        defer { lock.unlock() }
        return pending.removeValue(forKey: id)
    }

    private func put(_ job: Job) {
        lock.lock()
        pending[job.record.id] = job
        lock.unlock()
    }

    /// During a task, after each tool.
    func later(_ job: Job, then done: @escaping @Sendable () -> Void) {
        put(job)
        queue.async { [self] in
            guard let job = take(job.record.id) else { return }
            Self.write(job)
            done()
        }
    }

    /// Returns once it is on disk, so what was waiting can never replace it.
    func now(_ job: Job) {
        _ = take(job.record.id)
        queue.sync { Self.write(job) }
    }

    /// Everything that was waiting is on disk when this returns.
    func flush() {
        queue.sync {
            lock.lock()
            let jobs = Array(pending.values)
            pending = [:]
            lock.unlock()
            jobs.forEach(Self.write)
        }
    }

    /// For a deleted chat: nothing of it is written after this returns.
    func discard(_ id: String) {
        _ = take(id)
        queue.sync {}
    }

    private static func write(_ job: Job) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(job.record) { try? data.write(to: job.file, options: .atomic) }
        guard let transcript = job.transcript else { return }
        try? FileManager.default.createDirectory(at: transcript.deletingLastPathComponent(), withIntermediateDirectories: true)
        var out = "# \(job.record.title)\n"
        for m in job.record.messages where m.role == "user" || m.role == "assistant" {
            if let text = m.content, !text.isEmpty { out += "\n## \(m.role)\n\n\(text)\n" }
        }
        try? out.write(to: transcript, atomically: true, encoding: .utf8)
    }
}
