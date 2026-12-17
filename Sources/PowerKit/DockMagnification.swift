import CoreGraphics

/// The Dock's magnification: the tile under the pointer grows to `largesize` and its neighbours grow less the further away they are.
/// The curve was measured on the real Dock (docs/dock-replica-metrics.md, tile 64, pitch 68) and is kept in item pitches so it
/// scales with the tile (not verified at other tile sizes). Pure, so it is tested without a screen.
public enum DockMagnification {
    /// (distance in item pitches, share of the extra growth that remains).
    static let falloff: [(CGFloat, CGFloat)] = [(0, 1), (1.76, 0.90), (1.99, 0.83), (3.53, 0.50), (4.78, 0.07), (5.07, 0)]

    /// The share of the peak growth at `distance` from the pointer, in pitches: 1 at the pointer, 0 beyond the curve, never rising
    /// with distance.
    public static func influence(pitches distance: CGFloat) -> CGFloat {
        let d = abs(distance)
        guard let last = falloff.last, d < last.0 else { return 0 }
        for i in 1..<falloff.count where d <= falloff[i].0 {
            let (d0, v0) = falloff[i - 1], (d1, v1) = falloff[i]
            return v0 + (v1 - v0) * (d - d0) / (d1 - d0)
        }
        return 0
    }

    /// The scale of a tile whose centre is `distance` points from the pointer.
    public static func scale(distance: CGFloat, tile: CGFloat, large: CGFloat) -> CGFloat {
        let peak = max(1, large / max(tile, 1))
        return 1 + (peak - 1) * influence(pitches: distance / DockReplicaMetrics.itemLength(tile: tile))
    }

    public struct Result: Equatable {
        public var layout: DockReplicaLayoutResult
        /// Everything the magnified shelf covers: the shelf and the icons that rise from it.
        public var bounds: CGRect
    }

    /// `base` laid out with the pointer at `pointerAlong` (its position along the shelf's axis: x for a bottom Dock, y for a side
    /// Dock). Tiles of apps, folders, windows and the Trash grow; separators and the eye do not. The row spreads, keeping the
    /// part of it under the pointer where it was, and stays on the screen. `amount` (0...1) blends from off to fully on.
    public static func apply(to base: DockReplicaLayoutResult, orientation: DockOrientation, pointerAlong: CGFloat,
                             large: CGFloat, amount: CGFloat = 1, screen: CGRect, menuBarInset: CGFloat = 0) -> Result {
        let horizontal = orientation == .bottom
        let tile = base.tile
        let shelf = base.shelf
        func along(_ r: CGRect) -> (start: CGFloat, length: CGFloat) { horizontal ? (r.minX, r.width) : (r.minY, r.height) }

        // Distances come from the unmagnified centres; a side Dock runs top to bottom, so its "start" is the top.
        let shelfStart = horizontal ? shelf.minX : shelf.maxY
        let shelfLength = horizontal ? shelf.width : shelf.height
        func position(_ r: CGRect) -> CGFloat { horizontal ? r.midX : r.midY }

        var growth: [CGFloat] = []
        for slot in base.slots {
            var s: CGFloat = 1
            if case .item(let item) = slot.target, item.kind != .separator {
                s = 1 + (scale(distance: position(slot.rect) - pointerAlong, tile: tile, large: large) - 1) * amount
            }
            growth.append(s)
        }
        var extra = zip(base.slots, growth).reduce(CGFloat(0)) { $0 + tile * ($1.1 - 1) }
        // The row never grows past the screen: with more tiles than room, the growth is cut back evenly.
        let room = max(0, (horizontal ? screen.width : screen.height - menuBarInset) - 8 - shelfLength)
        if extra > room, extra > 0 {
            let k = room / extra
            growth = growth.map { 1 + ($0 - 1) * k }
            extra = room
        }
        let total = shelfLength + extra

        // Keep the pointer's neighbourhood where it was: the row grows toward the side the pointer is not on.
        let fraction = shelfLength > 0 ? min(1, max(0, (horizontal ? pointerAlong - shelfStart : shelfStart - pointerAlong) / shelfLength)) : 0.5
        var start = horizontal ? shelfStart - extra * fraction : shelfStart + extra * fraction
        let low = horizontal ? screen.minX + 4 : screen.minY + 4
        let high = horizontal ? screen.maxX - 4 : screen.maxY - menuBarInset - 4
        if horizontal {
            start = min(max(start, low), max(low, high - total))
        } else {
            start = max(min(start, high), min(high, low + total))
        }

        let thickness = DockReplicaMetrics.shelfThickness(tile: tile)
        let pad = (thickness - tile) / 2
        let newShelf: CGRect
        if horizontal {
            newShelf = CGRect(x: start, y: shelf.minY, width: total, height: thickness)
        } else {
            newShelf = CGRect(x: shelf.minX, y: start - total, width: thickness, height: total)
        }

        var slots: [DockReplicaSlot] = []
        var bounds = newShelf
        var cursor = DockReplicaMetrics.endPadding(tile: tile)
        for (slot, s) in zip(base.slots, growth) {
            let len = along(slot.rect).length + tile * (s - 1)
            let rect: CGRect
            let icon: CGRect
            let size = tile * s
            switch orientation {
            case .bottom:
                rect = CGRect(x: newShelf.minX + cursor, y: newShelf.minY, width: len, height: thickness)
                icon = CGRect(x: rect.midX - size / 2, y: newShelf.minY + pad, width: size, height: size)
            case .left:
                rect = CGRect(x: newShelf.minX, y: newShelf.maxY - cursor - len, width: thickness, height: len)
                icon = CGRect(x: newShelf.minX + pad, y: rect.midY - size / 2, width: size, height: size)
            case .right:
                rect = CGRect(x: newShelf.minX, y: newShelf.maxY - cursor - len, width: thickness, height: len)
                icon = CGRect(x: newShelf.maxX - pad - size, y: rect.midY - size / 2, width: size, height: size)
            }
            if case .item(let item) = slot.target, item.kind == .separator {
                slots.append(DockReplicaSlot(target: slot.target, rect: rect, iconRect: slot.iconRect.offsetBy(dx: rect.midX - slot.rect.midX, dy: rect.midY - slot.rect.midY)))
            } else if case .eye = slot.target {
                slots.append(DockReplicaSlot(target: slot.target, rect: rect, iconRect: slot.iconRect.offsetBy(dx: rect.midX - slot.rect.midX, dy: rect.midY - slot.rect.midY)))
            } else {
                slots.append(DockReplicaSlot(target: slot.target, rect: rect, iconRect: icon))
                bounds = bounds.union(icon)
            }
            cursor += len
        }
        return Result(layout: DockReplicaLayoutResult(shelf: newShelf, slots: slots, tile: tile), bounds: bounds)
    }
}
