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
}
