import Foundation

enum PermissionMode: String, CaseIterable, Identifiable, Codable {
    case ask
    case auto
    case readonly

    var id: String { rawValue }

    var label: String {
        switch self {
        case .ask: return L10n.t("Ask", "Preguntar")
        case .auto: return "Auto"
        case .readonly: return L10n.t("Read", "Leer")
        }
    }

    var hint: String {
        switch self {
        case .ask: return L10n.t("Asks before file writes, deletes & shell commands", "Pregunta antes de escribir, borrar o ejecutar comandos")
        case .auto: return L10n.t("Runs file, web & shell tools autonomously", "Usa archivos, web y terminal sin preguntar")
        case .readonly: return L10n.t("Web search & file inspection only", "Solo busca en la web y lee archivos")
        }
    }
}

enum ReasoningLevel: String, CaseIterable, Identifiable, Codable {
    case off = "none"
    case minimal = "minimal"
    case low = "low"
    case medium = "medium"
    case high = "high"
    case xhigh = "xhigh"

    var id: String { rawValue }
    var apiValue: String { rawValue }

    var stepIndex: Int {
        Self.allCases.firstIndex(of: self) ?? 2
    }

    static func fromStepIndex(_ idx: Int) -> ReasoningLevel {
        let clamped = max(0, min(allCases.count - 1, idx))
        return allCases[clamped]
    }

    /// Cap sent to Splash `thinking_token_budget` (always capped so the model cannot
    /// burn its entire output window thinking and emit zero tool calls).
    var thinkingBudget: Int? {
        switch self {
        case .off:     return 0
        case .minimal: return 512
        case .low:     return 1024
        case .medium:  return 2048
        case .high:    return 3072
        case .xhigh:   return 4096
        }
    }

    var budgetLabel: String {
        switch self {
        case .off:     return "0"
        case .minimal: return "512"
        case .low:     return "1K"
        case .medium:  return "2K"
        case .high:    return "3K"
        case .xhigh:   return "4K"
        }
    }

    /// Per-request `max_tokens` output ceiling (always reserves 3K–6K headroom above thinkingBudget for tool calls).
    var maxOutputTokens: Int {
        switch self {
        case .off:     return 2048
        case .minimal: return 3072
        case .low:     return 4096
        case .medium:  return 6144
        case .high:    return 8192
        case .xhigh:   return 10240
        }
    }

    var outputLabel: String {
        "\(maxOutputTokens / 1024)K"
    }

    /// Whether Splash keeps earlier turns' reasoning tokens (`preserve_thinking`).
    var preserveThinking: Bool {
        switch self {
        case .off, .minimal, .low, .medium: return false
        case .high, .xhigh: return true
        }
    }

    /// Recommended Splash `--max-context` window for this tier on M4 16GB (NVFP4 + SSD spill).
    var serverContextLabel: String {
        switch self {
        case .off, .minimal, .low: return "32K"
        case .medium:              return "48K"
        case .high:                return "64K"
        case .xhigh:               return "96K"
        }
    }

    var serverContextTokens: Int {
        switch self {
        case .off, .minimal, .low: return 32768
        case .medium:              return 49152
        case .high:                return 65536
        case .xhigh:               return 98304
        }
    }

    /// Soft compaction threshold (never exceeds 78% of the live server window).
    var softCompactionTokens: Int {
        switch self {
        case .off:     return 16384
        case .minimal: return 24576
        case .low:     return 28672
        case .medium:  return 40960
        case .high:    return 53248
        case .xhigh:   return 78643
        }
    }

    var symbol: String {
        switch self {
        case .off:     return "bolt.fill"
        case .minimal: return "hare.fill"
        case .low:     return "brain"
        case .medium:  return "brain"
        case .high:    return "brain.head.profile"
        case .xhigh:   return "sparkles"
        }
    }
}

enum EnginePreset: String, CaseIterable, Identifiable, Codable {
    case m4Chat = "m4_16gb_chat"
    case m4Fast = "m4_16gb_fast"
    case m4Quiet = "m4_16gb_quiet"
    case m4Vision = "m4_16gb_vision"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .m4Chat:   return L10n.t("Balanced (images and fast text)", "Equilibrado (imágenes y texto rápido)")
        case .m4Fast:   return L10n.t("Fast text (no images or thinking, 24K)", "Texto rápido (sin imágenes ni razonamiento, 24K)")
        case .m4Quiet:  return L10n.t("Quiet (images, 75% GPU)", "Silencioso (imágenes, 75% de GPU)")
        case .m4Vision: return L10n.t("Detailed images", "Imágenes con detalle")
        }
    }

    var enablesVision: Bool { self != .m4Fast }
}

enum ApprovalDecision {
    case allowOnce
    case allowTurn
    /// Connected tools only: do not ask again for this action.
    case allowAlways
    case deny
}

/// Origin of a conversation action: the local Mac window or a remote controller.
enum ChatActionOrigin: String, Codable, Equatable, Sendable {
    case window
    case remote
}

/// Outcome of an action addressed to a specific conversation by ID.
enum ChatActionResult: Equatable, Sendable {
    /// The action was applied.
    case done
    /// The conversation does not exist or was deleted.
    case notFound
    /// The conversation's workspace folder no longer exists on disk.
    case folderMissing
    /// The target state (pending approval or pause) is no longer current.
    case stale
    /// The action cannot be performed right now.
    case unavailable
}

enum InspectorTab: String, CaseIterable, Identifiable {
    case editor
    case changes
    case engine

    var id: String { rawValue }

    var label: String {
        switch self {
        case .editor: return "Editor"
        case .changes: return "Changes"
        case .engine: return "Engine"
        }
    }
}

struct PlanStep: Identifiable, Codable, Equatable {
    var id: String = UUID().uuidString
    var title: String
    var status: String // pending, in_progress, done, failed, skipped
}

struct ModelAlert: Identifiable, Equatable {
    enum Severity: String, Equatable {
        case warning
        case critical
    }
    enum ActionKind: String, Equatable {
        case stop
    }
    let id: String
    let severity: Severity
    let title: String
    let message: String
    var action: ActionKind? = nil
}

struct WebSource: Identifiable, Codable, Equatable {
    var id: String = UUID().uuidString
    var title: String
    var url: String
    var snippet: String
}

struct ToolCallItem: Identifiable, Equatable {
    /// Name for the user. Connected services show their own names instead of the internal ones.
    var shownName: String { MCPManager.shownName(name, arguments: argumentsJSON) }
    let id: String
    let name: String
    let argumentsJSON: String
    var ok: Bool? = nil
    var summary: String = L10n.t("Running…", "Ejecutando…")
    var durationMs: Int? = nil
    var diff: String? = nil
    var changedPath: String? = nil
    var changeKind: String? = nil
    var sources: [WebSource] = []
    var command: String? = nil
    var stdout: String? = nil
    var stderr: String? = nil
    var exitCode: Int? = nil
    var errorText: String? = nil
    var pdfPath: String? = nil
    var imagePath: String? = nil
    var expanded: Bool = false
}

struct PendingApprovalItem: Identifiable {
    let id: String
    let callId: String
    let toolName: String
    let argumentsJSON: String
    /// Set when the tool belongs to a connected service.
    var connected: MCPCallInfo? = nil
    var alwaysAsks: Bool { ToolEngine.alwaysAsks(toolName) }
}

enum MessageRole: String, Codable {
    case user
    case assistant
}

struct UIMessage: Identifiable {
    var replyModelLabel: String? = nil
    let id: String
    let role: MessageRole
    var text: String
    var reasoning: String
    var reasoningExpanded: Bool
    var toolCalls: [ToolCallItem]
    /// What the agent said it was doing before each group of tools.
    var notes: [String] = []
    /// The latest plan written in this answer.
    var plan: [PlanStep] = []
    var metricsText: String?
    var isStreaming: Bool
    var errorText: String?
    var startedAt: Date?
    var elapsedSeconds: Int?
    var activityExpanded: Bool
    var imageThumbnails: [Data]
    var timestamp: Date?
    var endedAt: Date?

    init(
        id: String = UUID().uuidString,
        role: MessageRole,
        text: String = "",
        reasoning: String = "",
        reasoningExpanded: Bool = false,
        toolCalls: [ToolCallItem] = [],
        metricsText: String? = nil,
        isStreaming: Bool = false,
        errorText: String? = nil,
        startedAt: Date? = nil,
        elapsedSeconds: Int? = nil,
        activityExpanded: Bool = false,
        imageThumbnails: [Data] = [],
        timestamp: Date? = Date(),
        endedAt: Date? = nil
    ) {
        self.id = id
        self.role = role
        self.text = text
        self.reasoning = reasoning
        self.reasoningExpanded = reasoningExpanded
        self.toolCalls = toolCalls
        self.metricsText = metricsText
        self.isStreaming = isStreaming
        self.errorText = errorText
        self.startedAt = startedAt
        self.elapsedSeconds = elapsedSeconds
        self.activityExpanded = activityExpanded
        self.imageThumbnails = imageThumbnails
        self.timestamp = timestamp
        self.endedAt = endedAt
    }
}

struct FileChangeRecord: Identifiable, Equatable {
    let id: String
    let path: String
    let kind: String // created, modified, deleted
    let diff: String
    let updatedAt: Date
}

struct FileNode: Identifiable, Hashable {
    var id: String { path }
    let name: String
    let path: String
    let isDirectory: Bool
    let sizeBytes: Int64
    var children: [FileNode]?
}

struct ArtifactItem: Identifiable, Equatable {
    var id: String { path }
    let title: String
    let path: String
    let updatedAt: Date
}

struct SharedModelInfo: Identifiable, Equatable {
    let id: String
    let source: String // "Splash Ready" | "HF Cache"
    let path: String
    let sizeBytes: Int64
    let sizeHuman: String
    let ready: Bool
    let supportsNVFP4: Bool
    let supportsPLE: Bool
}

struct LiveModelInfo: Identifiable, Equatable {
    let id: String
    let maxModelLen: Int?
    let vision: Bool
    var reasoning: Bool = false
}

struct ConversationSummary: Identifiable, Codable, Equatable {
    let id: String
    var title: String
    var updatedAt: Date
    var workspacePath: String
    var messageCount: Int
    var isPaused = false
    /// The last plan the agent wrote in this chat, to offer what is left of it.
    var plan: [PlanStep]? = nil
}

struct SavedMessage: Codable {
    var role: String
    var content: String?
    var reasoning_content: String?
    var tool_calls: [SavedToolCall]?
    var tool_call_id: String?
    var name: String?
    var image_data_urls: [String]?
    var timestamp: Date? = nil
    var started_at: Date? = nil
}

struct SavedToolCall: Codable {
    struct FunctionCall: Codable {
        var name: String
        var arguments: String
    }
    var id: String
    var type: String
    var function: FunctionCall
}

enum SidebarSection: String, CaseIterable, Identifiable {
    case chat
    case performance
    case documents
    case workspace
    case classes

    var id: String { rawValue }
}

struct ClassMaterial: Identifiable, Codable, Equatable {
    var id: String = UUID().uuidString
    var filename: String
    var subfolder: String      // Relative subfolder inside materials/, e.g. "" or "NLP/Week 1"
    var storedPath: String     // Inside <classDir>/materials/...
    var indexPath: String      // Inside <classDir>/index/...
    var kind: String           // "pdf" | "pptx" | "docx" | "text"
    var sizeBytes: Int64
    var unitCount: Int         // pages / slides / lines
    var charCount: Int
    var addedAt: Date

    var displayPath: String {
        subfolder.isEmpty ? filename : "\(subfolder)/\(filename)"
    }

    init(
        id: String = UUID().uuidString,
        filename: String,
        subfolder: String = "",
        storedPath: String,
        indexPath: String,
        kind: String,
        sizeBytes: Int64,
        unitCount: Int,
        charCount: Int,
        addedAt: Date
    ) {
        self.id = id
        self.filename = filename
        self.subfolder = subfolder
        self.storedPath = storedPath
        self.indexPath = indexPath
        self.kind = kind
        self.sizeBytes = sizeBytes
        self.unitCount = unitCount
        self.charCount = charCount
        self.addedAt = addedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        filename = try c.decode(String.self, forKey: .filename)
        subfolder = try c.decodeIfPresent(String.self, forKey: .subfolder) ?? ""
        storedPath = try c.decode(String.self, forKey: .storedPath)
        indexPath = try c.decode(String.self, forKey: .indexPath)
        kind = try c.decode(String.self, forKey: .kind)
        sizeBytes = try c.decode(Int64.self, forKey: .sizeBytes)
        unitCount = try c.decode(Int.self, forKey: .unitCount)
        charCount = try c.decode(Int.self, forKey: .charCount)
        addedAt = try c.decode(Date.self, forKey: .addedAt)
    }
}

struct ClassFolder: Identifiable, Codable, Equatable {
    var id: String = UUID().uuidString
    var name: String
    var code: String           // Optional e.g. "BIO-101"
    var colorHex: UInt32
    var folderPath: String     // Dedicated directory on disk
    var subfolders: [String]   // Relative subfolder paths e.g. ["NLP", "NLP/Week 1"]
    var materials: [ClassMaterial]
    var createdAt: Date

    init(
        id: String = UUID().uuidString,
        name: String,
        code: String = "",
        colorHex: UInt32,
        folderPath: String,
        subfolders: [String] = [],
        materials: [ClassMaterial] = [],
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.code = code
        self.colorHex = colorHex
        self.folderPath = folderPath
        self.subfolders = subfolders
        self.materials = materials
        self.createdAt = createdAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        name = try c.decode(String.self, forKey: .name)
        code = try c.decodeIfPresent(String.self, forKey: .code) ?? ""
        colorHex = try c.decode(UInt32.self, forKey: .colorHex)
        folderPath = try c.decode(String.self, forKey: .folderPath)
        subfolders = try c.decodeIfPresent([String].self, forKey: .subfolders) ?? []
        materials = try c.decodeIfPresent([ClassMaterial].self, forKey: .materials) ?? []
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
    }
}

struct PerformanceRunRecord: Identifiable, Codable, Equatable {
    var id: String = UUID().uuidString
    var timestamp: Date
    var model: String
    var tokPerSec: Double
    var ttftMs: Int
    var tokens: Int
    var reasoningEffort: String
    var elapsedSecs: Int
    var cacheHitRate: Double?
}

struct DocumentHistoryItem: Identifiable, Codable, Equatable {
    var id: String = UUID().uuidString
    var title: String
    var path: String          // Absolute path on disk
    var relativePath: String  // Path relative to workspace if known
    var workspaceName: String
    var kind: String          // "pdf" | "artifact" | "file"
    var sizeBytes: Int64
    var createdAt: Date
}

struct ConversationRecord: Codable {
    var chainId: String? = nil
    var id: String
    var title: String
    var updatedAt: Date
    var workspacePath: String
    var messages: [SavedMessage]
    var paused: PauseRecord? = nil
    var tutor: Bool? = nil
    var pendingFollowUps: [SavedFollowUp]? = nil
}
