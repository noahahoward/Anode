import AppKit
import PowerKit

/// The count pill on an app's icon, drawn the same way for a tile at rest and for the same icon while it bounces (the badge
/// is part of the Dock's icon, so it goes up and down with it).
///
/// Measured on the real Dock (a probe app with a badge of "3", the Dock's window captured and its pixels counted): the circle is
/// 29 pt across for an icon whose visible art is 58 pt, so half the art, 0.4 of the icon frame (the art is about 0.8 of the frame
/// the system's icon images are drawn in); its centre is 0.25 of its own width in from the art's right edge and 0.2 down from its
/// top; the colour is a flat (236, 54, 44); the digit is 10 pt tall, about 0.49 of the circle in font size. Against the icon frame the centre is 0.183 in and 0.162 down.
enum DockBadgeArt {
    /// `icon` is the icon's frame (the rectangle the app's icon image is drawn in).
    static func height(icon: CGFloat) -> CGFloat { max(14, (icon * 0.4).rounded()) }

    /// How far the pill reaches past the icon frame's top-right corner (a hair, from rounding), so a panel that carries the icon
    /// can leave room for it.
    static func overhang(icon: CGFloat) -> CGFloat { (icon * 0.04).rounded(.up) + 1 }

    static let red = NSColor(srgbRed: 236 / 255, green: 54 / 255, blue: 44 / 255, alpha: 1)

    /// The count: a red pill on the icon's top-right corner, as the Dock draws it. `icon` is the icon frame.
    static func draw(_ text: String, near icon: CGRect) {
        let h = height(icon: icon.width)
        let font = NSFont.systemFont(ofSize: (h * 0.49).rounded(), weight: .medium)
        let s = NSAttributedString(string: TaskbarBadge.text(text), attributes: [.font: font, .foregroundColor: NSColor.white])
        let w = max(h, s.size().width + h * 0.5)
        // The circle's centre; a wider count grows to the left, its right edge where the circle's would be.
        let centreX = icon.maxX - icon.width * 0.183, centreY = icon.maxY - icon.width * 0.162
        let rect = CGRect(x: centreX + h / 2 - w, y: centreY - h / 2, width: w, height: h)
        red.setFill()
        NSBezierPath(roundedRect: rect, xRadius: h / 2, yRadius: h / 2).fill()
        s.draw(at: NSPoint(x: rect.midX - s.size().width / 2, y: rect.midY - s.size().height / 2))
    }
}
