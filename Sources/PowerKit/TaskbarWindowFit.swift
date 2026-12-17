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
        fitted(window, screen: screen, reserved: ScreenInsets(bottom: barHeight))
    }

    /// The same for strips along any of the edges (the bar or a Dock at the bottom, a Dock on the left or right). Each edge shortens
    /// or narrows the window on that side only, and a window that would be left too small by an edge is left alone altogether.
    public static func fitted(_ window: CGRect, screen: CGRect, reserved: ScreenInsets) -> CGRect? {
        guard !reserved.isZero else { return nil }
        guard window.midX >= screen.minX, window.midX < screen.maxX,
              window.midY >= screen.minY, window.midY < screen.maxY else { return nil }
        var frame = window
        if reserved.bottom > 0 {
            let top = screen.maxY - reserved.bottom
            if frame.maxY > top + 0.5 {
                guard frame.minY >= screen.minY, frame.minY < top, top - frame.minY >= minimumHeight else { return nil }
                frame.size.height = top - frame.minY
            }
        }
        if reserved.left > 0 {
            let edge = screen.minX + reserved.left
            if frame.minX < edge - 0.5 {
                guard frame.maxX > edge, frame.minX >= screen.minX, frame.maxX - edge >= minimumHeight else { return nil }
                frame.size.width = frame.maxX - edge
                frame.origin.x = edge
            }
        }
        if reserved.right > 0 {
            let edge = screen.maxX - reserved.right
            if frame.maxX > edge + 0.5 {
                guard frame.minX < edge, frame.maxX <= screen.maxX, edge - frame.minX >= minimumHeight else { return nil }
                frame.size.width = edge - frame.minX
            }
        }
        return frame == window ? nil : frame
    }
}
