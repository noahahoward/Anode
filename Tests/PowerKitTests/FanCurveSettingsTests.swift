import XCTest
@testable import PowerKit

/// The hold's settings: off until turned on, stored under names an update must never change, and read back safely
/// whatever else is found on disk.
final class FanCurveSettingsTests: XCTestCase {

    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUpWithError() throws {
        (defaults, suiteName) = try TestDefaults.make(owner: "FanCurveSettings", test: name)
    }

    override func tearDownWithError() throws { TestDefaults.destroy(defaults, suiteName) }

    func testOffByDefaultWithTheStandardHoldAndTheHottestDie() {
        let s = Settings(defaults: defaults)
        XCTAssertFalse(s.fanCurveEnabled)
        XCTAssertEqual(s.fanHold, FanHold.standard)
        XCTAssertEqual(s.fanCurveSensor, .hottestDie)
    }

    func testEachRoundTripsAndASecondSettingsReadsIt() {
        let s = Settings(defaults: defaults)
        let hold = FanHold(targetC: 62, aggressiveness: .hard, maxC: 80)
        s.fanCurveEnabled = true
        s.fanHold = hold
        s.fanCurveSensor = .cpuAverage
        let other = Settings(defaults: defaults)
        XCTAssertTrue(other.fanCurveEnabled)
        XCTAssertEqual(other.fanHold, hold)
        XCTAssertEqual(other.fanCurveSensor, .cpuAverage)
    }

    func testWhetherTheCurveTurnedFanControlOnIsOffByDefaultAndStoredUnderAFrozenName() {
        let s = Settings(defaults: defaults)
        XCTAssertFalse(s.fanCurveStartedFanControl)
        s.fanCurveStartedFanControl = true
        XCTAssertTrue(Settings(defaults: defaults).fanCurveStartedFanControl)
        XCTAssertEqual(defaults.object(forKey: "anode.fanCurveStartedFanControl") as? Bool, true)
    }

    /// The storage names are spelled out: a rename would turn the person's choice back to the default.
    func testStoredNamesAreFrozen() {
        let s = Settings(defaults: defaults)
        s.fanCurveEnabled = true
        s.fanHold = FanHold(targetC: 60, aggressiveness: .gentle, maxC: 80)
        s.fanCurveSensor = .gpuAverage
        // A new name: 1.34 stored "the drawn curve is on" under "fanCurveEnabled", and an update must not start a hold.
        XCTAssertEqual(defaults.object(forKey: "anode.fanHoldEnabled") as? Bool, true)
        XCTAssertNil(defaults.object(forKey: "anode.fanCurveEnabled"))
        let stored = (defaults.string(forKey: "anode.fanHold")?.data(using: .utf8))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        XCTAssertEqual(stored?["targetC"] as? Double, 60)
        XCTAssertEqual(stored?["aggressiveness"] as? String, "gentle")
        XCTAssertEqual(stored?["maxC"] as? Double, 80)
        XCTAssertEqual(defaults.string(forKey: "anode.fanCurveSensor"), "gpuAverage")
    }

    func testGarbageOnDiskReadsAsTheDefaults() {
        defaults.set("yes", forKey: "anode.fanHoldEnabled")
        defaults.set("{not json", forKey: "anode.fanHold")
        defaults.set("fastest", forKey: "anode.fanCurveSensor")
        let s = Settings(defaults: defaults)
        XCTAssertFalse(s.fanCurveEnabled)
        XCTAssertEqual(s.fanHold, FanHold.standard)
        XCTAssertEqual(s.fanCurveSensor, .hottestDie)
    }

    /// Someone who had 1.34's drawn curve switched on does not get a hold started by the update.
    func testAnOldDrawnCurveThatWasOnDoesNotStartAHold() {
        defaults.set(true, forKey: "anode.fanCurveEnabled")
        defaults.set("graph", forKey: "anode.fanCurveMode")
        XCTAssertFalse(Settings(defaults: defaults).fanCurveEnabled)
    }

    func testTheFanControlSwitchIsUntouched() {
        let s = Settings(defaults: defaults)
        s.fanControlEnabled = true
        s.fanCurveEnabled = true
        s.fanCurveEnabled = false
        XCTAssertTrue(Settings(defaults: defaults).fanControlEnabled)
    }

    func testObserversFireOnceOnARealChangeAndNotOnARepeat() {
        let s = Settings(defaults: defaults)
        var fired = 0
        let token = s.observe(Settings.Key.fanCurveEnabled) { fired += 1 }
        s.fanCurveEnabled = true
        s.fanCurveEnabled = true
        XCTAssertEqual(fired, 1)
        withExtendedLifetime(token) {}
    }
}
