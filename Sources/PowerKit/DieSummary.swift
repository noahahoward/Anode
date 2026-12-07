import Foundation

/// The three figures the fan curve can follow, from one narrow die read.
///
/// Unlike `DieTemperatureFilter` this does NO averaging over time: a rise that is smoothed is a rise that arrives
/// late, and the curve exists to react. It does keep a die key that goes missing for a short while (a core that
/// power-gates for a sweep), so the set the average is taken over does not jump about.
public struct DieSummary {

    private var held: [String: (value: Double, at: Date)] = [:]

    public init() {}

    /// Take one read's `(key, value)` pairs. Values outside 15…130 °C are dead slots or decode errors and are
    /// ignored; a key last good within `DieTemperatureFilter.holdSeconds` still counts. nil for a figure no key
    /// supports (no CPU keys on a machine that has none, or nothing readable at all).
    public mutating func update(_ readings: [(key: String, value: Double)], now: Date)
        -> (peak: Double?, cpuMean: Double?, gpuMean: Double?) {
        for r in readings
        where r.value.isFinite && r.value >= DieTemperatureFilter.dieFloor && r.value <= DieTemperatureFilter.dieCeiling {
            held[r.key] = (r.value, now)
        }
        held = held.filter { now.timeIntervalSince($0.value.at) <= DieTemperatureFilter.holdSeconds }

        func mean(_ prefixes: [String]) -> Double? {
            let values = held.filter { entry in prefixes.contains { entry.key.hasPrefix($0) } }.map { $0.value.value }
            return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
        }
        return (held.values.map { $0.value }.max(), mean(["Tp", "Te"]), mean(["Tg"]))
    }
}
