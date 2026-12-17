import XCTest
@testable import PowerKit

/// The taskbar's three settings: off and left by default, stored under names an update must never change, and read back
/// as the default whatever else is found on disk.
final class TaskbarSettingsTests: XCTestCase {

    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUpWithError() throws {
        (defaults, suiteName) = try TestDefaults.make(owner: "TaskbarSettings", test: name)
    }

    override func tearDownWithError() throws { TestDefaults.destroy(defaults, suiteName) }

    func testOffByDefault() {
        let s = Settings(defaults: defaults)
        XCTAssertFalse(s.taskbarEnabled)
        XCTAssertEqual(s.taskbarAppsAlignment, .left)
        XCTAssertEqual(s.taskbarHiddenApps, [])
    }

    func testAlignmentDefaultsToLeftAndAnUnknownValueReadsLeft() {
        defaults.set("diagonal", forKey: "anode.taskbarAppsAlignment")
        XCTAssertEqual(Settings(defaults: defaults).taskbarAppsAlignment, .left)
        let s = Settings(defaults: defaults)
        s.taskbarAppsAlignment = .center
        XCTAssertEqual(Settings(defaults: defaults).taskbarAppsAlignment, .center)
    }

    func testHiddenAppsRoundTripAndKeepOrderWithoutDuplicates() {
        let s = Settings(defaults: defaults)
        s.taskbarHiddenApps = ["b.app", "a.app", "b.app"]
        XCTAssertEqual(Settings(defaults: defaults).taskbarHiddenApps, ["b.app", "a.app"])
    }

    func testEnabledRoundTripsAndASecondSettingsReadsIt() {
        let s = Settings(defaults: defaults)
        s.taskbarEnabled = true
        XCTAssertTrue(Settings(defaults: defaults).taskbarEnabled)
        s.taskbarEnabled = false
        XCTAssertFalse(Settings(defaults: defaults).taskbarEnabled)
    }

    func testStyleDefaultsToBarAndAnUnknownValueReadsBar() {
        XCTAssertEqual(Settings(defaults: defaults).taskbarStyle, .bar)
        defaults.set("neon", forKey: "anode.taskbarStyle")
        XCTAssertEqual(Settings(defaults: defaults).taskbarStyle, .bar)
        let s = Settings(defaults: defaults)
        s.taskbarStyle = .dock
        XCTAssertEqual(Settings(defaults: defaults).taskbarStyle, .dock)
        XCTAssertEqual(defaults.string(forKey: "anode.taskbarStyle"), "dock")
    }

    func testStoredNamesAreFrozen() {
        let s = Settings(defaults: defaults)
        s.taskbarEnabled = true
        s.taskbarAppsAlignment = .center
        s.taskbarHiddenApps = ["x.y"]
        XCTAssertEqual(defaults.object(forKey: "anode.taskbarEnabled") as? Bool, true)
        XCTAssertEqual(defaults.string(forKey: "anode.taskbarAppsAlignment"), "center")
        XCTAssertEqual(defaults.stringArray(forKey: "anode.taskbarHiddenApps"), ["x.y"])
    }

    func testAStringOnDiskReadsAsOff() {
        defaults.set("yes", forKey: "anode.taskbarEnabled")
        XCTAssertFalse(Settings(defaults: defaults).taskbarEnabled)
    }

    func testSizeDefaultsTo28AndIsClampedToItsRange() {
        let s = Settings(defaults: defaults)
        XCTAssertEqual(s.taskbarSize, 28)
        s.taskbarSize = 5
        XCTAssertEqual(Settings(defaults: defaults).taskbarSize, 16)
        s.taskbarSize = 500
        XCTAssertEqual(Settings(defaults: defaults).taskbarSize, 64)
        XCTAssertEqual(defaults.object(forKey: "anode.taskbarSize") as? Int, 64)
    }

    func testKeepWindowsAboveIsOnByDefaultAndItsNameIsFrozen() {
        let s = Settings(defaults: defaults)
        XCTAssertTrue(s.taskbarKeepWindowsAbove)
        s.taskbarKeepWindowsAbove = false
        XCTAssertFalse(Settings(defaults: defaults).taskbarKeepWindowsAbove)
        XCTAssertEqual(defaults.object(forKey: "anode.taskbarKeepWindowsAbove") as? Bool, false)
    }
}
