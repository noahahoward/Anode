import CoreGraphics

/// The real Dock's measurements (docs/dock-replica-metrics.md, macOS 27.3, bottom Dock), as functions of the tile size. Sizes the
/// measurements do not cover are interpolated; each such place says so.
public enum DockReplicaMetrics {
    /// The shelf's distance from the screen's edge.
    public static let edgeGap: CGFloat = 5
    /// The longest a bottom Dock's shelf gets: the screen's width less twice (the shelf's thickness less `sideMarginLess`); past it
    /// the tiles shrink. Two measurements on a 1800 pt screen fit it (a fixed share of the width does not): tile 89.16, thickness
    /// 109.16, shelf 1642.5 (16 apps), and tile 80.5, thickness 100.5, shelf 1660.1 (18 apps). So the margin at each end is 78.7
    /// then 70.0: always the thickness less 30.5.
    public static let sideMarginLess: CGFloat = 30.5
    public static func maxLength(alongWidth width: CGFloat, thickness: CGFloat) -> CGFloat {
        width - 2 * max(0, thickness - sideMarginLess)
    }
    /// A side Dock leaves this much at each end of its edge (below the menu bar, above the screen's bottom): measured on a left Dock
    /// of 1046 pt on a 1130 pt high usable edge. The bottom Dock's margin is a share of the width instead (above).
    public static let sideEndMargin: CGFloat = 42

    /// Measured at 16, 24 and 32 (small) and 48 to 88 (large); linear between 32 and 48 (not measured there).
    private static func blend(_ tile: CGFloat, small: CGFloat, large: CGFloat) -> CGFloat {
        if tile <= 32 { return small }
        if tile >= 48 { return large }
        return small + (large - small) * (tile - 32) / 16
    }

    /// One tile's slot along the shelf: the tile plus 2 pt (tiles up to 32) or 4 pt (48 and up).
    public static func itemLength(tile: CGFloat) -> CGFloat { tile + blend(tile, small: 2, large: 4) }

    /// The shelf's thickness across: the tile plus 14 pt (up to 32) or 20 pt (48 and up).
    public static func shelfThickness(tile: CGFloat) -> CGFloat { tile + blend(tile, small: 14, large: 20) }

    public static func separatorLength(tile: CGFloat) -> CGFloat { tile * 0.48 }

    /// Space at each end of the shelf: about 8 pt, about 5 pt for small tiles (measured 3 to 6 there).
    public static func endPadding(tile: CGFloat) -> CGFloat { blend(tile, small: 5, large: 8) }

    /// How far the shelf's corner curve reaches along the edge: 0.31 of the thickness, at most 28 pt (measured).
    public static func cornerReach(thickness: CGFloat) -> CGFloat { min(0.31 * thickness, 28) }

    /// The running dot: 4 pt across (3 for small tiles, not measured), its bottom 4 pt from the shelf's bottom edge.
    public static func dotDiameter(tile: CGFloat) -> CGFloat { tile <= 32 ? 3 : 4 }
    public static let dotInset: CGFloat = 4

    /// The tile size whose shelf is `thickness` thick (dragging the divider makes the shelf follow the pointer), within what the
    /// Dock accepts. The inverse of `shelfThickness`.
    public static func tile(forThickness thickness: CGFloat) -> CGFloat {
        var best: CGFloat = 16, bestError = CGFloat.infinity
        var t: CGFloat = 16
        while t <= 128 {
            let error = abs(shelfThickness(tile: t) - thickness)
            if error < bestError { best = t; bestError = error }
            t += 1
        }
        return best
    }

    /// The divider's size slider (0 at tile 16, 1 at tile 128), as the real Dock keeps it.
    /// A hair over the exact value: the Dock rounds down, so 88 must not become 87.
    public static func sizeFraction(tile: CGFloat) -> Double { min(1, Double((min(128, max(16, tile)) - 16) / 112) + 1e-6) }
}

/// A drag on the divider, relative to where it began: the shelf grows or shrinks by how far the pointer has moved away from or
/// toward the screen's edge, never jumping to the pointer's own height. A click that does not move changes nothing.
public struct DockDividerDrag {
    public static let slop: CGFloat = 3
    private let startDistance: CGFloat
    private let startThickness: CGFloat
    private var moved = false

    /// - Parameters: `distance`, the pointer's distance from the screen's Dock edge when the press began; `tile`, the tile size then.
    public init(distance: CGFloat, tile: CGFloat) {
        startDistance = distance
        startThickness = DockReplicaMetrics.shelfThickness(tile: tile)
    }

    /// The tile size for the pointer now, or nil while it has not moved past the slop (a click).
    public mutating func tile(atDistance distance: CGFloat) -> Int? {
        if abs(distance - startDistance) > Self.slop { moved = true }
        guard moved else { return nil }
        return Int(DockReplicaMetrics.tile(forThickness: startThickness + distance - startDistance))
    }
}
