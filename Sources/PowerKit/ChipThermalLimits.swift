import Foundation

/// The temperature by which a fan curve must be at full speed, per chip.
///
/// Apple publishes no maximum die temperature or throttle point for any chip, so there is nothing to source a
/// per-chip number from. Community reports put throttling at roughly 100 to 107 °C and measured peaks at about 99 to
/// 105 °C under load. The owner's decision (2026-12-05): 90 °C is the limit in general, about 10 °C of margin under
/// the lowest reported onset.
///
/// So every entry is `defaultFullSpeedByC`. The table exists so a chip can be given its own number later, and so a
/// test lists every chip Anode knows by name. An entry may be lowered at any time; it may be raised above 90 only with
/// measured evidence, recorded beside the entry. Any chip not listed (a new one, an empty or unreadable name) gets the
/// default, never "no limit".
public enum ChipThermalLimits {

    /// The limit for every chip that has no entry of its own.
    public static let defaultFullSpeedByC: Double = 90

    /// Chip names exactly as `machdep.cpu.brand_string` writes them: the M1 to M6 families that ship in a Mac with
    /// fans, and the fanless A18 Pro (so the table is complete if a model with a fan ever ships).
    private static let entries: [String: Double] = [
        "Apple M1": 90, "Apple M1 Pro": 90, "Apple M1 Max": 90, "Apple M1 Ultra": 90,
        "Apple M2": 90, "Apple M2 Pro": 90, "Apple M2 Max": 90, "Apple M2 Ultra": 90,
        "Apple M3": 90, "Apple M3 Pro": 90, "Apple M3 Max": 90, "Apple M3 Ultra": 90,
        "Apple M4": 90, "Apple M4 Pro": 90, "Apple M4 Max": 90,
        "Apple M5": 90, "Apple M5 Pro": 90, "Apple M5 Max": 90, "Apple M5 Ultra": 90,
        "Apple M6": 90,
        "Apple A18 Pro": 90,
    ]

    /// Every chip with an entry of its own, sorted.
    public static var knownChips: [String] { entries.keys.sorted() }

    /// The temperature a curve must reach 100% by for this chip. Exact match on the trimmed name; a miss, or a value
    /// that is somehow above the default, is the default.
    public static func fullSpeedByC(chip: String) -> Double {
        let name = chip.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = entries[name], value.isFinite, value > 0 else { return defaultFullSpeedByC }
        return min(value, defaultFullSpeedByC)
    }
}
