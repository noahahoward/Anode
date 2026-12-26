import CoreGraphics

/// What a slot of the replica shelf holds.
public enum DockReplicaTarget: Equatable {
    case item(TaskbarItem)
    case eye
}

public struct DockReplicaSlot: Equatable {
    public var target: DockReplicaTarget
    /// The slot, the shelf's full thickness across, in AppKit coordinates (origin bottom-left).
    public var rect: CGRect
    /// The icon's square (the tile), centred in the slot. A separator has none worth drawing.
    public var iconRect: CGRect

    public init(target: DockReplicaTarget, rect: CGRect, iconRect: CGRect) {
        self.target = target
        self.rect = rect
        self.iconRect = iconRect
    }
}

public struct DockReplicaLayoutResult: Equatable {
    public var shelf: CGRect
    public var slots: [DockReplicaSlot]
    /// The tile size in use: the person's, or smaller when the row would not fit the screen.
    public var tile: CGFloat
}

/// Where the replica's shelf and slots go. Pure, so the layout is tested without a screen.
public enum DockReplicaLayout {
    /// The eye's slot, as a share of an app's.
    public static let eyeShare: CGFloat = 0.6

    /// `items` are the real Dock's list in its own order (apps, a separator, minimized windows, a separator, the Trash). The
    /// shelf sits `edgeGap` from the screen's edge, centred along it; a Dock on the left or right runs top to bottom and clears the
    /// `menuBarInset` at the top. The row shrinks the tile, as the real Dock does, when it would be longer than the share of the
    /// screen the real Dock allows.
    public static func layout(items: [TaskbarItem], hasEye: Bool, tile: CGFloat, orientation: DockOrientation,
                              screen: CGRect, menuBarInset: CGFloat = 0) -> DockReplicaLayoutResult {
        let horizontal = orientation == .bottom
        // A bottom Dock's limit follows the tile (the thicker the shelf, the wider the margin it leaves at each end).
        func available(_ e: CGFloat) -> CGFloat {
            horizontal ? DockReplicaMetrics.maxLength(alongWidth: screen.width, thickness: DockReplicaMetrics.shelfThickness(tile: e))
                       : screen.height - menuBarInset - 2 * DockReplicaMetrics.sideEndMargin
        }

        func lengths(_ e: CGFloat) -> [CGFloat] {
            var out = items.map { $0.kind == .separator ? DockReplicaMetrics.separatorLength(tile: e) : DockReplicaMetrics.itemLength(tile: e) }
            if hasEye { out.append(DockReplicaMetrics.itemLength(tile: e) * eyeShare) }
            return out
        }
        func total(_ e: CGFloat) -> CGFloat { 2 * DockReplicaMetrics.endPadding(tile: e) + lengths(e).reduce(0, +) }
        // The eye is Anode's own, not the real Dock's: it never makes the tiles shrink. Only the real Dock's row is held to the limit.
        func realTotal(_ e: CGFloat) -> CGFloat {
            total(e) - (hasEye ? DockReplicaMetrics.itemLength(tile: e) * eyeShare : 0)
        }

        var e = tile
        if realTotal(e) > available(e) {
            var lo: CGFloat = 1, hi = tile
            for _ in 0..<40 {
                let mid = (lo + hi) / 2
                if realTotal(mid) > available(mid) { hi = mid } else { lo = mid }
            }
            e = lo
        }

        let thickness = DockReplicaMetrics.shelfThickness(tile: e)
        let length = total(e)
        let gap = DockReplicaMetrics.edgeGap
        let shelf: CGRect
        switch orientation {
        case .bottom:
            shelf = CGRect(x: screen.midX - length / 2, y: screen.minY + gap, width: length, height: thickness)
        case .left, .right:
            let midY = (screen.minY + screen.maxY - menuBarInset) / 2
            let x = orientation == .left ? screen.minX + gap : screen.maxX - gap - thickness
            shelf = CGRect(x: x, y: midY - length / 2, width: thickness, height: length)
        }

        var slots: [DockReplicaSlot] = []
        var cursor = DockReplicaMetrics.endPadding(tile: e)
        let targets: [DockReplicaTarget] = items.map { .item($0) } + (hasEye ? [.eye] : [])
        for (target, len) in zip(targets, lengths(e)) {
            let rect: CGRect
            if horizontal {
                rect = CGRect(x: shelf.minX + cursor, y: shelf.minY, width: len, height: thickness)
            } else {
                rect = CGRect(x: shelf.minX, y: shelf.maxY - cursor - len, width: thickness, height: len)
            }
            let icon = CGRect(x: rect.midX - e / 2, y: rect.midY - e / 2, width: e, height: e)
            slots.append(DockReplicaSlot(target: target, rect: rect, iconRect: icon))
            cursor += len
        }
        return DockReplicaLayoutResult(shelf: shelf, slots: slots, tile: e)
    }

    /// The window's bounds for a shelf (and what rises from it): `bounds` reaching out to the screen's edge the Dock lives on.
    /// The real Dock answers a pointer anywhere between its icons and the edge, so the window covers that strip too.
    public static func panelBounds(_ bounds: CGRect, orientation: DockOrientation, screen: CGRect) -> CGRect {
        var r = bounds
        switch orientation {
        case .bottom:
            r.size.height = bounds.maxY - screen.minY
            r.origin.y = screen.minY
        case .left:
            r.size.width = bounds.maxX - screen.minX
            r.origin.x = screen.minX
        case .right:
            r.size.width = screen.maxX - bounds.minX
        }
        return r
    }

    /// `point` (in the same space as `slots`) moved onto the shelf's middle line when it is in the strip between the shelf and
    /// the screen's edge, so the slot under it along the shelf is the one it points at. Other points are left as they are.
    public static func pointOnShelf(_ point: CGPoint, slots: [DockReplicaSlot], strip: CGRect, orientation: DockOrientation) -> CGPoint {
        guard strip.contains(point), let first = slots.first else { return point }
        switch orientation {
        case .bottom: return CGPoint(x: point.x, y: first.rect.midY)
        case .left, .right: return CGPoint(x: first.rect.midX, y: point.y)
        }
    }
}
