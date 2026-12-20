import XCTest
@testable import PowerKit

/// Ready By in the pure policy. From a plug-in it holds at the Hold Limit; at the start (the time less the estimated
/// charge and an hour, worked out once and kept) it charges to the Hard Limit of the time's day, and stays there. Every
/// number the rule uses is pinned here from its own constant, so changing one is a visible change of a test and not a
/// silent change of what the Mac does overnight.
final class ReadyByPolicyTests: XCTestCase {

    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private let hour: TimeInterval = 3600
    private let minute: TimeInterval = 60

    /// Hard Limit 80, Ready By on, Hold No Higher Than 60, nothing else.
    private func settings(limit: Int = 80, readyBy: Bool = true, holdAtMost: Int? = 60) -> ChargeSettingsSnapshot {
        ChargeSettingsSnapshot(limit: limit, driftEnabled: false, driftGap: 5,
                               pauseWhenHotEnabled: false, maxTemperatureC: 35,
                               drainAutomatically: false,
                               readyByEnabled: readyBy, readyByMinutes: 420, readyByHoldAtMost: holdAtMost)
    }

    /// A charger plugged in a minute before `t0`, the week's latest event ten hours before that, at 0.8 percent a minute.
    private func inputs(percent: Int = 54, at now: Date? = nil, by: Date?, rate: Double = 0.8,
                        onAC: Bool = true, sleeping: Bool = false, fullCharge: Bool = false,
                        manualDrain: Bool = false, temperature: Double? = 25, limit: Int? = nil,
                        connectedAt: Date?? = nil, lastEventAt: Date? = nil, measuring: Bool = false) -> ChargeInputs {
        ChargeInputs(percent: percent, onAC: onAC, temperatureC: temperature, sleeping: sleeping,
                     fullCharge: fullCharge, manualDrain: manualDrain, now: now ?? t0, readyBy: by, chargeRate: rate,
                     readyByLimit: limit, lastEventAt: lastEventAt ?? t0.addingTimeInterval(-10 * 3600),
                     connectedAt: connectedAt ?? t0.addingTimeInterval(-60), measureCharger: measuring)
    }

    /// The seconds before the time that charging starts, for a climb from `level` to `limit`: the climb and an hour.
    private func lead(level: Int, limit: Int = 80, rate: Double = 0.8) -> TimeInterval {
        ChargePolicy.minutesToCharge(from: level, to: limit, rate: rate) * 60 + 3600
    }

    // ── The constants ───────────────────────────────────────────────────────

    func testTheNamedNumbers() {
        XCTAssertEqual(ChargePolicy.readyByFloor, 50)
        XCTAssertEqual(ChargePolicy.readyByBelowLimit, 20)
        XCTAssertEqual(ChargePolicy.readyByMargin, 3600)
        XCTAssertEqual(ChargePolicy.chargeTaperAbove, 80)
        XCTAssertEqual(ChargePolicy.chargeTaperFactor, 0.4)
        XCTAssertEqual(ChargePolicy.chargeTopOffAbove, 95)
        XCTAssertEqual(ChargePolicy.chargeTopOffFactor, 0.5)
        XCTAssertEqual(ChargePolicy.defaultReadyByMinutes, 420)
        XCTAssertEqual(ChargePolicy.chargeRateRange, 0.1...3.0)
    }

    func testTimeToChargeCountsTheTaperAndTheLastFivePointsSlower() {
        // Straight: 26 points at 0.8 a minute.
        XCTAssertEqual(ChargePolicy.minutesToCharge(from: 54, to: 80, rate: 0.8), 32.5, accuracy: 1e-9)
        // Entirely above 80, nothing learned for it: 15 points at 0.4 of the rate (0.32), 5 at half of that (0.16).
        XCTAssertEqual(ChargePolicy.minutesToCharge(from: 80, to: 100, rate: 0.8), 78.125, accuracy: 1e-9)
        XCTAssertEqual(ChargePolicy.minutesToCharge(from: 90, to: 100, rate: 0.8), 46.875, accuracy: 1e-9)
        XCTAssertEqual(ChargePolicy.minutesToCharge(from: 80, to: 90, rate: 0.8), 31.25, accuracy: 1e-9)
        XCTAssertEqual(ChargePolicy.minutesToCharge(from: 96, to: 100, rate: 0.8), 25, accuracy: 1e-9)
        // Across 80: all three parts.
        XCTAssertEqual(ChargePolicy.minutesToCharge(from: 54, to: 100, rate: 0.8), 110.625, accuracy: 1e-9)
        // Nothing to charge.
        XCTAssertEqual(ChargePolicy.minutesToCharge(from: 80, to: 80, rate: 0.8), 0)
        XCTAssertEqual(ChargePolicy.minutesToCharge(from: 90, to: 60, rate: 0.8), 0)
    }

    /// The night this was written for: 75% to a limit of 100% on a charger learned at 1.58 a minute. Counting the taper
    /// at half the rate gave 28.5 minutes; the battery took 34.5 to reach 98% and longer for the rest, so the 15-minute
    /// margin was all that got it there. The estimate now is longer than what the climb to 98% took.
    func testTheEstimateForTheNightItWasShortIsNowLongEnough() {
        let now = ChargePolicy.minutesToCharge(from: 75, to: 100, rate: 1.58)
        let steady: Double = 5 / 1.58, taper: Double = 15 / 0.632, last: Double = 5 / 0.316
        XCTAssertEqual(now, steady + taper + last, accuracy: 1e-9)
        XCTAssertGreaterThan(now, 39.5, "the climb to 98% alone took 34.5 minutes")
        let before: Double = steady + 20 / 0.79
        XCTAssertEqual(before, 28.5, accuracy: 0.05, "what it was that night")
    }

    /// Once the rate above 80% has been learned it is what is counted, in place of the share of the steady rate.
    func testALearnedRateAboveEightyIsCounted() {
        XCTAssertEqual(ChargePolicy.minutesToCharge(from: 80, to: 95, rate: 1.58, rateAbove80: 0.5), 30, accuracy: 1e-9)
        XCTAssertEqual(ChargePolicy.minutesToCharge(from: 70, to: 100, rate: 1.0, rateAbove80: 0.5), 60, accuracy: 1e-9)
        // Below 80 it changes nothing.
        XCTAssertEqual(ChargePolicy.minutesToCharge(from: 54, to: 80, rate: 0.8, rateAbove80: 0.1), 32.5, accuracy: 1e-9)
    }

    /// A taper learned as faster than the charge below it is a misreading, and one that is not a rate is none: the
    /// charge would start late, which is the direction that must not happen.
    func testALearnedRateAboveEightyIsNeverBelievedFasterThanTheRateBelowIt() {
        XCTAssertEqual(ChargePolicy.minutesToCharge(from: 80, to: 95, rate: 1.0, rateAbove80: 2.5), 15, accuracy: 1e-9)
        let guessed = ChargePolicy.minutesToCharge(from: 80, to: 95, rate: 1.0)
        for bad in [Double.nan, .infinity, 0, -1] {
            XCTAssertEqual(ChargePolicy.minutesToCharge(from: 80, to: 95, rate: 1.0, rateAbove80: bad), guessed,
                           accuracy: 1e-9, "rate above 80 of \(bad)")
        }
        // And never slower than the slowest charger's taper.
        XCTAssertEqual(ChargePolicy.minutesToCharge(from: 80, to: 95, rate: 1.0, rateAbove80: 0.0001), 375, accuracy: 1e-9)
    }

    /// The policy passes what it is given: with a learned rate above 80 the start moment moves with it.
    func testTheStartMomentUsesTheLearnedRateAboveEighty() throws {
        let by = t0.addingTimeInterval(8 * hour)
        var m = ChargeMemory()
        var i = inputs(percent: 85, by: by)
        i.chargeRateAbove80 = 0.2
        let d = ChargePolicy.decide(settings(limit: 100, holdAtMost: nil), i, &m)
        let lead: TimeInterval = (50.0 + 50.0) * 60 + 3600   // 10 points at 0.2 a minute, 5 at 0.1, and the hour
        XCTAssertEqual(by.timeIntervalSince(try XCTUnwrap(d.readyBy?.raiseAt)), lead, accuracy: 1e-6)
    }

    /// A rate that is not a charger's is the slowest one: it starts early, never late.
    func testTimeToChargeBelievesOnlyRatesInsideTheRange() {
        let slowest = ChargePolicy.minutesToCharge(from: 50, to: 80, rate: 0.1)
        for bad in [Double.nan, .infinity, -1, 0] {
            XCTAssertEqual(ChargePolicy.minutesToCharge(from: 50, to: 80, rate: bad), slowest, "rate \(bad)")
        }
        XCTAssertEqual(ChargePolicy.minutesToCharge(from: 50, to: 80, rate: 0.01), slowest)
        XCTAssertEqual(ChargePolicy.minutesToCharge(from: 50, to: 80, rate: 50),
                       ChargePolicy.minutesToCharge(from: 50, to: 80, rate: 3), "faster than 3 is a misreading")
    }

    // ── The Hold Limit ──────────────────────────────────────────────────────

    func testTheHoldLimit() {
        XCTAssertEqual(ChargePolicy.readyByHoldLevel(limit: 100, holdAtMost: 80), 80)
        XCTAssertEqual(ChargePolicy.readyByHoldLevel(limit: 100, holdAtMost: nil), 80, "20 under the Hard Limit")
        XCTAssertEqual(ChargePolicy.readyByHoldLevel(limit: 70, holdAtMost: 90), 70, "never above the Hard Limit")
        XCTAssertEqual(ChargePolicy.readyByHoldLevel(limit: 60, holdAtMost: nil), 50, "never below the floor")
        XCTAssertEqual(ChargePolicy.readyByHoldLevel(limit: 100, holdAtMost: 40), 50, "never below the floor")
    }

    /// Plugged in below the Hold Limit: charged up to it and held there until the start.
    func testAPlugInHoldsAtTheHoldLimitUntilTheStart() throws {
        let by = t0.addingTimeInterval(10 * hour)
        var m = ChargeMemory()
        let d = ChargePolicy.decide(settings(limit: 100, holdAtMost: 80), inputs(percent: 60, by: by), &m)
        XCTAssertEqual(d.reason, .readyBy)
        XCTAssertEqual(d.osLimit, 80)
        let r = try XCTUnwrap(d.readyBy)
        XCTAssertEqual(r.raiseTo, 100)
        XCTAssertEqual(by.timeIntervalSince(try XCTUnwrap(r.raiseAt)), lead(level: 60, limit: 100), accuracy: 1e-6,
                       "counted from where the battery is, below the hold")
    }

    /// Plugged in above the Hold Limit: macOS's limit is the hold, so the Mac runs from the battery down to it.
    func testAboveTheHoldLimitItIsLetComeDownToIt() throws {
        let by = t0.addingTimeInterval(10 * hour)
        var m = ChargeMemory()
        let d = ChargePolicy.decide(settings(limit: 100, holdAtMost: 60), inputs(percent: 95, by: by), &m)
        XCTAssertEqual(d.osLimit, 60)
        XCTAssertNil(d.dischargeTo)
        XCTAssertEqual(by.timeIntervalSince(try XCTUnwrap(d.readyBy?.raiseAt)), lead(level: 60, limit: 100),
                       accuracy: 1e-6, "counted from the hold: a battery still above it needs less, so it is early")
    }

    /// With Hold No Higher Than off, a battery above 20 under the Hard Limit is held where it is.
    func testWithHoldNoHigherThanOffABatteryAboveIsHeldWhereItIs() {
        let by = t0.addingTimeInterval(10 * hour)
        var m = ChargeMemory()
        XCTAssertEqual(ChargePolicy.decide(settings(limit: 100, holdAtMost: nil), inputs(percent: 90, by: by), &m).osLimit,
                       90)
        // The level is kept: a sag does not take it down.
        XCTAssertEqual(ChargePolicy.decide(settings(limit: 100, holdAtMost: nil),
                                           inputs(percent: 88, at: t0.addingTimeInterval(60), by: by), &m).osLimit, 90)
    }

    // ── The start ───────────────────────────────────────────────────────────

    /// The start is worked out once. A different reading, rate or load later never moves it.
    func testTheStartIsWorkedOutOnceAndKept() throws {
        let by = t0.addingTimeInterval(10 * hour)
        var m = ChargeMemory()
        let first = try XCTUnwrap(ChargePolicy.decide(settings(), inputs(percent: 54, by: by), &m).readyBy?.raiseAt)
        for k in 1...20 {
            let later = t0.addingTimeInterval(Double(k) * 10 * minute)
            let d = ChargePolicy.decide(settings(), inputs(percent: 40 + k, at: later, by: by, rate: Double(k) / 10), &m)
            XCTAssertEqual(d.readyBy?.raiseAt, first, "moved at step \(k)")
        }
    }

    /// From the start it charges to the Hard Limit, and that stays started until the time, whatever happens.
    func testFromTheStartItChargesToTheHardLimitAndStays() throws {
        let by = t0.addingTimeInterval(10 * hour)
        var m = ChargeMemory()
        let start = try XCTUnwrap(ChargePolicy.decide(settings(), inputs(by: by), &m).readyBy?.raiseAt)
        XCTAssertEqual(ChargePolicy.decide(settings(), inputs(at: start.addingTimeInterval(-1), by: by), &m).osLimit, 60)
        let d = ChargePolicy.decide(settings(), inputs(percent: 60, at: start, by: by), &m)
        XCTAssertEqual(d.osLimit, 80)
        XCTAssertNil(d.readyBy?.raiseAt)
        XCTAssertEqual(m.readyBy?.started, true)
        for p in [61, 70, 79] {
            XCTAssertEqual(ChargePolicy.decide(settings(), inputs(percent: p, at: start.addingTimeInterval(600), by: by),
                                               &m).osLimit, 80)
        }
    }

    func testNotEnoughTimeChargesAtOnce() {
        var m = ChargeMemory()
        let d = ChargePolicy.decide(settings(), inputs(percent: 54, by: t0.addingTimeInterval(30 * minute)), &m)
        XCTAssertEqual(d.osLimit, 80)
        XCTAssertEqual(d.reason, .readyBy)
        XCTAssertNil(d.readyBy?.raiseAt)
    }

    /// Ready By charges to the Hard Limit of its time's day, which may not be the one in force now.
    func testItChargesToTheHardLimitOfTheTimesDay() {
        let by = t0.addingTimeInterval(10 * hour)
        var m = ChargeMemory()
        let hold = ChargePolicy.decide(settings(limit: 70, holdAtMost: 80), inputs(percent: 55, by: by, limit: 100), &m)
        XCTAssertEqual(hold.osLimit, 80, "the Hold Limit is under the day's 100, not today's 70")
        XCTAssertEqual(hold.readyBy?.raiseTo, 100)
        let start = hold.readyBy!.raiseAt!
        XCTAssertEqual(ChargePolicy.decide(settings(limit: 70, holdAtMost: 80),
                                           inputs(at: start, by: by, limit: 100), &m).osLimit, 100)
    }

    // ── Only a plug-in holds ────────────────────────────────────────────────

    /// A charger already connected when the week's latest event came (a Ready By time passed, or a day's midnight)
    /// holds at the Hard Limit in force: after the time it stays at the limit.
    func testAfterTheTimeItStaysAtTheHardLimit() throws {
        let by = t0.addingTimeInterval(20 * hour)
        var m = ChargeMemory()
        let d = ChargePolicy.decide(settings(), inputs(percent: 80, by: by, connectedAt: t0.addingTimeInterval(-12 * hour),
                                                       lastEventAt: t0.addingTimeInterval(-2 * hour)), &m)
        XCTAssertEqual(d.reason, .limit)
        XCTAssertEqual(d.osLimit, 80)
        XCTAssertNotNil(m.readyBy, "the next start is still planned")
    }

    /// A charger found connected when Anode starts is not held: the Hard Limit in force decides.
    func testAChargerFoundConnectedIsNotHeld() {
        var m = ChargeMemory()
        let d = ChargePolicy.decide(settings(), inputs(percent: 54, by: t0.addingTimeInterval(10 * hour),
                                                       connectedAt: .some(nil)), &m)
        XCTAssertEqual(d.reason, .limit)
        XCTAssertEqual(d.osLimit, 80)
    }

    /// Plugged in after the latest event, the next start ends the hold; then the time passes and it is an event, and the
    /// connection is no longer a fresh one.
    func testTheHoldIsOnlyUntilTheFirstStart() throws {
        let by = t0.addingTimeInterval(10 * hour)
        var m = ChargeMemory()
        let start = try XCTUnwrap(ChargePolicy.decide(settings(), inputs(by: by), &m).readyBy?.raiseAt)
        _ = ChargePolicy.decide(settings(), inputs(at: start, by: by), &m)
        // The next day: the time passed is the latest event, after the plug-in.
        let next = by.addingTimeInterval(24 * hour)
        let d = ChargePolicy.decide(settings(), inputs(percent: 80, at: by.addingTimeInterval(hour), by: next,
                                                       lastEventAt: by), &m)
        XCTAssertEqual(d.reason, .limit)
        XCTAssertEqual(d.osLimit, 80)
    }

    // ── Measuring ───────────────────────────────────────────────────────────

    /// Measuring charges to the Hard Limit, and the plan is made after it, with the rate it measured.
    func testMeasuringComesFirstAndThePlanUsesWhatItMeasured() throws {
        let by = t0.addingTimeInterval(10 * hour)
        var m = ChargeMemory()
        let d = ChargePolicy.decide(settings(), inputs(by: by, measuring: true), &m)
        XCTAssertEqual(d.osLimit, 80)
        XCTAssertEqual(d.readyBy?.measuring, true)
        XCTAssertNil(m.readyBy)
        let after = ChargePolicy.decide(settings(), inputs(percent: 55, at: t0.addingTimeInterval(90), by: by, rate: 1.6),
                                        &m)
        XCTAssertEqual(by.timeIntervalSince(try XCTUnwrap(after.readyBy?.raiseAt)),
                       lead(level: 55, rate: 1.6), accuracy: 1e-6)
    }

    // ── Everything else ─────────────────────────────────────────────────────

    func testUnpluggingForgetsThePlan() {
        var m = ChargeMemory()
        _ = ChargePolicy.decide(settings(), inputs(by: t0.addingTimeInterval(10 * hour)), &m)
        XCTAssertNotNil(m.readyBy)
        _ = ChargePolicy.decide(settings(), inputs(by: t0.addingTimeInterval(10 * hour), onAC: false), &m)
        XCTAssertNil(m.readyBy)
    }

    func testAChangedTimeOrLimitIsANewPlan() throws {
        var m = ChargeMemory()
        let a = try XCTUnwrap(ChargePolicy.decide(settings(), inputs(by: t0.addingTimeInterval(10 * hour)), &m).readyBy)
        let b = try XCTUnwrap(ChargePolicy.decide(settings(), inputs(by: t0.addingTimeInterval(11 * hour)), &m).readyBy)
        XCTAssertNotEqual(a.raiseAt, b.raiseAt)
        let c = try XCTUnwrap(ChargePolicy.decide(settings(limit: 100), inputs(by: t0.addingTimeInterval(11 * hour)),
                                                  &m).readyBy)
        XCTAssertEqual(c.raiseTo, 100)
    }

    func testChargeToFullAndAHotPackStillComeFirst() {
        var m = ChargeMemory()
        let by = t0.addingTimeInterval(10 * hour)
        XCTAssertEqual(ChargePolicy.decide(settings(), inputs(by: by, fullCharge: true), &m).reason, .fullCharge)
        var hot = settings()
        hot.pauseWhenHotEnabled = true
        XCTAssertEqual(ChargePolicy.decide(hot, inputs(by: by, temperature: 40), &m).reason, .heat)
    }

    /// Asleep or awake makes no difference.
    func testItDecidesAsleepAsItDoesAwake() {
        let by = t0.addingTimeInterval(10 * hour)
        var awake = ChargeMemory(), asleep = ChargeMemory()
        for k in 0..<12 {
            let at = t0.addingTimeInterval(Double(k) * hour)
            XCTAssertEqual(ChargePolicy.decide(settings(), inputs(at: at, by: by), &awake),
                           ChargePolicy.decide(settings(), inputs(at: at, by: by, sleeping: true), &asleep), "hour \(k)")
        }
    }

    func testOffOrNoTimeDoesNothing() {
        var m = ChargeMemory()
        let by = t0.addingTimeInterval(10 * hour)
        XCTAssertEqual(ChargePolicy.decide(settings(readyBy: false), inputs(by: by), &m).reason, .limit)
        XCTAssertEqual(ChargePolicy.decide(settings(), inputs(by: nil), &m).reason, .limit)
        XCTAssertNil(m.readyBy)
    }
}
