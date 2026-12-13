import Foundation

/// Why the Curve mode cannot run at all on this Mac right now.
public enum FanCurveUnavailable: Equatable {
    /// No Anode helper is installed.
    case helperMissing
    /// The installed helper speaks less than 7, so it cannot lease a fan target or stop a fan.
    case helperTooOld
    /// The fan-control switch in the Fans tab is off.
    case fanControlOff
    /// The SMC reports no fan Anode can drive.
    case noFans
    /// A Mac with no fan at all (the MacBook Air, the MacBook Neo).
    case fanless
}

/// Why the fans are at full speed regardless of the temperature held: the safety rules that outrank the hold.
public enum FanCurveProtection: Equatable {
    /// The hottest die is at or over the ceiling (`FanCurveEngine.ceilingC`).
    case hotDie(peakC: Double)
    /// macOS reports serious or critical thermal pressure.
    case thermalPressure

    public var words: String {
        switch self {
        case .hotDie(let peakC):
            return "The hottest part of the chip is at \(Int(peakC.rounded())) °C, over the "
                 + "\(Int(FanCurveEngine.ceilingC)) °C limit. The fans are at full speed to protect it, "
                 + "whatever temperature is being held."
        case .thermalPressure:
            return "macOS says the Mac is under serious thermal pressure. The fans are at full speed to cool it, "
                 + "whatever temperature is being held."
        }
    }
}

/// What the Fans tab says about the hold, one plain sentence each.
public enum FanCurveState: Equatable {
    case off
    case starting
    case running(percent: Double)
    case waiting(FanCurveWait)
    case unavailable(FanCurveUnavailable)

    /// The sentence for the Fans tab. Holding says which temperature, and what the fans are doing.
    public func words(targetC: Double?, chipC: Double? = nil) -> String {
        switch self {
        case .off:
            return "Hold is off. macOS decides the fan speed."
        case .starting:
            return "Hold is starting."
        case .running(let percent):
            var at = targetC.map { "Holding \(Int($0.rounded())) °C" } ?? "Holding the temperature"
            if let chipC { at += " (the chip is at \(Int(chipC.rounded())) °C)" }
            if percent <= 0 { return "\(at): the chip is cool, so the fans are stopped." }
            if percent < 1.5 { return "\(at): fans at their minimum speed." }
            return "\(at): fans at \(Int(percent.rounded()))% of their range."
        case .waiting(.noSensor):
            return "Hold is waiting for a temperature reading. macOS is in charge of the fans until it comes back."
        case .waiting(.settling):
            return "The temperature reading is back. The hold takes over in a few seconds; macOS is in charge until then."
        case .waiting(.helperUnreachable):
            return "The Anode helper is not answering. macOS is in charge of the fans, and the hold tries again shortly."
        case .unavailable(.helperMissing):
            return "Holding a temperature needs the Anode helper. Install it with the button above."
        case .unavailable(.helperTooOld):
            return "The Anode helper is older than this version of Anode. Update it (one password) to hold a temperature."
        case .unavailable(.fanControlOff):
            return "Turn on fan control to hold a temperature."
        case .unavailable(.noFans):
            return "This Mac reports no fans, so the hold has nothing to drive."
        case .unavailable(.fanless):
            return "This Mac has no fan, so there is no hold."
        }
    }

    /// Is the hold holding the fans right now?
    public var isHolding: Bool {
        if case .running = self { return true }
        return false
    }
}
