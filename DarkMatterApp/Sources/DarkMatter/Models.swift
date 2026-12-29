import Foundation

enum PermissionMode: String, CaseIterable, Identifiable, Codable {
    case ask
    case auto
    case readonly

    var id: String { rawValue }

    var label: String {
        switch self {
        case .ask: return "Ask"
        case .auto: return "Auto"
        case .readonly: return "Read"
        }
    }

    var hint: String {
        switch self {
        case .ask: return "Asks before file writes, deletes & shell commands"
        case .auto: return "Runs file, web & shell tools autonomously"
        case .readonly: return "Web search & file inspection only"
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
}

enum EnginePreset: String, CaseIterable, Identifiable, Codable {
    case m4Chat = "m4_16gb_chat"
    case m4Fast = "m4_16gb_fast"
    case m4Quiet = "m4_16gb_quiet"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .m4Chat:  return "M4 16GB Chat & Tools (Auto experts, 48K)"
        case .m4Fast:  return "M4 16GB Fast (No thinking, 48K)"
        case .m4Quiet: return "M4 16GB Quiet (75% GPU share, 48K)"
        }
    }
}

enum ApprovalDecision {
    case allowOnce
    case allowTurn
    case deny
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

struct WebSource: Identifiable, Codable, Equatable {
    var id: String = UUID().uuidString
    var title: String
    var url: String
    var snippet: String
}

struct ToolCallItem: Identifiable, Equatable {
    let id: String
    let name: String
    let argumentsJSON: String
    var ok: Bool? = nil
    var summary: String = "Running…"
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
    var expanded: Bool = false
}

struct PendingApprovalItem: Identifiable {
    let id: String
    let callId: String
    let toolName: String
    let argumentsJSON: String
}

enum MessageRole: String, Codable {
    case user
    case assistant
}

struct UIMessage: Identifiable {
    let id: String
    let role: MessageRole
    var text: String
    var reasoning: String
    var reasoningExpanded: Bool
    var toolCalls: [ToolCallItem]
    var metricsText: String?
    var isStreaming: Bool
    var errorText: String?
    var startedAt: Date?
    var elapsedSeconds: Int?
    var activityExpanded: Bool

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
        activityExpanded: Bool = false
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
}

struct ConversationSummary: Identifiable, Codable, Equatable {
    let id: String
    var title: String
    var updatedAt: Date
    var workspacePath: String
    var messageCount: Int
}

struct SavedMessage: Codable {
    var role: String
    var content: String?
    var reasoning_content: String?
    var tool_calls: [SavedToolCall]?
    var tool_call_id: String?
    var name: String?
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

struct ConversationRecord: Codable {
    var id: String
    var title: String
    var updatedAt: Date
    var workspacePath: String
    var messages: [SavedMessage]
}
