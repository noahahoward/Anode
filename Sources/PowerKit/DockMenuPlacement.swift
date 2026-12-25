import CoreGraphics

/// Where a Dock's right-click menu opens. An `NSMenu` grows down from the point it is opened at; opened at a bottom Dock's top
/// edge there is no room below, so AppKit shrinks it to a short menu with scroll arrows. The real Dock's menus are full length,
/// so the menu is placed by its measured size: wholly above a bottom Dock, beside a side Dock, and pulled back on screen.
public enum DockMenuPlacement {
    /// The menu's top-left corner in AppKit screen coordinates (y up).
    /// - Parameters:
    ///   - size: the menu's full size.
    ///   - pointer: where the pointer is.
    ///   - shelf: the Dock's window.
    ///   - screen: the Dock's screen.
    ///   - topLimit: the lowest y the menu's top may rise past (the screen's top less the menu bar).
    public static func topLeft(size: CGSize, pointer: CGPoint, shelf: CGRect, edge: DockOrientation,
                               screen: CGRect, topLimit: CGFloat) -> CGPoint {
        let maxX = max(screen.minX, screen.maxX - size.width)
        switch edge {
        case .bottom:
            let x = min(max(pointer.x, screen.minX), maxX)
            return CGPoint(x: x, y: min(shelf.maxY + size.height, topLimit))
        case .left:
            return CGPoint(x: min(shelf.maxX, maxX), y: alongSide(pointer.y, height: size.height, screen: screen, topLimit: topLimit))
        case .right:
            return CGPoint(x: max(screen.minX, shelf.minX - size.width),
                           y: alongSide(pointer.y, height: size.height, screen: screen, topLimit: topLimit))
        }
    }

    /// Opened level with the pointer, then slid up if its bottom would pass the screen's edge, and down if its top would pass
    /// the menu bar.
    private static func alongSide(_ y: CGFloat, height: CGFloat, screen: CGRect, topLimit: CGFloat) -> CGFloat {
        min(max(y, screen.minY + height), topLimit)
    }
}
