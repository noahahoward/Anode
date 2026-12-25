import CoreGraphics
import Foundation

/// The shelf's tiles gliding to their new places when an app opens or quits, or the order changes, as the real Dock's do. Pure: two
/// layouts and how far along go in, the layout to draw comes out. Measured on the real Dock: after an app opens its tile is there
/// about 0.09 s later and the others take about 0.34 s to settle, moving fastest in the middle (ease in and out).
public enum DockReplicaGlide {
    public static let duration: TimeInterval = 0.34

    /// Ease in and out, the same curve as the shelf's slide.
    public static func eased(_ t: Double) -> CGFloat {
        let c = min(1, max(0, t))
        return CGFloat(c * c * (3 - 2 * c))
    }

    /// Which tile is which across two layouts: the same kind with the same app or title, counted in order for ones that repeat
    /// (the separators).
    public static func keys(_ layout: DockReplicaLayoutResult) -> [String] {
        var seen: [String: Int] = [:]
        return layout.slots.map { slot in
            let base: String
            switch slot.target {
            case .eye: base = "eye"
            case .item(let i): base = "\(i.kind)|\(i.url?.path ?? i.bundleID ?? i.title)"
            }
            let n = seen[base, default: 0]
            seen[base] = n + 1
            return "\(base)|\(n)"
        }
    }

    /// Whether going from `old` to `new` adds, takes away or reorders tiles: only then do they glide.
    public static func changesTiles(from old: DockReplicaLayoutResult, to new: DockReplicaLayoutResult) -> Bool {
        keys(old) != keys(new)
    }

    /// `progress` 0 is `old`'s places, 1 is `new`'s. A tile in both moves between its two places; one only in `new` is already in
    /// its place with its icon growing in; one only in `old` is gone at once.
    public static func between(from old: DockReplicaLayoutResult, to new: DockReplicaLayoutResult, progress: Double) -> DockReplicaLayoutResult {
        let e = eased(progress)
        var before: [String: DockReplicaSlot] = [:]
        for (key, slot) in zip(keys(old), old.slots) { before[key] = slot }
        let slots = zip(keys(new), new.slots).map { key, slot -> DockReplicaSlot in
            guard let was = before[key] else {
                let scale = 0.3 + 0.7 * e
                let icon = slot.iconRect
                let grown = CGRect(x: icon.midX - icon.width * scale / 2, y: icon.midY - icon.height * scale / 2,
                                   width: icon.width * scale, height: icon.height * scale)
                return DockReplicaSlot(target: slot.target, rect: slot.rect, iconRect: grown)
            }
            return DockReplicaSlot(target: slot.target, rect: lerp(was.rect, slot.rect, e), iconRect: lerp(was.iconRect, slot.iconRect, e))
        }
        return DockReplicaLayoutResult(shelf: lerp(old.shelf, new.shelf, e), slots: slots, tile: old.tile + (new.tile - old.tile) * e)
    }

    private static func lerp(_ a: CGRect, _ b: CGRect, _ t: CGFloat) -> CGRect {
        CGRect(x: a.minX + (b.minX - a.minX) * t, y: a.minY + (b.minY - a.minY) * t,
               width: a.width + (b.width - a.width) * t, height: a.height + (b.height - a.height) * t)
    }
}
