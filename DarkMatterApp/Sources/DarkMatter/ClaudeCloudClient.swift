import Foundation
import Security

/// Claude through the Messages API. Swift has no official SDK, so this uses plain HTTP.
enum ClaudeCloudClient {
    struct Model: Identifiable {
        let id: String
        let name: String
        /// Server-side fallback after a safety refusal (not available on Haiku).
        let supportsFallback: Bool
    }

    static let availableModels = [
        Model(id: "claude-opus-5-6", name: "Claude Opus 5.6", supportsFallback: true),
        Model(id: "claude-sonnet-5-6", name: "Claude Sonnet 5.6", supportsFallback: true),
        Model(id: "claude-haiku-5-5", name: "Claude Haiku 5.5", supportsFallback: false)
    ]
    static let modelKey = "darkmatter.claude.model"

    static var selectedModel: String {
        get {
            let stored = UserDefaults.standard.string(forKey: modelKey) ?? ""
            return stored.isEmpty ? availableModels[0].id : stored
        }
        set { UserDefaults.standard.set(newValue, forKey: modelKey) }
    }

    static func displayName(_ id: String) -> String {
        availableModels.first { $0.id == id }?.name ?? id
    }

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static func makeRequest(
        apiKey: String,
        model: String,
        system: String?,
        messages: [GeminiCloudClient.ChatMessage],
        schema: [String: Any]? = nil
    ) throws -> URLRequest {
        var output: [String: Any] = ["effort": "medium"]
        if let schema { output["format"] = ["type": "json_schema", "schema": schema] }
        // The conversation must open with a user message.
        let turns = messages.drop { $0.role != "user" }
        var body: [String: Any] = [
            "model": model,
            "max_tokens": 16000,
            "output_config": output,
            "messages": turns.map { ["role": $0.role == "user" ? "user" : "assistant", "content": $0.text] }
        ]
        if let system, !system.isEmpty { body["system"] = system }

        var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!, timeoutInterval: 600)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        if availableModels.first(where: { $0.id == model })?.supportsFallback == true {
            request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
            body["fallbacks"] = "default"
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    static func parse(data: Data, status: Int) throws -> String {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard (200...299).contains(status) else {
            let detail = (json?["error"] as? [String: Any])?["message"] as? String ?? "HTTP \(status)"
            switch status {
            case 401: throw Failure(message: L10n.t("The Claude API key is not valid. Check it in Settings.", "La API key de Claude no es válida. Revísala en Ajustes."))
            case 429: throw Failure(message: L10n.t("Claude rate limit reached. Try again shortly.", "Límite de uso de Claude alcanzado. Intenta de nuevo en un momento.") + " (\(detail))")
            default: throw Failure(message: "Claude API (\(status)): \(detail)")
            }
        }
        guard let json, let content = json["content"] as? [[String: Any]] else {
            throw Failure(message: L10n.t("Could not read Claude's answer.", "No se pudo interpretar la respuesta de Claude."))
        }
        let stop = json["stop_reason"] as? String
        if stop == "refusal" {
            let why = (json["stop_details"] as? [String: Any])?["explanation"] as? String
            throw Failure(message: why ?? L10n.t("Claude declined this request.", "Claude rechazó esta petición."))
        }
        if stop == "schema_enforcement_failed" {
            throw Failure(message: L10n.t("Claude's plan had an invalid format.", "El plan de Claude llegó con un formato inválido."))
        }
        // Text before a fallback marker is the declined model's partial answer.
        let start = content.lastIndex { $0["type"] as? String == "fallback" }.map { $0 + 1 } ?? 0
        let text = content[start...]
            .filter { $0["type"] as? String == "text" }
            .compactMap { $0["text"] as? String }
            .joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            throw Failure(message: L10n.t("Claude returned an empty answer.", "Claude devolvió una respuesta vacía."))
        }
        if stop == "max_tokens" { return text + "\n\n" + L10n.t("[Answer cut off at the length limit]", "[Respuesta cortada por el límite de longitud]") }
        return text
    }

    static func send(system: String?, messages: [GeminiCloudClient.ChatMessage], schema: [String: Any]? = nil) async throws -> String {
        guard let key = SecureKeyStore.claude.load() else {
            throw Failure(message: L10n.t("No Claude API key is set in Settings.", "No hay una API key de Claude configurada en Settings."))
        }
        let request = try makeRequest(apiKey: key, model: selectedModel, system: system, messages: messages, schema: schema)
        let (data, response) = try await URLSession.shared.data(for: request)
        return try parse(data: data, status: (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    static let planSchema: [String: Any] = {
        let step: [String: Any] = [
            "type": "object",
            "properties": [
                "step": ["type": "integer"],
                "objective": ["type": "string"],
                "allowedTools": ["type": "array", "items": ["type": "string"]],
                "contextSummary": ["type": "string"],
                "doneCriteria": ["type": "string"]
            ],
            "required": ["step", "objective", "allowedTools", "contextSummary", "doneCriteria"],
            "additionalProperties": false
        ]
        return [
            "type": "object",
            "properties": ["summaryForUser": ["type": "string"], "steps": ["type": "array", "items": step]],
            "required": ["summaryForUser", "steps"],
            "additionalProperties": false
        ]
    }()
}

/// One secret in the real macOS Keychain. The value is cached so macOS asks for access at most once per launch.
final class SecureKeyStore: @unchecked Sendable {
    // Tests never touch the user's own keys.
    static let claude = SecureKeyStore(account: "claude_api_key", inMemory: AgentStore.isRunningTests)
    static let gemini = SecureKeyStore(account: "gemini_api_key", inMemory: AgentStore.isRunningTests)

    private let account: String
    private let inMemory: Bool
    private let lock = NSLock()
    private var cached: String?

    init(account: String, inMemory: Bool = false) {
        self.account = account
        self.inMemory = inMemory
    }

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.darkmatter.studio",
         kSecAttrAccount as String: account]
    }

    /// Looks up attributes only, which never triggers an access prompt.
    var hasKey: Bool {
        if inMemory { return load() != nil }
        var q = query
        q[kSecReturnAttributes as String] = true
        return SecItemCopyMatching(q as CFDictionary, nil) == errSecSuccess
    }

    func load() -> String? {
        lock.lock()
        defer { lock.unlock() }
        if inMemory { return cached }
        if let cached { return cached }
        var q = query
        q[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data, let value = String(data: data, encoding: .utf8), !value.isEmpty else { return nil }
        cached = value
        return value
    }

    func save(_ raw: String) -> Bool {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return false }
        lock.lock()
        defer { lock.unlock() }
        if inMemory { cached = value; return true }
        let data = [kSecValueData as String: Data(value.utf8)]
        var status = SecItemUpdate(query as CFDictionary, data as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query.merging(data) { $1 } as CFDictionary, nil)
        }
        if status == errSecSuccess { cached = value }
        return status == errSecSuccess
    }

    func delete() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if inMemory { cached = nil; return true }
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { return false }
        cached = nil
        return true
    }
}

/// Cloud service used for direct chat or as the hybrid planner.
enum CloudProvider: String, CaseIterable, Identifiable {
    case gemini, claude

    static let plannerKey = "dm_hybrid_planner"
    static var hybridPlanner: CloudProvider {
        CloudProvider(rawValue: UserDefaults.standard.string(forKey: plannerKey) ?? "") ?? .gemini
    }

    var id: String { rawValue }
    var name: String { self == .gemini ? "Gemini" : "Claude" }

    var hasKey: Bool {
        self == .gemini ? GeminiCloudClient.hasAPIKey : SecureKeyStore.claude.hasKey
    }

    var replyLabel: String {
        self == .gemini ? "Gemini · \(GeminiCloudClient.selectedModel)" : ClaudeCloudClient.displayName(ClaudeCloudClient.selectedModel)
    }

    func chat(history: [GeminiCloudClient.ChatMessage], userMessage: String, system: String) async throws -> String {
        switch self {
        case .gemini:
            return try await GeminiCloudClient.sendChat(history: history, userMessage: userMessage, systemInstruction: system)
        case .claude:
            return try await ClaudeCloudClient.send(system: system, messages: history + [.init(role: "user", text: userMessage)])
        }
    }

    func plan(userMessage: String, history: String, connectedTools: String = "") async throws -> HybridPlan {
        switch self {
        case .gemini:
            return try await HybridOrchestrator(model: GeminiCloudClient.selectedModel)
                .plan(userMessage: userMessage, history: history, apiKey: GeminiCloudClient.apiKey ?? "", connectedTools: connectedTools)
        case .claude:
            let text = try await ClaudeCloudClient.send(
                system: HybridOrchestrator.systemPrompt(),
                messages: [.init(role: "user", text: HybridOrchestrator.planInput(userMessage: userMessage, history: history, connectedTools: connectedTools))],
                schema: ClaudeCloudClient.planSchema
            )
            return try JSONDecoder().decode(HybridPlan.self, from: Data(text.utf8))
        }
    }
}
