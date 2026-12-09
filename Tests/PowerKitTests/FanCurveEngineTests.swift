import XCTest
@testable import PowerKit

/// The engine's safety rules around the hold: full speed at the ceiling and under serious pressure, and the fans given
/// back to macOS whenever there is no reading to trust. (How the speed follows the target is in `FanHoldTests`.)
final class FanCurveEngineTests: XCTestCase {

    private let t0 = Date(timeIntervalSince1970: 2_000_000)
    private func at(_ s: TimeInterval) -> Date { t0.addingTimeInterval(s) }
    private func engine() -> FanCurveEngine {
        FanCurveEngine(limitC: 90, hold: FanHold(targetC: 65, aggressiveness: .mid))
    }
    private func read(_ c: Double?, peak: Double? = nil, age: TimeInterval = 0,
                      pressure: FanThermalPressure = .nominal) -> FanCurveInput {
        FanCurveInput(selectedC: c, peakDieC: peak ?? c, age: age, pressure: pressure)
    }

    private func percent(_ d: FanCurveDecision, file: StaticString = #filePath, line: UInt = #line) -> Double {
        guard case .hold(let p) = d else { XCTFail("expected a hold, got \(d)", file: file, line: line); return -1 }
        return p
    }

    // MARK: The ceiling and macOS's own say

    func testOnlyTheCeilingAndSeriousPressureAreFullSpeedAtOnce() {
        var e = engine()
        _ = e.step(read(50), now: t0)
        XCTAssertEqual(percent(e.step(read(96), now: at(1))), 100)
        var f = engine()
        _ = f.step(read(50), now: t0)
        XCTAssertEqual(percent(f.step(read(60, pressure: .serious), now: at(1))), 100)
    }

    func testTheCeilingLooksAtTheHotSpotWhateverWasChosen() {
        var e = engine()
        _ = e.step(read(50), now: t0)
        XCTAssertEqual(percent(e.step(read(60, peak: 95.0), now: at(1))), 100)
    }

    func testSeriousAndCriticalPressureAreFullSpeedAndFairOnlyKeepsTheFansOn() {
        var e = engine()
        XCTAssertEqual(percent(e.step(read(50, pressure: .serious), now: t0)), 100)
        var c = engine()
        XCTAssertEqual(percent(c.step(read(50, pressure: .critical), now: t0)), 100)
        var f = engine()
        XCTAssertEqual(percent(f.step(read(50, pressure: .fair), now: t0)), 1, "on at the minimum, not stopped, not more")
    }

    func testPressureIsFullSpeedEvenWithNoSensorReading() {
        var e = engine()
        XCTAssertEqual(percent(e.step(read(nil, peak: nil, pressure: .serious), now: t0)), 100)
    }

    func testAfterAnEmergencyTheSpeedComesDownSlowlyAndOnlyOnceTheChipIsBackAtTheTarget() {
        var e = engine()
        XCTAssertEqual(percent(e.step(read(97), now: t0)), 100)
        XCTAssertEqual(percent(e.step(read(80), now: at(10))), 100, "still over the target: stays at full speed")
        let p = percent(e.step(read(60), now: at(20)))
        XCTAssertLessThan(p, 100)
        XCTAssertGreaterThan(p, 60, "and it comes down at its own pace")
    }

    // MARK: A missing, stale or implausible reading gives the fans back

    func testStaleAndImplausibleReadingsRelease() {
        for input in [read(70, age: 9), read(.nan), read(5), read(140), read(nil)] {
            var e = engine()
            XCTAssertEqual(e.step(input, now: t0), .release(.noSensor), "\(input)")
        }
    }

    func testAfterALossTheHoldWaitsTenSecondsOfGoodReadings() {
        var e = engine()
        _ = e.step(read(70), now: t0)
        XCTAssertEqual(e.step(read(nil), now: at(5)), .release(.noSensor))
        XCTAssertEqual(e.step(read(50), now: at(10)), .release(.settling))
        XCTAssertEqual(e.step(read(50), now: at(14)), .release(.settling))
        if case .release = e.step(read(60), now: at(20)) { XCTFail("it takes the fans again") }
    }

    func testABadReadingDuringSettlingStartsTheWaitAgain() {
        var e = engine()
        _ = e.step(read(nil), now: t0)
        XCTAssertEqual(e.step(read(50), now: at(1)), .release(.settling))
        XCTAssertEqual(e.step(read(nil), now: at(8)), .release(.noSensor))
        XCTAssertEqual(e.step(read(50), now: at(9)), .release(.settling))
        XCTAssertEqual(e.step(read(50), now: at(15)), .release(.settling))   // only 6 s good
        XCTAssertNotEqual(e.step(read(50), now: at(19.5)), .release(.settling))
    }

    // Lost at 40, back at 97: full speed on the first reading.
    func testBackAtTheCeilingNeedsNoSettling() {
        var e = engine()
        _ = e.step(read(40), now: t0)
        XCTAssertEqual(e.step(read(nil), now: at(5)), .release(.noSensor))
        XCTAssertEqual(percent(e.step(read(97), now: at(6))), 100)
    }

    // Back at the maximum: waiting 10 s would hand a hot chip to macOS, so the hold takes the fans at once, climbing
    // from where macOS has them and not jumping.
    func testBackAtTheMaximumNeedsNoSettlingAndDoesNotJump() {
        var e = engine()                                // maximum 90
        _ = e.step(read(40), now: t0)
        XCTAssertEqual(e.step(read(nil), now: at(5)), .release(.noSensor))
        let p = percent(e.step(read(92), now: at(6)))
        XCTAssertGreaterThan(p, 0)
        XCTAssertLessThan(p, 10, "a first, small step")
    }

    // The sensor coming back in an emergency is the sensor being back: the fall that follows is limited from 100%,
    // not given to macOS for the rest of the settling window.
    func testAnEmergencyReadingEndsTheSettlingWait() {
        var e = engine()
        _ = e.step(read(40), now: t0)
        _ = e.step(read(nil), now: at(5))
        XCTAssertEqual(percent(e.step(read(97), now: at(6))), 100)
        let p = percent(e.step(read(80), now: at(11)))
        XCTAssertGreaterThan(p, 80, "still at full speed, not released")
    }

    func testResetMakesTheNextReadingTheFirst() {
        var e = engine()
        _ = e.step(read(88), now: t0)
        e.reset()
        XCTAssertEqual(percent(e.step(read(55), now: at(1))), 0, "cool and starting again: stopped")
    }

    func testLeaseIsThreeLooksAndNeverUnderTen() {
        XCTAssertEqual(FanCurveCadence.lease(for: 5), 15)
        XCTAssertEqual(FanCurveCadence.lease(for: 2), 10)
        XCTAssertEqual(FanCurveCadence.lease(for: 1), 10)
    }
}
