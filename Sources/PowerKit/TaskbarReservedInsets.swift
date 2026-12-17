import CoreGraphics

/// A strip along each edge of a screen, in points. Used for the room something of Anode's own covers.
public struct ScreenInsets: Equatable {
    public var top: CGFloat, left: CGFloat, bottom: CGFloat, right: CGFloat
    public static let zero = ScreenInsets(top: 0, left: 0, bottom: 0, right: 0)

    public init(top: CGFloat = 0, left: CGFloat = 0, bottom: CGFloat = 0, right: CGFloat = 0) {
        self.top = top; self.left = left; self.bottom = bottom; self.right = right
    }

    public var isZero: Bool { self == .zero }
}

/// The room the Taskbar's look takes from windows, which Anode's own window placement and the window keeper leave free.
public enum TaskbarReservedInsets {
    /// The Bar covers its full height along the bottom edge.
    public static func bar(height: CGFloat) -> ScreenInsets { ScreenInsets(bottom: height) }

    /// The Dock look: nothing while the person's Dock auto-hides (it floats over windows), else its shelf, the gap it keeps from the
    /// screen's edge and one more point (the real Dock's own margin, measured), on the edge it sits on.
    public static func dock(prefs: DockPreferences, shelfThickness: CGFloat) -> ScreenInsets {
        guard !prefs.autohide else { return .zero }
        let reserved = shelfThickness + DockReplicaMetrics.edgeGap + 1
        switch prefs.orientation {
        case .bottom: return ScreenInsets(bottom: reserved)
        case .left: return ScreenInsets(left: reserved)
        case .right: return ScreenInsets(right: reserved)
        }
    }
}
