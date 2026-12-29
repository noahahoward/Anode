import AppKit
import PowerKit

/// The Dock replica's window: a borderless panel the size of the shelf, at the bar's window level (just above app windows, below other apps' pop-ups), on every Space, along
/// the main screen's edge. It stands aside while a full-screen window covers that screen, as the real Dock does.
final class DockReplicaPanel: TaskbarDisplay {
    private let view = DockReplicaView(frame: .zero)
    /// The shelf's material: Liquid Glass where the system has it (the real Dock's own), a blurred vibrancy view before that.
    private let effect: NSView = DockReplicaPanel.makeShelfMaterial()
    private let container = NSView()
    private let edgeFill: NSView = {
        let v = NSView()
        v.wantsLayer = true
        v.layer?.backgroundColor = NSColor(white: 0, alpha: 0.004).cgColor
        return v
    }()
    private let rim = DockGlassRim()
    private var panel: NSPanel?
    private let label = DockLabelPanel()
    /// Whether the label must stay down for this tile: set by the surface (a window preview is open for its app).
    var labelHeldBack: (TaskbarItem) -> Bool = { _ in false }
    /// Take the label away now (a preview just opened under it).
    func hideLabel() { label.hide(fade: false) }
    private var ordered: [TaskbarItem] = []
    private var preferences = DockPreferences()
    /// The shelf laid out with nothing magnified, and what is on screen now (the same, or the magnified row) with everything it covers.
    private(set) var layout: DockReplicaLayoutResult?
    private var shown: DockReplicaLayoutResult?
    private var shownBounds: CGRect?
    private var magnification = 0.0
    private var magnificationTarget = 0.0
    private var magnificationTicker: FrameTicker?
    /// Tiles gliding to new places after an app opened or quit: what it moves from and to, and when it began.
    private var glide: (from: DockReplicaLayoutResult, to: DockReplicaLayoutResult, start: Date)?
    private var glideTicker: FrameTicker?
    private var glideFrames = 0
    private(set) var screen: NSScreen?
    private var wasHidden = false
    var holdsShown: () -> Bool = { false }
    var openStackURL: URL? { get { view.openStackURL } set { view.openStackURL = newValue } }
    var onDividerMenu: (NSPoint) -> Void { get { view.onDividerMenu } set { view.onDividerMenu = newValue } }
    var onResize: (Int, Bool) -> Void = { _, _ in }
    var onDragOut: (TaskbarItem, NSPoint) -> Void { get { view.onDragOut } set { view.onDragOut = newValue } }
    var onPin: ([URL], TaskbarItem?) -> Void { get { view.onPin } set { view.onPin = newValue } }
    /// While the divider is dragged the shelf follows the pointer at this tile size, before the Dock has written it.
    private var tileOverride: Int?
    private var reveal: DockReplicaReveal?
    /// How far the shelf has slid in: 1 shown, 0 gone below the screen's edge.
    private var slide: CGFloat = 1

    init() {
        container.addSubview(edgeFill)
        container.addSubview(effect)
        container.addSubview(rim)
        container.addSubview(view)
        view.onDividerBegin = { [weak self] point in self?.dividerBegan(at: point) }
        view.onDividerDrag = { [weak self] point, final in self?.dividerDragged(to: point, final: final) }
        view.onDividerReposition = { [weak self] point in self?.dividerMoved(to: point) }
        view.onDragOutside = { [weak self] item, point in
            guard let self else { return }
            guard item != nil, let screen = self.screen else { return self.label.hide() }
            // The Dock's "Remove" label rides above the tile being carried away.
            let size = self.layout?.tile ?? 64
            let tile = CGRect(x: point.x - size / 2, y: point.y - size / 2, width: size, height: size)
            self.label.show(text: "Remove", tile: tile, shelfTop: tile.maxY - 8, shelf: tile, orientation: .bottom, screen: screen.frame)
        }
        view.onPointerMoved = { [weak self] in self?.pointerMoved() }
        view.onPointerLeft = { [weak self] in self?.pointerLeft() }
        view.onLabel = { [weak self] item, rect in
            guard let self else { return }
            // A window preview is up for this tile: it names the app's windows itself, and the label would sit on top of it.
            if let item, self.labelHeldBack(item) { return self.label.hide(fade: false) }
            if let item, let shelf = self.shown?.shelf, let screen = self.screen {
                // Above the shelf, or above the tile when magnification has raised it past the shelf (the label floats as high
                // over a tile as over an unmagnified one: 12 pt).
                let top = self.preferences.orientation == .bottom ? max(shelf.maxY, rect.maxY + 10) : shelf.maxY
                self.label.show(text: item.title, subtitle: item.isBackground ? "Running in Background" : nil, tile: rect, shelfTop: top,
                                shelf: shelf, orientation: self.preferences.orientation, screen: screen.frame)
            } else {
                self.label.hide()
            }
        }
    }

    private static func makeShelfMaterial() -> NSView {
        if #available(macOS 26, *) {
            return DockGlassView()
        }
        let v = NSVisualEffectView()
        v.material = .hudWindow
        v.blendingMode = .behindWindow
        v.state = .active
        v.wantsLayer = true
        v.layer?.cornerCurve = .continuous
        v.layer?.borderWidth = 1
        v.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
        return v
    }

    private static func setCorner(_ view: NSView, radius: CGFloat) {
        if #available(macOS 26, *), let glass = view as? NSGlassEffectView { glass.cornerRadius = radius; return }
        view.layer?.cornerRadius = radius
    }

    var isVisible: Bool { panel?.isVisible == true }
    var frame: NSRect? { panel?.frame }
    var shelfFrame: NSRect? { layout?.shelf }
    var tileSize: CGFloat? { layout?.tile }
    var shelfThickness: CGFloat? { layout.map { DockReplicaMetrics.shelfThickness(tile: $0.tile) } }

    // The surface talks to the view through these.
    var onActivate: (TaskbarItem) -> Void { get { view.onActivate } set { view.onActivate = newValue } }
    var onSecondary: (TaskbarItem, NSPoint) -> Void { get { view.onSecondary } set { view.onSecondary = newValue } }
    var onSearch: () -> Void = {}   // the Dock has no search button
    var onEye: (CGRect) -> Void { get { view.onEye } set { view.onEye = newValue } }
    var onHover: (TaskbarItem?, CGRect) -> Void { get { view.onHover } set { view.onHover = newValue } }
    var onDrop: ([URL], TaskbarItem?) -> Bool { get { view.onDrop } set { view.onDrop = newValue } }
    var onReorder: (TaskbarItem, TaskbarItem?) -> Void { get { view.onReorder } set { view.onReorder = newValue } }
    var onHideDrop: (TaskbarItem) -> Void { get { view.onHideDrop } set { view.onHideDrop = newValue } }
    var iconProvider: (TaskbarItem) -> NSImage? { get { view.iconProvider } set { view.iconProvider = newValue } }
    /// A minimized window's own picture, when there is one.
    var pictureProvider: (TaskbarItem) -> CGImage? { get { view.pictureProvider } set { view.pictureProvider = newValue } }
    var hiddenIconPaths: Set<String> { get { view.hiddenIconPaths } set { view.hiddenIconPaths = newValue } }
    var isUnlocked: Bool {
        get { view.isUnlocked }
        set {
            let was = showsEye
            view.isUnlocked = newValue
            if showsEye != was { place() }
        }
    }

    /// The eye (hidden apps) is not on the shelf: an eye always in view says there is something hidden. It shows while Option is
    /// held over the shelf, and stays while the hidden apps are revealed, since it is what hides them again.
    private var optionHeld = false
    private var optionTimer: Timer?
    private var showsEye: Bool { optionHeld || view.isUnlocked }

    private var outsideTicks = 0
    private var restingPointer = NSPoint.zero

    private func watchOption() {
        guard optionTimer == nil else { return }
        outsideTicks = 0
        optionTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
            guard let self else { return }
            // Option counts only with the pointer on the shelf: held elsewhere, with the shelf showing, the eye stays away.
            let inside = self.panel?.frame.contains(NSEvent.mouseLocation) == true
            let held = inside && NSEvent.modifierFlags.contains(.option)
            if held != self.optionHeld {
                self.optionHeld = held
                self.place()
            }
            // A pointer at rest must have its own tile's name up: a move event that never arrived left another's showing.
            let pointer = NSEvent.mouseLocation
            let resting = pointer == self.restingPointer
            self.restingPointer = pointer
            if inside, self.slide >= 1, self.glide == nil, self.view.refreshHover(), resting {
                FeatureLog.append("taskbar.log", "hover: the label was for another tile than the resting pointer is on; corrected, at ("
                                  + "\(Int(pointer.x)), \(Int(pointer.y)))")
            }
            // A pointer that has been off the shelf for a second is no longer being watched; a move onto it starts this again.
            self.outsideTicks = inside ? 0 : self.outsideTicks + 1
            if self.outsideTicks > 12 { self.stopWatchingOption() }
        }
    }

    private func stopWatchingOption() {
        optionTimer?.invalidate()
        optionTimer = nil
        if optionHeld { optionHeld = false; place() }
    }
    var trashIsFull: Bool { get { view.trashIsFull } set { view.trashIsFull = newValue } }
    func iconFrameOnScreen(of item: TaskbarItem) -> NSRect? { view.iconFrameOnScreen(of: item) }
    func iconImage(of item: TaskbarItem) -> NSImage? { view.iconImage(of: item) }

    func configure(preferences: DockPreferences) {
        self.preferences = preferences
        if tileOverride == preferences.tileSize { tileOverride = nil }
        let reveal = reveal ?? makeReveal(preferences)
        self.reveal = reveal
        reveal.configure(autohide: preferences.autohide, delay: preferences.autohideDelay)
        slide = CGFloat(reveal.fraction)
    }

    private func makeReveal(_ p: DockPreferences) -> DockReplicaReveal {
        let r = DockReplicaReveal(autohide: p.autohide, delay: p.autohideDelay)
        r.shownFrame = { [weak self] in self?.shownBounds }
        r.screenFrame = { [weak self] in self?.screen?.frame }
        r.edge = { [weak self] in self?.preferences.orientation ?? .bottom }
        r.held = { [weak self] in self?.holdsShown() == true || self?.view.isDragging == true }
        r.onFraction = { [weak self] f in self?.slideTo(CGFloat(f)) }
        r.verify = { [weak self] in self?.verifySlide() }
        r.hop = { [weak self] target in self?.hop(to: target) }
        return r
    }

    /// The Dock goes to the display whose Dock edge the pointer reached.
    private func hop(to target: NSScreen) {
        guard target.frame != screen?.frame else { return }
        label.hide(fade: false)
        screen = target
        place()
    }

    /// The window is where the plan says it is, or it is put there (and the mismatch logged, so a shelf that stayed up or down
    /// against the plan is in the log). Nothing to check while tiles glide or grow, which move it themselves.
    private func verifySlide() {
        guard let panel, let bounds = shownBounds, let reveal, glide == nil, magnificationTicker == nil, reveal.autohide else { return }
        let fraction = CGFloat(reveal.fraction)
        let was = slide
        slide = fraction
        let expected = slidFrame(bounds)
        slide = was
        guard abs(panel.frame.minX - expected.minX) > 1 || abs(panel.frame.minY - expected.minY) > 1 else { return }
        FeatureLog.append("taskbar.log", "reveal: the window was at (\(Int(panel.frame.minX)), \(Int(panel.frame.minY))) but the plan"
                          + " (\(String(format: "%.2f", Double(fraction))) in) puts it at (\(Int(expected.minX)), \(Int(expected.minY))); moved")
        slideTo(fraction)
    }

    /// Move the panel along the slide without laying anything out again.
    private func slideTo(_ fraction: CGFloat) {
        let wasIn = slide >= 1
        // Checked as the shelf starts to come in, the moment a window on no desktop would show as no Dock.
        if slide <= 0, fraction > 0 { replaceIfStranded() }
        slide = fraction
        guard let panel, let bounds = shownBounds else { return }
        let frame = slidFrame(bounds)
        if panel.frame != frame { panel.setFrame(frame, display: false) }
        // At once, not faded: a label fading in place outlasts the Dock leaving under it. (A fade asked for on every frame of the
        // slide also restarted its delay each time, so it only began when the slide was over.)
        if fraction < 1 { label.hide(fade: false); view.resetHover() }
        applyVisibility()
        // In place under a pointer that has not moved since: it is on a tile, so label and grow it as a move would.
        if fraction >= 1, !wasIn {
            watchOption()
            if NSEvent.pressedMouseButtons == 0 {
                view.refreshHover()
                if panel.frame.contains(NSEvent.mouseLocation) { pointerMoved() }
            }
        }
        if #available(macOS 26, *), fraction < 1, let glass = effect as? DockGlassView { glass.retune() }
    }

    /// Fully slid away, the panel sits just past its screen's edge, which another display may be showing: it is made invisible
    /// and click-through there until it slides back in.
    private func applyVisibility() {
        guard let panel else { return }
        let gone = slide <= 0
        // Only another display can show a panel parked past this one's edge; with one display the alpha stays 1, because the
        // system rebuilds the glass (to its own frosted default) when a window's alpha returns from 0.
        panel.alphaValue = gone && NSScreen.screens.count > 1 ? 0 : 1
        panel.ignoresMouseEvents = gone
    }

    /// `rect` (the shelf and what rises from it) `slide` of the way in from the screen's edge it lives on.
    private func slidFrame(_ rect: CGRect) -> CGRect {
        let away = 1 - slide
        let reach = DockReplicaMetrics.edgeGap
        switch preferences.orientation {
        case .bottom: return rect.offsetBy(dx: 0, dy: -away * (rect.height + reach))
        case .left: return rect.offsetBy(dx: -away * (rect.width + reach), dy: 0)
        case .right: return rect.offsetBy(dx: away * (rect.width + reach), dy: 0)
        }
    }

    func update(zones: TaskbarZones, alignment: TaskbarAlignment, ordered: [TaskbarItem]) {
        if TaskbarIconCache.shared.refreshIfStyleChanged() { view.needsDisplay = true }
        self.ordered = ordered
        if panel?.isVisible == true, !wasHidden { place() }
    }

    func refresh(height: CGFloat, hidden: Bool) {
        wasHidden = hidden
        if hidden { return hide() }
        // Stays on the display the pointer last took it to, while that display is there.
        guard let candidate = NSScreen.screens.first(where: { $0.frame == screen?.frame }) ?? NSScreen.screens.first else { return hide() }
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        if ScreenState.showsFullScreenWindow(candidate, primaryHeight: candidate.frame.height, windowInfo: info) { return hide() }
        screen = candidate
        replaceIfStranded()
        place()
    }

    /// macOS can leave the window on no desktop at all: AppKit still calls it visible, so it is never ordered in again and the
    /// Dock cannot be brought up until Anode restarts. Ordering it out and back was measured not to recover one (see
    /// `WindowPresence`), so the contents move to a new window.
    private func replaceIfStranded() {
        guard let old = panel, old.isStranded else { return }
        FeatureLog.append("taskbar.log", "the Dock's window was on no desktop; made a new one (front app: "
                          + (NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "?") + ")")
        old.orderOut(nil)
        old.contentView = nil
        let new = makePanel()
        new.setFrame(old.frame, display: true)
        panel = new
        new.orderFrontRegardless()
        applyVisibility()
        if #available(macOS 26, *), let glass = effect as? DockGlassView { glass.retune() }
    }

    func hide() {
        glideTicker?.stop(); glideTicker = nil; glide = nil
        reveal?.stop()
        reveal = nil
        panel?.orderOut(nil)
        label.hide(fade: false)
        screen = nil
    }

    func close() {
        glideTicker?.stop(); glideTicker = nil; glide = nil
        magnificationTicker?.stop(); magnificationTicker = nil
        optionTimer?.invalidate(); optionTimer = nil
        reveal?.stop()
        reveal = nil
        label.hide(fade: false)
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
        screen = nil
        layout = nil
    }

    /// Opened from the shelf's inner edge, level with the pointer along it: above a bottom Dock's tiles, beside a side Dock's. It is
    /// placed by its measured size, wholly on screen, so it is always full length (opened at the shelf's top, AppKit has no room
    /// below it and shrinks it to a short menu that scrolls).
    func popUp(_ menu: NSMenu, at screenPoint: NSPoint) {
        guard let window = panel, let screen = window.screen ?? screen else { return }
        let anchor = DockMenuPlacement.topLeft(size: menu.size, pointer: screenPoint, shelf: window.frame,
                                               edge: preferences.orientation, screen: screen.frame,
                                               topLimit: screen.visibleFrame.maxY)
        let inWindow = window.convertFromScreen(NSRect(origin: anchor, size: .zero)).origin
        menu.popUp(positioning: nil, at: view.convert(inWindow, from: nil), in: view)
    }

    // ── Placing ─────────────────────────────────────────────────────────────

    private func place() {
        guard let screen else { return }
        let result = DockReplicaLayout.layout(items: ordered, hasEye: showsEye, tile: CGFloat(tileOverride ?? preferences.tileSize),
                                              orientation: preferences.orientation, screen: screen.frame,
                                              menuBarInset: menuBarInset(screen))
        let before = layout
        layout = result
        // Laid out again with the same tiles while they glide (the Dock's list is read again): it carries on to the new places.
        if let g = glide, !DockReplicaGlide.changesTiles(from: g.to, to: result), panel?.isVisible == true, slide >= 1 {
            glide?.to = result
            return
        }
        // An app opened or quit (or the order changed) while the shelf is up: the tiles glide, as the real Dock's do.
        if let before, panel?.isVisible == true, slide >= 1, DockReplicaGlide.changesTiles(from: before, to: result) {
            return beginGlide(from: before, to: result)
        }
        if glide != nil { endGlide() }
        if magnification > 0, preferences.magnification { return relayoutMagnified() }
        render(result, bounds: result.shelf)
    }

    /// Glide from `old` to `new`; one already under way carries on from where it has got to.
    private func beginGlide(from old: DockReplicaLayoutResult, to new: DockReplicaLayoutResult) {
        var from = old
        if let g = glide { from = DockReplicaGlide.between(from: g.from, to: g.to, progress: Date().timeIntervalSince(g.start) / DockReplicaGlide.duration) }
        glide = (from, new, Date())
        guard glideTicker == nil else { return }
        glideFrames = 0
        let ticker = FrameTicker { [weak self] _ in self?.glideStep() }
        glideTicker = ticker
        ticker.start(screen: screen)
        glideStep()
    }

    private func glideStep() {
        guard let g = glide else { return endGlide() }
        let progress = Date().timeIntervalSince(g.start) / DockReplicaGlide.duration
        if progress >= 1 { return endGlide() }
        let frame = DockReplicaGlide.between(from: g.from, to: g.to, progress: progress)
        glideFrames += 1
        render(frame, bounds: frame.shelf)
    }

    /// Settled: the tiles in their places (magnified again if the pointer is on them).
    private func endGlide() {
        glideTicker?.stop(); glideTicker = nil
        guard let g = glide else { return }
        glide = nil
        FeatureLog.append("taskbar.log", "tiles glided: \(glideFrames) frames in "
                          + String(format: "%.3f", Date().timeIntervalSince(g.start)) + " s")
        if let layout { render(layout, bounds: layout.shelf) }
        if magnification > 0, preferences.magnification { relayoutMagnified() }
    }

    static func rimFrame(shelf: CGRect, orientation: DockOrientation) -> CGRect {
        switch orientation {
        case .bottom: return CGRect(x: shelf.minX, y: shelf.minY, width: shelf.width, height: shelf.height + 1)
        case .left: return CGRect(x: shelf.minX, y: shelf.minY, width: shelf.width + 1, height: shelf.height)
        case .right: return CGRect(x: shelf.minX - 1, y: shelf.minY, width: shelf.width + 1, height: shelf.height)
        }
    }

    private func menuBarInset(_ screen: NSScreen) -> CGFloat { screen.frame.maxY - screen.visibleFrame.maxY }

    /// Put `result` on screen: the panel covers `bounds`, the material fills the shelf inside it, and the slots are in the view's own
    /// coordinates.
    private func render(_ result: DockReplicaLayoutResult, bounds shelfBounds: CGRect) {
        let panel = panel ?? makePanel()
        self.panel = panel
        // The window reaches the screen's edge, so a pointer on the edge row still points at the tile above it.
        let bounds = screen.map { DockReplicaLayout.panelBounds(shelfBounds, orientation: preferences.orientation, screen: $0.frame) }
            ?? shelfBounds
        shown = result
        shownBounds = bounds
        let placed = slidFrame(bounds)
        if panel.frame != placed { panel.setFrame(placed, display: true) }
        container.frame = NSRect(origin: .zero, size: bounds.size)
        view.frame = container.bounds
        let shelf = result.shelf.offsetBy(dx: -bounds.minX, dy: -bounds.minY)
        // The strip beside the screen's edge, filled with a colour too faint to see but not clear: a fully transparent part of a
        // window lets clicks through, and this one must take them.
        let strip: CGRect
        switch preferences.orientation {
        case .bottom: strip = CGRect(x: 0, y: 0, width: bounds.width, height: shelf.minY)
        case .left: strip = CGRect(x: 0, y: 0, width: shelf.minX, height: bounds.height)
        case .right: strip = CGRect(x: shelf.maxX, y: 0, width: bounds.width - shelf.maxX, height: bounds.height)
        }
        if edgeFill.frame != strip { edgeFill.frame = strip }
        view.edgeStrip = strip
        if effect.frame != shelf { effect.frame = shelf }
        Self.setCorner(effect, radius: DockReplicaMetrics.cornerReach(thickness: shelf.height) / 1.25)
        // The glass's lit edge sits 1 pt past the view's frame on the side that faces the screen (measured: its top row is 1 pt
        // above the frame's top on a bottom Dock), so the rim reaches out there to stay on it.
        rim.frame = DockReplicaPanel.rimFrame(shelf: shelf, orientation: preferences.orientation)
        rim.cornerRadius = DockReplicaMetrics.cornerReach(thickness: shelf.height) / 1.25
        rim.isHidden = !(effect is DockGlassRimHost)
        view.tile = result.tile
        view.orientation = preferences.orientation
        view.slots = result.slots.map {
            DockReplicaSlot(target: $0.target, rect: $0.rect.offsetBy(dx: -bounds.minX, dy: -bounds.minY),
                            iconRect: $0.iconRect.offsetBy(dx: -bounds.minX, dy: -bounds.minY))
        }
        if !panel.isVisible { panel.orderFrontRegardless() }
        applyVisibility()
    }

    // ── Resizing with the divider ───────────────────────────────────────────

    private var dividerDrag: DockDividerDrag?

    /// The pointer's distance from the screen edge the Dock lives on.
    private func edgeDistance(_ mouse: NSPoint, _ screen: NSScreen) -> CGFloat {
        switch preferences.orientation {
        case .bottom: return mouse.y - screen.frame.minY
        case .left: return mouse.x - screen.frame.minX
        case .right: return screen.frame.maxX - mouse.x
        }
    }

    /// Shift-dragging the divider moves the Dock to the side the pointer is let go nearest: the outer quarters of the screen are the
    /// left and right sides, the rest the bottom.
    private func dividerMoved(to mouse: NSPoint) {
        guard let screen = screen else { return }
        let across = (mouse.x - screen.frame.minX) / max(screen.frame.width, 1)
        let side: DockOrientation = across < 0.25 ? .left : (across > 0.75 ? .right : .bottom)
        if side != preferences.orientation { DockPreferenceWriter.set("orientation", side.rawValue as CFString) }
    }

    private func dividerBegan(at mouse: NSPoint) {
        guard let screen = screen else { return }
        dividerDrag = DockDividerDrag(distance: edgeDistance(mouse, screen), tile: CGFloat(tileOverride ?? preferences.tileSize))
    }

    /// The shelf follows the pointer's movement from where the press began; a press that never moved changes nothing.
    private func dividerDragged(to mouse: NSPoint, final: Bool) {
        defer { if final { dividerDrag = nil } }
        guard let screen = screen, var drag = dividerDrag else { return }
        let next = drag.tile(atDistance: edgeDistance(mouse, screen))
        dividerDrag = drag
        guard let tile = next else { return }
        if tile != (tileOverride ?? preferences.tileSize) {
            tileOverride = tile
            place()
        }
        onResize(tile, final)
        if final {
            // The Dock writes the size itself; until the next read the shelf keeps the size the person chose.
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                self?.tileOverride = nil
                self?.place()
            }
        }
    }

    // ── Magnification ───────────────────────────────────────────────────────

    /// The pointer is over the shelf (or the tiles raised from it): grow the tiles toward it.
    fileprivate func pointerMoved() {
        if slide >= 1 { watchOption() }
        guard preferences.magnification, slide >= 1 else { return }
        magnificationTarget = 1
        startMagnificationTimerIfNeeded()
        relayoutMagnified()
    }

    fileprivate func pointerLeft() {
        stopWatchingOption()
        magnificationTarget = 0
        startMagnificationTimerIfNeeded()
    }

    private func startMagnificationTimerIfNeeded() {
        guard magnificationTicker == nil, magnification != magnificationTarget else { return }
        // Every frame of the display (120 a second on a ProMotion screen); the step follows the time since the last frame, so
        // the growth takes 0.15 s whatever the rate.
        let ticker = FrameTicker { [weak self] dt in
            guard let self else { return }
            let step = min(dt, 1.0 / 20) / 0.15
            if self.magnification < self.magnificationTarget { self.magnification = min(self.magnificationTarget, self.magnification + step) }
            else { self.magnification = max(self.magnificationTarget, self.magnification - step) }
            if self.magnification == self.magnificationTarget { self.magnificationTicker?.stop(); self.magnificationTicker = nil }
            self.relayoutMagnified()
        }
        magnificationTicker = ticker
        ticker.start(screen: screen)
    }

    private func relayoutMagnified() {
        // The tiles are gliding to new places: the glide draws every frame until they are there.
        guard glide == nil, let base = layout, let screen else { return }
        guard preferences.magnification, magnification > 0 else { return render(base, bounds: base.shelf) }
        let mouse = NSEvent.mouseLocation
        let along = preferences.orientation == .bottom ? mouse.x : mouse.y
        let m = DockMagnification.apply(to: base, orientation: preferences.orientation, pointerAlong: along,
                                        large: CGFloat(preferences.largeSize), amount: CGFloat(magnification),
                                        screen: screen.frame, menuBarInset: menuBarInset(screen))
        render(m.layout, bounds: m.bounds)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = TaskbarWindowLevel.bar
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.canHide = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false
        panel.contentView = container
        return panel
    }
}

/// The name that appears above a tile under the pointer: a dark capsule with a small arrow pointing down at the tile.
final class DockLabelPanel {
    private var panel: NSPanel?
    private let view = DockLabelView(frame: .zero)
    private let holder = NSView()

    init() { holder.addSubview(view) }

    func show(text: String, subtitle: String? = nil, tile: CGRect, shelfTop: CGFloat, shelf: CGRect, orientation: DockOrientation,
              screen: CGRect) {
        guard !text.isEmpty else { return hide() }
        view.text = text
        view.subtitle = subtitle
        let frame: CGRect
        if orientation == .bottom {
            let l = DockReplicaItems.label(textWidth: view.textWidth, tile: tile, shelfTop: shelfTop, screen: screen, hasSubtitle: subtitle != nil)
            frame = CGRect(x: l.capsule.minX, y: l.arrowTip.y, width: l.capsule.width, height: l.capsule.maxY - l.arrowTip.y)
            view.arrowX = l.arrowTip.x - frame.minX
            view.hasArrow = true
        } else {
            frame = DockReplicaItems.sideLabel(textWidth: view.textWidth, tile: tile, shelf: shelf, orientation: orientation,
                                               screen: screen, hasSubtitle: subtitle != nil)
            view.hasArrow = false
        }
        // One left on no desktop would stay unseen however often it is shown (see `WindowPresence`).
        if let old = panel, old.isStranded {
            FeatureLog.append("taskbar.log", "the Dock label's window was on no desktop; made a new one")
            old.orderOut(nil)
            old.contentView = nil
            self.panel = nil
        }
        let panel = panel ?? makePanel()
        self.panel = panel
        // A label still fading out is the one that is now wanted again (or its next tile's): it is whole again at once.
        if fadeToken != 0 || panel.alphaValue != 1 {
            fadeToken += 1
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0
                panel.animator().alphaValue = 1
            })
            panel.alphaValue = 1
        }
        // Along a bottom Dock the window spans the screen and only the label moves inside it: moving and resizing the window for
        // each tile left the drawn label frames behind a fast pointer (recorded 2026-12-28).
        let window = orientation == .bottom
            ? CGRect(x: screen.minX, y: frame.minY, width: screen.width, height: frame.height) : frame
        if panel.frame != window { panel.setFrame(window, display: true) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        view.frame = frame.offsetBy(dx: -window.minX, dy: -window.minY)
        view.needsLayout = true
        view.layoutSubtreeIfNeeded()
        view.subviews.forEach { $0.needsDisplay = true }
        CATransaction.commit()
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    /// The real Dock's label goes the way it came: at once when the pointer moves to another tile (the next label replaces it), and
    /// when the pointer leaves, after 0.05 s, fading out in a straight line over 0.225 s (measured 2026-12-26: the label fill read
    /// 38 down to 13 in about 14 frames, from 0.058 s after the pointer began to move away).
    static let fadeDelay: TimeInterval = 0.05
    static let fadeDuration: TimeInterval = 0.225
    private var fadeToken = 0

    func hide(fade: Bool = true) {
        fadeToken += 1
        guard let panel, panel.isVisible else { return }
        guard fade else { return stopFade(panel) }
        let token = fadeToken
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.fadeDelay) { [weak self] in
            guard let self, token == self.fadeToken, panel.isVisible else { return }
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = Self.fadeDuration
                context.timingFunction = CAMediaTimingFunction(name: .linear)
                panel.animator().alphaValue = 0
            }, completionHandler: { [weak self] in
                guard let self, token == self.fadeToken else { return }
                self.stopFade(panel)
            })
        }
    }

    private func stopFade(_ panel: NSPanel) {
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0
            panel.animator().alphaValue = 1
        })
        panel.alphaValue = 1
        panel.orderOut(nil)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        // Above the shelf and the previews, below menus.
        panel.level = NSWindow.Level(rawValue: 102)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.canHide = false
        panel.isReleasedWhenClosed = false
        // The fade is this panel's own, not the system's.
        panel.animationBehavior = .none
        panel.contentView = holder
        return panel
    }
}

private final class DockLabelView: NSView {
    var text = "" { didSet { caption.needsDisplay = true } }
    var subtitle: String? { didSet { caption.needsDisplay = true } }
    var arrowX: CGFloat = 0
    var hasArrow = true
    fileprivate let font = NSFont.systemFont(ofSize: 14, weight: .light)
    fileprivate let subtitleFont = NSFont.systemFont(ofSize: 12, weight: .light)
    private var glass: NSView?
    private let rim = DockGlassRim(alphas: DockGlassRim.labelAlphas, adds: true)
    private let edge = DockLabelEdge()
    private let caption = DockLabelCaption()

    override init(frame: NSRect) {
        super.init(frame: frame)
        caption.owner = self
        if #available(macOS 26, *) {
            let g = DockGlassView(look: .label)
            glass = g
            addSubview(g)
            addSubview(rim)
            addSubview(edge)
        }
        addSubview(caption)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var isOpaque: Bool { false }
    var textWidth: CGFloat {
        let name = (text as NSString).size(withAttributes: [.font: font]).width
        let sub = subtitle.map { ($0 as NSString).size(withAttributes: [.font: subtitleFont]).width } ?? 0
        return ceil(max(name, sub))
    }

    /// The capsule (with the arrow below it, on a bottom Dock's label) as one outline.
    fileprivate func outline() -> CGPath {
        let capsule = capsuleRect
        let radius = capsule.height / 2
        let path = CGMutablePath()
        path.addRoundedRect(in: capsule, cornerWidth: radius, cornerHeight: radius)
        if hasArrow {
            let half = DockReplicaItems.arrowWidth / 2
            let x = min(max(arrowX, half + capsule.height / 2), bounds.width - half - capsule.height / 2)
            path.move(to: CGPoint(x: x - half, y: capsule.minY))
            path.addLine(to: CGPoint(x: arrowX, y: 0))
            path.addLine(to: CGPoint(x: x + half, y: capsule.minY))
            path.closeSubpath()
        }
        return path
    }

    fileprivate var capsuleRect: NSRect {
        let height = subtitle == nil ? DockReplicaItems.labelHeight : DockReplicaItems.labelHeightWithSubtitle
        return NSRect(x: 0, y: hasArrow ? DockReplicaItems.arrowHeight : 0, width: bounds.width, height: height)
    }

    override func layout() {
        super.layout()
        caption.frame = bounds
        glass?.frame = bounds
        let capsule = capsuleRect
        rim.frame = capsule
        rim.cornerRadius = capsule.height / 2
        edge.frame = capsule
        rim.endFadeRadius = capsule.height / 2
        edge.setEndFade(radius: capsule.height / 2)
        if #available(macOS 26, *), let g = glass as? DockGlassView { g.setShape(outline()) }
    }

    /// Before macOS 26 there is no glass: a dark capsule.
    fileprivate var hasGlass: Bool { glass != nil }
}

/// The real label's dark outline, which is only at its two round ends (the top and the bottom edge carry the light rim instead):
/// where it is, the face reads about 58 levels darker, whatever the backdrop (measured over black, gray and white). A 1 px ring
/// at the capsule's edge that subtracts that much (plus-darker blend) and fades out toward the top and bottom.
final class DockLabelEdge: NSView {
    private static let darkness: CGFloat = 1 - 58.0 / 255
    private let ring = CALayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        ring.cornerCurve = .continuous
        ring.borderWidth = 0.5
        ring.borderColor = NSColor(white: Self.darkness, alpha: 1).cgColor
        ring.compositingFilter = "plusD"
        layer?.addSublayer(ring)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// The ring is solid at the two ends and gone by `radius` in from them.
    func setEndFade(radius: CGFloat) {
        guard bounds.width > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let share = min(0.5, radius / bounds.width)
        ring.frame = bounds
        ring.cornerRadius = bounds.height / 2
        let fade = (ring.mask as? CAGradientLayer) ?? CAGradientLayer()
        fade.startPoint = CGPoint(x: 0, y: 0.5)
        fade.endPoint = CGPoint(x: 1, y: 0.5)
        fade.frame = ring.bounds
        fade.colors = [NSColor.black.cgColor, NSColor.black.cgColor, NSColor.clear.cgColor, NSColor.clear.cgColor,
                       NSColor.black.cgColor, NSColor.black.cgColor]
        fade.locations = [0, NSNumber(value: Double(share * 0.3)), NSNumber(value: Double(share)), NSNumber(value: Double(1 - share)),
                          NSNumber(value: Double(1 - share * 0.3)), 1]
        ring.mask = fade
        CATransaction.commit()
    }
}

/// The label's words, over the glass.
private final class DockLabelCaption: NSView {
    weak var owner: DockLabelView?
    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let owner else { return }
        let capsule = owner.capsuleRect
        if !owner.hasGlass {
            if let context = NSGraphicsContext.current?.cgContext {
                context.addPath(owner.outline())
                context.setFillColor(NSColor(white: 0.13, alpha: 0.94).cgColor)
                context.fillPath()
                context.addPath(owner.outline())
                context.setStrokeColor(NSColor.white.withAlphaComponent(0.2).cgColor)
                context.setLineWidth(1)
                context.strokePath()
            }
        }
        let s = NSAttributedString(string: owner.text, attributes: [.font: owner.font, .foregroundColor: NSColor.white])
        if let subtitle = owner.subtitle {
            // Two lines: the name, and under it, dimmer, what the app is doing.
            s.draw(at: NSPoint(x: capsule.midX - s.size().width / 2, y: capsule.midY + 1))
            let sub = NSAttributedString(string: subtitle, attributes: [.font: owner.subtitleFont,
                                                                         .foregroundColor: NSColor.white.withAlphaComponent(0.6)])
            sub.draw(at: NSPoint(x: capsule.midX - sub.size().width / 2, y: capsule.midY - sub.size().height - 1))
        } else {
            s.draw(at: NSPoint(x: capsule.midX - s.size().width / 2, y: capsule.midY - s.size().height / 2))
        }
    }
}
