import AppKit
import PowerKit

/// The count pill on an app's icon, drawn the same way for a tile at rest and for the same icon while it bounces (the badge
/// is part of the Dock's icon, so it goes up and down with it).
enum DockBadgeArt {

    /// The pill's height for an icon of this size.
    static func height(tile: CGFloat) -> CGFloat { max(14, (tile * 0.34).rounded()) }

    /// How far the pill sticks out past the icon's top-right corner, so a panel that carries the icon can leave room for it.
    static func overhang(tile: CGFloat) -> CGFloat { (height(tile: tile) * 0.75).rounded(.up) }

    /// The count: a red pill on the icon's top-right corner, as the Dock draws it. `icon` is the icon's rectangle.
    static func draw(_ text: String, near icon: CGRect, tile: CGFloat) {
        let h = height(tile: tile)
        let font = NSFont.systemFont(ofSize: (h * 0.62).rounded(), weight: .semibold)
        let s = NSAttributedString(string: TaskbarBadge.text(text), attributes: [.font: font, .foregroundColor: NSColor.white])
        let w = max(h, s.size().width + h * 0.5)
        let rect = CGRect(x: icon.maxX - w * 0.75, y: icon.maxY - h * 0.75, width: w, height: h)
        NSColor.systemRed.setFill()
        NSBezierPath(roundedRect: rect, xRadius: h / 2, yRadius: h / 2).fill()
        s.draw(at: NSPoint(x: rect.midX - s.size().width / 2, y: rect.midY - s.size().height / 2))
    }
}
