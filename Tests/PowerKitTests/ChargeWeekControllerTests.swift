import XCTest
@testable import AnodeApp
@testable import PowerKit

/// The week and the charger's measurement in the controller: the limit in force is the day's from its midnight (or its
/// Ready By time), Ready By charges to its day's limit, a higher day while the Mac sleeps is planned with the helper,
/// and a charger plugged in while Anode runs is charged for 90 seconds before Ready By holds. Nothing here touches the
/// Mac.
final class ChargeWeekControllerTests: XCTestCase {

    private var defaults: UserDefaults!
    private var suiteName: String!
    private var settings: Settings!
    private var client: FakeChargeLimitClient!
    private var helper: FakeHelperLink!
    private var battery: Battery.State?
    private var lines: [String] = []
    private var controller: ChargeController?
    private var clockNow = ChargeWeekControllerTests.utc("2026-12-08T21:00:00Z")   // a Tuesday

    private static var utcCalendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }
    private static func utc(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
    private let tue = 1, wed = 2

    override func setUpWithError() throws {
        (defaults, suiteName) = try TestDefaults.make(owner: "ChargeWeekController", test: name)
        settings = Settings(defaults: defaults)
        client = FakeChargeLimitClient(state: NativeChargeState(mclEnabled: true, mclLimit: 90,
                                                                 optimizedChargingEnabled: true))
        helper = FakeHelperLink()
        helper.landsOn = client
        battery = ReadyByControllerTests.plugged(64)
        lines = []
        clockNow = Self.utc("2026-12-08T21:00:00Z")
        settings.chargeLimit = 100
        settings.chargeReadyByEnabled = false
        settings.chargeReadyByLowerEnabled = false
    }

    override func tearDownWithError() throws {
        controller?.shutdown()
        controller = nil
        settings = nil
        TestDefaults.destroy(defaults, suiteName)
    }

    @discardableResult
    private func make() -> ChargeController {
        settings.chargeControlEnabled = true
        let c = ChargeController(settings: settings,
                                 makeClient: { [weak self] in self?.client },
                                 helper: helper,
                                 battery: { [weak self] in self?.battery },
                                 chargerSwitch: { nil },
                                 log: { [weak self] in self?.lines.append($0) },
                                 workspace: NotificationCenter(), limitInForce: ChargeLimitInForce(),
                                 startDelay: ChargeController.startDelay,
                                 noClientBecause: { ChargeController.NoClientReason(unsupportedMac: true, step: nil) },
                                 onConsole: { true },
                                 rateStore: MemoryRateStore(),
                                 now: { [weak self] in self?.clockNow ?? Date() },
                                 calendar: { Self.utcCalendar })
        controller = c
        return c
    }

    /// Wednesday at 80, Tuesday the person's 100: from Wednesday's midnight the limit is 80.
    private func lowerWednesday() {
        var week = ChargeSchedule()
        week[wed] = .init(limit: 80, readyBy: .off)
        settings.chargeSchedule = week
        settings.chargeScheduleEnabled = true
    }

    func testOffTheWeekChangesNothing() {
        var week = ChargeSchedule()
        week[tue] = .init(limit: 60, readyBy: .off)
        settings.chargeSchedule = week
        let c = make()
        XCTAssertEqual(c.lastDecision?.osLimit, 100, "the week is switched off")
    }

    func testTheDaysLimitIsTheLimitInForce() {
        lowerWednesday()
        let c = make()
        XCTAssertEqual(c.lastDecision?.osLimit, 100, "Tuesday, 21:00: still Tuesday's")
        c.tick(now: Self.utc("2026-12-08T23:59:00Z"))
        XCTAssertEqual(c.lastDecision?.osLimit, 100, "a minute before midnight: still Tuesday's")
        c.tick(now: Self.utc("2026-12-09T00:00:00Z"))
        XCTAssertEqual(c.lastDecision?.osLimit, 80, "from midnight, Wednesday's")
        XCTAssertEqual(c.lastDecision?.reason, .limit)
        XCTAssertEqual(ChargeController.scheduledLimit(settings, now: Self.utc("2026-12-08T22:30:00Z"),
                                                       calendar: Self.utcCalendar), 100)
        XCTAssertEqual(ChargeController.scheduledLimit(settings, now: Self.utc("2026-12-09T00:30:00Z"),
                                                       calendar: Self.utcCalendar), 80)
    }

    /// Asleep at 21:00 with Wednesday's lower limit three hours off: nothing is lowered ahead of time, and no wake is
    /// planned for a lower limit (asleep the battery stays higher). Woken after midnight, Wednesday's is in force.
    func testASleepInTheEveningBeforeALowerDayKeepsTheDaysLimit() {
        lowerWednesday()
        let c = make()
        c.willSleep(now: clockNow)
        XCTAssertEqual(c.lastDecision?.osLimit, 100)
        XCTAssertNil(c.wakePlan, "a lower limit needs no wake")
        XCTAssertFalse(helper.commands.contains { if case .scheduleChargeLimit = $0 { return true } else { return false } })
        c.didWake(now: Self.utc("2026-12-09T06:00:00Z"))
        XCTAssertEqual(c.lastDecision?.osLimit, 80)
    }

    /// A nap in the afternoon, more than six hours before the change, keeps Tuesday's.
    func testAnAfternoonNapKeepsTheDaysLimit() {
        lowerWednesday()
        clockNow = Self.utc("2026-12-08T15:00:00Z")
        let c = make()
        c.willSleep(now: clockNow)
        XCTAssertEqual(c.lastDecision?.osLimit, 100)
    }

    /// Asleep at 21:00 with Wednesday's higher limit at midnight: the helper is told to raise it then, and wakes the Mac.
    func testASleepAcrossAHigherDayIsPlannedWithTheHelper() throws {
        settings.chargeLimit = 80
        var week = ChargeSchedule()
        week[wed] = .init(limit: 100, readyBy: .off)
        settings.chargeSchedule = week
        settings.chargeScheduleEnabled = true
        let c = make()
        c.willSleep(now: clockNow)
        let plan = try XCTUnwrap(c.wakePlan, "no plan for the change of day")
        XCTAssertTrue(plan.forSchedule)
        XCTAssertEqual(plan.limit, 100)
        XCTAssertEqual(plan.raiseAt, Self.utc("2026-12-09T00:00:00Z"))
        XCTAssertTrue(helper.commands.contains(.scheduleChargeLimit(limit: 100, at: Self.utc("2026-12-09T00:00:00Z"))))
        XCTAssertTrue(lines.contains { $0.contains("set the limit to 100%") }, lines.joined(separator: "\n"))
        // Woken after it, the decision is Wednesday's limit, and the plan is done with.
        c.didWake(now: Self.utc("2026-12-09T00:00:05Z"))
        XCTAssertEqual(c.lastDecision?.osLimit, 100)
        XCTAssertNil(c.wakePlan)
    }

    /// Ready By charges to its own day's limit: plugged in on Tuesday evening, the hold is under Wednesday's 90.
    func testReadyByChargesToItsDaysLimit() throws {
        var week = ChargeSchedule()
        week[wed] = .init(limit: 90, readyBy: .at(7 * 60))
        settings.chargeSchedule = week
        settings.chargeScheduleEnabled = true
        battery = ReadyByControllerTests.plugged(64, ac: false)
        let c = make()
        battery = ReadyByControllerTests.plugged(64)
        c.tick(now: clockNow)
        c.tick(now: clockNow.addingTimeInterval(ChargeController.measureChargerFor))
        let d = try XCTUnwrap(c.lastDecision)
        XCTAssertEqual(d.reason, .readyBy)
        XCTAssertEqual(d.readyBy?.raiseTo, 90)
        XCTAssertEqual(d.readyBy?.by, Self.utc("2026-12-09T07:00:00Z"))
        XCTAssertTrue(d.readyBy?.isHolding == true)
        XCTAssertEqual(ChargeController.helperNeeded(by: settings), .readyBy, "a day with a time needs Ready By's helper")
    }

    /// The Battery menu's limit is the one in force: a day's own is changed there when that day has one.
    func testSettingTheLimitInForceChangesTheDaysOwn() {
        lowerWednesday()
        let wednesday = Self.utc("2026-12-09T12:00:00Z"), thursday = Self.utc("2026-12-10T12:00:00Z")
        ChargeController.setScheduledLimit(75, settings: settings, now: wednesday, calendar: Self.utcCalendar)
        XCTAssertEqual(settings.chargeSchedule[wed].limit, 75)
        XCTAssertEqual(settings.chargeLimit, 100, "the person's own is untouched")
        ChargeController.setScheduledLimit(95, settings: settings, now: thursday, calendar: Self.utcCalendar)
        XCTAssertEqual(settings.chargeLimit, 95, "Thursday has none of its own")
    }

    // ── Measuring the charger ───────────────────────────────────────────────

    /// A charger plugged in while Anode runs, with Ready By about to hold the battery where it is: 90 seconds of
    /// charging first, then the hold.
    func testAChargerPluggedInIsMeasuredBeforeTheHold() {
        settings.chargeReadyByEnabled = true
        battery = ReadyByControllerTests.plugged(70, ac: false)
        let c = make()
        battery = ReadyByControllerTests.plugged(70)
        c.tick(now: clockNow)
        XCTAssertEqual(c.lastDecision?.readyBy?.measuring, true, lines.joined(separator: "\n"))
        XCTAssertEqual(c.lastDecision?.osLimit, 100)
        XCTAssertNotNil(c.measuringSince)
        c.tick(now: clockNow.addingTimeInterval(ChargeController.measureChargerFor))
        XCTAssertNil(c.measuringSince)
        XCTAssertTrue(c.lastDecision?.readyBy?.isHolding == true)
        XCTAssertTrue(lines.contains { $0.hasPrefix("measured the charger") })
        // Not again on the same connection.
        c.tick(now: clockNow.addingTimeInterval(ChargeController.measureChargerFor + 30))
        XCTAssertNil(c.measuringSince)
    }

    /// Plugged in above the level Ready By holds at, the battery is being let come down: it is not charged to measure.
    func testABatteryAboveTheHoldIsNotChargedToMeasure() {
        settings.chargeReadyByEnabled = true
        settings.chargeReadyByLowerEnabled = true
        settings.chargeReadyByHoldAtMost = 60
        battery = ReadyByControllerTests.plugged(85, ac: false)
        let c = make()
        battery = ReadyByControllerTests.plugged(85)
        c.tick(now: clockNow)
        XCTAssertNil(c.measuringSince, lines.joined(separator: "\n"))
        XCTAssertEqual(c.lastDecision?.osLimit, 60)
        XCTAssertNotEqual(c.lastDecision?.readyBy?.measuring, true)
    }

    /// Plugged in at the level Ready By holds at: nothing to charge, so it is not charged past it to measure.
    func testABatteryAtTheHoldIsNotChargedToMeasure() {
        settings.chargeReadyByEnabled = true
        battery = ReadyByControllerTests.plugged(80, ac: false)
        let c = make()
        battery = ReadyByControllerTests.plugged(80)
        c.tick(now: clockNow)
        XCTAssertNil(c.measuringSince, lines.joined(separator: "\n"))
        XCTAssertEqual(c.lastDecision?.osLimit, 80)
        XCTAssertTrue(c.lastDecision?.readyBy?.isHolding == true)
    }

    /// Asleep on battery on Tuesday evening, with Wednesday's Ready By at 90 and Tuesday's own limit 70: the limit for
    /// the sleep is 90, so a charger plugged in while the Mac sleeps charges to it. Woken on Wednesday after the time
    /// with the charger in, it was not seen being plugged in: nothing holds it, the Hard Limit in force decides.
    func testAChargerPluggedInWhileTheMacSleepsChargesForReadyByAndIsNotHeld() throws {
        settings.chargeLimit = 70
        var week = ChargeSchedule()
        week[wed] = .init(limit: 90, readyBy: .at(7 * 60))
        settings.chargeSchedule = week
        settings.chargeScheduleEnabled = true
        battery = ReadyByControllerTests.plugged(60, ac: false)
        let c = make()
        XCTAssertEqual(c.lastDecision?.osLimit, 70)
        c.willSleep(now: clockNow)
        XCTAssertEqual(c.lastDecision?.osLimit, 90, lines.joined(separator: "\n"))
        XCTAssertEqual(client.state?.mclLimit, 90)
        XCTAssertTrue(lines.contains { $0.hasPrefix("on battery at sleep") }, lines.joined(separator: "\n"))
        // The charger goes in while the Mac sleeps; it is opened at 7:30 on Wednesday.
        battery = ReadyByControllerTests.plugged(90)
        c.didWake(now: Self.utc("2026-12-09T07:30:00Z"))
        XCTAssertNotEqual(c.lastDecision?.reason, .readyBy, "a charger plugged in asleep was held")
        XCTAssertEqual(c.lastDecision?.osLimit, 90, "Wednesday's limit is in force from its Ready By time")
    }

    /// Already on the charger when Charge Control starts (an update restarting Anode): no measurement, and no hold:
    /// only a plug-in that was seen holds, and the Hard Limit in force decides.
    func testAChargerAlreadyOnTheCableIsNotMeasuredOrHeld() {
        settings.chargeReadyByEnabled = true
        battery = ReadyByControllerTests.plugged(85)
        let c = make()
        XCTAssertNil(c.measuringSince)
        XCTAssertFalse(c.lastDecision?.readyBy?.isHolding == true)
        XCTAssertEqual(c.lastDecision?.reason, .limit)
        XCTAssertEqual(c.lastDecision?.osLimit, 100)
    }

    func testGoingToSleepEndsTheMeasurementAndPlansTheHold() throws {
        settings.chargeReadyByEnabled = true
        battery = ReadyByControllerTests.plugged(70, ac: false)
        let c = make()
        battery = ReadyByControllerTests.plugged(70)
        c.tick(now: clockNow)
        XCTAssertNotNil(c.measuringSince)
        c.willSleep(now: clockNow.addingTimeInterval(60))
        XCTAssertNil(c.measuringSince)
        XCTAssertNotNil(c.wakePlan, "the hold that follows is planned for the sleep")
    }
}
