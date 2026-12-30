import Foundation

/// The person's charge settings as the policy sees them, read once per decision so a change
/// mid-decision cannot split it.
public struct ChargeSettingsSnapshot: Equatable {
    /// The person's charge limit, 50…100 (`ChargePolicy.osLimitRange`).
    public var limit: Int
    public var driftEnabled: Bool
    /// How far below the limit Drift Below the Limit rests before charging again, 1…30.
    public var driftGap: Int
    public var pauseWhenHotEnabled: Bool
    public var maxTemperatureC: Double
    public var drainAutomatically: Bool
    /// Ready By: from a plug-in, hold the battery at the Hold Limit until it has to charge to be at the Hard Limit by a
    /// time of day.
    public var readyByEnabled: Bool
    /// The time of day, in minutes after local midnight, 0…1439. The policy never reads it: the controller turns it
    /// into the next moment (`ChargeInputs.readyBy`), with the calendar, and the policy only sees that moment.
    public var readyByMinutes: Int
    /// The highest level Ready By holds at, when it lets the battery come down before it holds
    /// (`Settings.chargeReadyByLowerEnabled`); nil when a battery above the level Ready By charges to
    /// (`ChargePolicy.readyByHoldLevel`) is held wherever it is.
    public var readyByHoldAtMost: Int?

    public init(limit: Int,
                driftEnabled: Bool, driftGap: Int,
                pauseWhenHotEnabled: Bool, maxTemperatureC: Double,
                drainAutomatically: Bool,
                readyByEnabled: Bool = false, readyByMinutes: Int = ChargePolicy.defaultReadyByMinutes,
                readyByHoldAtMost: Int? = nil) {
        self.limit = limit
        self.driftEnabled = driftEnabled
        self.driftGap = driftGap
        self.pauseWhenHotEnabled = pauseWhenHotEnabled
        self.maxTemperatureC = maxTemperatureC
        self.drainAutomatically = drainAutomatically
        self.readyByEnabled = readyByEnabled
        self.readyByMinutes = readyByMinutes
        self.readyByHoldAtMost = readyByHoldAtMost
    }
}

public struct ChargeInputs: Equatable {
    public var percent: Int
    public var onAC: Bool
    /// nil when the pack's temperature could not be read.
    public var temperatureC: Double?
    /// True between willSleep and didWake.
    public var sleeping: Bool
    /// The person pressed Charge to Full and has not ended it. Nothing else ends it.
    public var fullCharge: Bool
    /// The person pressed Soft Drain to Limit and it has not finished.
    public var manualDrain: Bool
    public var now: Date
    /// The next Ready By time, after `now`, when it is the next event of the week (`ChargeSchedule.resolve`); nil when
    /// there is none to go by (Ready By is off, a day's midnight comes first, or the helper that wakes the Mac is
    /// missing). Computed by the controller, with the calendar: the policy never does date arithmetic of its own.
    public var readyBy: Date?
    /// The Hard Limit Ready By charges to by `readyBy`: that day's limit. nil for the snapshot's own limit.
    public var readyByLimit: Int?
    /// When the latest event of the week was (`ChargeSchedule.Resolved.lastEventAt`): a hold at the Hold Limit is only
    /// for a charger connected after it.
    public var lastEventAt: Date?
    /// When the charger was connected, as seen by this run of Anode; nil when it was already connected at launch, or is
    /// not connected. Only a connection seen holds at the Hold Limit: one found at launch goes by the Hard Limit.
    public var connectedAt: Date?
    /// How fast this charger charges this Mac, in percent per minute (`ChargeRate`), between 20 and 80%. Taken as
    /// given inside `ChargePolicy.chargeRateRange`; anything else counts as the slowest.
    public var chargeRate: Double
    /// How fast it charges above 80%, in percent per minute, when that has been learned for this charger; nil until
    /// then, and the policy counts a share of `chargeRate` (`ChargePolicy.chargeTaperFactor`).
    public var chargeRateAbove80: Double?
    /// The charger has just been plugged in and Ready By would hold without charging: charge for a few minutes first,
    /// so how fast this charger charges this Mac can be measured (`ChargerSpeed`). Set by the controller, awake only.
    public var measureCharger: Bool

    public init(percent: Int, onAC: Bool, temperatureC: Double?,
                sleeping: Bool, fullCharge: Bool, manualDrain: Bool, now: Date,
                readyBy: Date? = nil, chargeRate: Double = ChargePolicy.chargeRateRange.lowerBound,
                chargeRateAbove80: Double? = nil, readyByLimit: Int? = nil, lastEventAt: Date? = nil,
                connectedAt: Date? = nil, measureCharger: Bool = false) {
        self.percent = percent
        self.onAC = onAC
        self.temperatureC = temperatureC
        self.sleeping = sleeping
        self.fullCharge = fullCharge
        self.manualDrain = manualDrain
        self.now = now
        self.readyBy = readyBy
        self.chargeRate = chargeRate
        self.chargeRateAbove80 = chargeRateAbove80
        self.readyByLimit = readyByLimit
        self.lastEventAt = lastEventAt
        self.connectedAt = connectedAt
        self.measureCharger = measureCharger
    }
}

/// What the policy must remember between calls. The controller carries it; the policy only
/// reads and updates it, so it never keeps hidden state of its own.
public struct ChargeMemory: Equatable {
    /// True = resting inside the drift band. Needed because "rest until the charge falls to the
    /// bottom of the band" cannot be read off one percentage.
    public var driftPhase: Bool = false
    /// Set while Pause When Hot is holding the charge.
    public var heatPausedSince: Date? = nil
    /// When the pack was first seen cool again after a pause; the five minutes run from here.
    public var coolSince: Date? = nil
    /// Ready By's memory for the moment it is working towards; nil when it is not working towards one.
    public var readyBy: ReadyByMemory? = nil
    public init() {}
}

/// Ready By's plan for one time: when charging starts, worked out once and then kept.
///
/// The start is fixed when the plan is made, so it does not move about with the load or a sagging reading: the same
/// settings and the same plug-in give the same start. A different time, Hard Limit or Hold Limit is a different plan.
public struct ReadyByMemory: Equatable {
    /// The Ready By time this is for.
    public var moment: Date
    /// The Hard Limit it charges to by then.
    public var limit: Int
    /// The Hold Limit it holds at until the start, when it holds.
    public var level: Int
    /// When charging starts: the time less the estimated charge and `readyByMargin`.
    public var start: Date
    /// Charging has started for `moment` and stays started until it has passed or the charger is unplugged.
    public var started: Bool
    /// The Hold No Higher Than setting the plan was made with.
    public var holdAtMost: Int?

    public init(moment: Date, limit: Int, level: Int, start: Date, started: Bool = false, holdAtMost: Int? = nil) {
        self.moment = moment
        self.limit = limit
        self.level = level
        self.start = start
        self.started = started
        self.holdAtMost = holdAtMost
    }
}

public enum ChargeReason: String {
    case limit, fullCharge, heat, drift, draining, drained, readyBy
}

/// What Ready By is doing, when it is what decided.
public struct ReadyByState: Equatable {
    /// The moment the battery is to be at the limit by.
    public var by: Date
    /// While holding: when to start charging, and so when the helper is to raise the limit if the Mac is asleep. nil
    /// once charging has started.
    public var raiseAt: Date?
    /// The level charging goes to: the person's limit.
    public var raiseTo: Int
    /// Charging for a few minutes, just plugged in, to measure the charger (`ChargeInputs.measureCharger`); the hold
    /// comes after.
    public var measuring: Bool

    public init(by: Date, raiseAt: Date?, raiseTo: Int, measuring: Bool = false) {
        self.by = by
        self.raiseAt = raiseAt
        self.raiseTo = raiseTo
        self.measuring = measuring
    }

    /// Holding, with charging still to start (as opposed to charging for the moment).
    public var isHolding: Bool { raiseAt != nil }
}

public struct ChargeDecision: Equatable {
    /// What macOS's charge limit should be, 50…100.
    public var osLimit: Int
    /// Drain to this percent through the helper. nil = adapter connected, no discharge.
    public var dischargeTo: Int?
    public var reason: ChargeReason
    /// The controller should clear its manual-drain flag.
    public var endManualDrain: Bool
    /// Set exactly when `reason` is `.readyBy`.
    public var readyBy: ReadyByState?

    public init(osLimit: Int, dischargeTo: Int?, reason: ChargeReason,
                endManualDrain: Bool = false, readyBy: ReadyByState? = nil) {
        self.osLimit = osLimit
        self.dischargeTo = dischargeTo
        self.reason = reason
        self.endManualDrain = endManualDrain
        self.readyBy = readyBy
    }
}

/// What Charge Control wants from the charger right now, for every charge feature at once.
///
/// ONE pure function decides this (the limit, Charge to Full, Pause When Hot, Soft Drain to
/// Limit and Soft Drain Automatically Above the Limit, Drift Below the Limit) so the features cannot disagree and the
/// whole matrix of them is testable without a Mac. The controller that applies the answer to macOS's charge limit
/// and the root helper never re-decides anything.
///
/// Rules, first match wins:
///
///  1. Unplugged: a manual drain ends; back to the user's limit, or to 100 while Charge to Full is on.
///  2. Charge to Full: charge to 100, and hold it there, whatever the limit, the week or Ready By say. Only the person
///     ends it: not reaching 100%, not an unplug (a charger that cut out for two seconds once did), not a relaunch.
///  3. Heat: while the pack is hot, and for five minutes after it cools, hold the charge where it is, or at the
///     limit if it is above it.
///  4. Ready By: from a plug-in until the start, hold at the Hold Limit (`readyByHoldLevel`); from the start (the
///     time less the estimated charge and an hour), charge to the Hard Limit of the time's day. See
///     `readyBy(_:_:_:)`.
///  5. A drain (pressed, or automatic above the limit): drain to the limit.
///  6. Drift: once the limit is reached, rest inside the band below it.
///  7. Otherwise: the user's limit.
///
/// There is no rule for sleep. Hold Level During Sleep held the charge where it was for the whole sleep, and a Mac
/// plugged in at 22% was held at 22% all night; it was removed, and asleep the rules are the same as awake.
///
/// Heat sits above a drain on purpose: a drain runs the machine from the pack, and that
/// current heats a pack that is already hot, so nothing that adds heat may run while it is.
/// Charge to Full sits above Heat because it is an explicit request.
///
/// Ready By sits below Heat (a hot pack matters more than the time). It does nothing at or above the limit, so a drain and Drift Below the Limit are
/// reached as before.
public enum ChargePolicy {
    /// macOS's charge limit never goes below 50 or above 100, whatever the person asked for and whatever rule decided.
    ///
    /// It was 20. Some rules hold the battery wherever it happens to be (Pause When Hot, Drift Below the Limit, and
    /// Hold Level During Sleep until it was removed), and a Mac plugged in at 22% and put to sleep was held at 22% all
    /// night, and its person woke to an empty battery with the charger on the cable all night. A Mac on its charger must always be able to reach half its battery, so this
    /// is the floor of every decision (`decide` enforces it last, over every rule) and of every limit a person can set.
    public static let osLimitRange = 50...100
    /// The lowest charge any hold, pause or drain on the charger may leave the battery at.
    public static var safetyFloor: Int { osLimitRange.lowerBound }
    /// How long the pack must stay cool before Pause When Hot lets charging resume. Without
    /// it a pack hovering at the threshold would flip the charger on and off every reading.
    public static let heatResumeAfter: TimeInterval = 300
    public static let defaultDriftGap = 5
    public static let driftGapRange = 1...30
    /// The battery temperature Pause When Hot pauses at until the person chooses one, and why it is this number.
    ///
    /// Lithium-ion cells are specified to charge up to 45 °C: the cell makers' datasheets and the JEITA charging
    /// guideline both end normal charging there (above it the charge is reduced or refused, and many chargers stop
    /// at 50 °C), and macOS has its own protection at that end. Charging is at its best between 10 and 30 °C, and
    /// the warmer a cell is while it charges, and the fuller it is while warm, the faster it ages. Apple gives 35 °C
    /// as the warmest surroundings a MacBook should be used in, but that is the air around the Mac: the pack runs
    /// well above it (31.8 °C was read on a Mac17,9 at light load in an ordinary room, and 35 °C and more under
    /// load).
    ///
    /// So 35 °C, which this was until 1.18.3, paused charging in everyday use on a pack that was only doing its job,
    /// and 45 °C would do nothing macOS does not do already. 40 °C sits between them: 5 °C under the limit the cells
    /// are specified to, and above what the pack reaches in ordinary use, so the pause is for real heat (a hot room,
    /// the sun, heavy work while charging).
    ///
    /// Sources: Apple, "Maximizing Battery Life and Lifespan" (MacBook works best at 10 to 35 °C ambient; charging in
    /// high ambient temperatures can damage the battery further); Battery University BU-410 (Li-ion charge 0 to 45 °C,
    /// best results 10 to 30 °C, many chargers prohibit charging above 50 °C); Texas Instruments SLYT365 on the JEITA
    /// guideline (charging prohibited or reduced above 45 °C cell temperature).
    public static let defaultMaxTemperatureC = 40.0
    /// Where the cells' own specification ends normal charging (see `defaultMaxTemperatureC`). The default has to
    /// stay under it to be of any use.
    public static let cellChargeLimitC = 45.0
    /// A discharge on the charger never drains below this, whatever the limit.
    public static var dischargeFloor: Int { safetyFloor }

    // Ready By. Every number the rule uses, named once.

    /// It never holds lower than this, whatever the limit and the level it comes down to say. (The person's own limit,
    /// when that is lower still.)
    public static var readyByFloor: Int { safetyFloor }
    /// With "Hold No Higher Than" off, a battery is held this many points under the Hard Limit while it waits: 80% for a
    /// limit of 100%, as an iPhone holds.
    public static let readyByBelowLimit = 20

    /// The Hold Limit: the level Ready By holds a battery at from the plug-in until its start, charging it up to it or
    /// letting it come down to it. `holdAtMost` (Hold No Higher Than) when set, otherwise `readyByBelowLimit` under the
    /// Hard Limit; never below the floor, and never above the Hard Limit.
    public static func readyByHoldLevel(limit: Int, holdAtMost: Int?) -> Int {
        min(limit, max(holdAtMost ?? (limit - readyByBelowLimit), readyByFloor))
    }
    /// The level Ready By lets the battery come down to before it holds, until the person chooses one: 80, where an
    /// iPhone holds, and where a battery plugged in at 97% for a limit of 100 is let come down to rather than held at
    /// 97% for the night. It was 50, the middle, where a lithium battery ages slowest; but the level is also what a
    /// battery below it is charged to while it waits (`readyByHoldLevel`), and a Mac in use on the charger wants more.
    public static let defaultReadyByHoldAtMost = 80
    /// What that level may be: not below the floor it never holds under, and not so high that it is no different
    /// from holding where the battery is.
    public static var readyByHoldAtMostRange: ClosedRange<Int> { safetyFloor...95 }
    /// How much earlier than the estimate charging starts: one hour, whatever the estimate, to cover it being wrong (a
    /// Mac in use while it charges, a slower charger than measured).
    public static let readyByMargin: TimeInterval = 3600
    /// Above this charge a battery takes its charge slower.
    public static let chargeTaperAbove = 80
    /// How much of its usual rate it charges at above `chargeTaperAbove`, until that has been learned for the charger
    /// (`ChargeRate`, `ChargeInputs.chargeRateAbove80`). Measured on a Mac17,9 with a charger of over 65 W: 81 to 98%
    /// took 27 minutes where 62 to 75% had gone at 1.58 a minute, which is 0.40 of it. It was 0.5, a guess, and on
    /// that night the climb to a limit of 100% was estimated at 29 minutes and took at least 35 to reach 98%: the whole
    /// margin went, and the battery was at 98% nine minutes before the time.
    public static let chargeTaperFactor = 0.4
    /// The last few points go slower again: from here up, at `chargeTopOffFactor` of the rate above
    /// `chargeTaperAbove`. Not measured as closely as the taper (the same night has no reading between 98 and 100%,
    /// which took somewhere up to a quarter of an hour): a guess on the slow side, so the charge starts early.
    public static let chargeTopOffAbove = 95
    public static let chargeTopOffFactor = 0.5
    /// What the person's time is until they choose one: 7:00, in minutes after midnight.
    public static let defaultReadyByMinutes = 420
    /// The charge rates `ChargeRate` learns and the policy believes, in percent per minute. A rate outside it is a
    /// misreading, not a charger.
    public static let chargeRateRange: ClosedRange<Double> = 0.1...3.0

    /// How long the battery takes to charge from `from` to `to` percent at `rate` percent per minute: the part above
    /// `chargeTaperAbove` at `rateAbove80` when that has been learned and at `chargeTaperFactor` of `rate` when it has
    /// not, and the part above `chargeTopOffAbove` at `chargeTopOffFactor` of that. A learned rate above 80 that says
    /// the taper is faster than the charge below it is a misreading, and is taken for the rate below it. 0 when `to`
    /// is not above `from`.
    public static func minutesToCharge(from: Int, to: Int, rate: Double, rateAbove80: Double? = nil) -> Double {
        guard to > from else { return 0 }
        let r = rate.isFinite && rate > 0 ? min(max(rate, chargeRateRange.lowerBound), chargeRateRange.upperBound)
                                          : chargeRateRange.lowerBound
        let learned = rateAbove80.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        let top = max(min(learned ?? r * chargeTaperFactor, r), chargeRateRange.lowerBound * chargeTaperFactor)
        let straight = max(0, min(to, chargeTaperAbove) - from)
        let tapered = max(0, min(to, chargeTopOffAbove) - max(from, chargeTaperAbove))
        let toppedOff = max(0, to - max(from, chargeTopOffAbove))
        return Double(straight) / r + Double(tapered) / top + Double(toppedOff) / (top * chargeTopOffFactor)
    }

    /// How long before the moment charging starts for a climb from `from` to `to`: the climb (`minutesToCharge`) and
    /// an hour (`readyByMargin`).
    public static func readyByLead(from: Int, to: Int, rate: Double, rateAbove80: Double? = nil) -> TimeInterval {
        minutesToCharge(from: from, to: to, rate: rate, rateAbove80: rateAbove80) * 60 + readyByMargin
    }

    /// Where a discharge stops. The floor only bites if the limit is ever allowed below 10; the
    /// limit's own minimum is 20, so it is a separate function to be pinned directly.
    public static func dischargeTarget(limit: Int) -> Int {
        max(limit, dischargeFloor)
    }

    public static func decide(_ s: ChargeSettingsSnapshot, _ i: ChargeInputs, _ m: inout ChargeMemory) -> ChargeDecision {
        var d = decideByRules(s, i, &m)
        // The floor, over every rule above whatever it decided: on the charger the battery can always charge to
        // `safetyFloor`, and no drain takes it below that (`osLimitRange`).
        d.osLimit = max(d.osLimit, safetyFloor)
        if let t = d.dischargeTo { d.dischargeTo = max(t, safetyFloor) }
        if let r = d.readyBy { d.readyBy?.raiseTo = max(r.raiseTo, safetyFloor) }
        return d
    }

    private static func clamped(_ p: Int) -> Int { min(max(p, osLimitRange.lowerBound), osLimitRange.upperBound) }

    private static func decideByRules(_ s: ChargeSettingsSnapshot, _ i: ChargeInputs,
                                      _ m: inout ChargeMemory) -> ChargeDecision {
        // Every holding rule below passes the raw charge or limit; this is where the 50…100 range is enforced.
        func decision(_ osLimit: Int, _ reason: ChargeReason, dischargeTo: Int? = nil,
                      endManualDrain: Bool = false, readyBy: ReadyByState? = nil) -> ChargeDecision {
            ChargeDecision(osLimit: clamped(osLimit), dischargeTo: dischargeTo, reason: reason,
                           endManualDrain: endManualDrain, readyBy: readyBy)
        }

        // 1. Unplugged. Nothing can charge or discharge through the adapter, and a drain was for this connection only.
        guard i.onAC else {
            // Ready By is for this connection too: what it had started, or was holding, is over.
            m.readyBy = nil
            // Charge to Full stays on: the limit stays at 100, so the charge goes on by itself when the charger is back.
            if i.fullCharge { return decision(100, .fullCharge, endManualDrain: true) }
            return ChargeDecision(osLimit: clamped(s.limit), dischargeTo: nil, reason: .limit,
                                  endManualDrain: true)
        }

        // 2. Charge to Full.
        if i.fullCharge {
            return decision(100, .fullCharge)
        }

        // 3. Heat. A paused state must not outlive the setting, or turning it back on later
        //    would resume a stale pause on a pack that is cool.
        if s.pauseWhenHotEnabled {
            if let t = i.temperatureC {
                if t >= s.maxTemperatureC {
                    if m.heatPausedSince == nil { m.heatPausedSince = i.now }
                    m.coolSince = nil
                } else if m.heatPausedSince != nil {
                    if m.coolSince == nil { m.coolSince = i.now }
                    if let cool = m.coolSince, i.now.timeIntervalSince(cool) >= heatResumeAfter {
                        m.heatPausedSince = nil
                        m.coolSince = nil
                    }
                }
            }
            // No reading: neither hot nor confirmed cool, so a pause holds and its clock stands still. Held where
            // the charge is, but never above the person's own limit: above it, the pause would let the Mac charge
            // further while hot (and without the helper macOS rounds a held 91 up to 95).
            if m.heatPausedSince != nil {
                return decision(min(s.limit, i.percent), .heat)
            }
        } else {
            m.heatPausedSince = nil
            m.coolSince = nil
        }

        // 4. Ready By.
        if let d = readyBy(s, i, &m) { return d }

        // 5. Drain.
        if i.manualDrain || (s.drainAutomatically && i.percent > s.limit) {
            let target = dischargeTarget(limit: s.limit)
            if i.percent > target {
                return decision(s.limit, .draining, dischargeTo: target)
            }
            return decision(s.limit, .drained, endManualDrain: true)
        }

        // 6. Drift. The gap is clamped so a bad setting cannot make the band empty or endless.
        if s.driftEnabled {
            let gap = min(max(s.driftGap, driftGapRange.lowerBound), driftGapRange.upperBound)
            if i.percent >= s.limit {
                m.driftPhase = true
            } else if i.percent <= s.limit - gap {
                m.driftPhase = false
            }
            if m.driftPhase {
                return decision(min(s.limit, i.percent), .drift)
            }
        } else {
            m.driftPhase = false
        }

        // 7. Otherwise.
        return decision(s.limit, .limit)
    }

    /// Rule 4. nil when it has nothing to say, and the rules below it go on as before.
    ///
    /// It has something to say only when it is switched on and the next event of the week is a Ready By time
    /// (`ChargeInputs.readyBy`). Then, with the Hard Limit of that time's day (`readyByLimit`) and the Hold Limit
    /// (`readyByHoldLevel`):
    ///
    ///  * The start is the time less the estimated charge to the Hard Limit and an hour (`readyByLead`). It is worked
    ///    out once, when the plan for the time is made, and kept (`ReadyByMemory`): a new estimate never moves it.
    ///  * From the start until the time, it charges to the Hard Limit, and that stays started until the time has
    ///    passed or the charger is unplugged.
    ///  * Before the start, a charger connected since the latest event of the week (`connectedAt`, `lastEventAt`) is
    ///    held at the Hold Limit: a battery below it charges up to it, and one above it is let come down to it (macOS
    ///    runs the Mac from the battery while its limit is below the charge).
    ///  * Before the start with any other charger (one already connected when the last Ready By time or day began, or
    ///    found connected at launch), it has nothing to say: the Hard Limit in force decides.
    ///  * Just plugged in, below the Hard Limit and not above the Hold Limit, it charges for the controller's short
    ///    measurement of the charger first (`measureCharger`), and the plan is made after it.
    private static func readyBy(_ s: ChargeSettingsSnapshot, _ i: ChargeInputs, _ m: inout ChargeMemory)
        -> ChargeDecision? {
        func decision(_ osLimit: Int, _ state: ReadyByState) -> ChargeDecision {
            // A manual drain that has got down to the limit is over: Ready By's hold must not leave it pressed.
            ChargeDecision(osLimit: clamped(osLimit), dischargeTo: nil,
                           reason: .readyBy, endManualDrain: i.manualDrain, readyBy: state)
        }
        guard s.readyByEnabled, let by = i.readyBy, by > i.now else {
            m.readyBy = nil
            return nil
        }
        let limit = clamped(i.readyByLimit ?? s.limit)
        let level = readyByHoldLevel(limit: limit, holdAtMost: s.readyByHoldAtMost)
        // Connected since the latest event: from the plug-in until the start, the battery is held.
        let holding = i.connectedAt.map { at in i.lastEventAt.map { $0 < at } ?? true } ?? false
        // A different time, Hard Limit or Hold Limit is a different plan.
        if let r = m.readyBy, r.moment != by || r.limit != limit || r.holdAtMost != s.readyByHoldAtMost {
            m.readyBy = nil
        }
        if i.measureCharger, holding, m.readyBy?.started != true {
            // Planned after the measurement, with what it measured.
            m.readyBy = nil
            return decision(limit, ReadyByState(by: by, raiseAt: nil, raiseTo: limit, measuring: true))
        }
        if m.readyBy == nil {
            // With Hold No Higher Than off, a battery above the level is held where it is (never above the Hard Limit).
            let held = s.readyByHoldAtMost == nil ? max(level, min(i.percent, limit)) : level
            let from = holding ? min(i.percent, held) : min(i.percent, limit)
            let start = by.addingTimeInterval(-readyByLead(from: from, to: limit, rate: i.chargeRate,
                                                           rateAbove80: i.chargeRateAbove80))
            m.readyBy = ReadyByMemory(moment: by, limit: limit, level: held, start: start,
                                      holdAtMost: s.readyByHoldAtMost)
        }
        guard var plan = m.readyBy else { return nil }
        if !plan.started, i.now >= plan.start {
            plan.started = true
            m.readyBy = plan
        }
        if plan.started {
            return decision(limit, ReadyByState(by: by, raiseAt: nil, raiseTo: limit))
        }
        guard holding else { return nil }
        return decision(plan.level, ReadyByState(by: by, raiseAt: plan.start, raiseTo: limit))
    }
}
