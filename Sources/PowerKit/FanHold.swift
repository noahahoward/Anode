import Foundation

/// Which temperature the hold follows. All three come from die sensors Anode already knows.
public enum FanCurveSensor: String, Codable, CaseIterable {
    /// The hottest CPU or GPU die: the hot spot, which an average hides. The default.
    case hottestDie
    case cpuAverage
    case gpuAverage

    public var title: String {
        switch self {
        case .hottestDie: return "Hottest chip die"
        case .cpuAverage: return "CPU average"
        case .gpuAverage: return "GPU average"
        }
    }
}

/// How hard the fans fight to keep the chip at the target. Nothing else changes: the same temperature is held, the
/// fans just climb faster the harder it is. All three settle without hunting; `hard` is the one closest to the edge of
/// that, which is why it stops where it does.
public enum FanHoldAggressiveness: String, Codable, CaseIterable {
    case gentle
    case mid
    case hard

    public var title: String {
        switch self {
        case .gentle: return "Gentle"
        case .mid: return "Mid"
        case .hard: return "Hard"
        }
    }

    /// Points of the fan range per second, for each degree the chip is over the target (past the dead band), while it
    /// is over it. The speed climbs over time until the chip is back at the target; there is no jump. At most 20 points
    /// a second whatever the heat.
    public var riseGain: Double {
        switch self {
        case .gentle: return 0.12
        case .mid: return 0.35
        case .hard: return 1.0
        }
    }

    /// The same, for each degree the chip is under the target while it is under it. Slower than the rise and never more
    /// than `FanCurveEngine.holdFallPercentPerSecond`, so full speed takes about 30 seconds to come down, the way
    /// macOS lets the fans go. While the chip is over the target the speed does not fall at all.
    public var fallGain: Double {
        switch self {
        case .gentle: return 0.15
        case .mid: return 0.25
        case .hard: return 0.5
        }
    }
}

/// The temperature to hold, how hard, and the temperature at which the fans are at full speed.
public struct FanHold: Codable, Equatable {
    /// The target, in whole degrees: the fans come on at one degree over it. Under 50 would keep them running on a
    /// chip that is merely warm; over 85 leaves no room under the full-speed point.
    public static let targetRange: ClosedRange<Double> = 50...85
    /// The maximum is never closer than this to the target.
    public static let roomAboveTargetC: Double = 5
    /// The target is never closer than this to the chip's full-speed point (the same room, from the other side).
    public static let roomBelowLimitC: Double = 5
    /// The lowest a maximum can be asked to be: the lowest target and its room.
    public static let lowestMaxC: Double = targetRange.lowerBound + roomAboveTargetC

    public var targetC: Double
    public var aggressiveness: FanHoldAggressiveness
    /// The temperature at which the fans are at 100%, in whole degrees; nil is the chip's own full-speed point (90 on
    /// most chips), so a chip with a lower one keeps it without the person setting anything.
    public var maxC: Double?

    public init(targetC: Double, aggressiveness: FanHoldAggressiveness, maxC: Double? = nil) {
        self.targetC = Self.targetRange.clamp(targetC.isFinite ? targetC.rounded() : Self.standard.targetC)
        self.aggressiveness = aggressiveness
        if let maxC, maxC.isFinite {
            self.maxC = max(Self.lowestMaxC, maxC.rounded())
        } else {
            self.maxC = nil
        }
    }

    public static let standard = FanHold(targetC: 70, aggressiveness: .mid)

    /// The temperature the fans are at 100% by on a chip whose own full-speed point is `limitC`: the person's choice,
    /// never above the chip's and never closer than `roomAboveTargetC` to the target.
    public func maxC(limitC: Double) -> Double {
        let chip = max(Self.lowestMaxC, limitC)
        return min(chip, max(maxC ?? chip, targetC + Self.roomAboveTargetC))
    }

    /// Made safe for a chip whose fans must be at full speed by `limitC`: the maximum fits the chip, and the target
    /// keeps its room under the maximum.
    public func conformed(limitC: Double) -> FanHold {
        let fullC = FanHold(targetC: min(targetC, Self.targetRange.lowerBound), aggressiveness: aggressiveness, maxC: maxC)
            .maxC(limitC: limitC)
        let top = min(Self.targetRange.upperBound, max(Self.targetRange.lowerBound, fullC - Self.roomBelowLimitC))
        return FanHold(targetC: min(targetC, top), aggressiveness: aggressiveness, maxC: maxC.map { _ in fullC })
    }

    /// What to ask a fan for at this speed: 0 rpm when it is OFF (0%), else its rpm. Anything above 0 is at least the
    /// fan's minimum, and 100 is its maximum. A speed that is not a number is the maximum: when unsure, cool.
    public static func rpm(forPercent p: Double, limits: FanPolicy.Limits) -> Double {
        guard p.isFinite else { return limits.maxRPM }
        guard p > 0 else { return 0 }
        let f = (min(max(p, 1), 100) - 1) / 99
        return limits.minRPM + f * (limits.maxRPM - limits.minRPM)
    }
}

private extension ClosedRange where Bound == Double {
    func clamp(_ v: Double) -> Double { Swift.min(upperBound, Swift.max(lowerBound, v)) }
}
