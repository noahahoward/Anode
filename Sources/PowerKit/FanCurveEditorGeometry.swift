import Foundation
import CoreGraphics

/// Where the curve's points sit in the editor, and which point a click means. Plain geometry, so it is tested without a
/// screen. View coordinates have y growing DOWNWARD (the editor is a flipped view): 100% is at the top of the plot.
///
/// The speed axis is 0 (off) at the bottom, 1 (the fans' reported minimum) a hair above it, and 100 (their maximum) at
/// the top: a fan cannot run slower than its minimum, so there is nothing between off and the minimum.
public struct FanCurveEditorGeometry: Equatable {

    public var size: CGSize

    public static let insetLeft: CGFloat = 36
    public static let insetRight: CGFloat = 12
    public static let insetTop: CGFloat = 10
    public static let insetBottom: CGFloat = 22
    /// How close a click has to be to a point to take hold of it.
    public static let hitRadius: CGFloat = 10
    /// How close a click has to be to the line to add a point there.
    public static let lineTolerance: CGFloat = 8

    public init(size: CGSize) { self.size = size }

    public var plot: CGRect {
        CGRect(x: Self.insetLeft, y: Self.insetTop,
               width: max(1, size.width - Self.insetLeft - Self.insetRight),
               height: max(1, size.height - Self.insetTop - Self.insetBottom))
    }

    private var low: Double { FanCurve.temperatureRange.lowerBound }
    private var span: Double { FanCurve.temperatureRange.upperBound - FanCurve.temperatureRange.lowerBound }

    public func x(forTemperature t: Double) -> CGFloat {
        plot.minX + CGFloat((min(max(t, low), low + span) - low) / span) * plot.width
    }

    public func y(forPercent p: Double) -> CGFloat {
        plot.minY + CGFloat(1 - min(max(p, 0), 100) / 100) * plot.height
    }

    public func viewPoint(for p: FanCurvePoint) -> CGPoint {
        CGPoint(x: x(forTemperature: p.temperatureC), y: y(forPercent: p.percent))
    }

    /// The point a spot in the view stands for, clamped to the plot.
    public func curvePoint(for point: CGPoint) -> FanCurvePoint {
        let fx = Double((point.x - plot.minX) / plot.width)
        let fy = Double((point.y - plot.minY) / plot.height)
        return FanCurvePoint(temperatureC: low + min(max(fx, 0), 1) * span,
                             percent: FanCurve.snapped((1 - min(max(fy, 0), 1)) * 100))
    }

    /// The nearest point within `hitRadius`, if any.
    public func hitTest(_ point: CGPoint, in curve: FanCurve) -> Int? {
        var best: (index: Int, distance: CGFloat)?
        for (i, p) in curve.points.enumerated() {
            let v = viewPoint(for: p)
            let d = hypot(v.x - point.x, v.y - point.y)
            if d <= Self.hitRadius, d < (best?.distance ?? .infinity) { best = (i, d) }
        }
        return best?.index
    }

    /// Is this spot on the line itself (and not on a point), where a click adds a point?
    public func isNearLine(_ point: CGPoint, curve: FanCurve) -> Bool {
        guard hitTest(point, in: curve) == nil else { return false }
        let t = curvePoint(for: point).temperatureC
        return abs(y(forPercent: curve.percent(at: t)) - point.y) <= Self.lineTolerance
    }
}
