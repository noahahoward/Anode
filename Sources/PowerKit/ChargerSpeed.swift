import Foundation

// How fast the climb to the limit will go, for Ready By, from what the charger gives and what the Mac draws.
//
// A battery on a charger charges at the smaller of two speeds: what the battery itself will take (fast up to 80%,
// slower above), and what the charger gives less what the Mac is using. On a big charger the first decides and the
// Mac's load does not matter: measured on a Mac17,9 at 68% on an 87 W charger, 55 W came in, 18 W ran the Mac and 38 W
// went into the battery, with 30 W to spare. On a small one the second decides: a 20 W charger gives 18.8 W at its most
// (`Battery.State.adapterInput_mW`), and a Mac using 10 W leaves 8.8 W for the battery, a third of what it takes on a
// big one. So a 20 W charger has to start much sooner than a 70 W one, and sooner still while the Mac is busy.
//
// Everything is measured in watts and milliamps, which the gauge gives every few seconds, and not in whole percents,
// which take 5 minutes and more to say anything on a slow charger. Nothing here is shown and nothing here decides:
// `ChargePolicy` takes the rates as inputs.

/// What has been learned of each charger, by its rated power, and of this Mac's battery.
public struct ChargerSpeed: Equatable, Codable {

    public struct Learned: Equatable, Codable {
        public var value: Double
        public var samples: Int
    }

    /// By rated watts ("87"): the most the charger has been seen to give, in watts, measured while it was giving all it
    /// had (`saturatedShare`).
    public private(set) var supply: [String: Learned] = [:]
    /// How fast the battery takes a charge when the charger has power to spare, in percent per minute, by stretch
    /// (`ChargeRate.Stretch.rawValue`): up to 80%, and from 80 to 95%.
    public private(set) var accept: [String: Learned] = [:]
    /// By rated watts: when a charger of that power was last seen charging this Mac.
    public private(set) var lastSeen: [String: Date] = [:]

    public init() {}

    /// A reading in at least this share of the charger's rating is a charger giving all it has: a 20 W charger was
    /// read at 18.77 W, steady, for 25 readings while the battery took all of it. Below it the battery took less than
    /// the charger had.
    public static let saturatedShare = 0.85
    /// What a charger is counted on to give until it has been seen giving all it has: the 20 W charger's 18.77 W.
    public static let unmeasuredSupplyShare = 0.94
    /// The averages weigh the last this many readings (30 s apart: 20 minutes of charging), so a charger or a battery
    /// that changes is followed.
    public static let averagedOver = 40
    /// The battery's rate is taken only this far below the limit in force: macOS slows the charge as it nears the
    /// limit, and that is the limit, not the battery.
    public static let belowTheLimit = 3

    public static func key(ratedWatts: Double) -> String { String(Int(ratedWatts.rounded())) }

    /// One reading of the battery while it charges.
    public struct Reading: Equatable {
        public var percent: Int
        /// What the charger is putting in, in watts.
        public var inputW: Double
        /// The battery's current, in mA: positive while it charges.
        public var amperage_mA: Double
        public var fullChargeCapacity_mAh: Double
        /// The charger's rating, `AdapterDetails.Watts`.
        public var ratedWatts: Double
        /// The limit macOS holds the battery at now.
        public var osLimit: Int

        public init(percent: Int, inputW: Double, amperage_mA: Double, fullChargeCapacity_mAh: Double,
                    ratedWatts: Double, osLimit: Int) {
            self.percent = percent
            self.inputW = inputW
            self.amperage_mA = amperage_mA
            self.fullChargeCapacity_mAh = fullChargeCapacity_mAh
            self.ratedWatts = ratedWatts
            self.osLimit = osLimit
        }
    }

    private static func fold(_ value: Double, into l: Learned?) -> Learned {
        var l = l ?? Learned(value: value, samples: 0)
        let n = min(l.samples + 1, averagedOver)
        l.value += (value - l.value) / Double(n)
        l.samples = n
        return l
    }

    /// Learn from one reading taken while the battery charges. The caller leaves out the first minute of a charge: the
    /// charger's input reads 0, or what it was before, until the gauge's next batch. True when anything was learned.
    @discardableResult
    public mutating func learn(_ r: Reading, at now: Date) -> Bool {
        guard r.ratedWatts.isFinite, r.ratedWatts > 0, r.inputW.isFinite, r.inputW > 0,
              r.amperage_mA.isFinite, r.amperage_mA > 0,
              r.fullChargeCapacity_mAh.isFinite, r.fullChargeCapacity_mAh > 0 else { return false }
        let key = Self.key(ratedWatts: r.ratedWatts)
        lastSeen[key] = now
        if r.inputW >= Self.saturatedShare * r.ratedWatts {
            supply[key] = Self.fold(min(r.inputW, r.ratedWatts), into: supply[key])
            return true
        }
        // The charger had power to spare: the battery took what it would.
        guard r.percent <= r.osLimit - Self.belowTheLimit,
              let stretch = ChargeRate.stretch(startingAt: r.percent) else { return true }
        let rate = r.amperage_mA / r.fullChargeCapacity_mAh * 100 / 60
        guard rate <= ChargePolicy.chargeRateRange.upperBound else { return true }
        accept[stretch.rawValue] = Self.fold(max(rate, ChargePolicy.chargeRateRange.lowerBound),
                                             into: accept[stretch.rawValue])
        return true
    }

    /// A charger of this power has been seen charging since `since`.
    public func seen(ratedWatts: Double, since: Date) -> Bool {
        guard let at = lastSeen[Self.key(ratedWatts: ratedWatts)] else { return false }
        return at >= since
    }

    /// The watts a charger of this rating is counted on to give.
    public func supplyWatts(ratedWatts: Double) -> Double {
        supply[Self.key(ratedWatts: ratedWatts)]?.value ?? ratedWatts * Self.unmeasuredSupplyShare
    }

    /// The rates `ChargePolicy` is to count on for the climb, in percent per minute, up to 80% and above it.
    public struct ClimbRates: Equatable {
        public var steady: Double
        public var above80: Double?

        public init(steady: Double, above80: Double?) {
            self.steady = steady
            self.above80 = above80
        }
    }

    /// The climb's rates on a charger of `ratedWatts` with the Mac drawing `loadW`: each the smallest of what the
    /// battery takes, what the charger gives less the load, and what `bands` (`ChargeRate`, the rates learned from
    /// whole percents before this) says for that class of charger, so the charge never starts later than it did.
    ///
    /// `fullVoltage_mV` turns watts into percent: the pack's voltage when nearly full, the highest it reads, so the
    /// rate is never overstated near the top.
    ///
    /// A charger that says nothing of its power, or a battery whose capacity is not known, has the class's rates alone.
    public func climbRates(ratedWatts: Double?, loadW: Double, fullChargeCapacity_mAh: Double?,
                           fullVoltage_mV: Double, bands: ChargeRate) -> ClimbRates {
        let bandSteady = bands.rate(forAdapterWatts: ratedWatts)
        let bandTaper = bands.rateAbove80(forAdapterWatts: ratedWatts) ?? bandSteady * ChargePolicy.chargeTaperFactor
        guard let w = ratedWatts, w.isFinite, w > 0, let fcc = fullChargeCapacity_mAh, fcc.isFinite, fcc > 0,
              fullVoltage_mV.isFinite, fullVoltage_mV > 0 else {
            return ClimbRates(steady: bandSteady, above80: bands.rateAbove80(forAdapterWatts: ratedWatts))
        }
        let load = loadW.isFinite ? max(0, loadW) : 0
        let net = max(0, supplyWatts(ratedWatts: w) - load)
        let chargerRate = net * 1e8 / (fullVoltage_mV * fcc) / 60

        // What the battery takes: measured, or the fastest any class of charger has been seen to charge it at, or the
        // guess for the fastest class.
        let fastestSteady = ChargeRate.Band.allCases.compactMap { bands.learned[$0.rawValue]?.rate }.max()
        let fastestTaper = ChargeRate.Band.allCases.compactMap { bands.learnedAbove80[$0.rawValue]?.rate }.max()
        let takesSteady = accept[ChargeRate.Stretch.steady.rawValue]?.value ?? fastestSteady
            ?? ChargeRate.defaultRate(for: .over65)
        let takesTaper = accept[ChargeRate.Stretch.taper.rawValue]?.value ?? fastestTaper
            ?? takesSteady * ChargePolicy.chargeTaperFactor

        return ClimbRates(steady: min(takesSteady, chargerRate, bandSteady),
                          above80: min(takesTaper, chargerRate, bandTaper))
    }

    /// What was stored, made safe to use: numbers that are not, or are out of range, are dropped.
    func sanitized() -> ChargerSpeed {
        var out = ChargerSpeed()
        for (k, l) in supply where l.value.isFinite && l.value > 0 && l.value < 1000 {
            out.supply[k] = Learned(value: l.value, samples: min(max(l.samples, 1), Self.averagedOver))
        }
        for (k, l) in accept where ChargeRate.Stretch(rawValue: k) != nil && l.value.isFinite && l.value > 0 {
            out.accept[k] = Learned(value: min(max(l.value, ChargePolicy.chargeRateRange.lowerBound),
                                               ChargePolicy.chargeRateRange.upperBound),
                                    samples: min(max(l.samples, 1), Self.averagedOver))
        }
        out.lastSeen = lastSeen
        return out
    }

    public static func decoded(_ text: String?) -> ChargerSpeed {
        guard let text, let s = try? JSONDecoder().decode(ChargerSpeed.self, from: Data(text.utf8)) else {
            return ChargerSpeed()
        }
        return s.sanitized()
    }

    public var encoded: String? {
        guard let data = try? JSONEncoder().encode(self) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

/// What the Mac has been using lately, in watts: the mean of the readings of the last `span`, taken while it was awake.
///
/// A mean and not a median: a median reads a bursty load low, and a burst is exactly what slows a climb on a small
/// charger. On the charger the Mac's use is what the charger gives less what goes into the battery; on the battery it is
/// what comes out of it.
public struct LoadAverage {
    public static let span: TimeInterval = 30 * 60
    /// What is counted on before anything has been read: a Mac in ordinary use.
    public static let unknownWatts = 10.0

    private var readings: [(at: Date, watts: Double)] = []

    public init() {}

    public mutating func add(_ watts: Double, at now: Date) {
        guard watts.isFinite, watts >= 0, watts < 500 else { return }
        readings.removeAll { now.timeIntervalSince($0.at) > Self.span || $0.at > now }
        readings.append((now, watts))
    }

    /// The mean of the last `span`; nil when nothing was read in it.
    public func average(at now: Date) -> Double? {
        let recent = readings.filter { now.timeIntervalSince($0.at) <= Self.span && $0.at <= now }
        guard !recent.isEmpty else { return nil }
        return recent.reduce(0) { $0 + $1.watts } / Double(recent.count)
    }

    /// What the Mac uses, from one reading: on the charger, what the charger gives less what goes into the battery
    /// (`batteryW` positive while it charges); on the battery, what comes out of it. nil when it cannot be said (the
    /// charger's input not read yet).
    public static func watts(onAC: Bool, inputW: Double?, batteryW: Double) -> Double? {
        if onAC {
            guard let input = inputW, input > 0 else { return nil }
            return max(0, input - batteryW)
        }
        return batteryW < 0 ? -batteryW : nil
    }
}
