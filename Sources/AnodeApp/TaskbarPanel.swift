import AppKit
import PowerKit

/// The bar's window: borderless, never takes focus, on every Space, along the bottom of the main screen. It is hidden while a
/// full-screen window covers that screen.
final class TaskbarPanel: TaskbarDisplay {
    let view = TaskbarView(frame: .zero)
    private var panel: NSPanel?
    private var ears: [NSPanel] = []
    private let earViews = [TaskbarEarView(side: .left), TaskbarEarView(side: .right)]
    private(set) var screen: NSScreen?
    var holdsShown: () -> Bool = { false }   // the bar never hides itself
    var onDividerMenu: (NSPoint) -> Void = { _ in }   // the bar has no divider
    var openStackURL: URL?   // the bar leaves stacks to the real Dock
    var onResize: (Int, Bool) -> Void = { _, _ in }
    var onDragOut: (TaskbarItem, NSPoint) -> Void = { _, _ in }   // the bar hides an app by dragging it onto the eye
    var onPin: ([URL], TaskbarItem?) -> Void = { _, _ in }

    var isVisible: Bool { panel?.isVisible == true }
    var frame: NSRect? { panel?.frame }

    // The surface talks to the view through these.
    var onActivate: (TaskbarItem) -> Void { get { view.onActivate } set { view.onActivate = newValue } }
    var onSecondary: (TaskbarItem, NSPoint) -> Void { get { view.onSecondary } set { view.onSecondary = newValue } }
    var onSearch: () -> Void { get { view.onSearch } set { view.onSearch = newValue } }
    var onEye: (CGRect) -> Void { get { view.onEye } set { view.onEye = newValue } }
    var onHover: (TaskbarItem?, CGRect) -> Void { get { view.onHover } set { view.onHover = newValue } }
    var onDrop: ([URL], TaskbarItem?) -> Bool { get { view.onDrop } set { view.onDrop = newValue } }
    var onReorder: (TaskbarItem, TaskbarItem?) -> Void { get { view.onReorder } set { view.onReorder = newValue } }
    var onHideDrop: (TaskbarItem) -> Void { get { view.onHideDrop } set { view.onHideDrop = newValue } }
    var iconProvider: (TaskbarItem) -> NSImage? { get { view.iconProvider } set { view.iconProvider = newValue } }
    var hiddenIconPaths: Set<String> { get { view.hiddenIconPaths } set { view.hiddenIconPaths = newValue } }
    var isUnlocked: Bool { get { view.isUnlocked } set { view.isUnlocked = newValue } }
    var trashIsFull: Bool { get { view.trashIsFull } set { view.trashIsFull = newValue } }
    func iconFrameOnScreen(of item: TaskbarItem) -> NSRect? { view.iconFrameOnScreen(of: item) }
    func iconImage(of item: TaskbarItem) -> NSImage? { view.iconImage(of: item) }

    /// Opened from the bar's top edge, under the pointer's column, wholly above the bar and full length (a menu opened at the
    /// pointer covered half the bar, and one opened at the edge with no room below is cut short and scrolls).
    func popUp(_ menu: NSMenu, at screenPoint: NSPoint) {
        guard let window = view.window, let screen = window.screen ?? NSScreen.main else { return }
        let anchor = DockMenuPlacement.topLeft(size: menu.size, pointer: screenPoint, shelf: window.frame, edge: .bottom,
                                               screen: screen.frame, topLimit: screen.visibleFrame.maxY)
        let inWindow = window.convertFromScreen(NSRect(origin: anchor, size: .zero)).origin
        menu.popUp(positioning: nil, at: view.convert(inWindow, from: nil), in: view)
    }

    /// Put the bar along the bottom of the main screen, or take it away while a full-screen window covers that screen. Safe
    /// to call as often as something changes; it only moves a window that has to move.
    func refresh(height: CGFloat, hidden: Bool) {
        if hidden { return hide() }
        guard let candidate = NSScreen.screens.first else { return hide() }
        let primaryHeight = candidate.frame.height
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        if ScreenState.showsFullScreenWindow(candidate, primaryHeight: primaryHeight, windowInfo: info) { return hide() }
        place(TaskbarGeometry.barFrame(screenFrame: candidate.frame, height: height), on: candidate)
    }

    func hide() {
        panel?.orderOut(nil)
        ears.forEach { $0.orderOut(nil) }
        screen = nil
    }

    func close() {
        ears.forEach { $0.orderOut(nil); $0.contentView = nil }
        ears = []
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
        screen = nil
    }

    func update(zones: TaskbarZones, alignment: TaskbarAlignment, ordered: [TaskbarItem]) {
        if TaskbarIconCache.shared.refreshIfStyleChanged() { view.needsDisplay = true }
        view.zones = zones
        view.alignment = alignment
    }

    private func place(_ bar: CGRect, on target: NSScreen) {
        let panel = panel ?? makePanel()
        self.panel = panel
        screen = target
        // A private property: asked only of a screen that has it, since a key that is not there raises.
        let reported = target.responds(to: Selector(("_cornerRadius"))) ? (target.value(forKey: "_cornerRadius") as? NSNumber) : nil
        view.cornerRadius = TaskbarGeometry.cornerRadius(reported: reported.map { CGFloat(truncating: $0) })
        if panel.frame != bar { panel.setFrame(bar, display: true) }
        if !panel.isVisible { panel.orderFrontRegardless() }
        placeEars(bar: bar, radius: view.cornerRadius)
    }

    /// The window above the bar has rounded bottom corners, which leave a wedge of what is behind at each screen edge. Two small
    /// panels fill those wedges with the bar's colour, so the bar and the window above read as one shape. They take no clicks.
    private func placeEars(bar: CGRect, radius: CGFloat) {
        if ears.isEmpty {
            ears = earViews.map { ear in
                let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
                p.level = TaskbarWindowLevel.bar
                p.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
                p.isOpaque = false
                p.backgroundColor = .clear
                p.hasShadow = false
                p.hidesOnDeactivate = false
                p.canHide = false
                p.ignoresMouseEvents = true
                p.isReleasedWhenClosed = false
                p.contentView = ear
                return p
            }
        }
        for (panel, ear) in zip(ears, earViews) {
            ear.radius = radius
            let size = ear.size
            let x = ear.side == .left ? bar.minX : bar.maxX - size.width
            let frame = CGRect(x: x, y: bar.maxY, width: size.width, height: size.height)
            if panel.frame != frame { panel.setFrame(frame, display: true) }
            if !panel.isVisible { panel.orderFrontRegardless() }
        }
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        // One step above app windows and below everything that floats (level 3 and up: another app's pop-ups and overlays,
        // the screenshot thumbnail, menus), so those show over the bar and not behind it.
        panel.level = TaskbarWindowLevel.bar
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        // Black behind the view, so the two bottom corners it leaves out look like the display's own rounded corners.
        panel.isOpaque = true
        panel.backgroundColor = .black
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.canHide = false   // showing it must not un-hide Anode (see `ClipboardPanel`)
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false
        panel.contentView = view
        return panel
    }
}

/// One of the two wedges beside the bar's top corners: what the window above's rounded corner leaves at the screen's edge,
/// filled with the bar's colour. The window's corner is the shape `TaskbarCorner` measured, seen from the other side.
final class TaskbarEarView: NSView {
    enum Side { case left, right }
    let side: Side
    var radius: CGFloat = TaskbarGeometry.fallbackScreenCornerRadius { didSet { if radius != oldValue { needsDisplay = true } } }

    init(side: Side) {
        self.side = side
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { fatalError() }

    private var scale: CGFloat { radius / TaskbarCorner.referenceRadius }
    /// The room the wedge needs: as deep as the corner cuts, as tall as the curve reaches.
    var size: CGSize { CGSize(width: ceil(TaskbarCorner.depth * scale) + 1, height: ceil(TaskbarCorner.extent * scale)) }

    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        let w = bounds.width
        // y up from the bar's top edge; the window's corner is cut `p.x` in from its side at height `p.y`.
        let path = NSBezierPath()
        for (i, p) in TaskbarCorner.points(scale: scale).enumerated() {
            let point = NSPoint(x: side == .left ? p.x : w - p.x, y: p.y)
            if i == 0 { path.move(to: NSPoint(x: side == .left ? 0 : w, y: 0)) }
            path.line(to: point)
        }
        path.line(to: NSPoint(x: side == .left ? 0 : w, y: size.height))
        path.close()
        NSColor.windowBackgroundColor.setFill()
        path.fill()
        // The bar's rim goes on up the screen's edge, the same hairline as the bar's (the clip leaves the inner half of the
        // stroke). The curve itself is not stroked: the window above draws its own rim there, and a second line a pixel off it
        // looks like a doubled edge.
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        let rim = NSBezierPath()
        rim.move(to: NSPoint(x: side == .left ? 0 : w, y: 0))
        rim.line(to: NSPoint(x: side == .left ? 0 : w, y: size.height))
        rim.lineWidth = 2
        NSColor.white.withAlphaComponent(0.10).setStroke()
        rim.stroke()
        NSGraphicsContext.restoreGraphicsState()
    }
}

/// The window level of the bar and the Dock replica: just above ordinary windows (0), below every floating window (3 and
/// up). The real Dock is at 20, which puts other apps' pop-ups behind it; here they stay in front.
enum TaskbarWindowLevel {
    static let bar = NSWindow.Level(rawValue: 1)
}
