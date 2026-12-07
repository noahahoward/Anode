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

/// What the Fans tab says about the curve, one plain sentence each.
public enum FanCurveState: Equatable {
    case off
    case starting
    case running(percent: Double)
    case waiting(FanCurveWait)
    case unavailable(FanCurveUnavailable)

    public var words: String {
        switch self {
        case .off:
            return "Curve is off. macOS decides the fan speed."
        case .starting:
            return "Curve is starting."
        case .running(let percent):
            if percent <= 0 { return "Curve is running: the curve says off at this temperature, so the fans are stopped." }
            if percent < 1.5 { return "Curve is running: fans at their minimum speed." }
            return "Curve is running: fans at \(Int(percent.rounded()))% of their range."
        case .waiting(.noSensor):
            return "Curve is waiting for a temperature reading. macOS is in charge of the fans until it comes back."
        case .waiting(.settling):
            return "The temperature reading is back. The curve takes over in a few seconds; macOS is in charge until then."
        case .waiting(.helperUnreachable):
            return "The Anode helper is not answering. macOS is in charge of the fans, and the curve tries again shortly."
        case .unavailable(.helperMissing):
            return "The curve needs the Anode helper. Install it with the button above."
        case .unavailable(.helperTooOld):
            return "The Anode helper is older than this version of Anode. Update it (one password) to use the curve."
        case .unavailable(.fanControlOff):
            return "Turn on fan control to use the curve."
        case .unavailable(.noFans):
            return "This Mac reports no fans, so the curve has nothing to drive."
        case .unavailable(.fanless):
            return "This Mac has no fan, so there is no curve."
        }
    }

    /// Is the curve holding the fans right now?
    public var isHolding: Bool {
        if case .running = self { return true }
        return false
    }
}
