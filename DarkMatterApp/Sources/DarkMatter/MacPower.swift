import Foundation

/// Limits that grow with the Mac and the model. On a Mac under 32 GB everything stays as measured on an M4 with 16 GB.
enum MacPower {
    /// A window from here on gets longer answers, more steps and longer notes.
    static let largeWindow = 131_072

    /// Context to ask the engine for. It serves less if the memory does not hold it, and reports what it serves.
    /// - Parameter modelGB: size on disk, nil when unknown.
    static func contextTokens(_ level: ReasoningLevel, model: String, modelGB: Double?, memoryGB: Int = SplashCatalog.hostMemoryGB) -> Int {
        let base = level.serverContextTokens
        guard memoryGB >= 32, let modelGB else { return base }
        let free = Double(memoryGB) * 0.8 - modelGB
        let factor = free >= 40 ? 4 : free >= 12 ? 2 : 1
        // Past its native window a model changes its answers, so only the families made for 1M go over 128K.
        let id = model.lowercased()
        let most = id.contains("qwen4") || id.contains("muse-glimmer") ? 262_144 : largeWindow
        return max(base, min(base * factor, most))
    }

    /// What the engine may use besides the model. Under 32 GB these are the values measured on an M4 with 16 GB.
    struct EngineRoom: Equatable {
        var diskCacheGB = 2
        /// Nil lets the engine choose, which gives the table as much as the memory leaves.
        var tableMemory: String? = "64M"
        var expertGB = 2
        var imagePixels = 786_432
        var detailedImagePixels = 1_048_576
    }

    static func engineRoom(memoryGB: Int = SplashCatalog.hostMemoryGB) -> EngineRoom {
        guard memoryGB >= 32 else { return EngineRoom() }
        return EngineRoom(diskCacheGB: memoryGB >= 64 ? 16 : 8, tableMemory: nil, expertGB: memoryGB / 8,
                          imagePixels: 1_572_864, detailedImagePixels: 4_194_304)
    }

    static func label(_ tokens: Int) -> String { "\(tokens / 1024)K" }

    static func maxOutput(_ level: ReasoningLevel, window: Int) -> Int { level.maxOutputTokens * (window >= largeWindow ? 2 : 1) }
    static func thinkingBudget(_ level: ReasoningLevel, window: Int) -> Int? { level.thinkingBudget.map { $0 * (window >= largeWindow ? 2 : 1) } }
    static func agentSteps(window: Int) -> Int { AgentStore.maxAgentSteps * (window >= largeWindow ? 2 : 1) }
    /// Characters of each attached document that go in the message.
    static func documentCharacters(window: Int) -> Int { max(12_000, window * 3 / 8) }
    /// A long prompt is read in silence before the first word.
    static func extraSilence(promptTokens: Int) -> Int { max(0, promptTokens - 32_768) / 300 }

    /// The best installed variant this Mac can run: the largest one that fits, else the first.
    static func best(_ models: [SharedModelInfo], memoryGB: Int, catalog: [SplashCatalogEntry]) -> SharedModelInfo? {
        let fitting = models.filter { model in
            if let entry = catalog.first(where: { $0.modelId == model.id }) { return entry.minMemoryGB <= memoryGB }
            return Double(model.sizeBytes) / 1e9 <= Double(memoryGB) * 0.7
        }
        return fitting.max { $0.sizeBytes < $1.sizeBytes } ?? models.first
    }
}

extension AgentStore {
    func contextTokens(_ level: ReasoningLevel, model: String? = nil) -> Int {
        let id = model ?? selectedModel
        let size = engine.sharedModels.first { $0.id == id }.map { Double($0.sizeBytes) / 1e9 }
        return MacPower.contextTokens(level, model: id, modelGB: size)
    }

    func contextLabel(_ level: ReasoningLevel, model: String? = nil) -> String { MacPower.label(contextTokens(level, model: model)) }

    /// The window of the next request: the running engine's, or the one it will be started with.
    var expectedWindow: Int {
        let live = engine.liveModels.first { $0.id == selectedModel } ?? engine.liveModels.first
        if let window = live?.maxModelLen, window > 0 { return window }
        return contextTokens(autoThinking && reasoningLevel.stepIndex < ReasoningLevel.medium.stepIndex ? .medium : reasoningLevel)
    }
}
