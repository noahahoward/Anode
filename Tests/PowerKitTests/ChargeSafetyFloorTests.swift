import XCTest
@testable import PowerKit

/// A Mac on its charger always charges to at least `ChargePolicy.safetyFloor`, whatever the settings and whatever rule
/// decides. A Mac plugged in at 22% and put to sleep, with Hold Level During Sleep (since removed), Pause When Hot at
/// 35 °C and Ready By on, was held at 22% all night: every rule that holds "where the charge is" could leave the battery
/// near empty with the charger on the cable.
final class ChargeSafetyFloorTests: XCTestCase {

    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    func testTheFloorIsFiftyAndEveryRangeStartsThere() {
        XCTAssertEqual(ChargePolicy.safetyFloor, 50)
        XCTAssertEqual(ChargePolicy.osLimitRange.lowerBound, 50)
        XCTAssertEqual(Settings.chargeLimitRange.lowerBound, 50)
        XCTAssertEqual(ChargePolicy.readyByFloor, 50)
        XCTAssertEqual(ChargePolicy.readyByHoldAtMostRange.lowerBound, 50)
        XCTAssertEqual(Settings.chargeReadyByHoldAtMostRange.lowerBound, 50)
        XCTAssertEqual(ChargePolicy.dischargeTarget(limit: 20), 50)
    }

    /// The reported settings: limit 70, Drift Below the Limit 5, Pause When Hot 35 °C, Soft Drain Automatically Above the
    /// Limit, Ready By 7:00 holding no higher than 40% (and Hold Level During Sleep, which no longer exists).
    private func reported(readyBy: Bool = true) -> ChargeSettingsSnapshot {
        ChargeSettingsSnapshot(limit: 70, driftEnabled: true, driftGap: 5,
                               pauseWhenHotEnabled: true, maxTemperatureC: 35,
                               drainAutomatically: true,
                               readyByEnabled: readyBy, readyByMinutes: 420, readyByHoldAtMost: 40)
    }

    /// Asleep on the charger, plugged in (and seen being plugged in) an hour ago, after the week's latest event.
    private func asleep(at percent: Int, temperature: Double?, readyBy: Date?) -> ChargeInputs {
        ChargeInputs(percent: percent, onAC: true, temperatureC: temperature, sleeping: true,
                     fullCharge: false, manualDrain: false, now: t0, readyBy: readyBy, chargeRate: 0.8,
                     lastEventAt: t0.addingTimeInterval(-10 * 3600), connectedAt: t0.addingTimeInterval(-3600))
    }

    /// No wake could be arranged for Ready By (the helper refused or did not answer): Ready By is set aside for the
    /// sleep, and Hold Level During Sleep then held 22%. Asleep there is no rule of its own now: the battery charges to
    /// the limit.
    func testAsleepWithReadyBySetAsideTheBatteryChargesToTheLimit() {
        var m = ChargeMemory()
        let d = ChargePolicy.decide(reported(), asleep(at: 22, temperature: 30, readyBy: nil), &m)
        XCTAssertEqual(d.reason, .limit)
        XCTAssertEqual(d.osLimit, 70)
        XCTAssertNil(d.dischargeTo)
    }

    /// A warm pack at 22% (35 °C is ordinary while charging): the pause for heat held it where it was.
    func testPauseWhenHotNoLongerHoldsANearlyEmptyBattery() {
        var m = ChargeMemory()
        let by = t0.addingTimeInterval(9 * 3600)
        let d = ChargePolicy.decide(reported(), asleep(at: 22, temperature: 36, readyBy: by), &m)
        XCTAssertEqual(d.reason, .heat)
        XCTAssertEqual(d.osLimit, 50)
    }

    /// Ready By in force with these settings, after a plug-in, holds at 50 (Hold No Higher Than 40 reads as 50), never
    /// at 40 or below.
    func testReadyByHoldsAtTheFloor() {
        var m = ChargeMemory()
        let by = t0.addingTimeInterval(9 * 3600)
        let d = ChargePolicy.decide(reported(), asleep(at: 22, temperature: 30, readyBy: by), &m)
        XCTAssertEqual(d.reason, .readyBy)
        XCTAssertEqual(d.osLimit, 50)
        XCTAssertEqual(d.readyBy?.raiseTo, 70)
    }

    /// Drift Below the Limit rests the battery from the limit down to limit − gap: with the widest gap it would rest
    /// at 20 for a limit of 50.
    func testDriftNeverRestsBelowTheFloor() {
        let s = ChargeSettingsSnapshot(limit: 50, driftEnabled: true, driftGap: 30,
                                       pauseWhenHotEnabled: false, maxTemperatureC: 40,
                                       drainAutomatically: false)
        var m = ChargeMemory()
        func at(_ p: Int) -> ChargeDecision {
            ChargePolicy.decide(s, ChargeInputs(percent: p, onAC: true, temperatureC: 30, sleeping: false,
                                                fullCharge: false, manualDrain: false, now: t0), &m)
        }
        _ = at(50)
        for p in stride(from: 49, through: 21, by: -1) { XCTAssertGreaterThanOrEqual(at(p).osLimit, 50, "at \(p)%") }
    }

    /// Every decision the policy can make, for settings and readings drawn at random (limits and levels below the floor
    /// included, as a snapshot built by hand or a stored setting from an older build can carry them), and with memory
    /// carried from one decision to the next as the controller carries it: on the charger the limit is never below the
    /// floor and no drain goes below it.
    func testNoDecisionOnTheChargerIsEverBelowTheFloor() {
        var rng = SystemRandomNumberGenerator()
        for run in 0..<400 {
            let s = ChargeSettingsSnapshot(limit: Int.random(in: 0...100, using: &rng),
                                           driftEnabled: Bool.random(using: &rng),
                                           driftGap: Int.random(in: 0...40, using: &rng),
                                           pauseWhenHotEnabled: Bool.random(using: &rng),
                                           maxTemperatureC: Double.random(in: 20...50, using: &rng),
                                           drainAutomatically: Bool.random(using: &rng),
                                           readyByEnabled: Bool.random(using: &rng),
                                           readyByMinutes: 420,
                                           readyByHoldAtMost: Bool.random(using: &rng)
                                               ? Int.random(in: 0...100, using: &rng) : nil)
            var m = ChargeMemory()
            var now = t0
            let by = t0.addingTimeInterval(Double.random(in: -3600...(20 * 3600), using: &rng))
            for step in 0..<60 {
                now = now.addingTimeInterval(Double.random(in: 1...1800, using: &rng))
                let onAC = Int.random(in: 0..<10, using: &rng) > 0
                let i = ChargeInputs(percent: Int.random(in: 0...100, using: &rng), onAC: onAC,
                                     temperatureC: Bool.random(using: &rng) ? Double.random(in: 15...50, using: &rng) : nil,
                                     sleeping: Bool.random(using: &rng),
                                     fullCharge: Int.random(in: 0..<8, using: &rng) == 0,
                                     manualDrain: Int.random(in: 0..<6, using: &rng) == 0,
                                     now: now, readyBy: Bool.random(using: &rng) ? by : nil,
                                     chargeRate: Double.random(in: 0...4, using: &rng),
                                     readyByLimit: Bool.random(using: &rng) ? Int.random(in: 0...100, using: &rng) : nil,
                                     // Plugged in before or after the week's latest event, or found connected: every
                                     // kind of connection, so the hold is decided too.
                                     lastEventAt: now.addingTimeInterval(-Double.random(in: 0...(30 * 3600), using: &rng)),
                                     connectedAt: Int.random(in: 0..<4, using: &rng) == 0 ? nil
                                         : now.addingTimeInterval(-Double.random(in: 0...(30 * 3600), using: &rng)),
                                     measureCharger: Int.random(in: 0..<8, using: &rng) == 0)
                let d = ChargePolicy.decide(s, i, &m)
                let at = "run \(run) step \(step): \(s) \(i) -> \(d)"
                XCTAssertGreaterThanOrEqual(d.osLimit, ChargePolicy.safetyFloor, at)
                XCTAssertLessThanOrEqual(d.osLimit, 100, at)
                if let t = d.dischargeTo { XCTAssertGreaterThanOrEqual(t, ChargePolicy.safetyFloor, at) }
                if let r = d.readyBy { XCTAssertGreaterThanOrEqual(r.raiseTo, ChargePolicy.safetyFloor, at) }
                if d.osLimit < ChargePolicy.safetyFloor { return }
            }
        }
    }

    /// A stored limit or Hold No Higher Than from before the floor reads back at the floor.
    func testStoredLowSettingsReadBackAtTheFloor() throws {
        let (d, suite) = try TestDefaults.make(owner: "ChargeSafetyFloor", test: name)
        defer { TestDefaults.destroy(d, suite) }
        let s = Settings(defaults: d)
        d.set(22, forKey: "anode." + Settings.Key.chargeLimit)
        d.set(40, forKey: "anode." + Settings.Key.chargeReadyByHoldAtMost)
        XCTAssertEqual(s.chargeLimit, 50)
        XCTAssertEqual(s.chargeReadyByHoldAtMost, 50)
    }
}
