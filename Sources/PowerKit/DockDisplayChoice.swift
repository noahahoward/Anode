import CoreGraphics

/// Which display the Dock replica's shelf lives on. The real Dock stays on its display until the pointer rests against the
/// shelf's edge of another display (with each display having its own Spaces), then moves there; when its display goes away it
/// returns to the main display.
public enum DockDisplayChoice {
    /// - Parameters:
    ///   - frames: every display's frame, the main display first.
    ///   - current: the index in `frames` the shelf is on now, or nil when that display is gone.
    ///   - restingAt: the index of the display whose Dock edge the pointer has rested on long enough, if any.
    ///   - separateSpaces: `NSScreen.screensHaveSeparateSpaces`; off, the Dock never leaves the main display.
    public static func target(frames: [CGRect], current: Int?, restingAt: Int?, separateSpaces: Bool) -> Int? {
        guard !frames.isEmpty else { return nil }
        guard separateSpaces else { return 0 }
        if let restingAt, frames.indices.contains(restingAt) { return restingAt }
        if let current, frames.indices.contains(current) { return current }
        return 0
    }

    /// The display whose Dock edge `point` is on, if any (`edge` is the same distance the reveal uses for "at the edge").
    public static func edgeDisplay(at point: CGPoint, frames: [CGRect], orientation: DockOrientation, edge: CGFloat = 1.5) -> Int? {
        frames.firstIndex { f in
            switch orientation {
            // Each test is a band along the Dock's edge of this display, bounded on both sides: with only the inner bound a
            // point on the far edge of a display further along (x 3719.5 for a right Dock) also counted as on the first
            // display's edge, which firstIndex then picked.
            case .bottom: return point.y >= f.minY && point.y <= f.minY + edge && point.x >= f.minX && point.x <= f.maxX
            case .left: return point.x >= f.minX && point.x <= f.minX + edge && point.y >= f.minY && point.y <= f.maxY
            case .right: return point.x >= f.maxX - edge && point.x <= f.maxX && point.y >= f.minY && point.y <= f.maxY
            }
        }
    }
}
