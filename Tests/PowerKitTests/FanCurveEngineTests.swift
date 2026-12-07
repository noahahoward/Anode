import XCTest
@testable import PowerKit

/// The engine: rise at once, fall slowly, and give the fans back whenever it cannot be sure.
final class FanCurveEngineTests: XCTestCase {

    private let t0 = Date(timeIntervalSince1970: 2_000_000)
    private func at(_ s: TimeInterval) -> Date { t0.addingTimeInterval(s) }
    private func engine() -> FanCurveEngine { FanCurveEngine(curve: .standard, limitC: 90) }
    private func read(_ c: Double?, peak: Double? = nil, age: TimeInterval = 0,
                      pressure: FanThermalPressure = .nominal) -> FanCurveInput {
        FanCurveInput(selectedC: c, peakDieC: peak ?? c, age: age, pressure: pressure)
    }

    private func percent(_ d: FanCurveDecision, file: StaticString = #filePath, line: UInt = #line) -> Double {
        guard case .hold(let p) = d else { XCTFail("expected a hold, got \(d)", file: file, line: line); return -1 }
        return p
    }

    // MARK: Rise and fall

    func testTheFirstGoodReadingHoldsAtOnce() {
        var e = engine()
        XCTAssertEqual(percent(e.step(read(70), now: t0)), FanCurve.standard.percent(at: 70), accuracy: 0.001)
    }

    // The jump: 0% is stopped, and the moment the line is above 0 the fans are on at the minimum or more.
    func testZeroIsStoppedAndAnythingAboveItIsOn() {
        var e = engine()                                                  // standard: 0% up to 50 °C, then 35% at 65
        XCTAssertEqual(e.step(read(49.9), now: t0), .hold(percent: 0))
        XCTAssertEqual(e.step(read(50), now: at(1)), .hold(percent: 0))
        let on = percent(e.step(read(50.5), now: at(2)))
        XCTAssertGreaterThan(on, 0)
        XCTAssertLessThan(on, 2, "just above off: the minimum, from the first degree")
        XCTAssertEqual(e.step(read(30), now: at(60)), .hold(percent: 0), "and stopped again once it has fallen")
    }

    // Owner's rule: never stopped from 65 °C. The curve's own rules keep that, and the engine holds it regardless: on
    // the hottest die when another sensor was chosen, and under any macOS thermal pressure.
    func testNeverStoppedFromSixtyFiveOrUnderThermalPressure() {
        var e = engine()
        XCTAssertGreaterThan(percent(e.step(read(50, peak: 66), now: t0)), 0, "the hottest die is past 65")
        var f = engine()
        XCTAssertGreaterThan(percent(f.step(read(40, pressure: .fair), now: t0)), 0, "macOS reports pressure")
        var g = engine()
        XCTAssertEqual(percent(g.step(read(40), now: t0)), 0, "and with neither, 40 °C is stopped")
        var h = FanCurveEngine(curve: FanCurve(points: [FanCurvePoint(temperatureC: 50, percent: 0),
                                                        FanCurvePoint(temperatureC: 64, percent: 0),
                                                        FanCurvePoint(temperatureC: 88, percent: 100)]), limitC: 90)
        XCTAssertGreaterThan(percent(h.step(read(65), now: t0)), 0)
    }

    func testTheFansComeDownToTheMinimumAndThenGoOffAtTwoPointsASecond() {
        var e = engine()
        _ = e.step(read(88), now: t0)                                     // 100%
        // Cool at once: it cannot go off from 100%. It falls at 2 points a second first.
        XCTAssertEqual(percent(e.step(read(40), now: at(5))), 90, accuracy: 0.001)
        XCTAssertEqual(e.step(read(40), now: at(55)), .hold(percent: 0))
    }

    func testTheFansStayOnThroughTheFallMarginThenGoOff() {
        var e = engine()
        let on = percent(e.step(read(55), now: t0))                       // 11.7%
        // 52 °C: the curve says 4.7%, but the fall margin looks 3 °C hotter (55 °C), which is what it was.
        XCTAssertEqual(percent(e.step(read(52), now: at(1))), on, accuracy: 0.001)
        // 46 °C: the margin point (49 °C) is off now, and 10 s is enough to come down from 11.7% at 2 points a second.
        XCTAssertEqual(e.step(read(46), now: at(10)), .hold(percent: 0))
    }

    func testAFirstPointAboveOffIsNeverOff() {
        var e = FanCurveEngine(curve: FanCurve(points: [FanCurvePoint(temperatureC: 60, percent: 30),
                                                        FanCurvePoint(temperatureC: 88, percent: 100)]), limitC: 90)
        XCTAssertEqual(percent(e.step(read(40), now: t0)), 30, accuracy: 0.001)
    }

    // A rise eases in: 63% of the gap in two seconds, and never more than 20 points a second.
    func testARiseEasesInAndIsNeverFasterThanTwentyPointsASecond() {
        var e = engine()
        _ = e.step(read(50), now: t0)                                     // off
        // 84 °C asks 88%. One second later it has moved 20 (the cap: 39% of 88 would be 34).
        XCTAssertEqual(percent(e.step(read(84), now: at(1))), 20, accuracy: 0.001)
        XCTAssertEqual(percent(e.step(read(84), now: at(2))), 40, accuracy: 0.001)
        // Near the target the ease takes over: 63% of the last 6 points is 3.8, not the whole of it.
        var f = engine()
        let from = percent(f.step(read(70.6), now: t0))
        let asked = FanCurve.standard.percent(at: 73.4)
        let eased = percent(f.step(read(73.4), now: at(1)))
        XCTAssertEqual(eased, from + (asked - from) * (1 - exp(-0.5)), accuracy: 0.001)
        XCTAssertLessThan(eased, asked)
        XCTAssertGreaterThan(eased, from)
        // And in the end it is the curve's.
        XCTAssertEqual(percent(e.step(read(84), now: at(120))), 88, accuracy: 0.001)
    }

    // The same reason as the fall limiter: one hot reading in a run of cooler ones must not become a step.
    func testASpikeMovesTheSpeedByAFractionOfItAndTheSpeedDoesNotSawtooth() {
        var e = engine()
        let base = percent(e.step(read(65), now: t0))                     // 35%
        let spiked = percent(e.step(read(66), now: at(1)))                // asks 37.7%
        XCTAssertGreaterThan(spiked, base)
        XCTAssertLessThan(spiked - base, 1.2, "a third of the 2.7 point jump, not all of it")
        // Back to 65: the fall margin looks 3 °C hotter, which is more than it holds, so it stays put, not back and forth.
        XCTAssertEqual(percent(e.step(read(65), now: at(2))), spiked, accuracy: 0.001)
    }

    // Temperatures that skyrocket: the fans go up as fast as the rate limit allows and no faster, step after step.
    func testWhenTheTemperatureSkyrocketsTheFansClimbTwentyPointsASecondNotInOneStep() {
        for hot in [84.0, 94] {                                           // below the chip's limit, and past it
            var e = engine()                                              // limit 90, ceiling 95
            var last = percent(e.step(read(50), now: t0))                 // off
            for second in 1...4 {
                let p = percent(e.step(read(hot), now: at(Double(second))))
                XCTAssertLessThanOrEqual(p - last, 20.0001, "\(hot) °C, second \(second)")
                XCTAssertGreaterThan(p, last, "\(hot) °C, second \(second): still climbing")
                last = p
            }
        }
        // At the chip's limit it is the full 20 a second, with no ease on the way: full speed in five seconds.
        var e = engine()
        _ = e.step(read(50), now: t0)
        XCTAssertEqual(percent(e.step(read(94), now: at(1))), 20, accuracy: 0.001)
        XCTAssertEqual(percent(e.step(read(94), now: at(5))), 100, accuracy: 0.001)
    }

    // The ceiling and serious pressure are the exceptions: full speed at once.
    func testOnlyTheCeilingAndSeriousPressureSkipTheRateLimit() {
        var e = engine()
        _ = e.step(read(50), now: t0)
        XCTAssertEqual(percent(e.step(read(96), now: at(1))), 100)
        var f = engine()
        _ = f.step(read(50), now: t0)
        XCTAssertEqual(percent(f.step(read(60, pressure: .serious), now: at(1))), 100)
    }

    func testFallWaitsForTheMarginAndThenGoesNoFasterThanTwoPercentASecond() {
        var e = engine()
        _ = e.step(read(88), now: t0)                                    // 100%
        // 87 is inside the margin: the speed is still what 90 would ask, which is 100.
        XCTAssertEqual(percent(e.step(read(87), now: at(1))), 100, accuracy: 0.001)
        // 70: the curve says 60, but only 2 points per second may come off.
        let after10 = percent(e.step(read(70), now: at(11)))
        XCTAssertEqual(after10, 100 - 20 - 0, accuracy: 0.001)
        XCTAssertGreaterThan(after10, 60)
    }

    func testFallNeverGoesBelowWhatTheMarginAllows() {
        var e = engine()
        _ = e.step(read(80), now: t0)                                    // 80%
        // A long gap: the limiter would allow a big drop, but the margin floor (curve at T+3) holds it.
        let p = percent(e.step(read(60), now: at(600)))
        XCTAssertEqual(p, FanCurve.standard.percent(at: 63), accuracy: 0.001)
    }

    func testTheSpeedNeverRisesWhileTheTemperatureFalls() {
        var e = engine()
        _ = e.step(read(75), now: t0)
        var last = 101.0
        for (i, t) in [74.0, 72, 70, 68].enumerated() {
            let p = percent(e.step(read(t), now: at(Double(i + 1))))
            XCTAssertLessThanOrEqual(p, last + 0.0001)
            last = p
        }
    }

    // MARK: The ceiling and macOS's own say

    func testTheCeilingIsFullSpeedWithNoSmoothing() {
        var e = engine()
        _ = e.step(read(50), now: t0)
        XCTAssertEqual(percent(e.step(read(60, peak: 95.0), now: at(1))), 100)
    }

    func testSeriousAndCriticalPressureAreFullSpeedAndFairChangesNothing() {
        var e = engine()
        XCTAssertEqual(percent(e.step(read(50, pressure: .serious), now: t0)), 100)
        var f = engine()
        XCTAssertEqual(percent(f.step(read(55, pressure: .fair), now: t0)), FanCurve.standard.percent(at: 55), accuracy: 0.001)
        var c = engine()
        XCTAssertEqual(percent(c.step(read(50, pressure: .critical), now: t0)), 100)
    }

    func testPressureIsFullSpeedEvenWithNoSensorReading() {
        var e = engine()
        XCTAssertEqual(percent(e.step(read(nil, peak: nil, pressure: .serious), now: t0)), 100)
    }

    // MARK: A missing, stale or implausible reading gives the fans back

    func testStaleAndImplausibleReadingsRelease() {
        for input in [read(70, age: 9), read(.nan), read(5), read(140), read(nil)] {
            var e = engine()
            XCTAssertEqual(e.step(input, now: t0), .release(.noSensor), "\(input)")
        }
    }

    func testAfterALossTheCurveWaitsTenSecondsOfGoodReadings() {
        var e = engine()
        _ = e.step(read(70), now: t0)
        XCTAssertEqual(e.step(read(nil), now: at(5)), .release(.noSensor))
        XCTAssertEqual(e.step(read(50), now: at(10)), .release(.settling))
        XCTAssertEqual(e.step(read(50), now: at(14)), .release(.settling))
        XCTAssertEqual(percent(e.step(read(60), now: at(20))), FanCurve.standard.percent(at: 60), accuracy: 0.001)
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

    // Review Focus 2: lost at 40, back at 97: full speed on the first reading.
    func testBackAtTheCeilingNeedsNoSettling() {
        var e = engine()
        _ = e.step(read(40), now: t0)
        XCTAssertEqual(e.step(read(nil), now: at(5)), .release(.noSensor))
        XCTAssertEqual(percent(e.step(read(97), now: at(6))), 100)
    }

    // Back above the chip's limit the curve is at full speed anyway: waiting 10 s would hand a hot chip to macOS.
    func testBackAtOrPastTheLimitNeedsNoSettlingEvenBelowTheCeiling() {
        var e = engine()                                // limit 90
        _ = e.step(read(40), now: t0)
        XCTAssertEqual(e.step(read(nil), now: at(5)), .release(.noSensor))
        XCTAssertEqual(percent(e.step(read(92), now: at(6))), 100)
    }

    // The sensor coming back in an emergency is the sensor being back: the fall that follows is limited from 100%,
    // not given to macOS for the rest of the settling window.
    func testAnEmergencyReadingEndsTheSettlingWait() {
        var e = engine()
        _ = e.step(read(40), now: t0)
        _ = e.step(read(nil), now: at(5))
        XCTAssertEqual(percent(e.step(read(97), now: at(6))), 100)
        let p = percent(e.step(read(80), now: at(11)))
        XCTAssertGreaterThan(p, 80, "still falling from full speed, not released")
    }

    // MARK: Safety of the curve itself

    func testASavedCurveThatBreaksTheRulesNeverRunsAsSaved() {
        let bad = FanCurve(points: [FanCurvePoint(temperatureC: 50, percent: 10),
                                    FanCurvePoint(temperatureC: 99, percent: 30)])
        var e = FanCurveEngine(curve: bad, limitC: 90)
        XCTAssertEqual(e.curve.problems(limitC: 90), [])
        // Full speed by 90 whatever was saved.
        XCTAssertEqual(percent(e.step(read(90), now: t0)), 100)
    }

    func testAnEditedCurveIsFollowedFromTheNextReadingAndStaysSafe() {
        var e = engine()
        let held = percent(e.step(read(70), now: t0))                           // what the standard curve gives at 70 °C
        e.setCurve(FanCurve(points: [FanCurvePoint(temperatureC: 40, percent: 90),
                                     FanCurvePoint(temperatureC: 99, percent: 95)]))
        XCTAssertEqual(e.curve.problems(limitC: 90), [], "an edit must still be made safe")
        // The edit is made safe first: [(40, 90%), (99 °C, 95%)] becomes [(40, 90%), (90 °C, 100%)], which is 96% at 70 °C.
        // The speed it holds is what it was, and it eases toward that 96%: 39% of the gap in a second.
        let target = e.curve.percent(at: 70)
        XCTAssertEqual(target, 96, accuracy: 0.01)
        XCTAssertEqual(percent(e.step(read(70), now: at(1))), held + (target - held) * (1 - exp(-0.5)), accuracy: 0.01)
    }

    func testResetMakesTheNextReadingTheFirst() {
        var e = engine()
        _ = e.step(read(88), now: t0)
        e.reset()
        XCTAssertEqual(percent(e.step(read(55), now: at(1))), FanCurve.standard.percent(at: 55), accuracy: 0.001)
    }

    // MARK: Cadence

    func testCadenceGetsQuickerAsTheChipGetsHotter() {
        let c = FanCurve.standard                     // full speed at 88 °C, so the quickening runs from 50 °C to 88 °C
        XCTAssertEqual(FanCurveCadence.interval(selectedC: 45, previousC: 45, curve: c), 5)
        XCTAssertEqual(FanCurveCadence.interval(selectedC: 50, previousC: 50, curve: c), 5)
        XCTAssertEqual(FanCurveCadence.interval(selectedC: 69, previousC: 69, curve: c), 3, accuracy: 0.001)   // halfway
        XCTAssertEqual(FanCurveCadence.interval(selectedC: 88, previousC: 88, curve: c), 1)
        XCTAssertEqual(FanCurveCadence.interval(selectedC: 97, previousC: 97, curve: c), 1)
        var last = 6.0
        for t in stride(from: 40.0, through: 95, by: 1) {
            let i = FanCurveCadence.interval(selectedC: t, previousC: t, curve: c)
            XCTAssertLessThanOrEqual(i, last + 1e-9, "hotter must never be slower (\(t) °C)")
            last = i
        }
        // A climb is looked at every 2 seconds at the latest, and no slower than it would have been.
        XCTAssertEqual(FanCurveCadence.interval(selectedC: 49, previousC: 46.5, curve: c), 2)
        XCTAssertEqual(FanCurveCadence.interval(selectedC: 85, previousC: 82, curve: c), FanCurveCadence.interval(selectedC: 85, previousC: 85, curve: c))
        XCTAssertEqual(FanCurveCadence.interval(selectedC: nil, previousC: nil, curve: c), 5)
        // A curve that reaches full speed sooner quickens sooner.
        let short = FanCurve(points: [FanCurvePoint(temperatureC: 50, percent: 0), FanCurvePoint(temperatureC: 80, percent: 100)])
        XCTAssertEqual(FanCurveCadence.interval(selectedC: 80, previousC: 80, curve: short), 1)
    }

    func testLeaseIsThreeLooksAndNeverUnderTen() {
        XCTAssertEqual(FanCurveCadence.lease(for: 5), 15)
        XCTAssertEqual(FanCurveCadence.lease(for: 2), 10)
        XCTAssertEqual(FanCurveCadence.lease(for: 1), 10)
    }
}
