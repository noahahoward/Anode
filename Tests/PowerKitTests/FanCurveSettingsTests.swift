import XCTest
@testable import PowerKit

/// The fan curve's settings: off until turned on, stored under names an update must never change, and read back safely
/// whatever else is found on disk.
final class FanCurveSettingsTests: XCTestCase {

    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUpWithError() throws {
        (defaults, suiteName) = try TestDefaults.make(owner: "FanCurveSettings", test: name)
    }

    override func tearDownWithError() throws { TestDefaults.destroy(defaults, suiteName) }

    func testOffByDefaultWithTheStandardCurveAndTheHottestDie() {
        let s = Settings(defaults: defaults)
        XCTAssertFalse(s.fanCurveEnabled)
        XCTAssertEqual(s.fanCurve, FanCurve.standard)
        XCTAssertEqual(s.fanCurveSensor, .hottestDie)
    }

    func testEachRoundTripsAndASecondSettingsReadsIt() {
        let s = Settings(defaults: defaults)
        let curve = FanCurve(points: [FanCurvePoint(temperatureC: 50, percent: 30),
                                      FanCurvePoint(temperatureC: 85, percent: 100)])
        s.fanCurveEnabled = true
        s.fanCurve = curve
        s.fanCurveSensor = .cpuAverage
        let other = Settings(defaults: defaults)
        XCTAssertTrue(other.fanCurveEnabled)
        XCTAssertEqual(other.fanCurve, curve)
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
        s.fanCurve = FanCurve(points: [FanCurvePoint(temperatureC: 50, percent: 30),
                                       FanCurvePoint(temperatureC: 85, percent: 100)])
        s.fanCurveSensor = .gpuAverage
        XCTAssertEqual(defaults.object(forKey: "anode.fanCurveEnabled") as? Bool, true)
        XCTAssertNotNil(defaults.string(forKey: "anode.fanCurvePoints"))
        XCTAssertEqual(defaults.string(forKey: "anode.fanCurveSensor"), "gpuAverage")
    }

    func testGarbageOnDiskReadsAsTheDefaults() {
        defaults.set("yes", forKey: "anode.fanCurveEnabled")
        defaults.set("{not json", forKey: "anode.fanCurvePoints")
        defaults.set("fastest", forKey: "anode.fanCurveSensor")
        let s = Settings(defaults: defaults)
        XCTAssertFalse(s.fanCurveEnabled)
        XCTAssertEqual(s.fanCurve, FanCurve.standard)
        XCTAssertEqual(s.fanCurveSensor, .hottestDie)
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
