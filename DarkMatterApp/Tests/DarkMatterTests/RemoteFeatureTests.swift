import XCTest
@testable import DarkMatter

final class RemoteFeatureTests: XCTestCase {
    /// A public build announces remote control and cannot turn it on.
    func testRemoteControlIsOnlyAnnounced() {
        XCTAssertFalse(RemoteFeature.isAvailable)
        XCTAssertTrue(SettingsCategory.remote.isComingSoon)
        XCTAssertEqual(SettingsCategory.remote.tag, RemoteFeature.comingSoon)
        XCTAssertNotNil(SettingsCategory.remote.shortTag)
        XCTAssertFalse(SettingsCategory.general.isComingSoon)
        XCTAssertNil(SettingsCategory.general.tag)
    }
}
