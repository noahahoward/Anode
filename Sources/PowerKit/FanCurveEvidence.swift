import Foundation

extension FanThermalPressure {
    /// The words macOS uses for the state, for the evidence log.
    public var label: String {
        switch self {
        case .nominal: return "nominal"
        case .fair: return "fair"
        case .serious: return "serious"
        case .critical: return "critical"
        }
    }
}

/// One line of evidence for setting per-chip limits from measurements: the hottest die when macOS's thermal state left
/// normal. Written only while the fan curve is on, and only when the state changes.
public enum FanCurveEvidence {

    /// The file, in Anode's Application Support folder.
    public static let fileName = "fan-curve-thermal.log"

    public static func line(chip: String, peakDieC: Double?, pressure: FanThermalPressure, at date: Date) -> String {
        let stamp = ISO8601DateFormatter().string(from: date)
        let peak = peakDieC.map { String(format: "%.1fC", $0) } ?? "unknown"
        let name = chip.isEmpty ? "unknown chip" : chip
        return "\(stamp) chip=\(name) peakDie=\(peak) thermalState=\(pressure.label)"
    }
}
