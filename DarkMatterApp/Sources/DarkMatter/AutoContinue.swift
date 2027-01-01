import Foundation

/// Decides whether the agent goes on by itself when the model stops with the task half done.
enum AutoContinue {
    static let key = "dm.autoContinue"
    /// Times it may go on per message, so a model that never finishes cannot loop.
    static let limit = 5

    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: key) }

    enum Decision: Equatable {
        case stop, proceed, askModel
    }

    /// - Parameters:
    ///   - used: times it already went on for this message.
    ///   - newWork: whether a tool did something new since the last time.
    ///   - truncated: the answer was cut at the output limit.
    ///   - pendingSteps: unfinished steps of a plan written for this message.
    static func decide(enabled: Bool, used: Int, newWork: Bool, truncated: Bool, pendingSteps: Int, text: String) -> Decision {
        guard enabled, used < limit else { return .stop }
        if truncated { return .proceed }
        guard newWork else { return .stop }
        let asks = text.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("?") || removingOptions(text) != text
        return pendingSteps > 0 && !asks ? .proceed : .askModel
    }

    static let question = """
    Is the user's request finished? Reply with exactly one word: DONE if everything requested is finished, \
    WAIT if you need a decision or information that only the user can give, \
    or CONTINUE if work the user already requested is left and you can do it now.
    """

    static func saysContinue(_ answer: String) -> Bool {
        let words = answer.uppercased().components(separatedBy: CharacterSet.letters.inverted)
        return words.contains("CONTINUE") && !words.contains("WAIT") && !words.contains("DONE")
    }

    static let instruction = "Continue now with what is left of the user's request, from where you stopped. Do not repeat finished work or ask whether to continue. When everything is finished, write the final results."

    /// The choices offered at a stop make no sense once the work goes on.
    static func removingOptions(_ text: String) -> String {
        ResponseFormat.removingLooseOptions(text.replacingOccurrences(of: #"(?is)\n*```(options|opciones)\b.*?```"#, with: "", options: .regularExpression))
    }
}
