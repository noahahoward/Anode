import Foundation

/// Which temperature a fan curve follows. All three come from die sensors Anode already knows.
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

public struct FanCurvePoint: Codable, Equatable {
    public var temperatureC: Double
    /// Fan speed on a scale with one jump in it: 0 is OFF (the fans are stopped), 1 is the fan's reported minimum, and
    /// 100 is its maximum. A fan cannot run slower than its minimum, so nothing sits between off and 1: a point under 1
    /// is made 0 or 1 (`FanCurve.snapped`), and between two points the line is off at exactly 0 and at least the
    /// minimum anywhere above it. Off is only allowed cooler than `FanCurve.onByC`.
    public var percent: Double

    public init(temperatureC: Double, percent: Double) {
        self.temperatureC = temperatureC
        self.percent = percent
    }
}

/// A temperature-to-fan-speed line the person draws, as points joined by straight lines.
///
/// Cooling comes first here, so the rules push one way: the line never falls as it gets hotter, and its last point is
/// 100% at or below the chip's limit (`ChipThermalLimits`). Below the first point the fan runs at the first point's
/// speed; above the last it runs flat out. Every editing function returns a curve that is already `conformed`, so the
/// editor cannot make an unsafe one.
///
/// The speed scale is 0 = off, 1 = the fan's reported minimum, 100 = its maximum (see `FanCurvePoint.percent`): a fan
/// cannot be told to run slower than its minimum, so going from 0 to anything above it is a jump, not a slope.
public struct FanCurve: Codable, Equatable {

    public var points: [FanCurvePoint]

    public init(points: [FanCurvePoint]) { self.points = points }

    public static let minPoints = 2
    public static let maxPoints = 8
    /// The temperatures the editor draws and a point may sit at.
    public static let temperatureRange: ClosedRange<Double> = 30...100
    /// The closest two points may be, so a drag cannot stack them.
    public static let minGapC: Double = 1
    /// From this temperature up the fans are never off: at least their minimum. Owner's rule.
    public static let onByC: Double = 65
    /// The hottest a point at 0% (off) may sit.
    public static var lastOffC: Double { onByC - minGapC }

    /// A starting point for new setups, to tune on the owner's Mac: stopped up to 50 °C, then the fans' minimum and on
    /// up to 35% at 65, 70% at 78 and 100% at 88.
    public static let standard = FanCurve(points: [
        FanCurvePoint(temperatureC: 50, percent: 0),
        FanCurvePoint(temperatureC: 65, percent: 35),
        FanCurvePoint(temperatureC: 78, percent: 70),
        FanCurvePoint(temperatureC: 88, percent: 100),
    ])

    // MARK: Reading the line

    /// The speed, 0…100, at this temperature. A temperature that is not a number reads as 100: when unsure, cool.
    /// 0 means stopped, and anything above 0 is at least the fans' minimum: see `rpm(forPercent:limits:)`.
    public func percent(at temperatureC: Double) -> Double {
        guard temperatureC.isFinite, let first = points.first, let last = points.last else { return 100 }
        if temperatureC <= first.temperatureC { return Self.clampPercent(first.percent) }
        if temperatureC >= last.temperatureC { return 100 }
        for i in 1..<points.count {
            let a = points[i - 1], b = points[i]
            guard temperatureC <= b.temperatureC else { continue }
            let span = b.temperatureC - a.temperatureC
            guard span > 0 else { return Self.clampPercent(b.percent) }
            let f = (temperatureC - a.temperatureC) / span
            return Self.clampPercent(a.percent + f * (b.percent - a.percent))
        }
        return 100
    }

    /// The temperature at which the line reaches this speed, or nil when it never does.
    public func temperature(forPercent p: Double) -> Double? {
        guard p.isFinite, let first = points.first else { return nil }
        if p <= first.percent { return first.temperatureC }
        for i in 1..<points.count {
            let a = points[i - 1], b = points[i]
            guard p <= b.percent else { continue }
            let rise = b.percent - a.percent
            guard rise > 0 else { return b.temperatureC }
            return a.temperatureC + (p - a.percent) / rise * (b.temperatureC - a.temperatureC)
        }
        return nil
    }

    private static func clampPercent(_ p: Double) -> Double { min(max(p, 0), 100) }

    /// A speed made to fit the scale: nothing between off and the minimum, so under 0.5 is off and under 1 is the minimum.
    public static func snapped(_ p: Double) -> Double {
        let c = clampPercent(p)
        return c < 0.5 ? 0 : (c < 1 ? 1 : c)
    }

    /// What to ask a fan for at this speed: 0 rpm when it is OFF (0%), else its rpm. Anything above 0 is at least the
    /// fan's minimum, and 100 is its maximum. A speed that is not a number is the maximum: when unsure, cool.
    public static func rpm(forPercent p: Double, limits: FanPolicy.Limits) -> Double {
        guard p.isFinite else { return limits.maxRPM }
        guard p > 0 else { return 0 }
        let f = (min(max(p, 1), 100) - 1) / 99
        return limits.minRPM + f * (limits.maxRPM - limits.minRPM)
    }

    // MARK: Rules

    public enum Problem: Equatable {
        case tooFewPoints, tooManyPoints
        case notFinite
        case temperatureOutOfRange
        case percentOutOfRange
        case notSorted
        case notMonotonic
        case lastPointNotFull
        case lastPointTooHot
    }

    /// What is wrong with this curve for a chip whose limit is `limitC`; empty when it is fine to run.
    public func problems(limitC: Double) -> [Problem] {
        var out: [Problem] = []
        if points.count < Self.minPoints { out.append(.tooFewPoints) }
        if points.count > Self.maxPoints { out.append(.tooManyPoints) }
        if points.contains(where: { !$0.temperatureC.isFinite || !$0.percent.isFinite }) {
            out.append(.notFinite)
            return out
        }
        if points.contains(where: { !Self.temperatureRange.contains($0.temperatureC) }) {
            out.append(.temperatureOutOfRange)
        }
        if points.contains(where: { $0.percent < 0 || $0.percent > 100 }) { out.append(.percentOutOfRange) }
        for i in 1..<max(points.count, 1) {
            if points[i].temperatureC <= points[i - 1].temperatureC { out.append(.notSorted); break }
        }
        for i in 1..<max(points.count, 1) {
            if points[i].percent < points[i - 1].percent { out.append(.notMonotonic); break }
        }
        if let last = points.last {
            if last.percent < 100 { out.append(.lastPointNotFull) }
            if last.temperatureC > limitC { out.append(.lastPointTooHot) }
        }
        return out
    }

    /// This curve made safe to run: points that are not numbers dropped, temperatures and percents clamped, sorted,
    /// never falling as it gets hotter, at most 8 points, and the last point 100% at or below `limitC`. A curve left
    /// with fewer than 2 points becomes the standard one.
    public func conformed(limitC: Double) -> FanCurve {
        let limit = limitC.isFinite
            ? min(max(limitC, Self.temperatureRange.lowerBound + 10), Self.temperatureRange.upperBound)
            : ChipThermalLimits.defaultFullSpeedByC

        var pts = points
            .filter { $0.temperatureC.isFinite && $0.percent.isFinite }
            .map { p -> FanCurvePoint in
                let percent = Self.snapped(p.percent)
                var t = min(max(p.temperatureC, Self.temperatureRange.lowerBound), Self.temperatureRange.upperBound)
                // Off only below `onByC`: an off point further up is brought back to just under it.
                if percent == 0 { t = min(t, Self.lastOffC) }
                return FanCurvePoint(temperatureC: t, percent: percent)
            }
            .sorted { $0.temperatureC < $1.temperatureC }

        // Two points at one temperature: keep the faster.
        var unique: [FanCurvePoint] = []
        for p in pts {
            if let last = unique.last, last.temperatureC == p.temperatureC {
                unique[unique.count - 1].percent = max(last.percent, p.percent)
            } else {
                unique.append(p)
            }
        }
        pts = unique

        if pts.count > Self.maxPoints {
            pts = Array(pts.prefix(Self.maxPoints - 1)) + [pts[pts.count - 1]]
        }

        guard pts.count >= Self.minPoints else { return Self.fallback(limit: limit) }

        // The last point is full speed, no hotter than the limit; nothing may sit at or past it.
        let lastT = min(pts[pts.count - 1].temperatureC, limit)
        pts = Array(pts.dropLast()).filter { $0.temperatureC < lastT } + [FanCurvePoint(temperatureC: lastT, percent: 100)]
        guard pts.count >= Self.minPoints else { return Self.fallback(limit: limit) }

        // Never falling as it gets hotter.
        var floor = 0.0
        for i in pts.indices {
            floor = max(floor, pts[i].percent)
            pts[i].percent = floor
        }
        return FanCurve(points: pts)
    }

    /// What a curve with nothing usable left becomes: the standard curve, or for a chip with a very low limit a plain
    /// two-point line that ends at the limit.
    private static func fallback(limit: Double) -> FanCurve {
        if limit >= 88 { return standard }
        return FanCurve(points: [FanCurvePoint(temperatureC: min(limit - 20, lastOffC), percent: 0),
                                 FanCurvePoint(temperatureC: limit, percent: 100)])
    }

    // MARK: Editing (each result is already conformed)

    /// Move a point. It cannot cross a neighbour's temperature, drop below the left neighbour's speed or rise above the
    /// right one's; the last point can only slide along 100%.
    public func moving(_ index: Int, to target: FanCurvePoint, limitC: Double) -> FanCurve {
        let base = conformed(limitC: limitC)
        guard base.points.indices.contains(index), target.temperatureC.isFinite, target.percent.isFinite else { return base }
        var pts = base.points
        let isLast = index == pts.count - 1
        let lowT = index > 0 ? pts[index - 1].temperatureC + Self.minGapC : Self.temperatureRange.lowerBound
        let highT = isLast
            ? min(limitC, Self.temperatureRange.upperBound)
            : pts[index + 1].temperatureC - Self.minGapC
        guard lowT <= highT else { return base }
        let t = min(max(target.temperatureC, lowT), highT)
        let lowP = index > 0 ? pts[index - 1].percent : 0
        let highP = isLast ? 100 : pts[index + 1].percent
        var p = isLast ? 100 : min(max(target.percent, lowP), highP)
        // Too hot to be off: a point dragged to 0% above `lastOffC` stays at the minimum.
        if Self.snapped(p) == 0, t > Self.lastOffC { p = 1 }
        pts[index] = FanCurvePoint(temperatureC: t, percent: p)
        return FanCurve(points: pts).conformed(limitC: limitC)
    }

    /// Add a point on the line between two others. Nothing changes at the maximum number of points, or when the new
    /// point would sit within `minGapC` of another or past the last one.
    public func inserting(_ point: FanCurvePoint, limitC: Double) -> FanCurve {
        let base = conformed(limitC: limitC)
        guard base.points.count < Self.maxPoints, point.temperatureC.isFinite, point.percent.isFinite else { return base }
        var pts = base.points
        let t = point.temperatureC
        guard t < pts[pts.count - 1].temperatureC - Self.minGapC,
              !pts.contains(where: { abs($0.temperatureC - t) < Self.minGapC }),
              t >= Self.temperatureRange.lowerBound else { return base }
        let at = pts.firstIndex { $0.temperatureC > t } ?? pts.count
        let lowP = at > 0 ? pts[at - 1].percent : 0
        let highP = pts[at].percent
        var p = min(max(point.percent, lowP), highP)
        if Self.snapped(p) == 0, t > Self.lastOffC { p = 1 }
        pts.insert(FanCurvePoint(temperatureC: t, percent: p), at: at)
        return FanCurve(points: pts).conformed(limitC: limitC)
    }

    /// Remove a point. The last point cannot go (it is the full-speed anchor) and there are never fewer than 2.
    public func removing(_ index: Int, limitC: Double) -> FanCurve {
        let base = conformed(limitC: limitC)
        guard base.points.count > Self.minPoints,
              base.points.indices.contains(index),
              index != base.points.count - 1 else { return base }
        var pts = base.points
        pts.remove(at: index)
        return FanCurve(points: pts).conformed(limitC: limitC)
    }
}
