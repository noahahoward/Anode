import CoreGraphics

/// Where the taskbar and its parts go. Pure, so the layout is tested without a screen.
public enum TaskbarGeometry {
    /// Everything on the bar scales with its height at these fixed ratios, so a bigger bar always means bigger icons too
    /// (the same way for every size the person picks).
    public static let iconRatio: CGFloat = 0.825
    public static let itemWidthRatio: CGFloat = 1.0875
    public static let minItemWidthRatio: CGFloat = 0.8
    public static let searchWidthRatio: CGFloat = 1.0875
    public static let symbolRatio: CGFloat = 0.575
    /// The Search and Trash symbols are drawn at this share of the other symbols' size (25% smaller).
    public static let searchTrashScale: CGFloat = 0.75
    /// The eye is drawn at this share of the other symbols' size.
    public static let eyeScale: CGFloat = 0.5

    public static func iconSize(barHeight: CGFloat) -> CGFloat { (barHeight * iconRatio).rounded() }
    public static func itemWidth(barHeight: CGFloat) -> CGFloat { (barHeight * itemWidthRatio).rounded() }
    public static func minItemWidth(barHeight: CGFloat) -> CGFloat { (barHeight * minItemWidthRatio).rounded() }
    public static func searchWidth(barHeight: CGFloat) -> CGFloat { (barHeight * searchWidthRatio).rounded() }

    /// The radius of the bar's two bottom corners when macOS does not say what the display's is: the corner of a standard
    /// macOS window, measured on this Mac from the transparent corner of a captured window (about 21 pt as a circular arc), so
    /// the bar's ends are rounded like the windows above it.
    public static let fallbackScreenCornerRadius: CGFloat = 21

    /// The corner radius to draw: the display's own when it reports one (above zero), otherwise the fallback.
    public static func cornerRadius(reported: CGFloat?) -> CGFloat {
        guard let reported, reported > 0 else { return fallbackScreenCornerRadius }
        return reported
    }

    /// How tall the bar is for a size the person picked: the size is the Dock tile size it replaces, and the Dock's own
    /// strip was 20 pt taller than its tiles (measured), which is the same ratio the bar keeps.
    public static func barHeight(size: Int) -> CGFloat { CGFloat(size + 20) }

    /// The bar for a screen, in AppKit coordinates (origin bottom-left, as `NSScreen` and `NSPanel` use): the screen's full
    /// width, at its bottom edge.
    public static func barFrame(screenFrame: CGRect, height: CGFloat) -> CGRect {
        CGRect(x: screenFrame.minX, y: screenFrame.minY, width: screenFrame.width, height: height)
    }

    /// The bar's parts, in the same coordinates as `bar`. The search button is at the left edge. The minimized windows, the
    /// eye and the Trash are packed from the right edge, in that order, left to right (the Trash last). The apps are
    /// against the search button, or centred on the bar's midpoint; either way they stay inside the room between the two,
    /// so a crowded bar clips the apps row and never overlaps another part (the view shrinks each app down to a minimum
    /// width, then the row is cut at the edge of its frame).
    /// Without `hasEye` the eye has no room at all (its frame is empty, at the same place) and the others close up.
    public static func zoneFrames(bar: CGRect, apps: Int, opposite: Int, hasTrash: Bool, alignment: TaskbarAlignment,
                                  itemWidth: CGFloat, searchWidth: CGFloat, hasEye: Bool = true)
        -> (search: CGRect, apps: CGRect, opposite: CGRect, eye: CGRect, trash: CGRect?) {
        let search = CGRect(x: bar.minX, y: bar.minY, width: searchWidth, height: bar.height)
        var right = bar.maxX
        var trash: CGRect?
        if hasTrash {
            right -= itemWidth
            trash = CGRect(x: right, y: bar.minY, width: itemWidth, height: bar.height)
        }
        let eyeWidth = hasEye ? itemWidth : 0
        right -= eyeWidth
        let eye = CGRect(x: right, y: bar.minY, width: eyeWidth, height: bar.height)
        let oppositeWidth = CGFloat(max(0, opposite)) * itemWidth
        right -= oppositeWidth
        let oppositeFrame = CGRect(x: right, y: bar.minY, width: oppositeWidth, height: bar.height)

        let low = search.maxX, high = right
        let room = max(0, high - low)
        let wanted = min(CGFloat(max(0, apps)) * itemWidth, room)
        var x = low
        if alignment == .center {
            x = bar.midX - wanted / 2
            x = min(max(x, low), high - wanted)
        }
        let appsFrame = CGRect(x: x, y: bar.minY, width: wanted, height: bar.height)
        return (search, appsFrame, oppositeFrame, eye, trash)
    }

    /// The width each app gets when `count` apps share `room`: `itemWidth` while they fit, narrower down to `minimum`
    /// when they do not.
    public static func fittedItemWidth(count: Int, room: CGFloat, itemWidth: CGFloat, minimum: CGFloat) -> CGFloat {
        guard count > 0 else { return itemWidth }
        return max(minimum, min(itemWidth, room / CGFloat(count)))
    }
}
