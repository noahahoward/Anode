import Foundation

/// Charge Control's week: a limit and a Ready By time of its own for any day, and the person's own settings for the
/// rest.
///
/// Nothing here touches the charger: `resolve` turns the week and the moment into the limit in force and the next Ready
/// By moment, and `ChargePolicy` decides from those as it decides from the settings when there is no week.
public struct ChargeSchedule: Equatable, Codable {

    /// What one day's Ready By is.
    public enum ReadyBy: Equatable, Codable {
        /// The person's own Ready By, on or off, at its time.
        case useDefault
        /// None that day, whatever the person's own says.
        case off
        /// At this time of day, in minutes after local midnight, 0…1439.
        case at(Int)
    }

    public struct Day: Equatable, Codable {
        /// The day's limit, 50…100; nil for the person's own.
        public var limit: Int?
        public var readyBy: ReadyBy

        public init(limit: Int? = nil, readyBy: ReadyBy = .useDefault) {
            self.limit = limit
            self.readyBy = readyBy
        }

        /// Nothing of its own: the day goes by the person's settings.
        public var isDefault: Bool { limit == nil && readyBy == .useDefault }
    }

    /// Monday first, Sunday last, as the section lists them. Always seven.
    public private(set) var days: [Day]

    public init(days: [Day] = Array(repeating: Day(), count: 7)) {
        self.days = Self.seven(days)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        days = Self.seven(try c.decodeIfPresent([Day].self, forKey: .days) ?? [])
    }

    private enum CodingKeys: String, CodingKey { case days }

    /// Exactly seven days, each inside its ranges: the record is also written by `defaults write` and by other builds.
    private static func seven(_ given: [Day]) -> [Day] {
        (0..<7).map { i in
            guard i < given.count else { return Day() }
            var d = given[i]
            if let l = d.limit {
                d.limit = min(max(l, ChargePolicy.osLimitRange.lowerBound), ChargePolicy.osLimitRange.upperBound)
            }
            if case .at(let m) = d.readyBy { d.readyBy = .at(min(max(m, 0), 1439)) }
            return d
        }
    }

    public subscript(index: Int) -> Day {
        get { days[index] }
        set { days[index] = newValue; days = Self.seven(days) }
    }

    /// The day's place in `days` for a date: Monday is 0 and Sunday 6, whatever day the calendar starts its weeks on.
    public static func index(of date: Date, calendar: Calendar) -> Int {
        (calendar.component(.weekday, from: date) + 5) % 7
    }

    /// The days' names, Monday first, in the person's language.
    public static func dayNames(calendar: Calendar = .autoupdatingCurrent) -> [String] {
        let f = DateFormatter()
        f.locale = calendar.locale ?? .autoupdatingCurrent
        let names = f.standaloneWeekdaySymbols ?? f.weekdaySymbols ?? []
        guard names.count == 7 else { return ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"] }
        // The formatter's are Sunday first.
        return Array(names[1...]) + [names[0]]
    }

    // ── Resolving ───────────────────────────────────────────────────────────

    /// The person's own settings, which a day with nothing of its own goes by.
    public struct Defaults: Equatable {
        public var limit: Int
        public var readyByEnabled: Bool
        public var readyByMinutes: Int

        public init(limit: Int, readyByEnabled: Bool, readyByMinutes: Int) {
            self.limit = limit
            self.readyByEnabled = readyByEnabled
            self.readyByMinutes = readyByMinutes
        }
    }

    /// What the week says at one moment.
    public struct Resolved: Equatable {
        /// The Hard Limit in force now: the limit set by the latest event (`resolve`).
        public var limit: Int
        /// The day that limit is (`days`' index): the day of the latest event.
        public var limitDay: Int
        /// When that event was: the Ready By time or the midnight that set `limit`; nil when none was found.
        public var lastEventAt: Date?
        /// The next Ready By time after now; nil when no day has one.
        public var readyBy: Date?
        /// The limit of that time's day: what Ready By charges to.
        public var readyByLimit: Int
        /// The midnight of a day with no Ready By time, and its limit, when it comes before `readyBy` (or when there is
        /// no `readyBy`): the limit in force changes then, and Ready By's time is not the next event.
        public var nextChange: Change?

        public init(limit: Int, limitDay: Int, lastEventAt: Date? = nil, readyBy: Date?, readyByLimit: Int,
                    nextChange: Change? = nil) {
            self.limit = limit
            self.limitDay = limitDay
            self.lastEventAt = lastEventAt
            self.readyBy = readyBy
            self.readyByLimit = readyByLimit
            self.nextChange = nextChange
        }

        /// The next event is a Ready By time (no day's midnight comes first).
        public var readyByIsNext: Bool { readyBy != nil && nextChange == nil }
    }

    public struct Change: Equatable {
        public var at: Date
        public var limit: Int

        public init(at: Date, limit: Int) {
            self.at = at
            self.limit = limit
        }
    }

    /// The limit of day `index`, and its Ready By time; nil when it has none.
    public func limit(ofDay index: Int, _ d: Defaults) -> Int { days[index].limit ?? d.limit }

    public func readyByMinutes(ofDay index: Int, _ d: Defaults) -> Int? {
        switch days[index].readyBy {
        case .useDefault: return d.readyByEnabled ? d.readyByMinutes : nil
        case .off: return nil
        case .at(let m): return m
        }
    }

    /// Whether any day has a Ready By time: Ready By's helper is needed whenever one does.
    public func anyReadyBy(_ d: Defaults) -> Bool { (0..<7).contains { readyByMinutes(ofDay: $0, d) != nil } }

    /// Every day's limit: the helper is needed for any of them macOS does not take by itself.
    public func limits(_ d: Defaults) -> [Int] { (0..<7).map { limit(ofDay: $0, d) } }

    /// What the week says at `now`, on `calendar`.
    ///
    /// The rules, and the only ones (no windows, no early or late switch-overs, nothing that depends on whether the Mac
    /// is awake):
    ///
    ///  * Every day has exactly one event. A day with a Ready By time: that time. A day without one: its midnight.
    ///  * The Hard Limit in force is the limit of the day of the latest event at or before now.
    ///  * The next Ready By time is the first one after now, and Ready By charges to its day's limit. Ready By decides
    ///    when to start (`ChargePolicy`); here it is only the time and the limit.
    ///  * A day without Ready By whose midnight comes before the next Ready By time is the next change of limit.
    public func resolve(now: Date, calendar: Calendar, defaults d: Defaults) -> Resolved {
        let today = calendar.startOfDay(for: now)
        func event(_ k: Int) -> (at: Date, limit: Int, readyBy: Bool, day: Int)? {
            guard let day = calendar.date(byAdding: .day, value: k, to: today) else { return nil }
            let i = Self.index(of: day, calendar: calendar)
            let l = limit(ofDay: i, d)
            guard let m = readyByMinutes(ofDay: i, d) else { return (day, l, false, i) }
            var time = DateComponents()
            time.hour = m / 60
            time.minute = m % 60
            time.second = 0
            // The first such time from the day's start: a time the day skips (2:30 in the hour that was skipped) is the
            // next one that does exist, and one it has twice is the first.
            guard let at = calendar.nextDate(after: day.addingTimeInterval(-1), matching: time,
                                             matchingPolicy: .nextTime, repeatedTimePolicy: .first,
                                             direction: .forward) else { return nil }
            return (at, l, true, i)
        }
        var limitDay = Self.index(of: today, calendar: calendar)
        var limitNow = limit(ofDay: limitDay, d)
        var lastAt: Date?
        for k in stride(from: 0, through: -8, by: -1) {
            guard let e = event(k), e.at <= now else { continue }
            limitNow = e.limit
            limitDay = e.day
            lastAt = e.at
            break
        }
        var moment: Date?
        var momentLimit = limitNow
        var change: Change?
        for k in 0...8 {
            guard let e = event(k), e.at > now else { continue }
            if e.readyBy {
                moment = e.at
                momentLimit = e.limit
                break
            }
            if change == nil { change = Change(at: e.at, limit: e.limit) }
        }
        return Resolved(limit: limitNow, limitDay: limitDay, lastEventAt: lastAt, readyBy: moment, readyByLimit: momentLimit,
                        nextChange: change)
    }
}
