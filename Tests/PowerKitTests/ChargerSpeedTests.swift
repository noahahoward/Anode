import XCTest
@testable import PowerKit

/// How fast the climb to the limit goes, from what the charger gives, what the battery takes and what the Mac uses, and
/// what Ready By makes of it: a small charger starts sooner than a big one, and a busy Mac sooner still.
final class ChargerSpeedTests: XCTestCase {

    /// A Mac17,9: 6063 mAh, three cells, 13.2 V nearly full.
    private let fcc = 6063.0, full_mV = 13_200.0
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func reading(_ percent: Int = 50, input: Double, mA: Double, rated: Double, limit: Int = 100)
        -> ChargerSpeed.Reading {
        ChargerSpeed.Reading(percent: percent, inputW: input, amperage_mA: mA, fullChargeCapacity_mAh: fcc,
                             ratedWatts: rated, osLimit: limit)
    }

    /// Percent per minute that `watts` into the battery makes, at the voltage the climb is counted at.
    private func rate(_ watts: Double) -> Double { watts * 1e8 / (full_mV * fcc) / 60 }

    // ── Learning ────────────────────────────────────────────────────────────

    /// Measured: a 20 W charger read 18.77 W while the battery took all it had. That is the charger's most.
    func testAChargerGivingAllItHasIsLearnedAsItsSupply() {
        var s = ChargerSpeed()
        XCTAssertEqual(s.supplyWatts(ratedWatts: 20), 18.8, accuracy: 0.01, "before it is measured: 94% of its rating")
        XCTAssertTrue(s.learn(reading(input: 18.0, mA: 700, rated: 20), at: t0))
        XCTAssertEqual(s.supplyWatts(ratedWatts: 20), 18.0, accuracy: 1e-9)
        XCTAssertNil(s.accept["steady"], "the battery took less than it would: nothing is learned of it")
        XCTAssertTrue(s.seen(ratedWatts: 20, since: t0))
        XCTAssertFalse(s.seen(ratedWatts: 87, since: t0))
    }

    /// Measured: an 87 W charger at 68% gave 55 W, 38 W of it into the battery. The charger had power to spare, so what
    /// the battery took is how fast it charges.
    func testABigChargerTeachesWhatTheBatteryTakes() throws {
        var s = ChargerSpeed()
        XCTAssertTrue(s.learn(reading(68, input: 55.3, mA: 3057, rated: 87), at: t0))
        let takes = try XCTUnwrap(s.accept["steady"]?.value)
        XCTAssertEqual(takes, 3057 / fcc * 100 / 60, accuracy: 1e-9)
        XCTAssertEqual(takes, 0.84, accuracy: 0.01)
        XCTAssertNil(s.supply["87"], "it was not giving all it had")
        XCTAssertEqual(s.supplyWatts(ratedWatts: 87), 87 * 0.94, accuracy: 1e-9)
        // Above 80 it is the taper's.
        s.learn(reading(85, input: 40, mA: 1500, rated: 87), at: t0)
        XCTAssertNotNil(s.accept["taper"])
    }

    /// Near the limit in force macOS slows the charge itself: that is not the battery.
    func testNothingIsLearnedOfTheBatteryCloseToTheLimit() {
        var s = ChargerSpeed()
        s.learn(reading(78, input: 30, mA: 500, rated: 87, limit: 80), at: t0)
        XCTAssertNil(s.accept["steady"])
        s.learn(reading(77, input: 30, mA: 500, rated: 87, limit: 80), at: t0)
        XCTAssertNotNil(s.accept["steady"])
    }

    func testReadingsThatAreNotChargingTeachNothing() {
        var s = ChargerSpeed()
        for r in [reading(input: 0, mA: 1000, rated: 20), reading(input: 18, mA: 0, rated: 20),
                  reading(input: 18, mA: -500, rated: 20), reading(input: .nan, mA: 700, rated: 20),
                  reading(input: 18, mA: 700, rated: 0)] {
            XCTAssertFalse(s.learn(r, at: t0))
        }
        XCTAssertEqual(s, ChargerSpeed())
    }

    func testWhatIsStoredRoundTripsAndBadNumbersAreDropped() {
        var s = ChargerSpeed()
        s.learn(reading(input: 18, mA: 700, rated: 20), at: t0)
        s.learn(reading(60, input: 50, mA: 3000, rated: 87), at: t0)
        XCTAssertEqual(ChargerSpeed.decoded(s.encoded), s)
        XCTAssertEqual(ChargerSpeed.decoded("nonsense"), ChargerSpeed())
        XCTAssertEqual(ChargerSpeed.decoded(nil), ChargerSpeed())
        let bad = #"{"supply":{"20":{"value":-3,"samples":2}},"accept":{"steady":{"value":99,"samples":900},"x":{"value":1,"samples":1}},"lastSeen":{}}"#
        let clean = ChargerSpeed.decoded(bad)
        XCTAssertNil(clean.supply["20"])
        XCTAssertEqual(clean.accept["steady"]?.value, ChargePolicy.chargeRateRange.upperBound)
        XCTAssertEqual(clean.accept["steady"]?.samples, ChargerSpeed.averagedOver)
        XCTAssertNil(clean.accept["x"])
    }

    // ── The climb ───────────────────────────────────────────────────────────

    /// On a big charger the battery decides: the Mac's load makes no difference.
    func testOnABigChargerTheLoadDoesNotMatter() {
        var s = ChargerSpeed()
        s.learn(reading(68, input: 55.3, mA: 3057, rated: 87), at: t0)
        let light = s.climbRates(ratedWatts: 87, loadW: 5, fullChargeCapacity_mAh: fcc, fullVoltage_mV: full_mV,
                                 bands: ChargeRate())
        let busy = s.climbRates(ratedWatts: 87, loadW: 30, fullChargeCapacity_mAh: fcc, fullVoltage_mV: full_mV,
                                bands: ChargeRate())
        XCTAssertEqual(light.steady, 0.84, accuracy: 0.01)
        XCTAssertEqual(busy.steady, light.steady, accuracy: 1e-9)
    }

    /// On a small charger the charger decides, and what the Mac uses comes off it.
    func testOnASmallChargerTheLoadComesOffTheCharge() {
        let s = ChargerSpeed()
        let idle = s.climbRates(ratedWatts: 20, loadW: 1, fullChargeCapacity_mAh: fcc, fullVoltage_mV: full_mV,
                                bands: ChargeRate())
        let busy = s.climbRates(ratedWatts: 20, loadW: 12, fullChargeCapacity_mAh: fcc, fullVoltage_mV: full_mV,
                                bands: ChargeRate())
        XCTAssertEqual(idle.steady, min(rate(17.8), 0.3), accuracy: 1e-9, "never faster than the class's guess")
        XCTAssertEqual(busy.steady, rate(6.8), accuracy: 1e-9)
        XCTAssertEqual(busy.above80 ?? 0, min(rate(6.8), 0.3 * 0.4), accuracy: 1e-9,
                       "above 80, never faster than the charger, nor than the class's guess for its taper")
        // Drawing all the charger gives: nothing is left for the battery.
        let flat = s.climbRates(ratedWatts: 20, loadW: 25, fullChargeCapacity_mAh: fcc, fullVoltage_mV: full_mV,
                                bands: ChargeRate())
        XCTAssertEqual(flat.steady, 0)
    }

    /// Never later than the rates learned from whole percents before this: those are an upper bound.
    func testNeverFasterThanTheClassRateLearnedBefore() {
        var bands = ChargeRate()
        bands.record(0.5, for: .over65)
        let r = ChargerSpeed().climbRates(ratedWatts: 87, loadW: 5, fullChargeCapacity_mAh: fcc,
                                          fullVoltage_mV: full_mV, bands: bands)
        XCTAssertLessThanOrEqual(r.steady, bands.rate(for: .over65))
    }

    /// A charger that says nothing of its power, or a battery whose capacity is unknown: the class's rates alone.
    func testWithoutWattsOrCapacityTheClassRatesAreUsed() {
        var bands = ChargeRate()
        bands.record(1.2, for: .over65)
        let none = ChargerSpeed().climbRates(ratedWatts: nil, loadW: 10, fullChargeCapacity_mAh: fcc,
                                             fullVoltage_mV: full_mV, bands: bands)
        XCTAssertEqual(none, .init(steady: bands.rate(for: .under30), above80: nil))
        let noCapacity = ChargerSpeed().climbRates(ratedWatts: 100, loadW: 10, fullChargeCapacity_mAh: nil,
                                                   fullVoltage_mV: full_mV, bands: bands)
        XCTAssertEqual(noCapacity, .init(steady: bands.rate(for: .over65), above80: nil))
    }

    /// What the request was for: held at 60 for 100% with the Mac in use. The 20 W charger has to start hours before the
    /// 87 W one, and sooner again the more the Mac is using.
    func testASmallChargerOnABusyMacStartsHoursSooner() throws {
        var s = ChargerSpeed()
        s.learn(reading(68, input: 55.3, mA: 3057, rated: 87), at: t0)
        func start(_ watts: Double, load: Double) throws -> TimeInterval {
            let r = s.climbRates(ratedWatts: watts, loadW: load, fullChargeCapacity_mAh: fcc, fullVoltage_mV: full_mV,
                                 bands: ChargeRate())
            return ChargePolicy.readyByLead(from: 60, to: 100, rate: r.steady, rateAbove80: r.above80)
        }
        let big = try start(87, load: 10), small = try start(20, load: 4), smallBusy = try start(20, load: 12)
        XCTAssertGreaterThan(small, big + 3600, "a 20 W charger starts more than an hour sooner")
        XCTAssertGreaterThan(smallBusy, small + 3600, "and over an hour sooner again with the Mac busy")
    }

    // ── The load ────────────────────────────────────────────────────────────

    func testTheLoadIsTheMeanOfTheLastHalfHour() {
        var l = LoadAverage()
        XCTAssertNil(l.average(at: t0))
        l.add(10, at: t0)
        l.add(30, at: t0.addingTimeInterval(60))
        XCTAssertEqual(l.average(at: t0.addingTimeInterval(60)) ?? 0, 20, accuracy: 1e-9, "a mean: a burst counts")
        XCTAssertEqual(l.average(at: t0.addingTimeInterval(31 * 60)) ?? 0, 30, accuracy: 1e-9, "the first is too old")
        XCTAssertNil(l.average(at: t0.addingTimeInterval(32 * 60)))
        l.add(.nan, at: t0)
        l.add(-1, at: t0)
        XCTAssertEqual(LoadAverage.span, 30 * 60)
    }

    /// On the charger, what it gives less what goes into the battery; on the battery, what comes out.
    func testWhatTheMacUsesFromOneReading() {
        XCTAssertEqual(LoadAverage.watts(onAC: true, inputW: 55.3, batteryW: 37.7) ?? 0, 17.6, accuracy: 1e-9)
        XCTAssertEqual(LoadAverage.watts(onAC: true, inputW: 12, batteryW: 0), 12, "held: all of it is the Mac")
        XCTAssertNil(LoadAverage.watts(onAC: true, inputW: 0, batteryW: 0), "the input not read yet")
        XCTAssertNil(LoadAverage.watts(onAC: true, inputW: nil, batteryW: 0))
        XCTAssertEqual(LoadAverage.watts(onAC: false, inputW: nil, batteryW: -8), 8)
    }

    // ── The policy's measuring ──────────────────────────────────────────────

    /// Just plugged in, about to hold without charging: it charges for the measurement, and then holds as before.
    func testThePolicyChargesWhileTheChargerIsMeasured() {
        let s = ChargeSettingsSnapshot(limit: 100, driftEnabled: false, driftGap: 5, pauseWhenHotEnabled: false,
                                       maxTemperatureC: 40, drainAutomatically: false,
                                       readyByEnabled: true)
        let by = t0.addingTimeInterval(8 * 3600)
        var m = ChargeMemory()
        var i = ChargeInputs(percent: 85, onAC: true, temperatureC: 25, sleeping: false, fullCharge: false,
                             manualDrain: false, now: t0, readyBy: by, chargeRate: 1.0,
                             lastEventAt: t0.addingTimeInterval(-3600), connectedAt: t0, measureCharger: true)
        let d = ChargePolicy.decide(s, i, &m)
        XCTAssertEqual(d.reason, .readyBy)
        XCTAssertEqual(d.osLimit, 100)
        XCTAssertEqual(d.readyBy?.measuring, true)
        XCTAssertFalse(d.readyBy?.isHolding == true)
        XCTAssertNotEqual(m.readyBy?.started, true, "measuring is not the start")
        i.measureCharger = false
        i.percent = 86
        let after = ChargePolicy.decide(s, i, &m)
        XCTAssertTrue(after.readyBy?.isHolding == true)
        XCTAssertEqual(after.osLimit, 86)
    }
}
