import XCTest
import AppKit
@testable import AnodeApp
@testable import PowerKit

/// Ready By in the Charge Control section: its switch, its time of day, the line that says what it is doing in the
/// person's own time format, the sentence in the summary, and the Install Anode Helper… button that now shows whenever
/// something switched on needs more of the helper than there is. The controller is a real one on fakes; no helper,
/// charge limit or install dialog is reached.
final class ReadyBySectionTests: XCTestCase {

    private var defaults: UserDefaults!
    private var suite: String!
    private var settings: Settings!
    private var helper: FakeHelperLink!
    private var client: FakeChargeLimitClient!
    private var battery: Battery.State?
    private var controller: ChargeController?
    private var clockNow = ISO8601DateFormatter().date(from: "2026-11-12T23:00:00Z")!
    private var view: NSView?

    override func setUpWithError() throws {
        _ = NSApplication.shared
        (defaults, suite) = try TestDefaults.make(owner: "ReadyBySection", test: name)
        settings = Settings(defaults: defaults)
        helper = FakeHelperLink()
        client = FakeChargeLimitClient()
        helper.landsOn = client
        battery = ReadyByControllerTests.plugged(64)
        // The section's lines for a hold where the battery is (64% here, above the 60% a limit of 80 has Ready By charge
        // to); the line for coming down first has its own
        // tests, which switch it back on.
        settings.chargeReadyByLowerEnabled = false
    }

    override func tearDownWithError() throws {
        controller?.shutdown()
        controller = nil
        settings = nil
        TestDefaults.destroy(defaults, suite)
    }

    /// The zone the section writes its times in; the tests move it as the Mac's own zone moves when it is carried.
    private var zone = TimeZone(identifier: "UTC")!

    private func make(enabled: Bool = true, withController: Bool = true) -> ChargeControlFeature {
        settings.chargeControlEnabled = enabled
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let c: ChargeController? = !withController ? nil : ChargeController(settings: settings, makeClient: { [weak self] in self?.client }, helper: helper,
                                 battery: { [weak self] in self?.battery }, chargerSwitch: { nil }, log: { _ in },
                                 noClientBecause: { ChargeController.NoClientReason(unsupportedMac: true, step: nil) },
                                 onConsole: { true }, rateStore: MemoryRateStore(),
                                 now: { [weak self] in self?.clockNow ?? Date() }, calendar: { utc })
        controller = c
        let f = ChargeControlFeature(settings: settings, controller: { c }, installHelper: { _ in },
                                     timeZone: { [weak self] in self?.zone ?? .current },
                                     after: { [weak self] delay, work in
                                         self?.waits.append((delay, work))
                                         let serial = (self?.waits.count ?? 1) - 1
                                         return { [weak self] in self?.cancelled.insert(serial) }
                                     })
        view = f.makeView()
        return f
    }

    /// Ready By holds only a charger seen being plugged in, so the section is made with it out and then it goes in.
    /// The 100 W charger was seen charging a moment ago, so the plug-in is not measured first.
    private func makeSeeingThePlugIn(at percent: Int) -> ChargeControlFeature {
        var seen = ChargerSpeed()
        seen.learn(.init(percent: 100, inputW: 1, amperage_mA: 1, fullChargeCapacity_mAh: 5000, ratedWatts: 100,
                         osLimit: 100), at: clockNow)
        settings.chargerSpeedRecord = seen.encoded
        battery = ReadyByControllerTests.plugged(percent, ac: false)
        let f = make()
        battery = ReadyByControllerTests.plugged(percent)
        controller?.tick()
        f.refresh()
        return f
    }

    /// The waits the section asked for, in order, and the ones it cancelled: the test is the clock.
    private var waits: [(delay: TimeInterval, work: () -> Void)] = []
    private var cancelled: Set<Int> = []

    /// Time passes: every wait that was not cancelled fires.
    private func settle() {
        let due = waits.enumerated().filter { !cancelled.contains($0.offset) }.map(\.element.work)
        cancelled.formUnion(waits.indices)
        for work in due { work() }
    }

    private func send(_ control: NSControl) { _ = control.target?.perform(control.action, with: control) }

    // ── The controls ────────────────────────────────────────────────────────

    func testTheRowHasASwitchAndATimeAndTheirNames() throws {
        let f = make()
        XCTAssertEqual(f.readyByCheckbox.title, "Ready By")
        XCTAssertEqual(f.readyByTimePicker.accessibilityLabel(), "Ready By: the time of day the battery is to be at the limit")
        XCTAssertEqual(f.readyByTimePicker.datePickerElements, .hourMinute, "hours and minutes, and no date")
        XCTAssertTrue((f.readyByCheckbox.toolTip ?? "").contains("Anode helper"), f.readyByCheckbox.toolTip ?? "")
        XCTAssertTrue(f.readyByCheckbox.isDescendant(of: try XCTUnwrap(view)))
        XCTAssertTrue(f.readyByTimePicker.isDescendant(of: try XCTUnwrap(view)))
    }

    func testOffByDefaultAndTheTimeIsSevenOClock() {
        let f = make()
        XCTAssertEqual(f.readyByCheckbox.state, .off)
        XCTAssertFalse(f.readyByTimePicker.isEnabled, "a time that does nothing is not offered until Ready By is on")
        XCTAssertEqual(ChargeControlFeature.minutes(ofPickerDate: f.readyByTimePicker.dateValue), 420)
    }

    func testTheSwitchWritesTheSettingAndEnablesTheTime() {
        let f = make()
        f.readyByCheckbox.state = .on
        send(f.readyByCheckbox)
        XCTAssertTrue(settings.chargeReadyByEnabled)
        XCTAssertTrue(f.readyByTimePicker.isEnabled)
        f.readyByCheckbox.state = .off
        send(f.readyByCheckbox)
        XCTAssertFalse(settings.chargeReadyByEnabled)
        XCTAssertFalse(f.readyByTimePicker.isEnabled)
    }

    /// The controller works the moment out with the calendar that follows the Mac's zone (`Calendar.autoupdatingCurrent`),
    /// and the line formatted its times in `TimeZone.current`, which does not: carried to another zone, the section
    /// said a different time from the one the controller acts on. Both come from one zone now, and a change of zone is
    /// shown at the next redraw.
    func testTheStatusLineFollowsAChangeOfTimeZone() throws {
        settings.chargeReadyByEnabled = true
        let f = makeSeeingThePlugIn(at: 64)
        let raiseAt = try XCTUnwrap(controller?.lastDecision?.readyBy?.raiseAt)
        let inUTC = ChargeControlFeature.shortTime(raiseAt, timeZone: TimeZone(identifier: "UTC")!)
        let inTokyo = ChargeControlFeature.shortTime(raiseAt, timeZone: TimeZone(identifier: "Asia/Tokyo")!)
        XCTAssertNotEqual(inUTC, inTokyo)
        XCTAssertTrue(f.statusLabel.stringValue.contains(inUTC), f.statusLabel.stringValue)
        zone = TimeZone(identifier: "Asia/Tokyo")!
        f.refresh()
        XCTAssertTrue(f.statusLabel.stringValue.contains(inTokyo), f.statusLabel.stringValue)
        XCTAssertFalse(f.statusLabel.stringValue.contains(inUTC), f.statusLabel.stringValue)
    }

    /// The default is the zone the controller's own calendar follows, not a snapshot of it.
    func testTheDefaultZoneIsTheAutoUpdatingOne() {
        XCTAssertEqual(ChargeControlFeature.shortTime(Date(), locale: Locale(identifier: "en_GB")),
                       ChargeControlFeature.shortTime(Date(), locale: Locale(identifier: "en_GB"),
                                                      timeZone: Calendar.autoupdatingCurrent.timeZone))
    }

    /// The tip says what a person needs to know: it measures the charger, holds, starts early by the charge and an hour,
    /// stays at the limit after the time, and never goes below 50%.
    func testTheTipSaysTheHoldTheStartAndTheFloor() {
        let tip = ChargeControlFeature.readyByTip
        XCTAssertTrue(tip.contains("measures it for 90 seconds"), tip)
        XCTAssertTrue(tip.contains("the time the charge takes and an hour"), tip)
        XCTAssertTrue(tip.contains("After this time it stays at the limit"), tip)
        XCTAssertTrue(tip.contains("never below 50%") || tip.contains("Never below 50%"), tip)
        XCTAssertTrue(tip.contains("Anode helper"), tip)
        XCTAssertEqual(ChargePolicy.readyByFloor, 50)
        let f = make()
        XCTAssertEqual(f.readyByCheckbox.toolTip, tip)
        XCTAssertEqual(f.readyByTimePicker.toolTip, tip)
    }

    func testTheTimeWritesMinutesAfterMidnight() {
        let f = make()
        for (minutes, label) in [(390, "6:30"), (0, "midnight"), (1439, "23:59"), (735, "12:15"), (60, "1:00")] {
            f.readyByTimePicker.dateValue = ChargeControlFeature.pickerDate(minutes: minutes)
            send(f.readyByTimePicker)
            settle()
            XCTAssertEqual(settings.chargeReadyByMinutes, minutes, label)
        }
    }

    // ── A time is taken once the picker is still ────────────────────────────

    private func step(_ f: ChargeControlFeature, to minutes: Int) {
        f.readyByTimePicker.dateValue = ChargeControlFeature.pickerDate(minutes: minutes)
        send(f.readyByTimePicker)
    }

    /// The bug, as it happened at 21:23: the time was being changed by its hour and then its minutes, and the hour
    /// changed first made a time whose start had come, so the charger was switched on; two seconds later the minutes
    /// were done and it was switched off again. Nothing is written until the picker is still, so the time in between
    /// never reaches Charge Control. (Here 23:30 becomes 23:26 by way of 22:30, whose start, 16 minutes of charge and
    /// the hour before it, is 21:14: already past.)
    func testATimeInBetweenIsNeverActedOn() {
        clockNow = ISO8601DateFormatter().date(from: "2026-11-13T21:23:00Z")!
        settings.chargeReadyByEnabled = true
        settings.chargeReadyByMinutes = 23 * 60 + 30
        let f = makeSeeingThePlugIn(at: 64)
        XCTAssertEqual(controller?.lastDecision?.reason, .readyBy)
        XCTAssertEqual(client.state?.mclLimit, 64, "the fixture is not holding")
        let before = client.limitCalls.count + helper.commands.count
        step(f, to: 22 * 60 + 30)       // the hour, first
        XCTAssertEqual(settings.chargeReadyByMinutes, 23 * 60 + 30, "a time in between was written")
        XCTAssertEqual(client.state?.mclLimit, 64, "the charger was switched on for a time in between")
        step(f, to: 22 * 60 + 26)       // then the minutes
        step(f, to: 23 * 60 + 26)       // and the hour back
        XCTAssertEqual(client.limitCalls.count + helper.commands.count, before, "something was sent while it was being chosen")
        XCTAssertEqual(f.pendingReadyByMinutes, 23 * 60 + 26)
        settle()
        XCTAssertEqual(settings.chargeReadyByMinutes, 23 * 60 + 26)
        XCTAssertNil(f.pendingReadyByMinutes)
        XCTAssertEqual(client.state?.mclLimit, 64, "still holding, for the time that was chosen")
    }

    /// Each step starts the wait again and cancels the one before: one write, of the last value, and a wait of
    /// `timeSettle`.
    func testEachStepStartsTheWaitAgain() {
        let f = make()
        step(f, to: 500)
        step(f, to: 501)
        step(f, to: 502)
        XCTAssertEqual(waits.map(\.delay), [1.5, 1.5, 1.5])
        XCTAssertEqual(ChargeControlFeature.timeSettle, 1.5)
        XCTAssertEqual(cancelled, [0, 1], "the earlier waits were left running")
        settle()
        XCTAssertEqual(settings.chargeReadyByMinutes, 502)
    }

    /// While a time is waiting, the picker keeps what the person chose: a redraw (the battery moved, another setting
    /// changed) must not put the time before back into it.
    func testARedrawDoesNotUndoATimeThatIsWaiting() {
        settings.chargeReadyByEnabled = true
        let f = make()
        step(f, to: 615)
        settings.chargeDriftGap = 7         // something else changes, and the section is redrawn
        f.refresh()
        XCTAssertEqual(ChargeControlFeature.minutes(ofPickerDate: f.readyByTimePicker.dateValue), 615)
        settle()
        XCTAssertEqual(settings.chargeReadyByMinutes, 615)
    }

    /// Switching Ready By takes the time at once, before the switch: Ready By is never switched on for a time the
    /// picker no longer shows. And the box that was clicked is what is switched, although taking the time redraws the
    /// section from settings that still say what the box said before.
    func testTheTimeIsTakenAtOnceWhenReadyByIsSwitched() {
        let f = make()
        step(f, to: 615)
        f.readyByCheckbox.state = .on
        send(f.readyByCheckbox)
        XCTAssertEqual(settings.chargeReadyByMinutes, 615)
        XCTAssertTrue(settings.chargeReadyByEnabled, "the click on the box was lost")
        XCTAssertNil(f.pendingReadyByMinutes)
        XCTAssertEqual(cancelled, [0], "the wait was left running after the time was taken")
        // Off again, with another time waiting.
        step(f, to: 700)
        f.readyByCheckbox.state = .off
        send(f.readyByCheckbox)
        XCTAssertEqual(settings.chargeReadyByMinutes, 700)
        XCTAssertFalse(settings.chargeReadyByEnabled)
    }

    /// The section's view going away does not lose a time that is waiting: the wait still ends, and writes it.
    func testATimeWaitingWhenTheViewGoesIsStillWritten() {
        let f = make()
        step(f, to: 700)
        view = nil
        settle()
        XCTAssertEqual(settings.chargeReadyByMinutes, 700, "a time chosen just before the section went was lost")
        _ = f
    }

    /// A quit inside the settle time takes it too.
    func testAQuitTakesATimeThatIsWaiting() {
        let f = make()
        step(f, to: 733)
        NotificationCenter.default.post(name: NSApplication.willTerminateNotification, object: nil)
        XCTAssertEqual(settings.chargeReadyByMinutes, 733)
        _ = f
    }

    /// A picker that has stepped past midnight is on another day and is still a time of day.
    func testAPickerOnAnotherDayIsStillATimeOfDay() {
        XCTAssertEqual(ChargeControlFeature.minutes(ofPickerDate: ChargeControlFeature.pickerDate(minutes: 450)
                                                        .addingTimeInterval(86_400)), 450)
        XCTAssertEqual(ChargeControlFeature.minutes(ofPickerDate: ChargeControlFeature.pickerDate(minutes: 450)
                                                        .addingTimeInterval(-86_400)), 450)
        for m in [0, 1, 59, 60, 419, 420, 1438, 1439] {
            XCTAssertEqual(ChargeControlFeature.minutes(ofPickerDate: ChargeControlFeature.pickerDate(minutes: m)), m)
        }
    }

    /// Changed elsewhere (the Mac's own defaults, another window), it shows at once.
    func testSettingsChangedElsewhereShowAtOnce() {
        let f = make()
        settings.chargeReadyByEnabled = true
        settings.chargeReadyByMinutes = 345
        XCTAssertEqual(f.readyByCheckbox.state, .on)
        XCTAssertTrue(f.readyByTimePicker.isEnabled)
        XCTAssertEqual(ChargeControlFeature.minutes(ofPickerDate: f.readyByTimePicker.dateValue), 345)
    }

    /// The section follows the two settings by itself, with no controller to tell it.
    func testWithNoControllerTheSwitchAndTheTimeStillFollowTheSettings() {
        let f = make(withController: false)
        settings.chargeReadyByEnabled = true
        settings.chargeReadyByMinutes = 200
        XCTAssertEqual(f.readyByCheckbox.state, .on)
        XCTAssertEqual(ChargeControlFeature.minutes(ofPickerDate: f.readyByTimePicker.dateValue), 200)
    }

    func testHiddenWhileChargeControlIsOffAndDisabledWhenItCannotRun() {
        let f = make(enabled: false)
        XCTAssertTrue(f.readyByCheckbox.isHiddenOrHasHiddenAncestor)
        XCTAssertTrue(f.readyByTimePicker.isHiddenOrHasHiddenAncestor)
        settings.chargeControlEnabled = true
        XCTAssertFalse(f.readyByCheckbox.isHiddenOrHasHiddenAncestor)
        XCTAssertTrue(f.readyByCheckbox.isEnabled)
        settings.chargeControlEnabled = false
        XCTAssertTrue(f.readyByCheckbox.isHiddenOrHasHiddenAncestor)

        client = FakeChargeLimitClient(state: nil)       // macOS will not say: Charge Control cannot run
        controller?.shutdown()
        let g = make()
        XCTAssertFalse(g.readyByCheckbox.isEnabled)
        XCTAssertFalse(g.readyByTimePicker.isEnabled)
    }

    // ── The line ────────────────────────────────────────────────────────────

    private func at(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }
    private var plainTime: (Date) -> String {
        { d in
            var c = Calendar(identifier: .gregorian)
            c.timeZone = TimeZone(identifier: "UTC")!
            let p = c.dateComponents([.hour, .minute], from: d)
            let h = p.hour ?? 0
            return String(format: "%d:%02d %@", h % 12 == 0 ? 12 : h % 12, p.minute ?? 0, h < 12 ? "am" : "pm")
        }
    }

    private func readyBy(_ percent: Int?, holdingAt level: Int = 54, until raise: String? = "2026-11-13T05:40:00Z",
                         limit: Int = 80, by: String = "2026-11-13T07:00:00Z") -> String {
        let d = ChargeDecision(osLimit: raise == nil ? limit : level, dischargeTo: nil, reason: .readyBy,
                               readyBy: ReadyByState(by: at(by), raiseAt: raise.map(at), raiseTo: limit))
        return ChargeControlFeature.statusText(.active(d), ChargeControlFeature.Facts(percent: percent), time: plainTime)
    }

    func testTheLineSaysWhatItIsHoldingAndWhenItWillCharge() {
        XCTAssertEqual(readyBy(54), "Holding at 54% until 5:40 am, then charging to reach 80% by 7:00 am")
        XCTAssertEqual(readyBy(nil), "Holding at 54% until 5:40 am, then charging to reach 80% by 7:00 am")
        XCTAssertEqual(readyBy(53), "Holding at 54% until 5:40 am, then charging to reach 80% by 7:00 am",
                       "a point under a held level is still a hold")
        XCTAssertEqual(readyBy(55, holdingAt: 55, limit: 90), "Holding at 55% until 5:40 am, then charging to reach 90% by 7:00 am")
    }

    func testTheLineSaysChargingOnceItHasStarted() {
        XCTAssertEqual(readyBy(60, until: nil), "Charging to reach 80% by 7:00 am")
        XCTAssertEqual(readyBy(nil, until: nil, limit: 100, by: "2026-11-13T19:30:00Z"), "Charging to reach 100% by 7:30 pm")
    }

    /// Below the level it holds at, it first charges up to it: plugged in at 25% with a limit of 100, to 80%.
    func testTheLineSaysSoWhileItChargesUpToTheLevelItHolds() {
        XCTAssertEqual(readyBy(22, holdingAt: 50),
                       "Charging to 50%, then holding until 5:40 am, then charging to reach 80% by 7:00 am")
        XCTAssertEqual(readyBy(25, holdingAt: 80, limit: 100),
                       "Charging to 80%, then holding until 5:40 am, then charging to reach 100% by 7:00 am")
    }

    func testTheTimesAreInThePersonsOwnShortFormat() {
        let d = at("2026-11-13T05:40:00Z")
        let utc = TimeZone(identifier: "UTC")!
        XCTAssertEqual(ChargeControlFeature.shortTime(d, locale: Locale(identifier: "de_DE"), timeZone: utc), "05:40",
                       "a Mac set to 24 hours")
        XCTAssertEqual(ChargeControlFeature.shortTime(d, locale: Locale(identifier: "en_GB"), timeZone: utc), "05:40")
        let us = ChargeControlFeature.shortTime(d, locale: Locale(identifier: "en_US"), timeZone: utc)
        XCTAssertTrue(us.hasPrefix("5:40"), us)
        XCTAssertTrue(us.uppercased().hasSuffix("AM"), us)
        // And in the person's zone, not UTC: the same moment is half past midnight elsewhere.
        let tokyo = ChargeControlFeature.shortTime(d, locale: Locale(identifier: "de_DE"),
                                                   timeZone: TimeZone(identifier: "Asia/Tokyo")!)
        XCTAssertEqual(tokyo, "14:40")
    }

    /// The section shows it: a battery held on a live controller, after a plug-in it saw, says what it is waiting for.
    func testTheSectionShowsTheLineForARealHold() {
        // The 100 W charger was seen charging a moment ago, so the plug-in holds at once rather than measuring it.
        var seen = ChargerSpeed()
        seen.learn(.init(percent: 100, inputW: 1, amperage_mA: 1, fullChargeCapacity_mAh: 5000, ratedWatts: 100,
                         osLimit: 100), at: clockNow)
        settings.chargerSpeedRecord = seen.encoded
        battery = ReadyByControllerTests.plugged(64, ac: false)
        let f = make()
        settings.chargeReadyByEnabled = true
        battery = ReadyByControllerTests.plugged(64)
        controller?.tick()
        settle()
        let line = f.statusLabel.stringValue
        let moment = ChargeControlFeature.shortTime(at("2026-11-13T07:00:00Z"), timeZone: zone)
        // 16 points at 1% a minute, and an hour to spare: 76 minutes before 7:00.
        let start = ChargeControlFeature.shortTime(at("2026-11-13T05:44:00Z"), timeZone: zone)
        XCTAssertEqual(line, "Holding at 64% until \(start), then charging to reach 80% by \(moment)")
        XCTAssertFalse(f.statusLabel.isHiddenOrHasHiddenAncestor)
    }

    // ── Coming down first ───────────────────────────────────────────────────

    /// A battery above the level it is held at is coming down to it, with the charger supplying nothing: the line
    /// says so, and says that the time the charge starts is an estimate. A point above is still a hold (a hold
    /// overshoots by one).
    func testTheLineSaysTheBatteryIsComingDown() {
        XCTAssertEqual(readyBy(97, holdingAt: 50, limit: 100),
                       "Running from the battery down to 50%, then charging from about 5:40 am to reach 100% by 7:00 am")
        XCTAssertEqual(readyBy(52, holdingAt: 50), "Running from the battery down to 50%, then charging from about 5:40 am "
                       + "to reach 80% by 7:00 am")
        XCTAssertEqual(readyBy(51, holdingAt: 50), "Holding at 50% until 5:40 am, then charging to reach 80% by 7:00 am")
        XCTAssertEqual(readyBy(50, holdingAt: 50), "Holding at 50% until 5:40 am, then charging to reach 80% by 7:00 am")
    }

    /// The second line of Ready By: a switch, the level, and a stepper for it, offered only while Ready By is on, and
    /// each writing its own setting.
    func testTheSecondLineHasASwitchALevelAndAStepper() throws {
        settings.chargeReadyByLowerEnabled = true
        let f = make()
        XCTAssertEqual(f.readyByLowerCheckbox.title, "Hold No Higher Than")
        XCTAssertEqual(f.readyByLowerLabel.stringValue, "80%")
        XCTAssertEqual(f.readyByLowerStepper.integerValue, 80)
        XCTAssertEqual(f.readyByLowerStepper.minValue, 50)
        XCTAssertEqual(f.readyByLowerStepper.maxValue, 95)
        XCTAssertTrue(f.readyByLowerCheckbox.isDescendant(of: try XCTUnwrap(view)))
        XCTAssertEqual(f.readyByLowerCheckbox.toolTip, ChargeControlFeature.readyByLowerTip)
        XCTAssertTrue(ChargeControlFeature.readyByLowerTip.contains("only as fast as the Mac uses power"))
        XCTAssertEqual(f.readyByLowerStepper.accessibilityLabel(),
                       "Ready By: the highest level the battery is held at while it waits")
        // Ready By off: neither is offered.
        settings.chargeReadyByEnabled = false
        XCTAssertFalse(f.readyByLowerCheckbox.isEnabled)
        XCTAssertFalse(f.readyByLowerStepper.isEnabled)
        settings.chargeReadyByEnabled = true
        XCTAssertTrue(f.readyByLowerCheckbox.isEnabled)
        XCTAssertTrue(f.readyByLowerStepper.isEnabled)
        // The stepper writes the level, the box the switch; with the switch off the level is not offered.
        f.readyByLowerStepper.integerValue = 60
        send(f.readyByLowerStepper)
        XCTAssertEqual(settings.chargeReadyByHoldAtMost, 60)
        XCTAssertEqual(f.readyByLowerLabel.stringValue, "60%")
        f.readyByLowerCheckbox.state = .off
        send(f.readyByLowerCheckbox)
        XCTAssertFalse(settings.chargeReadyByLowerEnabled)
        XCTAssertFalse(f.readyByLowerStepper.isEnabled)
        XCTAssertTrue(f.readyByLowerCheckbox.isEnabled)
    }

    /// With the real controller: a battery plugged in at 97% for a limit of 100% is not held at 97%.
    func testTheSectionShowsTheBatteryComingDown() {
        settings.chargeReadyByLowerEnabled = true
        settings.chargeReadyByEnabled = true
        settings.chargeLimit = 100
        let f = makeSeeingThePlugIn(at: 97)
        XCTAssertEqual(client.state?.mclLimit, 80, "the battery was held where it was")
        XCTAssertTrue(f.statusLabel.stringValue.hasPrefix("Running from the battery down to 80%, then charging from about "),
                      f.statusLabel.stringValue)
        XCTAssertTrue(f.statusLabel.stringValue.hasSuffix("to reach 100% by 07:00") || f.statusLabel.stringValue.contains("to reach 100% by 7:00"),
                      f.statusLabel.stringValue)
    }

    func testNoWattsAndNoOtherWordsInTheLine() {
        for text in [readyBy(54), readyBy(60, until: nil), readyBy(22, holdingAt: 50)] {
            XCTAssertNil(text.range(of: #"\d\s?W\b"#, options: .regularExpression), text)
            for word in ["watt", "SMC", "MCL", "fullCharge", "readyBy", "schedul"] {
                XCTAssertFalse(text.localizedCaseInsensitiveContains(word), "\(word) in: \(text)")
            }
        }
    }

    // ── The summary ─────────────────────────────────────────────────────────

    func testTheSummaryHasOneSentenceAboutReadyBy() {
        let s = ChargeControlFeature(settings: settings, controller: { nil }, installHelper: { _ in }).summary
        let sentence = "Ready By holds the battery, at a level it first lets it come down to, and charges it to the limit "
            + "by a time you choose, waking the Mac if it has to; it needs the Anode helper."
        XCTAssertTrue(s.contains(sentence), s)
        XCTAssertEqual(s.components(separatedBy: "Ready By").count - 1, 1, "one sentence, not a paragraph")
        XCTAssertTrue(s.contains("Quit Anode before removing it by hand"), "the rest of the summary is still there")
    }

    // ── The install button ──────────────────────────────────────────────────

    /// Ready By on, no helper: the line says so and the button is there, with the battery charging to the limit as usual.
    func testWithNoHelperTheSectionSaysSoAndOffersTheInstall() {
        helper.available = false
        helper.installed = false
        helper.speaksReadyBy = false
        let f = make()
        settings.chargeReadyByEnabled = true
        XCTAssertEqual(f.statusLabel.stringValue, ChargeController.readyByNeedsHelperText)
        XCTAssertEqual(f.statusLabel.stringValue, "Ready By needs the Anode helper")
        XCTAssertFalse(f.installButton.isHiddenOrHasHiddenAncestor)
        XCTAssertEqual(client.state?.mclLimit, 80, "the battery charges to the limit as usual")
    }

    /// A protocol 2 helper controls charging: the status is not "needs updating to control charging", it is the ordinary
    /// line, and one more line under the Ready By row says what Ready By needs, with the button there.
    func testWithAnOlderHelperItSaysReadyByNeedsANewerOneBesideTheStatusAndOffersTheInstall() {
        helper.speaksReadyBy = false      // protocol 2: it still serves a drain
        let f = make()
        settings.chargeReadyByEnabled = true
        XCTAssertNotEqual(f.statusLabel.stringValue, ChargeController.helperOutdatedText)
        XCTAssertNotEqual(f.statusLabel.stringValue, ChargeController.readyByNeedsHelperText,
                          "the status of what works was replaced by a sentence about the helper")
        XCTAssertFalse(f.statusLabel.stringValue.contains("control charging"), f.statusLabel.stringValue)
        XCTAssertFalse(f.readyByNoteLabel.isHiddenOrHasHiddenAncestor)
        XCTAssertEqual(f.readyByNoteLabel.stringValue,
                       "Ready By needs a newer Anode helper. Press Install Anode Helper\u{2026} to update it.")
        XCTAssertFalse(f.installButton.isHiddenOrHasHiddenAncestor)
        settings.chargeReadyByEnabled = false
        XCTAssertTrue(f.readyByNoteLabel.isHiddenOrHasHiddenAncestor, "said with Ready By off")
    }

    /// A helper too old for any charge command keeps the old sentence as the status.
    func testWithAHelperTooOldForAnyChargeCommandTheStatusKeepsTheOldSentence() {
        helper.available = false
        helper.outdated = true
        helper.speaksReadyBy = false
        let f = make()
        settings.chargeReadyByEnabled = true
        XCTAssertEqual(f.statusLabel.stringValue, ChargeController.helperOutdatedText)
        XCTAssertTrue(f.readyByNoteLabel.isHiddenOrHasHiddenAncestor)
        XCTAssertFalse(f.installButton.isHiddenOrHasHiddenAncestor)
    }

    func testWithAHelperThatKnowsEnoughThereIsNoButton() {
        let f = make()
        settings.chargeReadyByEnabled = true
        XCTAssertTrue(f.installButton.isHiddenOrHasHiddenAncestor)
    }

    /// With no helper answering, the button is there whenever Charge Control is on: at a plain limit of 80 with nothing
    /// else switched on the section used to show none, and there was no way to install the helper from it.
    func testWithNoHelperTheButtonIsThereWhateverIsSwitchedOn() {
        helper.available = false
        helper.installed = false
        helper.speaksReadyBy = false
        battery = ReadyByControllerTests.plugged(80)    // at the limit, so nothing is asked of the helper yet
        let f = make()
        XCTAssertFalse(f.installButton.isHiddenOrHasHiddenAncestor, "no helper, and no button to install one")
        XCTAssertEqual(f.installButton.toolTip, ChargeControlFeature.installTip)
        for (name, flip) in [("Drift Below the Limit", { self.settings.chargeDriftEnabled = true }),
                             ("Pause When Hot", { self.settings.chargePauseWhenHotEnabled = true }),
                             ("Soft Drain Automatically Above the Limit", { self.settings.chargeDrainAutomatically = true })] {
            flip()
            XCTAssertFalse(f.installButton.isHiddenOrHasHiddenAncestor, "\(name) needs a helper and none is installed")
        }
        // Switched off, there is nothing to install it for (a charger that may be cut is another test).
        settings.chargeControlEnabled = false
        XCTAssertTrue(f.installButton.isHiddenOrHasHiddenAncestor)
    }

    /// A helper that knows the charge commands, with nothing switched on that needs more: no button.
    func testWithAHelperAndNothingThatNeedsMoreThereIsNoButton() {
        helper.speaksReadyBy = false
        battery = ReadyByControllerTests.plugged(80)
        let f = make()
        XCTAssertTrue(f.installButton.isHiddenOrHasHiddenAncestor)
    }

    func testTheButtonWaitsUntilTheHelperHasAnswered() {
        helper.answersAtOnce = false
        helper.available = false
        helper.speaksReadyBy = false
        let f = make()
        settings.chargeReadyByEnabled = true
        XCTAssertTrue(f.installButton.isHiddenOrHasHiddenAncestor, "nothing is said about the helper before it answers")
        helper.firstAnswer()
        XCTAssertFalse(f.installButton.isHiddenOrHasHiddenAncestor)
    }

    func testAHelperNeededByASwitchIsWhatTheControllerSaysItIs() {
        let s = settings!
        XCTAssertNil(ChargeController.helperNeeded(by: s))
        s.chargeLimit = 63
        XCTAssertEqual(ChargeController.helperNeeded(by: s), .charge)
        s.chargeLimit = 90
        XCTAssertNil(ChargeController.helperNeeded(by: s), "90 is a limit macOS takes by itself")
        s.chargeDriftEnabled = true
        XCTAssertEqual(ChargeController.helperNeeded(by: s), .charge)
        s.chargeReadyByEnabled = true
        XCTAssertEqual(ChargeController.helperNeeded(by: s), .readyBy)
        XCTAssertLessThan(ChargeController.HelperReach.none, .charge)
        XCTAssertLessThan(ChargeController.HelperReach.charge, .readyBy)
    }

    // ── Names ───────────────────────────────────────────────────────────────

    /// Ready By is not a schedule, and says so nowhere a person can read.
    func testNothingCallsReadyByAScheduleOrTheOtherAppsName() throws {
        let f = make()
        settings.chargeReadyByEnabled = true
        var shown = [f.title, f.summary, f.statusLabel.stringValue, f.readyByCheckbox.title,
                     f.readyByCheckbox.toolTip ?? "", f.readyByTimePicker.toolTip ?? "",
                     f.readyByTimePicker.accessibilityLabel() ?? "", ChargeControlFeature.readyByTip,
                     ChargeController.readyByNeedsHelperText, ChargeController.helperOutdatedText,
                     ChargeController.readyByNeedsNewerHelperText, f.readyByNoteLabel.stringValue,
                     f.scheduleCheckbox.title, f.scheduleCheckbox.toolTip ?? "", ChargeControlFeature.scheduleTip,
                     ChargeControlFeature.scheduleNote, f.scheduleNoteLabel.stringValue,
                     FanElevation.sessionDisclosure, FanElevation.installDisclosure, FanElevation.wakeForTheLimit,
                     FanElevation.installPrompt, HelperVocabulary.sentence]
        shown += HelperVocabulary.commands
        let otherApp = ["Al", "Den", "te"].joined()
        for text in shown {
            XCTAssertNil(text.range(of: #"schedul"#, options: [.regularExpression, .caseInsensitive]), text)
            XCTAssertFalse(text.localizedCaseInsensitiveContains(otherApp), text)
        }
    }
}
