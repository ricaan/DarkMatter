import SwiftUI
import XCTest
@testable import DarkMatter

final class ReliefTests: XCTestCase {
    override func tearDown() { UserDefaults.standard.removeObject(forKey: Relief.key) }

    func testClassicIsTheDefaultAndTheSettingChangesTheColors() {
        UserDefaults.standard.removeObject(forKey: Relief.key)
        XCTAssertFalse(Relief.isOn)
        XCTAssertNotEqual(DMTheme.canvas, Relief.canvas)
        let classic = DMTheme.canvas
        UserDefaults.standard.set(true, forKey: Relief.key)
        XCTAssertEqual(DMTheme.canvas, Relief.canvas)
        UserDefaults.standard.set(false, forKey: Relief.key)
        XCTAssertEqual(DMTheme.canvas, classic)
    }

    func testRowsThatTouchShareACardAndHeadingsSplitThem() {
        let rows = [0, 50, 101, 200].map { CGRect(x: 0, y: $0, width: 300, height: 50) }
        XCTAssertEqual(SettingsItems.groups(rows).map(\.count), [3, 1])
        XCTAssertTrue(SettingsItems.groups([]).isEmpty)
    }

    func testTheDialHasRoomAboveTheFastestAnswer() {
        for speed in [0, 5, 19, 48.3, 99, 420, 900] { XCTAssertGreaterThan(SpeedGauge.scale(for: speed), speed) }
    }

    func testTheDockIconFollowsTheSettingForIcons() {
        XCTAssertFalse(DockIcon.isDark(icons: nil, system: "Dark"))
        XCTAssertFalse(DockIcon.isDark(icons: "RegularAutomatic", system: nil))
        XCTAssertTrue(DockIcon.isDark(icons: "RegularAutomatic", system: "Dark"))
        XCTAssertTrue(DockIcon.isDark(icons: "RegularDark", system: nil))
    }

    @MainActor func testTheDockIconIsDrawnOnTheGridOfMacOS() {
        XCTAssertEqual(DockIcon.image(dark: false)?.size, CGSize(width: 512, height: 512))
    }
}
