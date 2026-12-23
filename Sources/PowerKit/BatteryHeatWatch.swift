import Foundation

/// Notices when the battery crosses the "too warm to charge" line, so that a Mac that stops charging has a record of
/// whether heat was the reason. It runs whether or not Pause When Hot is on: macOS stops charging a warm pack on its
/// own, and Anode's own threshold is the line it is compared against. Pure, so it is pinned by tests.
public struct BatteryHeatWatch {

    public enum Change: Equatable {
        case hot(Double)
        case cooled(Double)
    }

    /// Whether the pack counted as hot at the last look.
    public private(set) var isHot = false

    public init() {}

    /// One reading. Returns the change it makes, nil when it makes none. A temperature that cannot be read changes nothing.
    public mutating func look(temperature: Double?, threshold: Double) -> Change? {
        guard let t = temperature, t.isFinite, threshold.isFinite else { return nil }
        // The same band Hard Drain's work uses: cool again only `coolBy` under the line, so a pack hovering at it does not
        // log every second.
        let hot = HardDrainRule.isHot(temperature: t, threshold: threshold, wasHot: isHot)
        guard hot != isHot else { return nil }
        isHot = hot
        return hot ? .hot(t) : .cooled(t)
    }

    /// The line for charge.log: what happened, against which threshold, and what Anode was doing about it.
    public static func words(_ change: Change, threshold: Double, pauseWhenHot: Bool, onAC: Bool, percent: Int?) -> String {
        let level = percent.map { " at \($0)%" } ?? ""
        let line = String(format: "%.0f", threshold)
        switch change {
        case .hot(let t):
            let doing = !onAC ? "the Mac is on battery"
                : pauseWhenHot ? "Pause When Hot holds the charge now"
                : "Pause When Hot is off, so Anode does not hold it (macOS may stop charging a pack this warm by itself)"
            return String(format: "battery temperature %.1f °C%@: at or above the %@ °C line; %@", t, level, line, doing)
        case .cooled(let t):
            return String(format: "battery temperature %.1f °C%@: back under the %@ °C line", t, level, line)
        }
    }
}


/// Notices when macOS says why the charger is idle, or that it limited charging for heat. Heat is only one reason a
/// Mac on the charger is not charging, and `BatteryHeatWatch` is Anode's own line, not macOS's: this is macOS's own word.
/// Pure, so it is pinned by tests.
public struct ChargeStateWatch {
    private var reason: Int?
    private var limited: Int?

    public init() {}

    /// One reading, with the line to say for each thing that changed (none for a quiet reading). The reason is meaningful
    /// only with a charger on the cable (it keeps its last value after unplugging), so off the charger nothing is said and
    /// the next plug-in starts clean. `thermallyLimited` is macOS's `TimeChargingThermallyLimited` counter: any rise means it
    /// limited charging for heat in between.
    public mutating func look(onAC: Bool, reason now: Int, thermallyLimited now2: Int) -> [String] {
        guard onAC else {
            reason = nil
            limited = nil
            return []
        }
        var out: [String] = []
        if let was = reason, was != now {
            out.append(now == 0 ? "macOS is charging again (NotChargingReason was \(was))"
                                : "macOS says the charger is idle: NotChargingReason \(now) (was \(was))")
        } else if reason == nil, now != 0 {
            out.append("on the charger and macOS says it is idle: NotChargingReason \(now)")
        }
        if let was = limited, now2 > was {
            out.append("macOS limited charging for heat: TimeChargingThermallyLimited rose from \(was) to \(now2)")
        }
        reason = now
        limited = now2
        return out
    }
}
