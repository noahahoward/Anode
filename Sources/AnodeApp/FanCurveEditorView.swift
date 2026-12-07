import AppKit
import PowerKit

/// The curve, drawn as points on a temperature-to-speed graph. Drag a point; click the line to add one; double-click a
/// point to remove it. Every edit goes through `FanCurve`'s own editing functions, which return a curve that is already
/// safe, so nothing drawn here can break the rules: the last point stays at full speed at or below the chip's limit.
///
/// It draws only when asked (an edit, or a new reading from the tab), has no timer of its own, and does nothing while
/// it is not on screen.
final class FanCurveEditorView: NSView {

    /// The curve being shown. Setting it redraws, except while a point is being dragged.
    var curve: FanCurve = .standard {
        didSet { if !isDragging, oldValue != curve { needsDisplay = true } }
    }
    /// The chip's "full speed by" temperature, drawn as a dashed line the last point cannot pass.
    var limitC: Double = ChipThermalLimits.defaultFullSpeedByC { didSet { if oldValue != limitC { needsDisplay = true } } }
    /// The fans' reported range, for the labels beside the graph (the real numbers, not percentages). nil labels
    /// the speeds as percentages.
    var fanRPM: (min: Double, max: Double)? {
        didSet { if oldValue?.min != fanRPM?.min || oldValue?.max != fanRPM?.max { needsDisplay = true } }
    }
    /// Where the Mac is now: the temperature being followed and the speed asked for (nil percent: the fans are off,
    /// with macOS). A nil `live` draws no marker.
    var live: (temperatureC: Double, percent: Double?)? {
        didSet {
            // Redrawn only when the marker moved: the tab sets this on every tick.
            if oldValue?.temperatureC != live?.temperatureC || oldValue?.percent != live?.percent { needsDisplay = true }
        }
    }
    /// Called with the new curve on every edit.
    var onChange: ((FanCurve) -> Void)?

    private(set) var isDragging = false
    private var dragIndex: Int?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { false }
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 150) }

    private var geometry: FanCurveEditorGeometry { FanCurveEditorGeometry(size: bounds.size) }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard window != nil else { return }
        let g = geometry
        let plot = g.plot

        Palette.surfaceAlt.setFill()
        NSBezierPath(roundedRect: plot, xRadius: 4, yRadius: 4).fill()

        // Grid: every 10 °C from 40, and every 25% of the speed scale (0 is off, 100 is the fans' maximum).
        let grid = NSBezierPath()
        for t in stride(from: 40.0, through: 100.0, by: 10.0) {
            let x = g.x(forTemperature: t)
            grid.move(to: CGPoint(x: x, y: plot.minY)); grid.line(to: CGPoint(x: x, y: plot.maxY))
            label("\(Int(t))°", at: CGPoint(x: x, y: plot.maxY + 3), centered: true)
        }
        for p in [0.0, 25, 50, 75, 100] {
            let y = g.y(forPercent: p)
            grid.move(to: CGPoint(x: plot.minX, y: y)); grid.line(to: CGPoint(x: plot.maxX, y: y))
            label(speedLabel(p), at: CGPoint(x: plot.minX - 4, y: y - 6), right: true)
        }

        Palette.lineSoft.setStroke()
        grid.lineWidth = 0.5
        grid.stroke()

        // The chip's limit.
        let limitX = g.x(forTemperature: limitC)
        let limitLine = NSBezierPath()
        limitLine.move(to: CGPoint(x: limitX, y: plot.minY)); limitLine.line(to: CGPoint(x: limitX, y: plot.maxY))
        limitLine.setLineDash([4, 3], count: 2, phase: 0)
        limitLine.lineWidth = 1
        Palette.critical.withAlphaComponent(0.7).setStroke()
        limitLine.stroke()

        // The curve, and flat out above its last point.
        guard let first = curve.points.first, let last = curve.points.last else { return }
        let line = NSBezierPath()
        line.move(to: CGPoint(x: plot.minX, y: g.viewPoint(for: first).y))
        for p in curve.points { line.line(to: g.viewPoint(for: p)) }
        line.line(to: CGPoint(x: plot.maxX, y: g.viewPoint(for: last).y))
        Palette.accent.setStroke()
        line.lineWidth = 2
        line.lineJoinStyle = .round
        line.stroke()

        for (i, p) in curve.points.enumerated() {
            let v = g.viewPoint(for: p)
            let r: CGFloat = i == dragIndex ? 6 : 5
            let dot = NSBezierPath(ovalIn: NSRect(x: v.x - r, y: v.y - r, width: r * 2, height: r * 2))
            Palette.background.setFill(); dot.fill()
            Palette.accent.setStroke(); dot.lineWidth = 2; dot.stroke()
        }

        // Where it is now.
        if let live {
            let x = g.x(forTemperature: live.temperatureC)
            let y = g.y(forPercent: live.percent ?? 0)
            let marker = NSBezierPath(ovalIn: NSRect(x: x - 4, y: y - 4, width: 8, height: 8))
            Palette.blue.setFill()
            marker.fill()
        }
    }

    /// The speed at a point of the scale: "off" at 0, else the fans' real rpm when known, else a percentage.
    private func speedLabel(_ percent: Double) -> String {
        if percent <= 0 { return "off" }
        guard let r = fanRPM else { return "\(Int(percent))%" }
        let limits = FanPolicy.Limits(minRPM: r.min, maxRPM: r.max)
        return "\(Int((FanCurve.rpm(forPercent: percent, limits: limits) ?? 0).rounded()))"
    }

    private func label(_ text: String, at point: CGPoint, centered: Bool = false, right: Bool = false) {
        let attributes: [NSAttributedString.Key: Any] = [.font: Palette.Font.mono(9), .foregroundColor: Palette.faint]
        let s = NSAttributedString(string: text, attributes: attributes)
        let w = s.size().width
        let x = centered ? point.x - w / 2 : (right ? point.x - w : point.x)
        s.draw(at: CGPoint(x: x, y: point.y))
    }

    // MARK: Editing

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let g = geometry
        if let i = g.hitTest(p, in: curve) {
            if event.clickCount >= 2 {
                apply(curve.removing(i, limitC: limitC))
                return
            }
            dragIndex = i
            isDragging = true
            needsDisplay = true
        } else if g.isNearLine(p, curve: curve) {
            apply(curve.inserting(g.curvePoint(for: p), limitC: limitC))
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let i = dragIndex else { return }
        let p = convert(event.locationInWindow, from: nil)
        apply(curve.moving(i, to: geometry.curvePoint(for: p), limitC: limitC))
    }

    override func mouseUp(with event: NSEvent) {
        isDragging = false
        dragIndex = nil
        needsDisplay = true
    }

    private func apply(_ new: FanCurve) {
        guard new != curve else { return }
        curve = new
        needsDisplay = true
        onChange?(new)
    }

    override func viewDidChangeEffectiveAppearance() { needsDisplay = true }

    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func accessibilityLabel() -> String? { "Fan curve: temperature against fan speed" }
}
