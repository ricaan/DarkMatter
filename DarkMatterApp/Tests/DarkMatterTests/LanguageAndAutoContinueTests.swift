import XCTest
@testable import DarkMatter

final class LanguageAndAutoContinueTests: XCTestCase {
    func testLanguageChoiceAppliesAtOnce() {
        let defaults = UserDefaults.standard, before = defaults.string(forKey: L10n.languageKey)
        defer { defaults.set(before, forKey: L10n.languageKey) }
        defaults.set(AppLanguage.spanish.rawValue, forKey: L10n.languageKey)
        XCTAssertEqual(L10n.settings, "Ajustes")
        XCTAssertEqual(L10n.locale.language.languageCode?.identifier, "es")
        XCTAssertEqual(PermissionMode.ask.label, "Preguntar")
        XCTAssertEqual(ChatProviderMode.hybrid.displayName, "Híbrido")
        defaults.set(AppLanguage.english.rawValue, forKey: L10n.languageKey)
        XCTAssertEqual(L10n.settings, "Settings")
        XCTAssertEqual(L10n.locale.language.languageCode?.identifier, "en")
        XCTAssertEqual(ChatProviderMode.hybrid.displayName, "Hybrid")
    }

    private func decide(enabled: Bool = true, used: Int = 0, newWork: Bool = true, truncated: Bool = false, pending: Int = 0, _ text: String = "Listo.") -> AutoContinue.Decision {
        AutoContinue.decide(enabled: enabled, used: used, newWork: newWork, truncated: truncated, pendingSteps: pending, text: text)
    }

    func testAutoContinueDecisions() {
        XCTAssertEqual(decide(pending: 2), .proceed)
        XCTAssertEqual(decide(enabled: false, pending: 2), .stop)
        XCTAssertEqual(decide(used: AutoContinue.limit, truncated: true, pending: 2), .stop)
        // Nothing new since the last time: going on would loop.
        XCTAssertEqual(decide(newWork: false, pending: 2), .stop)
        XCTAssertEqual(decide(newWork: false, truncated: true), .proceed)
        // Without pending steps, or when it asks something, the model says whether anything is left.
        XCTAssertEqual(decide(), .askModel)
        XCTAssertEqual(decide(pending: 2, "¿Sigo con la parte 2?"), .askModel)
        XCTAssertEqual(decide(pending: 2, "Parte 1 lista.\n\n```options\n(x) Seguir\n```"), .askModel)
    }

    func testAutoContinueAnswers() {
        XCTAssertTrue(AutoContinue.saysContinue("CONTINUE"))
        XCTAssertTrue(AutoContinue.saysContinue("continue."))
        for answer in ["DONE", "WAIT", "", "I would WAIT, not CONTINUE"] { XCTAssertFalse(AutoContinue.saysContinue(answer), answer) }
        XCTAssertEqual(AutoContinue.removingOptions("Hecho.\n\n```options\n(x) Seguir\n```"), "Hecho.")
        XCTAssertEqual(AutoContinue.removingOptions("```swift\nlet a = 1\n```"), "```swift\nlet a = 1\n```")
    }
}
