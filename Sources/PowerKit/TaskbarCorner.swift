import CoreGraphics

/// The shape of a macOS window's corner, which is not a circular arc: it leaves the straight edge gradually, bends, and
/// straightens again (a continuous curve). A circle of the same size overlaps the real corner and shows a gap beside it, so the
/// bar's bottom corners and the pieces that fill the wedge beside the window above use this shape instead.
///
/// The shape is a superellipse, `u^n + v^n = r^n`, fitted to the corner measured on this Mac from the transparent corner of a
/// captured standard window (rows of pixels from the bottom edge, how many are cut away): the best fit is r = 31.6 pt, n = 4.4,
/// within a tenth of a point of every measured row (except the bottom row, which the capture's antialiasing blurs). Being a formula it meets the straight bottom and the straight side exactly and
/// tangentially, with no steps where the curve ends.
public enum TaskbarCorner {
    /// The radius of the circle this shape stands in for (the bar's fallback corner radius); a display that reports its own
    /// radius scales the shape by `radius / referenceRadius`.
    public static let referenceRadius: CGFloat = 21

    /// The superellipse's size and exponent (see above).
    static let reach: CGFloat = 31.6
    static let exponent: Double = 4.4

    /// How far along the straight edge the curve reaches, and how far it cuts in at the edge, in points at the reference size.
    public static var extent: CGFloat { reach }
    public static var depth: CGFloat { reach }

    private static let steps = 120

    /// How far the curve is cut in from the side at distance `y` along the edge, at the reference size.
    static func inset(atY y: CGFloat) -> CGFloat {
        let r = Double(reach)
        let remaining = max(0, r - Double(y))
        return CGFloat(r - pow(max(0, pow(r, exponent) - pow(remaining, exponent)), 1 / exponent))
    }

    /// The curve as points, from the edge a straight side meets to the far end of the curve: `x` is how far the curve is cut
    /// in from the side, `y` how far along the edge from the corner. Scaled; the first point is on the edge, the last on the
    /// side.
    public static func points(scale: CGFloat = 1) -> [CGPoint] {
        (0...steps).map { i in
            let y = reach * CGFloat(i) / CGFloat(steps)
            return CGPoint(x: (i == steps ? 0 : inset(atY: y)) * scale, y: y * scale)
        }
    }
}
