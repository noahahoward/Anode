import XCTest
@testable import PowerKit

final class DockPreferencesTests: XCTestCase {
    private struct Fake: DockPreferenceSource {
        var values: [String: Any] = [:]
        func value(forKey key: String) -> Any? { values[key] }
    }

    func testAbsentKeysGiveTheRealDocksDefaults() {
        let p = DockPreferences.read(from: Fake(), record: nil)
        XCTAssertEqual(p, DockPreferences())
        XCTAssertEqual(p.tileSize, 64)
        XCTAssertEqual(p.orientation, .bottom)
        XCTAssertTrue(p.showRecents)
        XCTAssertFalse(p.autohide)
    }

    func testTheOwnersDockReadsBack() {
        let src = Fake(values: ["tilesize": 88, "largesize": 87, "magnification": 0, "orientation": "bottom",
                                "show-recents": 0, "mineffect": "scale", "autohide": 1])
        let p = DockPreferences.read(from: src, record: nil)
        XCTAssertEqual(p.tileSize, 88)
        XCTAssertEqual(p.largeSize, 87)
        XCTAssertFalse(p.magnification)
        XCTAssertFalse(p.showRecents)
        XCTAssertEqual(p.minimizeEffect, "scale")
        XCTAssertTrue(p.autohide)
    }

    func testTheRecordOverridesAutoHideAndDelayAndAnAbsentRecordedKeyIsTheDefault() {
        let src = Fake(values: ["autohide": 1, "autohide-delay": 1000, "tilesize": 48])
        let withRecord = DockPreferences.read(from: src, record: TaskbarDockRecord(autohide: false, autohideDelay: 0.3))
        XCTAssertFalse(withRecord.autohide)
        XCTAssertEqual(withRecord.autohideDelay, 0.3)
        XCTAssertEqual(withRecord.tileSize, 48)
        let absent = DockPreferences.read(from: src, record: TaskbarDockRecord(autohide: nil, autohideDelay: nil))
        XCTAssertFalse(absent.autohide)
        XCTAssertEqual(absent.autohideDelay, 0)
    }

    func testOutOfRangeAndUnknownValuesAreContained() {
        let p = DockPreferences.read(from: Fake(values: ["tilesize": 900, "largesize": 2, "orientation": "top"]), record: nil)
        XCTAssertEqual(p.tileSize, 128)
        XCTAssertEqual(p.largeSize, 16)
        XCTAssertEqual(p.orientation, .bottom)
    }
}
