import XCTest
@testable import AnodeApp
@testable import PowerKit

/// The changes a program may make to Charge Control, over the controller and the fakes its own tests use: each one does what
/// the menu does, asking for a state it is already in changes nothing, and a refusal changes nothing at all.
final class LocalAPIChargeActionsTests: XCTestCase {

    private var defaults: UserDefaults!
    private var suiteName: String!
    private var settings: Settings!
    private var client: FakeChargeLimitClient!
    private var helper: FakeHelperLink!
    private var battery: Battery.State?
    private var controller: ChargeController?

    override func setUpWithError() throws {
        (defaults, suiteName) = try TestDefaults.make(owner: "LocalAPIChargeActions", test: name)
        settings = Settings(defaults: defaults)
        client = FakeChargeLimitClient(state: NativeChargeState(mclEnabled: true, mclLimit: 90, optimizedChargingEnabled: true))
        helper = FakeHelperLink()
        helper.landsOn = client
        battery = ReadyByControllerTests.plugged(64)
        settings.chargeLimit = 100
        settings.chargeReadyByEnabled = false
    }

    override func tearDownWithError() throws {
        controller?.shutdown()
        controller = nil
        settings = nil
        TestDefaults.destroy(defaults, suiteName)
    }

    @discardableResult
    private func make(enabled: Bool = true) -> ChargeController {
        settings.chargeControlEnabled = enabled
        let c = ChargeController(settings: settings,
                                 makeClient: { [weak self] in self?.client },
                                 helper: helper,
                                 battery: { [weak self] in self?.battery },
                                 chargerSwitch: { nil },
                                 log: { _ in },
                                 workspace: NotificationCenter(), limitInForce: ChargeLimitInForce(),
                                 startDelay: ChargeController.startDelay,
                                 noClientBecause: { ChargeController.NoClientReason(unsupportedMac: true, step: nil) },
                                 onConsole: { true },
                                 rateStore: MemoryRateStore())
        controller = c
        return c
    }

    private func code(_ o: LocalAPIOutcome) -> String? {
        if case .refused(let code, _) = o { return code }
        return nil
    }

    // ── The limit ───────────────────────────────────────────────────────────

    func testALimitMacOSTakesItselfNeedsNoHelper() {
        helper.available = false
        let c = make()
        XCTAssertEqual(c.apiSetLimit(80), .done)
        XCTAssertEqual(settings.chargeLimit, 80)
    }

    func testAnyOtherLimitNeedsTheHelperAndWithoutItNothingIsWritten() {
        helper.available = false
        let c = make()
        XCTAssertEqual(code(c.apiSetLimit(77)), "needs_helper")
        XCTAssertEqual(settings.chargeLimit, 100)
        helper.available = true
        XCTAssertEqual(c.apiSetLimit(77), .done)
        XCTAssertEqual(settings.chargeLimit, 77)
    }

    func testTheLimitGoesWhereTheMenuPutsIt_theDaysOwnWhenTheWeekIsOn() {
        var week = ChargeSchedule()
        for day in 0..<7 { week[day] = .init(limit: 60, readyBy: .off) }
        settings.chargeSchedule = week
        settings.chargeScheduleEnabled = true
        let c = make()
        // Lower than the other days, so the answer does not depend on the time of day: a LOWER limit tomorrow takes over an
        // hour early for every 10%, and a test run late in the evening (this uses the real clock) would see tomorrow's.
        XCTAssertEqual(c.apiSetLimit(50), .done)
        XCTAssertEqual(ChargeController.scheduledLimit(settings), 50)
        XCTAssertEqual(settings.chargeLimit, 100, "the person's own limit is left alone")
        XCTAssertEqual(c.apiState.limitAsSet, 50)
    }

    // ── Charge to Full ──────────────────────────────────────────────────────

    func testChargeToFullIsAskedForNotToggled() {
        let c = make()
        XCTAssertEqual(c.apiSetFullCharge(true), .done)
        XCTAssertTrue(c.isFullChargeRequested)
        XCTAssertEqual(c.apiSetFullCharge(true), .done)
        XCTAssertTrue(c.isFullChargeRequested, "a second yes does not switch it off")
        XCTAssertEqual(c.apiSetFullCharge(false), .done)
        XCTAssertFalse(c.isFullChargeRequested)
        XCTAssertEqual(c.apiSetFullCharge(false), .done)
        XCTAssertFalse(c.isFullChargeRequested, "a second no does not switch it on")
    }

    func testChargeToFullWithTheCableOutIsRefused() {
        battery = Battery.State(percent: 64, isCharging: false, onAC: false, cycleCount: 1, voltage_mV: 11_800,
                                amperage_mA: -500, remainingCapacity_mAh: 4_000, timeRemaining_min: nil)
        let c = make()
        XCTAssertEqual(code(c.apiSetFullCharge(true)), "no_charger")
        XCTAssertFalse(c.isFullChargeRequested)
    }

    // ── Soft Drain ──────────────────────────────────────────────────────────

    func testSoftDrainNeedsTheHelperAndIsAskedForNotToggled() {
        settings.chargeLimit = 50   // the battery is above it, so the drain stays asked for
        helper.available = false
        let c = make()
        XCTAssertEqual(code(c.apiSetSoftDrain(true)), "needs_helper")
        XCTAssertFalse(c.isDrainRequested)
        helper.available = true
        XCTAssertEqual(c.apiSetSoftDrain(true), .done)
        XCTAssertTrue(c.isDrainRequested)
        XCTAssertEqual(c.apiSetSoftDrain(true), .done)
        XCTAssertTrue(c.isDrainRequested)
        XCTAssertEqual(c.apiSetSoftDrain(false), .done)
        XCTAssertFalse(c.isDrainRequested)
    }

    // ── Ready By ────────────────────────────────────────────────────────────

    func testReadyByOnWithATimeThenOff() {
        let c = make()
        XCTAssertEqual(c.apiSetReadyBy(on: true, minutesAfterMidnight: 420), .done)
        XCTAssertTrue(settings.chargeReadyByEnabled)
        XCTAssertEqual(settings.chargeReadyByMinutes, 420)
        XCTAssertEqual(c.apiSetReadyBy(on: false, minutesAfterMidnight: nil), .done)
        XCTAssertFalse(settings.chargeReadyByEnabled)
        XCTAssertEqual(settings.chargeReadyByMinutes, 420, "off keeps the time")
    }

    func testReadyByWithAnOlderHelperIsRefusedAndOffIsNot() {
        helper.speaksReadyBy = false
        let c = make()
        XCTAssertEqual(code(c.apiSetReadyBy(on: true, minutesAfterMidnight: 420)), "needs_helper")
        XCTAssertFalse(settings.chargeReadyByEnabled)
        XCTAssertEqual(settings.chargeReadyByMinutes, ChargePolicy.defaultReadyByMinutes, "a refusal changes nothing, the time included")
        XCTAssertEqual(c.apiSetReadyBy(on: false, minutesAfterMidnight: nil), .done)
    }

    func testReadyByWithTheWeekOnIsRefused() {
        settings.chargeScheduleEnabled = true
        let c = make()
        XCTAssertEqual(code(c.apiSetReadyBy(on: true, minutesAfterMidnight: 420)), "week_on")
        XCTAssertFalse(settings.chargeReadyByEnabled)
    }

    // ── Charge Control off ──────────────────────────────────────────────────

    func testWithChargeControlOffEveryCallIsRefusedAndNothingChanges() {
        let c = make(enabled: false)
        XCTAssertEqual(code(c.apiSetLimit(80)), "charge_off")
        XCTAssertEqual(code(c.apiSetFullCharge(true)), "charge_off")
        XCTAssertEqual(code(c.apiSetSoftDrain(true)), "charge_off")
        XCTAssertEqual(code(c.apiSetReadyBy(on: true, minutesAfterMidnight: 420)), "charge_off")
        XCTAssertEqual(settings.chargeLimit, 100)
        XCTAssertFalse(settings.chargeReadyByEnabled)
        XCTAssertFalse(c.isFullChargeRequested)
        XCTAssertFalse(c.isDrainRequested)
        XCTAssertFalse(c.apiState.running)
        XCTAssertNil(c.apiState.limitInForce)
    }

    func testTheStateSaysWhatIsInForceAndWhy() {
        let c = make()
        let s = c.apiState
        XCTAssertTrue(s.running)
        XCTAssertEqual(s.limitAsSet, 100)
        XCTAssertEqual(s.limitInForce, 100)
        XCTAssertNotNil(s.reason)
        XCTAssertTrue(s.cablePresent)
        XCTAssertEqual(s.batteryPercent, 64)
    }
}
