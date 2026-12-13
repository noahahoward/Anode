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
        XCTAssertLessThan(percent(e.step(read(96), now: at(1))), 10, "the first look at it is not yet the answer")
        let confirmed = percent(e.step(read(96), now: at(3)))
        XCTAssertGreaterThan(confirmed, 40, "two seconds of it is full speed by a fast climb")
        XCTAssertLessThan(confirmed, 100, "which is a ramp, not a step")
        XCTAssertEqual(percent(e.step(read(96), now: at(4))), 100)
        var f = engine()
        _ = f.step(read(50), now: t0)
        XCTAssertEqual(percent(f.step(read(60, pressure: .serious), now: at(1))), 100)
    }

    func testTheCeilingLooksAtTheHotSpotWhateverWasChosen() {
        var e = engine()
        _ = e.step(read(50), now: t0)
        _ = e.step(read(60, peak: 95.0), now: at(1))
        _ = e.step(read(60, peak: 95.0), now: at(3))
        XCTAssertEqual(percent(e.step(read(60, peak: 95.0), now: at(5))), 100)
    }

    // One die key reading 95 for a single look, with the chip nowhere near the target, must not send the fans to 100%.
    func testASingleHighReadingIsNotFullSpeedAndTheNextLookComesInASecond() {
        var e = engine()
        _ = e.step(read(50), now: t0)
        XCTAssertLessThan(percent(e.step(read(50, peak: 97), now: at(5))), 10)
        XCTAssertTrue(e.isEasing, "so the controller looks again in a second, not in five")
        XCTAssertLessThan(percent(e.step(read(50, peak: 60), now: at(6))), 10, "gone: it was a glitch")
        XCTAssertLessThan(percent(e.step(read(50, peak: 97), now: at(7))), 10, "and the two seconds start again")
        XCTAssertLessThan(percent(e.step(read(50, peak: 60), now: at(8.5))), 10)
    }

    // A cool chip is looked at every five seconds. A burst between two looks must not be a jump of five seconds' worth of
    // the rise limit: one look moves the fans at most what one second allows.
    func testALongGapBeforeALookIsNotAJump() {
        var e = engine()
        for s in 0...61 { _ = e.step(read(40), now: at(Double(s))) }       // running, cool, past the slow start
        let before = percent(e.step(read(40), now: at(62)))
        let after = percent(e.step(read(88), now: at(67)))                  // five seconds on, 88 °C
        XCTAssertLessThanOrEqual(after - before, 20.001, "five seconds of gap is still one second of rise")
        XCTAssertTrue(e.isEasing, "so the next look is a second away")
    }

    func testTheNoteSaysWhyTheLastLookCameOutAsItDid() {
        var e = engine()
        _ = e.step(read(50), now: t0)
        XCTAssertEqual(e.note, "hold")
        _ = e.step(read(50, peak: 97), now: at(1))
        XCTAssertEqual(e.note, "ceiling-suspect")
        _ = e.step(read(50, peak: 97), now: at(3))
        XCTAssertEqual(e.note, "emergency-ceiling")
        var p = engine()
        _ = p.step(read(50, pressure: .serious), now: t0)
        XCTAssertEqual(p.note, "emergency-pressure")
        var n = engine()
        _ = n.step(read(nil), now: t0)
        XCTAssertEqual(n.note, "release-noSensor")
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
        for s in 0...5 { _ = e.step(read(97), now: at(Double(s))) }
        XCTAssertEqual(percent(e.step(read(97), now: at(6))), 100)
        // The die is back under its limit while the chip is still hot: the fans start down at once, at the fall limit, to
        // what the hold asks for at 80 °C (a bit over half), and never in a step.
        let down = percent(e.step(read(80), now: at(8)))
        XCTAssertLessThan(down, 100, "coming down already")
        XCTAssertGreaterThan(down, 90, "at its own pace")
        let p = percent(e.step(read(60), now: at(20)))
        XCTAssertLessThan(p, down)
        XCTAssertGreaterThan(p, 30, "and it keeps coming down at its own pace")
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
        _ = e.step(read(97), now: at(6))
        XCTAssertGreaterThan(percent(e.step(read(97), now: at(8))), 40, "taken at once, and climbing: not released")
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
        _ = e.step(read(97), now: at(6))
        _ = e.step(read(97), now: at(8))
        let p = percent(e.step(read(80), now: at(13)))
        XCTAssertGreaterThan(p, 40, "still holding, not released")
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
