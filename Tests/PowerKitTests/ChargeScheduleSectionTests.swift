import XCTest
import AppKit
@testable import AnodeApp
@testable import PowerKit

/// Schedule by Day in the Charge Control section: its switch, the seven rows of limit, Ready By and time, what each
/// writes to the week, and the wait a time has to sit through before it is written. The controller is a real one on
/// fakes, as in `ReadyBySectionTests`; no helper, charge limit or install dialog is reached.
final class ChargeScheduleSectionTests: XCTestCase {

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
        (defaults, suite) = try TestDefaults.make(owner: "ChargeScheduleSection", test: name)
        settings = Settings(defaults: defaults)
        helper = FakeHelperLink()
        client = FakeChargeLimitClient()
        helper.landsOn = client
        battery = ReadyByControllerTests.plugged(64)
        settings.chargeReadyByLowerEnabled = false
    }

    override func tearDownWithError() throws {
        controller?.shutdown()
        controller = nil
        settings = nil
        TestDefaults.destroy(defaults, suite)
    }

    private func make(enabled: Bool = true, scheduleOn: Bool = true) -> ChargeControlFeature {
        settings.chargeControlEnabled = enabled
        settings.chargeScheduleEnabled = scheduleOn
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let c = ChargeController(settings: settings, makeClient: { [weak self] in self?.client }, helper: helper,
                                 battery: { [weak self] in self?.battery }, chargerSwitch: { nil }, log: { _ in },
                                 noClientBecause: { ChargeController.NoClientReason(unsupportedMac: true, step: nil) },
                                 onConsole: { true }, rateStore: MemoryRateStore(),
                                 now: { [weak self] in self?.clockNow ?? Date() }, calendar: { utc })
        controller = c
        let f = ChargeControlFeature(settings: settings, controller: { c }, installHelper: { _ in },
                                     timeZone: { TimeZone(identifier: "UTC")! },
                                     after: { [weak self] delay, work in
                                         self?.waits.append((delay, work))
                                         let serial = (self?.waits.count ?? 1) - 1
                                         return { [weak self] in self?.cancelled.insert(serial) }
                                     })
        view = f.makeView()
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

    /// Choose an item as a click would: select it, then send the action.
    private func choose(_ title: String, in popup: NSPopUpButton, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNotNil(popup.item(withTitle: title), "no item \(title) in \(popup.itemTitles)", file: file, line: line)
        popup.selectItem(withTitle: title)
        send(popup)
    }

    private func step(_ f: ChargeControlFeature, day: Int, to minutes: Int) {
        f.scheduleTimePickers[day].dateValue = ChargeControlFeature.pickerDate(minutes: minutes)
        send(f.scheduleTimePickers[day])
    }

    private func shown(_ f: ChargeControlFeature, day: Int) -> Int {
        ChargeControlFeature.minutes(ofPickerDate: f.scheduleTimePickers[day].dateValue)
    }

    private let monday = 0, tuesday = 1

    // ── The switch and the grid ─────────────────────────────────────────────

    func testTheSwitchWritesTheSettingAndTheGridFollowsIt() throws {
        let f = make(scheduleOn: false)
        XCTAssertEqual(f.scheduleCheckbox.title, "By Day of the Week")
        XCTAssertEqual(f.scheduleCheckbox.toolTip, "Give any day of the week its own limit and Ready By time. Days left on "
                       + "Default use the limit and Ready By above.")
        XCTAssertTrue(f.scheduleCheckbox.isDescendant(of: try XCTUnwrap(view)))
        XCTAssertFalse(f.scheduleCheckbox.isHiddenOrHasHiddenAncestor)
        XCTAssertEqual(f.scheduleCheckbox.state, .off)
        XCTAssertTrue(f.scheduleGrid.isHiddenOrHasHiddenAncestor)
        XCTAssertTrue(f.scheduleNoteLabel.isHiddenOrHasHiddenAncestor)

        f.scheduleCheckbox.state = .on
        send(f.scheduleCheckbox)
        XCTAssertTrue(settings.chargeScheduleEnabled)
        XCTAssertFalse(f.scheduleGrid.isHiddenOrHasHiddenAncestor)
        XCTAssertFalse(f.scheduleNoteLabel.isHiddenOrHasHiddenAncestor)

        f.scheduleCheckbox.state = .off
        send(f.scheduleCheckbox)
        XCTAssertFalse(settings.chargeScheduleEnabled)
        XCTAssertTrue(f.scheduleGrid.isHiddenOrHasHiddenAncestor)
        XCTAssertTrue(f.scheduleNoteLabel.isHiddenOrHasHiddenAncestor)
    }

    func testEverythingGoesWithChargeControlAndIsDisabledWhenItCannotRun() {
        let f = make(enabled: false)
        XCTAssertTrue(f.scheduleCheckbox.isHiddenOrHasHiddenAncestor)
        XCTAssertTrue(f.scheduleGrid.isHiddenOrHasHiddenAncestor)
        XCTAssertTrue(f.scheduleNoteLabel.isHiddenOrHasHiddenAncestor)
        settings.chargeControlEnabled = true
        XCTAssertFalse(f.scheduleCheckbox.isHiddenOrHasHiddenAncestor)
        XCTAssertFalse(f.scheduleGrid.isHiddenOrHasHiddenAncestor)
        XCTAssertTrue(f.scheduleCheckbox.isEnabled)
        XCTAssertTrue(f.scheduleLimitPopups[monday].isEnabled)
        settings.chargeControlEnabled = false
        XCTAssertTrue(f.scheduleGrid.isHiddenOrHasHiddenAncestor)

        client = FakeChargeLimitClient(state: nil)       // macOS will not say: Charge Control cannot run
        controller?.shutdown()
        let g = make()
        XCTAssertFalse(g.scheduleCheckbox.isEnabled)
        XCTAssertFalse(g.scheduleGrid.isHiddenOrHasHiddenAncestor, "disabled, not hidden")
        for day in 0..<7 {
            XCTAssertFalse(g.scheduleLimitPopups[day].isEnabled)
            XCTAssertFalse(g.scheduleReadyByPopups[day].isEnabled)
            XCTAssertFalse(g.scheduleTimePickers[day].isEnabled)
        }
    }

    func testSevenRowsMondayFirstWithTheirNames() {
        let f = make()
        XCTAssertEqual(f.scheduleLimitPopups.count, 7)
        XCTAssertEqual(f.scheduleReadyByPopups.count, 7)
        XCTAssertEqual(f.scheduleTimePickers.count, 7)
        let names = ChargeSchedule.dayNames()
        XCTAssertEqual(names.count, 7)
        for day in 0..<7 {
            XCTAssertEqual(f.scheduleLimitPopups[day].accessibilityLabel(), "\(names[day]): charge limit")
            XCTAssertEqual(f.scheduleReadyByPopups[day].accessibilityLabel(), "\(names[day]): Ready By")
            XCTAssertEqual(f.scheduleTimePickers[day].accessibilityLabel(), "\(names[day]): Ready By time")
            XCTAssertEqual(f.scheduleTimePickers[day].datePickerElements, .hourMinute)
        }
        XCTAssertEqual(f.scheduleNoteLabel.stringValue, "Each day starts at midnight. A day with a lower limit than the day "
                       + "before starts earlier, an hour for every 10% lower, so the battery has time to come down. A day "
                       + "with a Ready By time starts when Ready By begins working towards that time.")
    }

    func testTheSummaryHasTheSentenceAboutTheWeek() {
        let s = ChargeControlFeature(settings: settings, controller: { nil }, installHelper: { _ in }).summary
        XCTAssertTrue(s.contains("Any day of the week can also be given a limit and a time of its own (By Day of the Week)."), s)
    }

    // ── The limit ───────────────────────────────────────────────────────────

    func testMondaysLimitWritesAValueAndDefaultWritesNone() {
        let f = make()
        let popup = f.scheduleLimitPopups[monday]
        XCTAssertEqual(popup.indexOfSelectedItem, 0, "a new day is on Default")
        choose("80%", in: popup)
        XCTAssertEqual(settings.chargeSchedule[monday].limit, 80)
        XCTAssertNil(settings.chargeSchedule[tuesday].limit, "only Monday was changed")
        XCTAssertEqual(popup.titleOfSelectedItem, "80%")
        XCTAssertEqual(settings.chargeSchedule[monday].readyBy, .useDefault)
        choose(popup.itemTitles[0], in: popup)
        XCTAssertNil(settings.chargeSchedule[monday].limit)
        XCTAssertEqual(popup.indexOfSelectedItem, 0)
    }

    func testTheLimitsAreTwentyToAHundredInFives() {
        let f = make()
        let titles = f.scheduleLimitPopups[monday].itemTitles
        XCTAssertEqual(Array(titles.dropFirst()), stride(from: 20, through: 100, by: 5).map { "\($0)%" })
        XCTAssertTrue(titles[0].hasPrefix("Default ("), titles[0])
    }

    func testTheDefaultItemsSayWhatThePersonsOwnSettingsAre() {
        settings.chargeLimit = 85
        settings.chargeReadyByEnabled = false
        let f = make()
        XCTAssertEqual(f.scheduleLimitPopups[monday].itemTitles[0], "Default (85%)")
        XCTAssertEqual(f.scheduleReadyByPopups[monday].itemTitles, ["Default (Off)", "Off", "At"])

        settings.chargeReadyByEnabled = true
        settings.chargeReadyByMinutes = 6 * 60 + 30
        let time = ChargeControlFeature.shortTime(ChargeControlFeature.pickerDate(minutes: 6 * 60 + 30),
                                                  timeZone: TimeZone(identifier: "UTC")!)
        XCTAssertEqual(f.scheduleReadyByPopups[monday].itemTitles[0], "Default (\(time))")
        XCTAssertEqual(f.scheduleReadyByPopups[tuesday].itemTitles[0], "Default (\(time))")

        settings.chargeLimit = 70
        XCTAssertEqual(f.scheduleLimitPopups[monday].itemTitles[0], "Default (70%)")
        XCTAssertEqual(f.scheduleLimitPopups[monday].indexOfSelectedItem, 0, "Default is still the one chosen")
    }

    /// A limit written by hand, as `defaults write` can, is shown as itself and not as the nearest step.
    func testAHandWrittenLimitShowsAsItsOwnItem() {
        settings.chargeSchedule = ChargeSchedule(days: [ChargeSchedule.Day(limit: 83)])
        let f = make()
        let popup = f.scheduleLimitPopups[monday]
        XCTAssertEqual(popup.titleOfSelectedItem, "83%")
        XCTAssertTrue(popup.itemTitles.contains("85%"))
        XCTAssertEqual(popup.itemTitles.firstIndex(of: "83%"), popup.itemTitles.firstIndex(of: "80%").map { $0 + 1 })
        XCTAssertFalse(f.scheduleLimitPopups[tuesday].itemTitles.contains("83%"), "only the day that has it")
        XCTAssertEqual(settings.chargeSchedule[monday].limit, 83, "showing it did not change it")
        // Changed elsewhere, it shows at once, and the extra item goes with the value.
        settings.chargeSchedule = ChargeSchedule(days: [ChargeSchedule.Day(limit: 60)])
        XCTAssertEqual(popup.titleOfSelectedItem, "60%")
        XCTAssertFalse(popup.itemTitles.contains("83%"))
    }

    // ── Ready By ────────────────────────────────────────────────────────────

    func testReadyByOffAtAndDefaultWriteTheirCasesAndTheTimeFollows() {
        let f = make()
        let popup = f.scheduleReadyByPopups[monday]
        let picker = f.scheduleTimePickers[monday]
        XCTAssertEqual(settings.chargeSchedule[monday].readyBy, .useDefault)
        XCTAssertFalse(picker.isEnabled)
        XCTAssertEqual(shown(f, day: monday), 420, "the person's own time, until the day has one")

        choose("Off", in: popup)
        XCTAssertEqual(settings.chargeSchedule[monday].readyBy, .off)
        XCTAssertFalse(picker.isEnabled)

        choose("At", in: popup)
        XCTAssertEqual(settings.chargeSchedule[monday].readyBy, .at(420), "At takes the time the row shows")
        XCTAssertTrue(picker.isEnabled)
        XCTAssertEqual(popup.titleOfSelectedItem, "At")

        choose(popup.itemTitles[0], in: popup)
        XCTAssertEqual(settings.chargeSchedule[monday].readyBy, .useDefault)
        XCTAssertFalse(picker.isEnabled)
        XCTAssertEqual(settings.chargeSchedule[tuesday].readyBy, .useDefault, "only Monday was changed")
        XCTAssertFalse(f.scheduleTimePickers[tuesday].isEnabled)
    }

    func testADaysOwnTimeIsShownAndAnotherDaysIsThePersonsOwn() {
        settings.chargeReadyByMinutes = 300
        var week = ChargeSchedule()
        week[tuesday].readyBy = .at(1_230)
        settings.chargeSchedule = week
        let f = make()
        XCTAssertEqual(f.scheduleReadyByPopups[tuesday].titleOfSelectedItem, "At")
        XCTAssertEqual(shown(f, day: tuesday), 1_230)
        XCTAssertTrue(f.scheduleTimePickers[tuesday].isEnabled)
        XCTAssertEqual(shown(f, day: monday), 300)
        XCTAssertFalse(f.scheduleTimePickers[monday].isEnabled)
        // Own time changed: a day on Default shows the new one, a day with its own keeps it.
        settings.chargeReadyByMinutes = 360
        XCTAssertEqual(shown(f, day: monday), 360)
        XCTAssertEqual(shown(f, day: tuesday), 1_230)
    }

    func testAPopupChangeDropsTheTimeOfADayThatNoLongerHasOne() {
        let f = make()
        choose("At", in: f.scheduleReadyByPopups[monday])        // .at(420)
        step(f, day: monday, to: 555)
        XCTAssertEqual(settings.chargeSchedule[monday].readyBy, .at(420), "written before the picker was still")
        f.scheduleReadyByPopups[monday].selectItem(withTitle: "Off")
        send(f.scheduleReadyByPopups[monday])
        XCTAssertEqual(settings.chargeSchedule[monday].readyBy, .off)
        XCTAssertTrue(f.pendingScheduleMinutes.isEmpty, "a time for a day that no longer has one was left waiting")
        settle()
        XCTAssertEqual(settings.chargeSchedule[monday].readyBy, .off, "the old time came back when the wait ended")
    }

    // ── A time is taken once the picker is still ────────────────────────────

    func testAPickerChangeIsWrittenOnlyAfterTheSettleTime() {
        settings.chargeSchedule = {
            var w = ChargeSchedule()
            w[monday].readyBy = .at(420)
            return w
        }()
        let f = make()
        step(f, day: monday, to: 500)
        step(f, day: monday, to: 501)
        step(f, day: monday, to: 615)
        XCTAssertEqual(waits.map(\.delay), [1.5, 1.5, 1.5])
        XCTAssertEqual(cancelled, [0, 1], "the earlier waits were left running")
        XCTAssertEqual(settings.chargeSchedule[monday].readyBy, .at(420), "a time in between was written")
        XCTAssertEqual(f.pendingScheduleMinutes, [monday: 615])
        settle()
        XCTAssertEqual(settings.chargeSchedule[monday].readyBy, .at(615))
        XCTAssertTrue(f.pendingScheduleMinutes.isEmpty)
    }

    func testADayWaitingKeepsWhatWasChosenThroughARedraw() {
        var week = ChargeSchedule()
        week[monday].readyBy = .at(420)
        settings.chargeSchedule = week
        let f = make()
        step(f, day: monday, to: 615)
        settings.chargeDriftGap = 7         // something else changes, and the section is redrawn
        f.refresh()
        XCTAssertEqual(shown(f, day: monday), 615)
        settle()
        XCTAssertEqual(settings.chargeSchedule[monday].readyBy, .at(615))
    }

    func testSeveralDaysWaitingAreWrittenTogether() {
        var week = ChargeSchedule()
        week[monday].readyBy = .at(420)
        week[tuesday].readyBy = .at(420)
        settings.chargeSchedule = week
        let f = make()
        step(f, day: monday, to: 480)
        step(f, day: tuesday, to: 540)
        XCTAssertEqual(f.pendingScheduleMinutes, [monday: 480, tuesday: 540])
        settle()
        XCTAssertEqual(settings.chargeSchedule[monday].readyBy, .at(480))
        XCTAssertEqual(settings.chargeSchedule[tuesday].readyBy, .at(540))
    }

    /// That row's Ready By popup takes its time at once: the popup and the picker are one choice.
    func testThatRowsPopupTakesItsTimeAtOnce() {
        var week = ChargeSchedule()
        week[monday].readyBy = .at(420)
        week[tuesday].readyBy = .at(420)
        settings.chargeSchedule = week
        let f = make()
        step(f, day: monday, to: 700)
        step(f, day: tuesday, to: 800)
        choose("At", in: f.scheduleReadyByPopups[monday])
        XCTAssertEqual(settings.chargeSchedule[monday].readyBy, .at(700))
        XCTAssertEqual(f.pendingScheduleMinutes, [tuesday: 800], "the other day is still waiting")
        XCTAssertEqual(settings.chargeSchedule[tuesday].readyBy, .at(420))
        settle()
        XCTAssertEqual(settings.chargeSchedule[tuesday].readyBy, .at(800))
        XCTAssertEqual(settings.chargeSchedule[monday].readyBy, .at(700))
    }

    func testTheSwitchTakesTheTimesAtOnce() {
        var week = ChargeSchedule()
        week[monday].readyBy = .at(420)
        settings.chargeSchedule = week
        let f = make()
        step(f, day: monday, to: 615)
        f.scheduleCheckbox.state = .off
        send(f.scheduleCheckbox)
        XCTAssertEqual(settings.chargeSchedule[monday].readyBy, .at(615))
        XCTAssertFalse(settings.chargeScheduleEnabled, "the click on the box was lost")
        XCTAssertTrue(f.pendingScheduleMinutes.isEmpty)
    }

    func testAQuitAndTheSectionGoingTakeTheTimesThatAreWaiting() {
        var week = ChargeSchedule()
        week[monday].readyBy = .at(420)
        settings.chargeSchedule = week
        let f = make()
        step(f, day: monday, to: 733)
        NotificationCenter.default.post(name: NSApplication.willTerminateNotification, object: nil)
        XCTAssertEqual(settings.chargeSchedule[monday].readyBy, .at(733))
        step(f, day: monday, to: 734)
        view = nil
        settle()
        XCTAssertEqual(settings.chargeSchedule[monday].readyBy, .at(734), "a time chosen just before the section went")
        _ = f
    }

    // ── Reading ─────────────────────────────────────────────────────────────

    /// A redraw only reads: the settings are the same after it as before, whatever the week holds (a limit that is not
    /// a step, a day with a time, a time off the picker's own).
    func testARedrawWritesNothing() {
        var week = ChargeSchedule()
        week[monday].limit = 83
        week[tuesday].readyBy = .at(1_000)
        week[2].readyBy = .off
        settings.chargeSchedule = week
        settings.chargeReadyByMinutes = 333
        let f = make()
        let keys = [Settings.Key.chargeSchedule, Settings.Key.chargeScheduleEnabled, Settings.Key.chargeLimit,
                    Settings.Key.chargeReadyByEnabled, Settings.Key.chargeReadyByMinutes]
        let before = keys.map { defaults.object(forKey: "anode." + $0) as? NSObject }
        let weekBefore = settings.chargeSchedule
        f.refresh()
        settings.chargeDriftGap = 5         // another setting changes: a redraw from an observer
        XCTAssertEqual(keys.map { defaults.object(forKey: "anode." + $0) as? NSObject }, before)
        XCTAssertNotNil(before[0], "the week is read from where it is stored")
        XCTAssertEqual(settings.chargeSchedule, weekBefore)
        XCTAssertEqual(settings.chargeSchedule[monday].limit, 83)
        XCTAssertEqual(settings.chargeSchedule[tuesday].readyBy, .at(1_000))
        XCTAssertTrue(f.pendingScheduleMinutes.isEmpty)
        XCTAssertTrue(waits.isEmpty, "a redraw started a wait")
    }
}
