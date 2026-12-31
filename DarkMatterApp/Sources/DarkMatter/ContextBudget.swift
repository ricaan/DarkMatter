import Foundation

/// Guarantees that no request sent to Splash exceeds the real context window of the running engine.
enum ContextBudget {
    /// Real window: what the engine reports, else what we launched it with, else a conservative guess.
    /// The reasoning level is only a wish: changing it does not resize a running engine.
    static func window(reported: Int?, managedLabel: String, level: ReasoningLevel) -> Int {
        if let reported, reported > 0 { return reported }
        if let managed = parseLabel(managedLabel) { return managed }
        return min(level.serverContextTokens, 32768)
    }

    /// Window to show in the UI: the running engine's, or the level's while no engine is up.
    static func displayWindow(reported: Int?, level: ReasoningLevel) -> Int {
        if let reported, reported > 0 { return reported }
        return level.serverContextTokens
    }

    /// "48K" → 49152 (Splash uses K = 1024).
    static func parseLabel(_ label: String) -> Int? {
        let t = label.trimmingCharacters(in: .whitespaces).uppercased()
        if t.hasSuffix("K"), let n = Int(t.dropLast()), n > 0 { return n * 1024 }
        if let n = Int(t), n > 0 { return n }
        return nil
    }

    static func safetyMargin(window: Int) -> Int { max(256, window / 50) }

    /// Largest prompt allowed, leaving room for the answer.
    static func promptLimit(window: Int, maxOutput: Int) -> Int {
        window - min(maxOutput, window / 4) - safetyMargin(window: window)
    }

    static func scaled(_ estimate: Int, by scale: Double) -> Int {
        Int((Double(estimate) * scale).rounded(.up))
    }

    /// Correction learned from the `prompt_tokens` the engine reports. Never lowers the estimate.
    static func calibratedScale(observed: Int, estimated: Int) -> Double {
        guard observed > 0, estimated > 0 else { return 1 }
        return min(3, max(1, Double(observed) / Double(estimated)))
    }

    /// Digits usually cost one token each in Qwen/Gemma tokenizers, so hex dumps and logs are denser than prose.
    static func textTokens(_ text: String) -> Int {
        var digits = 0
        var others = 0
        var native = text
        native.withUTF8 { bytes in
            for byte in bytes where byte >= 48 && byte <= 57 { digits += 1 }
            others = bytes.count - digits
        }
        return digits + Int(Double(others) / 3.4)
    }

    static func toolSchemaTokens(_ tools: [[String: Any]]) -> Int {
        guard !tools.isEmpty,
              let data = try? JSONSerialization.data(withJSONObject: tools),
              let text = String(data: data, encoding: .utf8) else { return 64 }
        return textTokens(text) + 64
    }

    struct Request {
        let messages: [[String: Any]]
        let promptTokens: Int
        let maxOutputTokens: Int
    }

    /// Final gate before every request: trims until prompt + answer fit in the window.
    static func fit(
        _ messages: [[String: Any]],
        window: Int,
        maxOutput: Int,
        toolTokens: Int,
        scale: Double,
        currentRequest: String
    ) -> Request {
        let limit = Int(Double(promptLimit(window: window, maxOutput: maxOutput)) / max(1, scale))
        let fitted = enforceHardBudget(messages, limit: limit, toolTokens: toolTokens, currentRequest: currentRequest)
        let used = scaled(AgentStore.estimateTokens(fitted, toolTokens: toolTokens), by: max(1, scale))
        let room = window - used - safetyMargin(window: window)
        return Request(messages: fitted, promptTokens: used, maxOutputTokens: max(256, min(maxOutput, room)))
    }

    /// Trims least valuable content first: reasoning, old results, recent results, whole old steps,
    /// and only as a last resort the system prompt and the user's request.
    static func enforceHardBudget(
        _ messages: [[String: Any]],
        limit: Int,
        toolTokens: Int,
        currentRequest: String
    ) -> [[String: Any]] {
        // Cost per message is cached so long histories stay cheap to trim.
        func cost(_ m: [String: Any]) -> Int { AgentStore.estimateTokens([m], toolTokens: 0) }
        var costs = messages.map(cost)
        var total = toolTokens + costs.reduce(0, +)
        if total <= limit { return messages }

        var result = messages
        func replace(_ i: Int, with msg: [String: Any]) {
            result[i] = msg
            let c = cost(msg)
            total += c - costs[i]
            costs[i] = c
        }
        for i in result.indices where result[i]["reasoning_content"] != nil {
            var m = result[i]
            m.removeValue(forKey: "reasoning_content")
            replace(i, with: m)
        }
        if total <= limit { return result }

        let requestIndex = lastRequestIndex(result, currentRequest: currentRequest)
        for scope in [0..<max(0, result.count - 4), 0..<result.count] {
            for cap in [6000, 2000, 600, 200] {
                // A message this cheap has nothing left to shrink at this cap.
                for i in scope where i != requestIndex && role(result[i]) != "system" && costs[i] * 3 > cap {
                    replace(i, with: shrink(result[i], cap: cap))
                }
                if total <= limit { return result }
            }
        }

        // Drop whole steps (an assistant message plus its tool results) so tool pairs never break.
        let note = "\n[Note: earlier steps were removed to fit the context window.]"
        var dropped = Set<Int>()
        var i = 0
        while total + textTokens(note) > limit && i < result.count {
            defer { i += 1 }
            guard i != requestIndex, role(result[i]) != "system" else { continue }
            var end = i + 1
            while end < result.count && role(result[end]) == "tool" { end += 1 }
            for k in i..<end {
                dropped.insert(k)
                total -= costs[k]
            }
            i = end - 1
        }
        if !dropped.isEmpty {
            result = result.indices.filter { !dropped.contains($0) }.map { result[$0] }
            costs = costs.indices.filter { !dropped.contains($0) }.map { costs[$0] }
            if let first = result.first, role(first) == "system", let text = first["content"] as? String {
                var m = first
                m["content"] = text + note
                replace(0, with: m)
            }
        }

        // Last resort: only the system prompt and the request are left.
        var cap = max(4000, result.map { text(of: $0).utf8.count }.max() ?? 0)
        while total > limit && cap > 200 {
            cap = max(200, cap * 3 / 4)
            for i in result.indices { replace(i, with: shrink(result[i], cap: cap, keepImages: cap > 2000)) }
        }
        return result
    }

    private static func role(_ msg: [String: Any]) -> String { msg["role"] as? String ?? "" }

    private static func text(of msg: [String: Any]) -> String {
        if let t = msg["content"] as? String { return t }
        let parts = msg["content"] as? [[String: Any]] ?? []
        return parts.compactMap { $0["text"] as? String }.joined(separator: "\n")
    }

    /// The agent also injects user-role notes, so look for the message that holds the real request.
    private static func lastRequestIndex(_ messages: [[String: Any]], currentRequest: String) -> Int? {
        if !currentRequest.isEmpty,
           let i = messages.lastIndex(where: { role($0) == "user" && text(of: $0).contains(currentRequest) }) {
            return i
        }
        return messages.lastIndex { role($0) == "user" }
    }

    private static func shrink(_ msg: [String: Any], cap: Int, keepImages: Bool = false) -> [String: Any] {
        var out = msg
        if let t = msg["content"] as? String {
            out["content"] = truncateMiddle(t, cap: cap)
        } else if let parts = msg["content"] as? [[String: Any]] {
            if keepImages {
                out["content"] = parts.map { part -> [String: Any] in
                    guard let t = part["text"] as? String else { return part }
                    var p = part
                    p["text"] = truncateMiddle(t, cap: cap)
                    return p
                }
            } else {
                out["content"] = truncateMiddle(text(of: msg), cap: cap) + "\n[image omitted to fit context]"
            }
        }
        if let calls = msg["tool_calls"] as? [[String: Any]] {
            out["tool_calls"] = calls.map { call -> [String: Any] in
                guard var fn = call["function"] as? [String: Any], let args = fn["arguments"] as? String else { return call }
                var c = call
                fn["arguments"] = shrinkArguments(args, cap: cap)
                c["function"] = fn
                return c
            }
        }
        return out
    }

    /// Arguments must remain valid JSON: chat templates parse them.
    static func shrinkArguments(_ args: String, cap: Int) -> String {
        guard args.utf8.count > cap else { return args }
        guard let data = args.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return "{}" }
        let small = obj.mapValues { value -> Any in
            if let s = value as? String { return truncateMiddle(s, cap: cap) }
            if value is [Any] || value is [String: Any] {
                guard let d = try? JSONSerialization.data(withJSONObject: value), d.count > cap else { return value }
                return "[\(d.count) bytes omitted from history]"
            }
            return value
        }
        guard let d = try? JSONSerialization.data(withJSONObject: small),
              let text = String(data: d, encoding: .utf8) else { return "{}" }
        return text
    }

    static func truncateMiddle(_ text: String, cap: Int) -> String {
        guard text.utf8.count > cap, text.count > cap else { return text }
        let head = cap * 7 / 10
        let tail = cap - head
        return "\(text.prefix(head))\n[… \(text.count - cap) characters omitted from history …]\n\(text.suffix(tail))"
    }
}
