import CoreGraphics

/// Keeps a window out from under the taskbar. With the real Dock hidden nothing reserves the bar's strip, so a window a
/// window manager maximised, a zoom button filled the screen with, or an app placed low reaches under the bar. Pure, so the
/// rule is tested without a window. All rectangles are in the window server's coordinates (origin top-left, y down).
public enum TaskbarWindowFit {
    /// A window left shorter than this by the bar is put somewhere on purpose (parked low on the screen) and is left alone.
    public static let minimumHeight: CGFloat = 160

    /// The frame to give `window` so it ends at the top of the bar, or nil when it needs nothing: it already ends above the
    /// bar, it is not on this screen, it starts at or below the bar's top, or it would be left too short to use.
    /// Only the height changes; the window keeps its place and width.
    public static func fitted(_ window: CGRect, screen: CGRect, barHeight: CGFloat) -> CGRect? {
        let barTop = screen.maxY - barHeight
        guard window.maxY > barTop + 0.5 else { return nil }
        guard window.midX >= screen.minX, window.midX < screen.maxX else { return nil }
        guard window.minY >= screen.minY, window.minY < barTop else { return nil }
        let height = barTop - window.minY
        guard height >= minimumHeight else { return nil }
        return CGRect(x: window.minX, y: window.minY, width: window.width, height: height)
    }
}
