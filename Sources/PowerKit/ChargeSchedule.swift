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
        /// The day's limit, 20…100; nil for the person's own.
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
        /// The limit in force now, Ready By aside: the day's, or the next day's once it has taken over.
        public var limit: Int
        /// The day that limit is (`days`' index): today, or tomorrow once it has taken over.
        public var limitDay: Int
        /// The next Ready By moment after now, however far off; nil when no day has one.
        public var readyBy: Date?
        /// The limit of that moment's day: what Ready By charges to.
        public var readyByLimit: Int
        /// The next moment the limit in force changes, and to what, when it is before the end of tomorrow; nil when it
        /// does not change before then.
        public var nextChange: Change?

        public init(limit: Int, limitDay: Int, readyBy: Date?, readyByLimit: Int, nextChange: Change? = nil) {
            self.limit = limit
            self.limitDay = limitDay
            self.readyBy = readyBy
            self.readyByLimit = readyByLimit
            self.nextChange = nextChange
        }
    }

    public struct Change: Equatable {
        public var at: Date
        public var limit: Int

        public init(at: Date, limit: Int) {
            self.at = at
            self.limit = limit
        }
    }

    /// How fast a battery is taken to come down in use, in percent an hour, for a day whose limit is lower than the day
    /// before: the day before gives way early enough for a battery at its limit to have come down to the new one by
    /// midnight. A full battery and a limit of 80% the next day: from 10 pm on, the limit is 80%.
    public static let comingDownPerHour = 10.0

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
    /// A day takes over at midnight, or, when its limit is lower than the day before's, as many hours earlier as it
    /// takes to come down the difference at `comingDownPerHour`. A day with a Ready By time takes over sooner still, in
    /// effect: Ready By works towards its time, with that day's limit, from as far ahead as its window reaches
    /// (`ChargePolicy.readyByWindow`), and the controller gives Ready By that limit while it does.
    public func resolve(now: Date, calendar: Calendar, defaults d: Defaults) -> Resolved {
        let today = calendar.startOfDay(for: now)
        guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) else {
            return Resolved(limit: d.limit, limitDay: Self.index(of: now, calendar: calendar), readyBy: nil,
                            readyByLimit: d.limit)
        }
        let i0 = Self.index(of: today, calendar: calendar)
        let i1 = Self.index(of: tomorrow, calendar: calendar)
        let l0 = limit(ofDay: i0, d), l1 = limit(ofDay: i1, d)

        var limitNow = l0, limitDay = i0
        var change: Change?
        if l1 < l0 {
            let lead = Double(l0 - l1) / Self.comingDownPerHour * 3600
            let at = tomorrow.addingTimeInterval(-lead)
            if now >= at { limitNow = l1; limitDay = i1 } else { change = Change(at: at, limit: l1) }
        } else if l1 > l0 {
            change = Change(at: tomorrow, limit: l1)
        }

        // The next Ready By moment: the first day, from today on, whose time is still to come.
        var moment: Date?
        var momentLimit = limitNow
        for k in 0...7 {
            guard let day = calendar.date(byAdding: .day, value: k, to: today) else { break }
            let i = Self.index(of: day, calendar: calendar)
            guard let m = readyByMinutes(ofDay: i, d) else { continue }
            var time = DateComponents()
            time.hour = m / 60
            time.minute = m % 60
            time.second = 0
            // The first such time from the day's start: a time the day skips (2:30 in the hour that was skipped) is the
            // next one that does exist, and one it has twice is the first.
            guard let at = calendar.nextDate(after: day.addingTimeInterval(-1), matching: time,
                                             matchingPolicy: .nextTime, repeatedTimePolicy: .first,
                                             direction: .forward), at > now else { continue }
            moment = at
            momentLimit = limit(ofDay: i, d)
            break
        }
        return Resolved(limit: limitNow, limitDay: limitDay, readyBy: moment, readyByLimit: momentLimit,
                        nextChange: change)
    }
}
