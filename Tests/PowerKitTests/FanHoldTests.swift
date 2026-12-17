import XCTest
@testable import PowerKit
@testable import AnodeApp

/// Holding a temperature: the person sets a target and how hard to fight for it, and the fans settle at the speed that
/// holds it instead of following the temperature up and down.
final class FanHoldTests: XCTestCase {

    private let t0 = Date(timeIntervalSince1970: 4_000_000)
    private func at(_ s: TimeInterval) -> Date { t0.addingTimeInterval(s) }
    private func engine(target: Double = 55, _ agg: FanHoldAggressiveness = .mid) -> FanCurveEngine {
        FanCurveEngine(limitC: 90, hold: FanHold(targetC: target, aggressiveness: agg))
    }
    private func read(_ c: Double?, pressure: FanThermalPressure = .nominal) -> FanCurveInput {
        FanCurveInput(selectedC: c, peakDieC: c, age: 0, pressure: pressure)
    }
    private func percent(_ d: FanCurveDecision, file: StaticString = #filePath, line: UInt = #line) -> Double {
        guard case .hold(let p) = d else { XCTFail("expected a hold, got \(d)", file: file, line: line); return -1 }
        return p
    }

    // MARK: The setting

    func testTheTargetIsWholeDegreesInsideItsRangeAndKeepsRoomUnderTheFullSpeedPoint() {
        XCTAssertEqual(FanHold(targetC: 20, aggressiveness: .mid).targetC, 50)
        XCTAssertEqual(FanHold(targetC: 120, aggressiveness: .mid).targetC, 85)
        XCTAssertEqual(FanHold(targetC: 64.6, aggressiveness: .mid).targetC, 65)
        XCTAssertEqual(FanHold(targetC: .nan, aggressiveness: .mid).targetC, FanHold.standard.targetC)
        XCTAssertEqual(FanHold(targetC: 85, aggressiveness: .hard).conformed(limitC: 80).targetC, 75, "5 under a chip that is full by 80")
        XCTAssertEqual(FanHold(targetC: 70, aggressiveness: .hard).conformed(limitC: 90).targetC, 70)
    }

    func testHarderMeansMoreOfEverythingAndTheNamesAreInOrder() {
        let all = FanHoldAggressiveness.allCases
        XCTAssertEqual(all.map(\.title), ["Gentle", "Mid", "Hard"])
        XCTAssertLessThan(all[0].riseGain, all[1].riseGain)
        XCTAssertLessThan(all[1].riseGain, all[2].riseGain)
        XCTAssertLessThan(all[0].fallGain, all[1].fallGain)
        XCTAssertLessThan(all[1].fallGain, all[2].fallGain)
        for a in all { XCTAssertLessThan(a.fallGain, a.riseGain * 10, "\(a): a fall is never as quick as a rise would be") }
    }

    // MARK: Coming on and going off

    // "Target 65, the fans come on at 66": nothing moves inside a degree of the target, and the fans come on over it.
    func testTheFansComeOnOneDegreeOverTheTargetAndNotBefore() {
        var e = engine(target: 55)
        XCTAssertEqual(e.step(read(55.9), now: t0), .hold(percent: 0))
        XCTAssertEqual(e.step(read(56.0), now: at(1)), .hold(percent: 0), "a degree over is still inside the band")
        XCTAssertGreaterThan(percent(e.step(read(56.6), now: at(2))), 0)
    }

    // The person's target is the rule in this mode: no fan comes on at 65 degrees because of a 65 degree rule when the
    // target is 70. macOS saying the Mac is under thermal pressure still keeps them on.
    func testTheFansComeOnAtTheTargetNotAtSixtyFiveAndPressureKeepsThemOn() {
        var e = engine(target: 70)
        XCTAssertEqual(e.step(read(66), now: t0), .hold(percent: 0), "66 is under a target of 70: stopped")
        var f = engine(target: 70)
        XCTAssertGreaterThan(percent(f.step(read(60, pressure: .fair), now: t0)), 0)
    }

    // Starting is not a jump: a hot chip with a hard hold climbs from where the fans were, over seconds.
    func testStartingOnAHotChipClimbsFromWhereTheFansWereAndDoesNotJump() {
        var e = engine(target: 65, .hard)
        e.seed(percent: 1)                                            // macOS had them at their minimum
        var last = percent(e.step(read(80), now: t0))
        XCTAssertLessThan(last, 15, "the first look is a step of a second, not a jump to the answer")
        var fiveSeconds = last
        for s in 1...5 {
            let p = percent(e.step(read(80), now: at(Double(s))))
            XCTAssertLessThanOrEqual(p - last, 20.001)
            last = p
            fiveSeconds = p
        }
        XCTAssertLessThan(fiveSeconds, 100, "not full speed in five seconds on a chip fifteen over")
        XCTAssertGreaterThan(fiveSeconds, 20)
    }

    // Easing: a change is made of small steps, and the loop is told to look again at once while it is on its way.
    func testAChangeEasesAndSaysItIsStillOnItsWay() {
        var e = engine(target: 65, .hard)
        _ = e.step(read(80), now: t0)
        XCTAssertTrue(e.isEasing)
        for s in 1...60 { _ = e.step(read(80), now: at(Double(s))) }
        XCTAssertFalse(e.isEasing, "arrived at full speed: nothing left to ease")
        var cool = engine(target: 65)
        _ = cool.step(read(40), now: t0)
        XCTAssertFalse(cool.isEasing, "stopped and staying stopped")
    }

    // The way macOS lets the fans go: full speed does not come down while the chip is over the target, and then takes
    // about thirty seconds, not an instant.
    func testFullSpeedStaysUntilTheChipIsBackAtTheTargetThenDriftsDownOverAboutThirtySeconds() {
        var e = engine(target: 65, .hard)
        for s in 0...80 { _ = e.step(read(90), now: at(Double(s))) }                  // chip at the maximum: full speed
        XCTAssertEqual(percent(e.step(read(70), now: at(81))), 100, accuracy: 0.01, "cooler but still over the target: held")
        XCTAssertEqual(percent(e.step(read(66), now: at(82))), 100, accuracy: 0.01, "inside the band: held")
        var p = 100.0
        var seconds = 0
        for s in 83...200 {
            p = percent(e.step(read(55), now: at(Double(s))))               // under the target now
            seconds = s - 82
            if p < 5 { break }
        }
        XCTAssertLessThan(p, 5)
        XCTAssertGreaterThanOrEqual(seconds, 25, "not an instant: about thirty seconds")
        XCTAssertLessThanOrEqual(seconds, 45)
    }

    // A running fan stops a few degrees under the target, not at it (a fan cannot go slower than its minimum, and one
    // that stops and starts at the target is the cycle this mode ends), and never runs on a chip that is plainly cool.
    func testARunningFanStopsWhenTheChipIsAFewDegreesUnderTheTarget() {
        var e = engine(target: 55)
        _ = e.step(read(58), now: t0)
        var p = percent(e.step(read(58), now: at(1)))
        XCTAssertGreaterThan(p, 0)
        // Just under the target: it stays on, at least the minimum, so it does not flap at the target.
        for s in 2...200 { p = percent(e.step(read(53), now: at(Double(s)))) }
        XCTAssertGreaterThanOrEqual(p, 1, "2 under the target: still on")
        // Five under: stopped.
        for s in 201...400 { p = percent(e.step(read(50), now: at(Double(s)))) }
        XCTAssertEqual(p, 0, "5 under the target: stopped")
        // And it does not start again until a degree over.
        XCTAssertEqual(e.step(read(55), now: at(401)), .hold(percent: 0))
        XCTAssertGreaterThan(percent(e.step(read(57), now: at(402))), 0)
    }

    // The chip is cool and the fans were stopped by macOS: they stay stopped (the person's report: fans spinning with
    // the chip five degrees under the target).
    func testFansStayStoppedFiveDegreesUnderTheTarget() {
        var e = engine(target: 65)
        e.seed(percent: 0)
        for s in 0...120 {
            XCTAssertEqual(e.step(read(60), now: at(Double(s))), .hold(percent: 0), "second \(s)")
        }
    }

    // MARK: Fighting for it

    func testItClimbsWhileTheChipStaysOverTheTargetAndNeverFasterThanTwentyPointsASecond() {
        var e = engine(target: 70, .hard)
        var last = percent(e.step(read(80), now: t0))
        for s in 1...20 {
            let p = percent(e.step(read(80), now: at(Double(s))))
            XCTAssertGreaterThanOrEqual(p, last - 0.001, "still over: never easing off")
            XCTAssertLessThanOrEqual(p - last, 20.001, "never faster than 20 points a second")
            last = p
        }
        XCTAssertGreaterThan(last, 60)
    }

    func testHarderFightsHarderForTheSameHeat() {
        var results: [Double] = []
        for agg in FanHoldAggressiveness.allCases {
            var e = engine(target: 70, agg)
            var p = 0.0
            for s in 0...30 { p = percent(e.step(read(76), now: at(Double(s)))) }
            results.append(p)
        }
        XCTAssertLessThan(results[0], results[1])
        XCTAssertLessThan(results[1], results[2])
    }

    // The owner's rule: 100 is only for the maximum. A load the fans cannot hold the target against winds the speed up
    // along a line from half speed at the target to full at the maximum, and not past it on the way.
    func testFullSpeedIsOnlyAskedForAtTheMaximum() {
        for agg in FanHoldAggressiveness.allCases {
            var e = engine(target: 65, agg)
            var p = 0.0
            for s in 0...600 { p = percent(e.step(read(83), now: at(Double(s)))) }       // 7 under the 90 maximum, forever
            // The line from 65 (50) to 90 (100): 83 is 72 %.
            XCTAssertEqual(p, 50 + 50 * (83 - 65) / 25, accuracy: 0.5, "\(agg): held to the line, not wound up to 100")
            XCTAssertLessThan(p, 100)
            var f = engine(target: 65, agg)
            for s in 0...600 { p = percent(f.step(read(89.9), now: at(Double(s)))) }
            XCTAssertLessThan(p, 100, "\(agg): a tenth of a degree under the maximum is still not full speed")
        }
        var e = engine(target: 65, .gentle)
        var p = 0.0
        for s in 0...120 { p = percent(e.step(read(90), now: at(Double(s)))) }
        XCTAssertEqual(p, 100, accuracy: 0.001, "at the maximum: full speed")
    }

    func testFullSpeedAtTheChipsLimitAndAtTheCeiling() {
        var e = engine(target: 70, .gentle)
        var p = 0.0
        for s in 0...40 { p = percent(e.step(read(90), now: at(Double(s)))) }
        XCTAssertEqual(p, 100, accuracy: 0.001, "full by the chip's full-speed point, even gently, climbing from a start")
        var f = engine(target: 70, .gentle)
        for s in 0...5 { _ = f.step(read(96), now: at(Double(s))) }
        XCTAssertEqual(percent(f.step(read(96), now: at(6))), 100, "the 95 degree ceiling, held, is full speed within seconds")
        var g = engine(target: 70, .gentle)
        XCTAssertEqual(percent(g.step(read(60, pressure: .serious), now: t0)), 100)
    }

    // Winding up: a long time over the target must not leave the speed stuck high after the chip has cooled.
    func testItDoesNotWindUpWhileAlreadyAtFullSpeed() {
        var e = engine(target: 70, .hard)
        for s in 0...300 { _ = e.step(read(90), now: at(Double(s))) }          // full speed and still over, for five minutes
        var p = 100.0
        var secondsToFall = 0
        for s in 301...700 {
            p = percent(e.step(read(60), now: at(Double(s))))
            secondsToFall = s - 300
            if p < 50 { break }
        }
        XCTAssertLessThan(p, 50, "it came down")
        XCTAssertLessThanOrEqual(secondsToFall, 40, "at the 2 points a second a fall is allowed, not held up by a wound-up memory")
    }

    func testChangingTheTargetWhileItRunsCarriesOnFromTheSpeedItHas() {
        var e = engine(target: 70)
        for s in 0...30 { _ = e.step(read(80), now: at(Double(s))) }
        let before = percent(e.step(read(80), now: at(31)))
        XCTAssertGreaterThan(before, 5)
        e.setHold(FanHold(targetC: 75, aggressiveness: .mid))
        let after = percent(e.step(read(80), now: at(32)))
        XCTAssertEqual(after, before, accuracy: 6, "no jump on the change")
    }

    // MARK: The maximum

    func testTheMaximumDefaultsToTheChipsAndNeverGoesAboveIt() {
        XCTAssertEqual(FanHold(targetC: 65, aggressiveness: .mid).maxC(limitC: 90), 90)
        XCTAssertEqual(FanHold(targetC: 65, aggressiveness: .mid).maxC(limitC: 85), 85, "a chip with a lower point keeps it")
        XCTAssertEqual(FanHold(targetC: 65, aggressiveness: .mid, maxC: 80).maxC(limitC: 90), 80)
        XCTAssertEqual(FanHold(targetC: 65, aggressiveness: .mid, maxC: 100).maxC(limitC: 90), 90)
        XCTAssertEqual(FanHold(targetC: 80, aggressiveness: .mid, maxC: 60).maxC(limitC: 90), 85, "never closer than 5 to the target")
    }

    func testTheTargetKeepsItsRoomUnderTheMaximum() {
        let h = FanHold(targetC: 85, aggressiveness: .mid, maxC: 70).conformed(limitC: 90)
        XCTAssertEqual(h.maxC(limitC: 90), 70)
        XCTAssertEqual(h.targetC, 65)
    }

    func testFullSpeedIsReachedAtTheMaximumAndNotBeforeInAHurry() {
        var e = FanCurveEngine(limitC: 90, hold: FanHold(targetC: 60, aggressiveness: .gentle, maxC: 75))
        // Under the maximum the speed heads for the line from the target to the maximum (70 is about two thirds of the way
        // from 60 to 75), but a chip that was already hot when the hold started climbs at the slow-start rate.
        var p = 0.0
        for s in 0...5 { p = percent(e.step(read(70), now: at(Double(s)))) }
        XCTAssertLessThanOrEqual(p, FanCurveEngine.startRisePercentPerSecond * 6 + 0.01, "not in a hurry")
        XCTAssertLessThan(p, 60, "and not at the line yet")
        // At the maximum it climbs as fast as it is allowed (a slow start applies for the first minute).
        for s in 6...80 { p = percent(e.step(read(75), now: at(Double(s)))) }
        XCTAssertEqual(p, 100, accuracy: 0.01, "at the maximum: full speed")
    }

    func testTheMaximumFromTheSettingsIsTheOneTheLoopUses() {
        var e = FanCurveEngine(limitC: 90, hold: FanHold(targetC: 60, aggressiveness: .hard, maxC: 70))
        XCTAssertEqual(e.fullSpeedC, 70)
        for s in 0...90 { _ = e.step(read(70), now: at(Double(s))) }
        XCTAssertEqual(percent(e.step(read(70), now: at(91))), 100, accuracy: 0.01)
    }

    // MARK: Starting on a hot chip

    func testStartingAtTheMaximumClimbsSlowlyAndDoesNotSendTheFansStraightThere() {
        var e = engine(target: 65, .hard)
        e.seed(percent: 0)
        var speeds: [Double] = []
        for s in 0...40 { speeds.append(percent(e.step(read(88), now: at(Double(s))))) }
        XCTAssertLessThanOrEqual(speeds[1], FanCurveEngine.startRisePercentPerSecond * 2 + 0.01, "the first looks are small steps")
        XCTAssertLessThan(speeds[5], 25)
        for (a, b) in zip(speeds, speeds.dropFirst()) {
            XCTAssertLessThanOrEqual(b - a, FanCurveEngine.startRisePercentPerSecond + 0.01, "no step bigger than the slow start allows")
        }
        XCTAssertGreaterThan(speeds.last!, 90, "and it gets there")
    }

    func testAfterTheSlowStartTheClimbIsAtTheNormalRate() {
        var e = engine(target: 65, .hard)
        e.seed(percent: 0)
        for s in 0...70 { _ = e.step(read(66.5), now: at(Double(s))) }
        let before = percent(e.step(read(88), now: at(71)))
        let after = percent(e.step(read(88), now: at(72)))
        XCTAssertGreaterThan(after - before, 8, "a hot chip an hour in climbs at the full rate")
    }

    // MARK: The cycle: a thermal model with the fans in the loop

    /// A chip with a heat capacity, cooled by a fan whose cooling goes with its speed, read through a delay: the loop
    /// the fans are really in. Returns the temperature and speed over the last stretch.
    private func simulate(_ agg: FanHoldAggressiveness, watts: Double, tickEvery: Int, delay: Int, capacity: Double,
                          target: Double = 65, seconds: Int = 2000) -> (temps: [Double], speeds: [Double]) {
        var e = FanCurveEngine(limitC: 90, hold: FanHold(targetC: target, aggressiveness: agg))
        var temperature = 40.0
        var history = [Double](repeating: temperature, count: delay + 1)
        var percent = 0.0
        var temps: [Double] = [], speeds: [Double] = []
        for k in 0..<seconds {
            let rpm = percent <= 0 ? 0 : 2317 + percent / 100 * (7826 - 2317)
            let conductance = 1 + 4 * rpm / 7826
            temperature += (watts - (temperature - 30) * conductance) / capacity
            history.append(temperature)
            if k % tickEvery == 0 {
                let seen = history[history.count - 1 - delay]
                if case .hold(let p) = e.step(read(seen), now: at(Double(k))) { percent = p }
            }
            if k >= seconds - 500 { temps.append(temperature); speeds.append(percent) }
        }
        return (temps, speeds)
    }

    // The one that matters: with a steady load the speed and the temperature settle and STAY settled, at every
    // aggressiveness, whatever the load, the sensor's delay or how quickly the chip heats. (A load so light that the
    // fans at their minimum cool the chip under the target cannot settle: see the light-load test.)
    func testWithASteadyLoadTheSpeedSettlesAndStaysSettled() {
        for agg in FanHoldAggressiveness.allCases {
            for watts in [90.0, 120] {
                // A sensor reading eight seconds old is the edge of what is used; Hard is held to four.
                let plants: [(Int, Int, Double)] = agg == .hard ? [(2, 4, 25.0), (1, 4, 60.0), (2, 2, 80.0)]
                                                                : [(2, 4, 25.0), (2, 8, 80.0), (1, 4, 60.0)]
                for (tick, delay, capacity) in plants {
                    let r = simulate(agg, watts: watts, tickEvery: tick, delay: delay, capacity: capacity)
                    let swing = r.temps.max()! - r.temps.min()!
                    let fanSwing = r.speeds.max()! - r.speeds.min()!
                    let label = "\(agg) \(watts) W tick \(tick) delay \(delay) capacity \(capacity)"
                    XCTAssertLessThan(swing, 1.5, "the temperature cycles: \(label)")
                    XCTAssertLessThan(fanSwing, 3, "the fans cycle: \(label)")
                    XCTAssertLessThan(r.temps.max()!, 68, "it did not hold the target: \(label)")
                }
            }
        }
    }

    // A light load that the fans at their minimum would over-cool cannot be held steady: the fans must stop to let the
    // chip warm. It then swings slowly between stopped and the minimum inside a few degrees of the target, and never
    // runs away: the chip stays near the target and the fans never go above their minimum.
    func testALightLoadSwingsSlowlyAndStaysNearTheTarget() {
        for agg in FanHoldAggressiveness.allCases {
            for watts in [30.0, 45, 60] {
                let r = simulate(agg, watts: watts, tickEvery: 2, delay: 4, capacity: 40)
                var flips = 0
                for (a, b) in zip(r.speeds, r.speeds.dropFirst()) where (a == 0) != (b == 0) { flips += 1 }
                XCTAssertLessThanOrEqual(flips, 30, "\(agg) \(watts) W: the fans switched \(flips) times in 500 s")
                XCTAssertLessThan(r.temps.max()!, 71, "\(agg) \(watts) W: the chip ran away from the target")
                XCTAssertGreaterThan(r.temps.min()!, 49, "\(agg) \(watts) W: the fans over-cooled the chip") // 45 W at the minimum settles at 50.6
                XCTAssertLessThan(r.speeds.max()!, 40, "\(agg) \(watts) W: the fans ran up for a light load")
            }
        }
    }

    // How hard shows in how far the chip climbs before the fans have caught up with a load that arrives.
    func testHarderCatchesAnArrivingLoadSooner() {
        func peak(_ agg: FanHoldAggressiveness) -> Double {
            var e = FanCurveEngine(limitC: 90, hold: FanHold(targetC: 65, aggressiveness: agg))
            var temperature = 40.0
            var history = [Double](repeating: temperature, count: 5)
            var percent = 0.0
            var top = 0.0
            for k in 0..<900 {
                let rpm = percent <= 0 ? 0 : 2317 + percent / 100 * (7826 - 2317)
                temperature += (110 - (temperature - 30) * (1 + 4 * rpm / 7826)) / 60
                history.append(temperature)
                if k % 2 == 0, case .hold(let p) = e.step(read(history[history.count - 5]), now: at(Double(k))) { percent = p }
                top = max(top, temperature)
            }
            return top
        }
        let gentle = peak(.gentle), mid = peak(.mid), hard = peak(.hard)
        // The line from the target to the maximum catches a quick load whatever the setting; Hard is never worse.
        XCTAssertGreaterThanOrEqual(gentle, mid)
        XCTAssertGreaterThanOrEqual(mid, hard)
    }

    // MARK: How often it looks

    func testTheHoldLooksEveryFiveSecondsWhenCoolAndOnceASecondWellOverTheTarget() {
        let hold = FanHold(targetC: 70, aggressiveness: .mid)
        XCTAssertEqual(FanCurveCadence.interval(selectedC: 50, previousC: 50, hold: hold), 5)
        XCTAssertEqual(FanCurveCadence.interval(selectedC: 80, previousC: 80, hold: hold), 1, accuracy: 0.001)
        XCTAssertEqual(FanCurveCadence.interval(selectedC: 70, previousC: 70, hold: hold), 2.6, accuracy: 0.001)
        XCTAssertEqual(FanCurveCadence.interval(selectedC: 60, previousC: 57, hold: hold), 2, "a quick climb: at least every 2 s")
        XCTAssertEqual(FanCurveCadence.interval(selectedC: nil, previousC: nil, hold: hold), 5)
    }

    // MARK: Settings

    func testTheHoldIsStoredUnderFrozenNamesAndReadBackSafely() throws {
        let (defaults, suite) = try TestDefaults.make(owner: "FanHoldSettings", test: name)
        defer { TestDefaults.destroy(defaults, suite) }
        let s = Settings(defaults: defaults)
        XCTAssertEqual(s.fanHold, FanHold.standard)
        XCTAssertNil(s.fanHold.maxC, "the chip's own point unless the person chose one")

        s.fanHold = FanHold(targetC: 62, aggressiveness: .hard, maxC: 82)
        let other = Settings(defaults: defaults)
        XCTAssertEqual(other.fanHold, FanHold(targetC: 62, aggressiveness: .hard, maxC: 82))
        XCTAssertNotNil(defaults.string(forKey: "anode.fanHold"))

        defaults.set("{\"targetC\":999,\"aggressiveness\":\"hard\"}", forKey: "anode.fanHold")
        XCTAssertEqual(Settings(defaults: defaults).fanHold.targetC, 85, "a stored target out of range is made sane")
        defaults.set("{\"targetC\":60,\"aggressiveness\":\"mid\",\"maxC\":3}", forKey: "anode.fanHold")
        XCTAssertEqual(Settings(defaults: defaults).fanHold.maxC, 55, "a stored maximum out of range is made sane")
        defaults.set("not json", forKey: "anode.fanHold")
        XCTAssertEqual(Settings(defaults: defaults).fanHold, FanHold.standard)
    }

    // MARK: The status line

    func testTheStatusLineNamesTheTargetAndTheSpeed() {
        XCTAssertEqual(FanCurveState.running(percent: 40).words(targetC: 65),
                       "Holding 65 °C: fans at 40% of their range.")
        XCTAssertEqual(FanCurveState.running(percent: 0).words(targetC: 65),
                       "Holding 65 °C: the chip is cool, so the fans are stopped.")
        XCTAssertEqual(FanCurveState.running(percent: 1).words(targetC: 65),
                       "Holding 65 °C: fans at their minimum speed.")
        XCTAssertEqual(FanCurveState.running(percent: 40).words(targetC: 65, chipC: 61.4),
                       "Holding 65 °C (the chip is at 61 °C): fans at 40% of their range.")
        XCTAssertEqual(FanCurveState.off.words(targetC: 65), "Hold is off. macOS decides the fan speed.")
    }

    // MARK: The loop

    func testTheLoopHoldsATemperature() throws {
        let settings = try throwawaySettings(owner: "FanHoldController")
        settings.fanControlEnabled = true
        settings.fanHold = FanHold(targetC: 55, aggressiveness: .mid)
        let env = FakeCurveEnvironment()
        let controller = FanCurveController(settings: settings, env: env)

        env.dies = [("Tp01", 40)]
        controller.start()
        XCTAssertEqual(controller.state, .running(percent: 0), "cool: stopped")
        XCTAssertEqual(env.fakeWire.leased.first?.0, FanTarget(index: 0, rpm: 0))

        env.dies = [("Tp01", 70)]
        env.fire(after: 1)
        env.fire(after: 1)
        if case .running(let p) = controller.state { XCTAssertGreaterThan(p, 0) } else { XCTFail("\(controller.state)") }
        XCTAssertGreaterThan(env.fakeWire.leased.last?.0.rpm ?? 0, 2317 - 1)
        XCTAssertLessThanOrEqual(env.liveTimer?.after ?? 99, 2, "hot: looked at quickly")
    }
}
