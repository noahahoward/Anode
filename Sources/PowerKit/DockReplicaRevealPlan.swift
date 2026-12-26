import Foundation

/// When the replica shelf slides into view and away, for a person whose Dock auto-hides. Pure: the pointer and the clock go in,
/// the shelf's position (0 hidden … 1 shown) comes out. Measured on the real Dock (docs/dock-replica-metrics.md): it slides about
/// 0.23 s, easing in and out (slow, fast, slow), both ways; it starts to show a moment after the pointer reaches the screen's edge (plus the person's own
/// `autohide-delay`), and starts to hide at once when the pointer leaves.
public struct DockReplicaRevealPlan {
    public static let slideDuration: TimeInterval = 0.23
    /// The wait before it starts moving with no delay set: the real Dock starts about 0.17 s after the pointer reaches the edge
    /// (measured over six runs); the pointer event itself takes a few hundredths of that.
    public static let baseLatency: TimeInterval = 0.16

    /// Where the pointer counts as being on the Dock: the shelf (and what rises from it) joined to the screen's edge it sits near,
    /// so the few points between the edge and the shelf are part of it. Without them the pointer, moving from the edge up to a tile,
    /// is for a moment on neither and the shelf starts to leave.
    public static func dockArea(shelf: CGRect, screen: CGRect, edge: DockOrientation, slop: CGFloat = 2) -> CGRect {
        var area = shelf.insetBy(dx: -slop, dy: -slop)
        switch edge {
        case .bottom: area = area.union(CGRect(x: shelf.minX - slop, y: screen.minY, width: shelf.width + 2 * slop, height: 1))
        case .left: area = area.union(CGRect(x: screen.minX, y: shelf.minY - slop, width: 1, height: shelf.height + 2 * slop))
        case .right: area = area.union(CGRect(x: screen.maxX - 1, y: shelf.minY - slop, width: 1, height: shelf.height + 2 * slop))
        }
        return area
    }

    public private(set) var autohide: Bool
    public private(set) var delay: TimeInterval
    /// Whether it is heading for shown (true) or hidden (false).
    public private(set) var isShown: Bool
    private var from: Double
    private var start: Date
    private var edgeSince: Date?

    public init(autohide: Bool, delay: TimeInterval, now: Date) {
        self.autohide = autohide
        self.delay = max(0, delay)
        isShown = !autohide
        from = autohide ? 0 : 1
        start = now
    }

    /// The person turned auto-hide on or off, or changed its delay.
    public mutating func configure(autohide: Bool, delay: TimeInterval, now: Date) {
        self.delay = max(0, delay)
        guard autohide != self.autohide else { return }
        self.autohide = autohide
        if !autohide { move(to: true, now: now) }
    }

    /// Feed the pointer: at the screen's edge, on the shelf (where it is now), and whether something holds the shelf up (a menu,
    /// a preview, a drag).
    public mutating func update(pointerAtEdge: Bool, pointerOnShelf: Bool, held: Bool, now: Date) {
        guard autohide else { return move(to: true, now: now) }
        if isShown {
            if !(pointerAtEdge || pointerOnShelf || held) { move(to: false, now: now) }
        } else if pointerAtEdge {
            let since = edgeSince ?? now
            edgeSince = since
            if now.timeIntervalSince(since) >= delay + Self.baseLatency { move(to: true, now: now) }
        } else {
            edgeSince = nil
        }
    }

    /// When to look again with the pointer where it is, if a reveal is pending.
    public func nextCheck() -> Date? {
        guard autohide, !isShown, let edgeSince else { return nil }
        return edgeSince.addingTimeInterval(delay + Self.baseLatency)
    }

    /// How often to look again while something holds the shelf up (a preview, a menu, a drag): a hold ends without any pointer
    /// movement, and a shelf that is only re-read when the pointer moves would stay up, with the pointer at rest elsewhere, until
    /// the next movement.
    public static let heldRecheck: TimeInterval = 0.1
    /// How often to look again while the shelf is simply up: the pointer can leave without a movement event reaching the app (it
    /// was moved by another program, or a menu was being tracked), and the shelf must still go down.
    public static let shownRecheck: TimeInterval = 0.25

    /// When to look at the pointer again, whatever the pointer's events: soon while the shelf is up and held, a little less soon
    /// while it is merely up with auto-hide on; never while it is away or does not hide.
    public func recheck(held: Bool, now: Date) -> Date? {
        guard autohide, isShown else { return nil }
        return now.addingTimeInterval(held ? Self.heldRecheck : Self.shownRecheck)
    }

    public func fraction(now: Date) -> Double {
        let target: Double = isShown ? 1 : 0
        let t = min(1, max(0, now.timeIntervalSince(start) / Self.slideDuration))
        let eased = t * t * (3 - 2 * t)   // ease in and out, as the real Dock's slide is (measured: half way at half the time)
        return from + (target - from) * eased
    }

    public func isSliding(now: Date) -> Bool { now.timeIntervalSince(start) < Self.slideDuration }

    private mutating func move(to shown: Bool, now: Date) {
        guard shown != isShown else { return }
        from = fraction(now: now)
        start = now
        isShown = shown
        edgeSince = nil
    }
}
