import CoreGraphics

/// Which items the replica shelf shows and where its hover label goes. Pure, so it is tested without a screen.
public enum DockReplicaItems {
    /// The real Dock's list in its own order, with the apps the person hid left out (the same rule the bar uses: a hidden app
    /// keeps its tile while it is in front or while the hidden list is unlocked), and no separator left at either end or twice
    /// in a row. Items the Dock gave nothing to draw by are dropped.
    public static func ordered(items: [TaskbarItem], hiddenIDs: Set<String>, frontmostID: String?, revealed: Bool) -> [TaskbarItem] {
        var out: [TaskbarItem] = []
        for item in items {
            switch item.kind {
            case .app:
                if let id = item.bundleID, hiddenIDs.contains(id), !revealed, id != frontmostID { continue }
            case .other:
                if item.title.isEmpty && item.url == nil { continue }
            case .separator:
                if out.isEmpty || out.last?.kind == .separator { continue }
            default: break
            }
            out.append(item)
        }
        while out.last?.kind == .separator { out.removeLast() }
        return out
    }

    /// The hover label: a capsule above the tile with a small arrow pointing down at it. `tile` is the tile's rectangle in
    /// AppKit screen coordinates, `shelfTop` the shelf's top edge. The capsule is kept inside `screen`; the arrow keeps pointing at
    /// the tile's centre.
    public struct Label: Equatable {
        public var capsule: CGRect
        public var arrowTip: CGPoint
    }

    public static let labelHeight: CGFloat = 26
    /// With a second line under the name (an app running in the background after it was quit: "Running in Background", measured on
    /// the real Dock at 35 pt).
    public static let labelHeightWithSubtitle: CGFloat = 35
    /// Measured 2026-12-26: the capsule is its text's ink plus 27.5 pt (the text's layout width is about 2 pt more than its ink).
    public static let labelPadding: CGFloat = 12.75
    public static let arrowWidth: CGFloat = 21
    public static let arrowHeight: CGFloat = 7
    /// The arrow's tip sits this far above the shelf.
    public static let labelGap: CGFloat = 2

    public static func label(textWidth: CGFloat, tile: CGRect, shelfTop: CGFloat, screen: CGRect, hasSubtitle: Bool = false) -> Label {
        let width = textWidth + 2 * labelPadding
        let tipY = shelfTop + labelGap
        var x = tile.midX - width / 2
        x = min(max(x, screen.minX + 4), screen.maxX - width - 4)
        let capsule = CGRect(x: x, y: tipY + arrowHeight, width: width, height: hasSubtitle ? labelHeightWithSubtitle : labelHeight)
        return Label(capsule: capsule, arrowTip: CGPoint(x: tile.midX, y: tipY))
    }

    /// The label of a tile on a side Dock: a plain capsule (no arrow) beside the tile, vertically centred on it, `sideGap` from the
    /// shelf's inner edge. `shelf` is the shelf's rectangle in AppKit screen coordinates.
    public static let sideGap: CGFloat = 5.5

    public static func sideLabel(textWidth: CGFloat, tile: CGRect, shelf: CGRect, orientation: DockOrientation, screen: CGRect,
                                 hasSubtitle: Bool = false) -> CGRect {
        let width = textWidth + 2 * labelPadding
        let height = hasSubtitle ? labelHeightWithSubtitle : labelHeight
        let x = orientation == .left ? shelf.maxX + sideGap : shelf.minX - sideGap - width
        let y = min(max(tile.midY - height / 2, screen.minY + 4), screen.maxY - height - 4)
        return CGRect(x: x, y: y, width: width, height: height)
    }
}
