import XCTest
@testable import PowerKit

/// Charge Control's week: each day's limit and Ready By, the person's own for the rest, and when one day gives way to
/// the next. Every moment here is on a UTC calendar, so the arithmetic reads off the dates.
final class ChargeScheduleTests: XCTestCase {

    private static var utc: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }
    private let cal = ChargeScheduleTests.utc
    private func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

    /// Limit 100, Ready By on at 6:45: the owner's own settings.
    private let own = ChargeSchedule.Defaults(limit: 100, readyByEnabled: true, readyByMinutes: 405)

    // Monday is 0 and Sunday 6, whatever the calendar's first weekday.
    private let mon = 0, tue = 1, wed = 2, sat = 5, sun = 6

    func testDaysAreMondayFirst() {
        XCTAssertEqual(ChargeSchedule.index(of: at("2026-12-07T12:00:00Z"), calendar: cal), mon)
        XCTAssertEqual(ChargeSchedule.index(of: at("2026-12-09T12:00:00Z"), calendar: cal), wed)
        XCTAssertEqual(ChargeSchedule.index(of: at("2026-12-13T12:00:00Z"), calendar: cal), sun)
        var mondayFirst = cal
        mondayFirst.firstWeekday = 2
        XCTAssertEqual(ChargeSchedule.index(of: at("2026-12-13T12:00:00Z"), calendar: mondayFirst), sun)
        XCTAssertEqual(ChargeSchedule.dayNames(calendar: cal).count, 7)
    }

    /// A week with nothing of its own is the person's settings: the limit, and the next moment their time names.
    func testAnEmptyWeekIsThePersonsOwnSettings() {
        let now = at("2026-12-08T22:00:00Z")
        let r = ChargeSchedule().resolve(now: now, calendar: cal, defaults: own)
        XCTAssertEqual(r.limit, 100)
        XCTAssertEqual(r.readyBy, at("2026-12-09T06:45:00Z"))
        XCTAssertEqual(r.readyByLimit, 100)
        XCTAssertNil(r.nextChange)
        // Before the time on the same day, it is that day's.
        XCTAssertEqual(ChargeSchedule().resolve(now: at("2026-12-08T05:00:00Z"), calendar: cal, defaults: own).readyBy,
                       at("2026-12-08T06:45:00Z"))
        // Ready By off: no moment.
        var off = own
        off.readyByEnabled = false
        XCTAssertNil(ChargeSchedule().resolve(now: now, calendar: cal, defaults: off).readyBy)
    }

    /// One event a day and nothing else: a day with a Ready By time starts at that time, a day without one at its
    /// midnight, and the limit in force is the latest event's. A lower day does not take over early, and nothing depends
    /// on how far off the next time is.
    func testEveryDayStartsAtItsOneEvent() {
        var week = ChargeSchedule()
        week[wed] = .init(limit: 80, readyBy: .off)
        // Tuesday evening: Tuesday's 6:45 was the latest event. Wednesday has no time, so its midnight comes next, and
        // the next Ready By time is Thursday's.
        let before = week.resolve(now: at("2026-12-08T23:59:00Z"), calendar: cal, defaults: own)
        XCTAssertEqual(before.limit, 100)
        XCTAssertEqual(before.limitDay, tue)
        XCTAssertEqual(before.lastEventAt, at("2026-12-08T06:45:00Z"))
        XCTAssertEqual(before.nextChange, .init(at: at("2026-12-09T00:00:00Z"), limit: 80))
        XCTAssertEqual(before.readyBy, at("2026-12-10T06:45:00Z"))
        XCTAssertFalse(before.readyByIsNext, "Wednesday's midnight comes first")
        // Wednesday from midnight, all day.
        let after = week.resolve(now: at("2026-12-09T00:00:00Z"), calendar: cal, defaults: own)
        XCTAssertEqual(after.limit, 80)
        XCTAssertEqual(after.limitDay, wed)
        XCTAssertEqual(after.lastEventAt, at("2026-12-09T00:00:00Z"))
        XCTAssertNil(after.nextChange)
        XCTAssertTrue(after.readyByIsNext)
        XCTAssertEqual(week.resolve(now: at("2026-12-09T23:00:00Z"), calendar: cal, defaults: own).limit, 80)
        // Thursday's day starts at its Ready By time, not at midnight.
        XCTAssertEqual(week.resolve(now: at("2026-12-10T06:44:00Z"), calendar: cal, defaults: own).limit, 80)
        let thursday = week.resolve(now: at("2026-12-10T06:45:00Z"), calendar: cal, defaults: own)
        XCTAssertEqual(thursday.limit, 100)
        XCTAssertEqual(thursday.limitDay, 3)
        XCTAssertEqual(thursday.readyBy, at("2026-12-11T06:45:00Z"))
    }

    /// A higher limit has nothing to come down: it takes over at midnight.
    func testAHigherLimitTakesOverAtMidnight() {
        var week = ChargeSchedule()
        week[tue] = .init(limit: 80, readyBy: .off)
        week[wed] = .init(limit: 90, readyBy: .off)
        let r = week.resolve(now: at("2026-12-08T23:30:00Z"), calendar: cal, defaults: own)
        XCTAssertEqual(r.limit, 80)
        XCTAssertEqual(r.nextChange, .init(at: at("2026-12-09T00:00:00Z"), limit: 90))
        XCTAssertEqual(week.resolve(now: at("2026-12-09T00:00:00Z"), calendar: cal, defaults: own).limit, 90)
    }

    /// Days left on Default go by the person's own settings, whatever they are now.
    func testDefaultDaysFollowThePersonsSettings() {
        var week = ChargeSchedule()
        week[sat] = .init(limit: 80, readyBy: .off)
        var mine = own
        mine.limit = 90
        XCTAssertEqual(week.resolve(now: at("2026-12-10T12:00:00Z"), calendar: cal, defaults: mine).limit, 90)
        XCTAssertEqual(week.resolve(now: at("2026-12-12T12:00:00Z"), calendar: cal, defaults: mine).limit, 80)
        XCTAssertEqual(week.limits(mine), [90, 90, 90, 90, 90, 80, 90])
    }

    /// Each day's own Ready By: its time, none, or the person's. The next moment is the first day's that is still to
    /// come, with that day's limit.
    func testTheNextReadyByIsTheFirstDayWithATimeStillToCome() {
        var week = ChargeSchedule()
        week[sat] = .init(limit: 80, readyBy: .off)
        week[sun] = .init(limit: 90, readyBy: .at(9 * 60))
        // Friday 20:00: Saturday has none, Sunday is at 9:00 with its own limit.
        let friday = week.resolve(now: at("2026-12-11T20:00:00Z"), calendar: cal, defaults: own)
        XCTAssertEqual(friday.readyBy, at("2026-12-13T09:00:00Z"))
        XCTAssertEqual(friday.readyByLimit, 90)
        // Sunday 10:00: Monday goes by the person's, 6:45 at 100.
        let sunday = week.resolve(now: at("2026-12-13T10:00:00Z"), calendar: cal, defaults: own)
        XCTAssertEqual(sunday.readyBy, at("2026-12-14T06:45:00Z"))
        XCTAssertEqual(sunday.readyByLimit, 100)
        XCTAssertTrue(week.anyReadyBy(own))
    }

    func testNoDayWithATimeMeansNoReadyBy() {
        var off = own
        off.readyByEnabled = false
        var week = ChargeSchedule()
        XCTAssertFalse(week.anyReadyBy(off))
        week[tue] = .init(limit: nil, readyBy: .at(480))
        XCTAssertTrue(week.anyReadyBy(off), "one day of its own is enough")
        let r = week.resolve(now: at("2026-12-09T12:00:00Z"), calendar: cal, defaults: off)
        XCTAssertEqual(r.readyBy, at("2026-12-15T08:00:00Z"), "next Tuesday, six days on")
    }

    /// A time that a daylight-saving change skips is the next one that exists, as the person's own time is.
    func testASkippedTimeIsTheNextOneThatExists() throws {
        var ny = Calendar(identifier: .gregorian)
        ny.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        var week = ChargeSchedule()
        week[sun] = .init(limit: nil, readyBy: .at(2 * 60 + 30))
        // 8 March 2026: 2:00 to 3:00 does not exist in New York.
        let r = week.resolve(now: at("2026-03-08T05:00:00Z"), calendar: ny, defaults: own)
        let moment = try XCTUnwrap(r.readyBy)
        XCTAssertEqual(ny.component(.day, from: moment), 8)
        XCTAssertEqual(ny.component(.hour, from: moment), 3)
    }

    func testWhatIsStoredIsKeptInsideItsRanges() throws {
        let text = #"{"days":[{"limit":5,"readyBy":{"at":{"_0":5000}}},{"limit":150,"readyBy":{"off":{}}}]}"#
        let week = try JSONDecoder().decode(ChargeSchedule.self, from: Data(text.utf8))
        XCTAssertEqual(week.days.count, 7, "seven days, the missing ones Default")
        XCTAssertEqual(week[mon].limit, 50)
        XCTAssertEqual(week[mon].readyBy, .at(1439))
        XCTAssertEqual(week[tue].limit, 100)
        XCTAssertTrue(week[sun].isDefault)
        // And a week round-trips.
        var mine = ChargeSchedule()
        mine[wed] = .init(limit: 80, readyBy: .at(420))
        let back = try JSONDecoder().decode(ChargeSchedule.self, from: JSONEncoder().encode(mine))
        XCTAssertEqual(back, mine)
    }

    // ── Settings ────────────────────────────────────────────────────────────

    func testTheSettingsKeepTheWeekAndAreOffUntilAskedFor() throws {
        let (d, suite) = try TestDefaults.make(owner: "ChargeSchedule", test: name)
        defer { TestDefaults.destroy(d, suite) }
        let s = Settings(defaults: d)
        XCTAssertFalse(s.chargeScheduleEnabled)
        XCTAssertEqual(s.chargeSchedule, ChargeSchedule())
        var week = ChargeSchedule()
        week[sat] = .init(limit: 80, readyBy: .off)
        var told = 0
        let token = s.observe(Settings.Key.chargeSchedule) { told += 1 }
        s.chargeSchedule = week
        XCTAssertEqual(Settings(defaults: d).chargeSchedule, week)
        XCTAssertEqual(told, 1)
        // Off, the week in force is the person's own settings alone; the days are kept.
        XCTAssertEqual(s.chargeScheduleInForce, ChargeSchedule())
        s.chargeScheduleEnabled = true
        XCTAssertEqual(s.chargeScheduleInForce, week)
        _ = token
        // Unreadable is an empty week.
        d.set("not json", forKey: "anode." + Settings.Key.chargeSchedule)
        XCTAssertEqual(Settings(defaults: d).chargeSchedule, ChargeSchedule())
    }
}
