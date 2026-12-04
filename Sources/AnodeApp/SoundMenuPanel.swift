import AppKit
import PowerKit

// ── Anode's Sound menu: what it looks like ──────────────────────────────────
//
// A copy of macOS 27's Sound menu, drawn from `SoundMenuLayout` (where everything goes) and `SoundMenuMetrics` (how big).
// The look is matched by overlaying a capture of this panel on one of macOS's own and changing what differs; the glyphs
// named here are the closest SF Symbols until that is done, and each is a one-line change.

/// The menu bar icon: a plain `NSStatusItem` showing an SF Symbol.
final class SystemStatusItemHandle: NSObject, StatusItemHandle {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    var onClick: (() -> Void)?

    var symbolName: String = "" {
        didSet {
            guard symbolName != oldValue else { return }
            item.button?.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "Sound")
        }
    }

    override init() {
        super.init()
        item.button?.target = self
        item.button?.action = #selector(clicked)
        item.button?.setAccessibilityLabel("Sound (Anode)")
        item.autosaveName = "dev.anode.soundMenu"
    }

    @objc private func clicked() { onClick?() }

    /// Top-left global points.
    var frame: CGRect {
        guard let window = item.button?.window, let screen = NSScreen.screens.first else { return .zero }
        let f = window.frame
        return CGRect(x: f.minX, y: screen.frame.height - f.maxY, width: f.width, height: f.height)
    }

    func remove() { NSStatusBar.system.removeStatusItem(item) }
}

final class SystemStatusBarHost: StatusItemHosting {
    func makeItem() -> StatusItemHandle { SystemStatusItemHandle() }
}

/// The text colour of the rows: macOS's is a little brighter than the system label colour on its dark glass (measured).
enum SoundText {
    /// Whether the system is in the dark appearance. The added ("plus lighter") drawing is macOS's look on dark glass only.
    static var isDark: Bool { NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }
    /// White at `alpha` on dark glass, black at `alpha` on light glass: the low-contrast fills and tints are drawn this way so they
    /// stay visible in either appearance. (Measured against macOS's own panel in the dark appearance only.)
    static func ink(_ alpha: CGFloat) -> NSColor { ink(dark: alpha, light: alpha) }
    /// The same, with its own strength on light glass, where black at the dark strength is much too heavy (measured light panel:
    /// the slider track is 6 % black, the idle output badge 7 %).
    static func ink(dark: CGFloat, light: CGFloat) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor.white.withAlphaComponent(dark) : NSColor.black.withAlphaComponent(light)
        }
    }

    static let primary = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor.white.withAlphaComponent(0.885) : NSColor.labelColor
    }
}

/// The glyph for a kind of output.
enum SoundGlyphs {
    static func output(_ kind: OutputKind) -> String {
        switch kind {
        case .speakers: return "laptopcomputer"
        case .airpodsPro: return "airpods.pro"
        case .airpods: return "airpods"
        case .airpodsMax: return "airpods.max"
        case .headphones: return "headphones"
        case .hifi: return "hifispeaker.fill"
        case .display: return "tv.and.mediabox"
        case .airplay: return "airplayaudio"
        case .other: return "speaker.wave.2.fill"
        }
    }

    static func choice(_ title: String) -> String {
        switch title {
        case "Transparency": return "person.and.background.dotted"
        case "Adaptive": return "person.fill.badge.plus"
        case "Noise Cancellation": return "person.crop.circle.fill"
        case "Not Available": return "person.spatialaudio.fill"
        case "On", "Off": return "person.wave.2.fill"
        default: return "circle"
        }
    }
}

private func symbol(_ name: String, size: CGFloat, weight: NSFont.Weight = .regular) -> NSImage? {
    NSImage(systemSymbolName: name, accessibilityDescription: nil)?
        .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: size, weight: weight))
}

/// The panel that holds the menu. It does not take focus from the app in front.
final class SoundMenuPanel: NSPanel, SoundMenuPresenting {

    weak var controller: SoundMenuController? { didSet { content.controller = controller } }

    /// Two above macOS's own menus (101): its Sound panel opens for a moment where this one is about to be, and a still picture of
    /// that place (one level up from macOS's) hides it; this menu is above both.
    static let level = Int(NSWindow.Level.popUpMenu.rawValue) + 2

    private let content = SoundMenuContentView()
    private var monitors: [Any] = []
    private let barWatch = MenuBarWatch()
    /// The display whose auto-hiding menu bar is held down while the menu is open (`MenuBarHold`); nil while none is.
    private var barHold: CGDirectDisplayID?
    private let volumeKeys = MediaKeyTap()
    private var anchor = CGRect.zero
    /// System uptime when the menu came up: an Esc pressed before that is not one that closes it (see `ClickAway.escapeCloses`).
    private var openedAt: Double = 0

    var isOpen: Bool { isVisible }

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        // One above macOS's own menus: its Sound panel opens for a moment, off the screen but drawn first where it would be, behind this.
        level = NSWindow.Level(rawValue: Self.level)
        isReleasedWhenClosed = false
        animationBehavior = .none   // macOS's own menu appears at once, without the window zoom
        hidesOnDeactivate = false
        canHide = false   // opening it must not un-hide Anode (see `ClipboardPanel`)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        contentView = content
        setAccessibilityIdentifier("dev.anode.soundMenu")
        sideObserver = NotificationCenter.default.addObserver(forName: PanelSides.changed, object: nil, queue: .main) { [weak self] _ in
            self?.relocate()
        }
    }

    private var sideObserver: NSObjectProtocol?
    deinit { if let sideObserver { NotificationCenter.default.removeObserver(sideObserver) } }

    /// macOS opened its panel on the other side of the icon than was assumed: this menu goes to that side, where it is.
    private func relocate() {
        guard isVisible, let screen = NSScreen.screens.first else { return }
        setFrameOrigin(NSPoint(x: PanelSides.menuMinX(anchor: anchor, width: frame.width, in: screen), y: frame.minY))
    }

    /// Never key and never main. A key window that is ordered out hands "key" to another window of the same app and brings
    /// it forward: the ledger came up behind the menu each time it closed. Esc is heard by a global monitor instead.
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    private var glideTimer: Timer?
    private var glideStart: CFTimeInterval = 0

    func show(_ model: SoundMenuModel, below frame: CGRect) {
        anchor = frame
        openedAt = ProcessInfo.processInfo.systemUptime
        stopGlide()
        content.apply(model)
        place()
        orderFrontRegardless()
        // The volume keys go to the menu while it is open, so macOS does not draw its own bubble beside it.
        volumeKeys.start { [weak self] key in self?.controller?.volumeKey(key.key) }
        // A click anywhere else closes the menu.
        if let click = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown], handler: { [weak self] event in
            self?.closeUnlessOnItem(event)
        }) { monitors.append(click) }
        // A click in one of Anode's own windows is not seen by a global monitor (it is not another app's event): this is.
        if let own = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown], handler: { [weak self] event in
            if event.window !== self { self?.closeUnlessOnItem(event) }
            return event
        }) { monitors.append(own) }
        // An auto-hiding menu bar stays down while the menu is open, as it does under macOS's own menus.
        if barHold == nil { barHold = MenuBarHold.shared.begin(display: MenuBarHold.display(under: frame)) }
        // Should the bar go anyway (the hold could not be made), the menu closes with it, as macOS's own do.
        barWatch.start { [weak self] in
            FeatureLog.append("sound-menu.log", "closed: the menu bar went away")
            if let controller = self?.controller { controller.closeMenu() } else { self?.close() }
        }
        // Esc closes it, as it does macOS's own. The menu is never the key window (see `canBecomeKey`), so keys do not come to it;
        // this listens for the key only while the menu is open, reads nothing but the key code (never the characters typed) and
        // its time, and keeps nothing. Without Accessibility macOS delivers no keys to it and Esc simply does nothing.
        if let esc = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown], handler: { [weak self] event in
            guard let self, ClickAway.escapeCloses(keyCode: event.keyCode, eventTime: event.timestamp, openedAt: self.openedAt) else { return }
            self.close()
        }) { monitors.append(esc) }
    }

    func update(_ model: SoundMenuModel) {
        guard isVisible else { return }
        if content.apply(model, animated: true) {
            startGlide()
        } else {
            place()
        }
        // Drawing the menu again takes the hole away; macOS's slider is still under it (the controller puts it away if the slider moved).
        if let hole = holeOnScreen { setAdaptiveSliderHole(hole) }
    }

    /// The menu drew something it had been holding back (a drag ended): fit the window to it.
    func contentChanged() { place(); invalidateShadow() }

    func adaptiveSliderPlacement() -> AdaptiveSliderPlacement? {
        guard isVisible, let row = content.adaptiveSlider, row.superview != nil, let screen = NSScreen.screens.first else { return nil }
        func global(_ r: CGRect) -> CGRect {
            let s = convertToScreen(row.convert(r, to: nil))
            return CGRect(x: s.minX, y: screen.frame.height - s.maxY, width: s.width, height: s.height)
        }
        let icon = SoundMenuMetrics.adaptiveSliderIconSize
        let left = CGRect(x: SoundMenuMetrics.adaptiveSliderLeftIconX, y: (row.bounds.height - icon) / 2, width: icon, height: icon)
        return AdaptiveSliderPlacement(leftIcon: global(left), hole: global(row.trackFrame.insetBy(dx: 1, dy: 1)),   // a point inside the capsule: its rim is Anode's own capsule, and no edge of macOS's panel shows round it
                                       menu: CGRect(x: frame.minX, y: screen.frame.height - frame.maxY, width: frame.width, height: frame.height),
                                       row: global(row.bounds))
    }

    /// The window's shadow is left as it was (worked out without the hole): worked out again it is drawn round the hole's edge too, a
    /// black line round macOS's slider (measured: one near-black pixel all round the capsule).
    /// The hole now cut (top-left global points), cut again after the menu is drawn again.
    private var holeOnScreen: CGRect?

    func setAdaptiveSliderHole(_ hole: CGRect?) {
        holeOnScreen = hole
        content.adaptiveSlider?.macOSSliderUnder = hole != nil
        guard let hole, let screen = NSScreen.screens.first else { content.setHole(nil); return }
        let onScreen = CGRect(x: hole.minX, y: screen.frame.height - hole.maxY, width: hole.width, height: hole.height)
        content.setHole(content.convert(convertFromScreen(onScreen), from: nil))
    }

    /// The bottom edge, and the rows under what changed, glide to their new places as macOS's do (see `SoundMenuMotion`).
    private func startGlide() {
        glideTimer?.invalidate()
        glideStart = CACurrentMediaTime()
        place()
        let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] _ in self?.glideTick() }
        RunLoop.main.add(timer, forMode: .common)
        glideTimer = timer
    }

    private func glideTick() {
        let t = CACurrentMediaTime() - glideStart
        if t >= SoundMenuMotion.settleSeconds { stopGlide(); place(); return }
        content.step(CGFloat(SoundMenuMotion.progress(at: t)))
        place()
        invalidateShadow()
    }

    private func stopGlide() {
        guard glideTimer != nil || content.isGliding else { return }
        glideTimer?.invalidate(); glideTimer = nil
        content.finishGlide()
    }

    /// Closes with the fade macOS's has.
    override func close() { close(fade: true) }

    func close(fade: Bool) {
        for m in monitors { NSEvent.removeMonitor(m) }
        monitors.removeAll()
        barWatch.stop()
        MenuBarHold.shared.end(barHold)
        barHold = nil
        volumeKeys.stop()
        stopGlide()
        // macOS's fades out in a straight line over about 240 ms (measured, as the Battery panel's is), except when another icon's
        // panel takes its place. The glass cannot be faded, so the fade is of a picture of the panel (`PanelFade`).
        if fade { PanelFade.close(self) { orderOut(nil) } } else { orderOut(nil) }
    }

    /// A click anywhere else closes the menu; a plain click of the left button on the icon is the icon's own toggle (the click gate
    /// takes it). Any other press on the icon (a right click, a Control-click) is macOS's, which opens its own context menu there: this
    /// menu closes, and the two are never up together (see `ClickAway.closes`).
    private func closeUnlessOnItem(_ event: NSEvent) {
        let p = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first else { return }
        let top = CGPoint(x: p.x, y: screen.frame.height - p.y)
        let onIcon = anchor.contains(top)
        let plainLeft = event.type == .leftMouseDown && event.modifierFlags.intersection([.command, .option, .control]).isEmpty
        guard ClickAway.closes(onIcon: onIcon, onMenu: frame.contains(p), plainLeftPress: plainLeft) else { return }
        // On the icon, macOS's context menu takes this menu's place at once. Another icon of the menu bar does too, as macOS's panel
        // is replaced; anywhere else the panel fades.
        let fade = onIcon ? false : ClickAway.fades(whenClickLandsOn: MenuBarHit.role(at: top))
        if let controller { controller.closeMenu(fade: fade) } else { close(fade: fade) }
    }

    /// An edge a little past the icon's (the right one, or the left one for an icon far to the left: `PanelSides`), top just under
    /// the menu bar, like macOS's.
    private func place() {
        guard let screen = NSScreen.screens.first else { return }
        let size = content.fittingSize
        let bar = max(NSStatusBar.system.thickness, screen.frame.height - screen.visibleFrame.maxY)
        let x = PanelSides.menuMinX(anchor: anchor, width: size.width, in: screen)
        setFrame(NSRect(x: x, y: screen.frame.height - bar - 2 - size.height, width: size.width, height: size.height), display: true)
        // The shadow follows what is drawn; worked out before the rounded glass had drawn it comes out square at the corners.
        DispatchQueue.main.async { [weak self] in self?.invalidateShadow() }
    }
}

// ── The drawing ─────────────────────────────────────────────────────────────

final class SoundMenuContentView: NSView {

    weak var controller: SoundMenuController?
    private var model: SoundMenuModel?
    private var size = NSSize(width: SoundMenuMetrics.width, height: 100)
    /// macOS 26 and later draw their menus in the system glass; before that, the menu material.
    private let material: NSView = {
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = 17
            return glass
        }
        let v = NSVisualEffectView()
        v.material = .menu
        v.blendingMode = .behindWindow
        v.state = .active
        v.wantsLayer = true
        v.layer?.cornerRadius = 17
        v.layer?.cornerCurve = .continuous
        v.layer?.masksToBounds = true
        return v
    }()
    private let edge = EdgeView()
    /// macOS's glass measures about 4 levels lighter than the same glass drawn here, on dark and light backdrops alike, so
    /// that much is added over the whole panel (added, as the block lift below is: the difference does not scale).
    private let baseLift = NSView()
    /// Reduce Transparency: no glass, a plain panel of the appearance's colour, as macOS's own panels become.
    private let solid = SolidPanelView()
    /// What the menu was last drawn for; a change of the Display accessibility settings draws it again.
    private var drawnFor: DisplayAccessibility?
    private var accessibilityObserver: NSObjectProtocol?

    override var isFlipped: Bool { true }
    override var fittingSize: NSSize { size }

    /// Glass, or a plain panel when Reduce Transparency is on; a stronger edge under Increase Contrast.
    private func updateMaterial(_ a: DisplayAccessibility) {
        material.isHidden = a.glassIsSolid
        baseLift.isHidden = a.glassIsSolid
        solid.isHidden = !a.glassIsSolid
        solid.needsDisplay = true
        edge.layer?.borderColor = NSColor.white.withAlphaComponent(a.increaseContrast ? 0.35 : 0.05).cgColor
    }

    /// Whether the panel is drawn solid (Reduce Transparency) now.
    var isSolid: Bool { !solid.isHidden }

    /// A dynamic colour as a layer colour, for the appearance this menu is in.
    private func cg(_ color: NSColor) -> CGColor {
        var out = color.cgColor
        effectiveAppearance.performAsCurrentDrawingAppearance { out = color.cgColor }
        return out
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 17
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true   // nothing square can show at the corners, and the shadow follows this shape
        addSubview(material)
        solid.wantsLayer = true
        solid.isHidden = true
        addSubview(solid)
        accessibilityObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: DisplayAccessibility.changed, object: nil, queue: .main) { [weak self] _ in
            guard let self, let model = self.model else { return }
            self.apply(model)
            (self.window as? SoundMenuPanel)?.contentChanged()
        }
        if #available(macOS 26.0, *), SoundText.isDark {
            baseLift.wantsLayer = true
            baseLift.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.016).cgColor
            baseLift.layer?.compositingFilter = "plusL"
            addSubview(baseLift)
        } else if !SoundText.isDark {
            // macOS's light glass is lighter than ours over a mid or bright backdrop (measured over flat backdrops: 184 against 175 at
            // 0.5, 234 against 227 at 0.9, level at 0.2): a plain white lift of a tenth closes most of it.
            baseLift.wantsLayer = true
            baseLift.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.10).cgColor
            addSubview(baseLift)
        }
        edge.wantsLayer = true
        edge.layer?.cornerRadius = 17
        edge.layer?.cornerCurve = .continuous
        edge.layer?.borderWidth = 0.5
        edge.layer?.borderColor = NSColor.white.withAlphaComponent(0.05).cgColor
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    // ── Gliding between two layouts ─────────────────────────────────────────

    /// One laid-out row and the views drawn for it.
    private struct RowGroup {
        var key: String
        var views: [NSView]
        var finalFrames: [CGRect]
        var finalRow: CGRect
        var fromRow: CGRect?   // where the row was shown before; nil for a row that is new
    }
    private var groups: [RowGroup] = []
    private var shownRows: [String: CGRect] = [:]
    /// What the last drawing made, by row key, so a row that has gone can be kept on screen while the footer slides over it.
    private var shownViews: [String: [NSView]] = [:]
    /// Holds the rows that are appearing or leaving: macOS's footer band (the divider and what is under it) slides over them, so
    /// they are cut off at the footer's top edge as it moves. Nothing in it takes a click of its own.
    private let clip = ClipView()
    private var leaving: [(key: String, views: [NSView], frames: [CGRect])] = []
    /// The app rows now drawn, so a change to one app (mute, a slider) is shown on its row without drawing the whole menu again.
    private(set) var appRows: [String: AppVolumeRowView] = [:]
    /// The volume slider at the top, kept so a change of volume moves its knob without drawing the menu again.
    private(set) var mainSlider: MenuSlider?
    /// The Adaptive slider now drawn, if any: where macOS's own is lined up under while the pointer is on it.
    private(set) var adaptiveSlider: AdaptiveSliderRow?
    /// A change that came while a slider was being dragged, drawn when the drag ends.
    private var deferred: SoundMenuModel?
    private var dragObserver: NSObjectProtocol?
    private var glide: (fromHeight: CGFloat, toHeight: CGFloat)?
    var isGliding: Bool { glide != nil }

    /// Draws `model`. With `animated`, when the shape changed and something was already shown, nothing jumps: it sets up a glide
    /// (driven by `step`) and returns true; the caller steps it and calls `finishGlide` at the end.
    @discardableResult
    func apply(_ model: SoundMenuModel, animated: Bool = false) -> Bool {
        // Reduce Transparency, Increase Contrast or Reduce Motion was turned on or off: everything is drawn again for it.
        let accessibility = DisplayAccessibility.current
        if accessibility != drawnFor { self.model = nil; drawnFor = accessibility; updateMaterial(accessibility) }
        let animated = animated && accessibility.animates
        if dragObserver == nil {
            dragObserver = NotificationCenter.default.addObserver(forName: .menuSliderDragEnded, object: nil, queue: .main) { [weak self] _ in
                guard let self, let pending = self.deferred else { return }
                self.deferred = nil
                self.apply(pending)
                (self.window as? SoundMenuPanel)?.contentChanged()
            }
        }
        // Only the volume or the mute changed: the knob moves (gliding when the mute did it), and nothing is drawn again.
        if let old = self.model, let slider = mainSlider {
            var same = old; same.volume = model.volume; same.muted = model.muted
            if same == model {
                self.model = model
                let position = model.muted ? 0 : model.volume
                if abs(slider.value - position) > 0.0005 {
                    if old.muted != model.muted { slider.glide(to: position) } else { slider.value = position }
                }
                return false
            }
        }
        // Something else changed while a slider is held: it is drawn when the pointer is let go.
        if MenuSlider.activeDrags > 0, let current = self.model {
            var asApps = current; asApps.apps = model.apps
            if asApps != model {
                deferred = model
                return false
            }
        }
        // Only the apps changed (and they are the same apps): show it on their rows, where a slider can glide.
        if let old = self.model, !model.apps.isEmpty, old.apps.map(\.bundleID) == model.apps.map(\.bundleID) {
            var same = old; same.apps = model.apps
            if same == model, model.apps.allSatisfy({ appRows[$0.bundleID] != nil }) {
                self.model = model
                for app in model.apps { appRows[app.bundleID]?.update(app, animated: true) }
                return false
            }
        }
        self.model = model
        appRows = [:]
        mainSlider = nil
        adaptiveSlider = nil
        setHole(nil)
        let oldHeight = size.height
        let before = shownRows
        let beforeViews = shownViews
        finishLeaving()
        clip.subviews.forEach { $0.removeFromSuperview() }
        for v in subviews where v !== material && v !== baseLift && v !== solid { v.removeFromSuperview() }   // the edge is added again at the end
        let layout = SoundMenuLayout.frames(for: model, noticeLines: model.notice.map(Self.noticeLines) ?? 2)
        size = NSSize(width: SoundMenuMetrics.width, height: layout.height)
        frame.size = size
        material.frame = bounds
        baseLift.frame = bounds
        solid.frame = bounds
        edge.frame = bounds
        groups = []
        var dividers = 0
        for row in layout.rows {
            // What this row made, by identity, not by place in the list: the block goes in BEHIND the rows already drawn, and the
            // last view in the list was then the device row above it, which every glide moved as the block (drawn over its own
            // "Listening Mode" heading, the size of the block).
            let had = Set(subviews.map(ObjectIdentifier.init))
            add(row, model)
            let made = subviews.filter { !had.contains(ObjectIdentifier($0)) }
            var key = Self.key(of: row.kind, model: model)
            if row.kind == .divider { key += "#\(dividers)"; dividers += 1 }
            groups.append(RowGroup(key: key, views: made, finalFrames: made.map(\.frame), finalRow: row.frame, fromRow: before[key]))
        }
        // The footer's own divider is told apart from the others (the one under the last row).
        if let last = groups.lastIndex(where: { $0.key.hasPrefix("divider#") }), last > 0 { groups[last].key = "footerDivider"; groups[last].fromRow = before["footerDivider"] }
        shownRows = Dictionary(groups.map { ($0.key, $0.finalRow) }, uniquingKeysWith: { a, _ in a })
        shownViews = Dictionary(groups.map { ($0.key, $0.views) }, uniquingKeysWith: { a, _ in a })
        // Rows that were there and are not now stay for the glide, cut off by the footer.
        let nowKeys = Set(groups.map(\.key))
        leaving = beforeViews.filter { !nowKeys.contains($0.key) }.map { (key: $0.key, views: $0.value, frames: $0.value.map(\.frame)) }
        addSubview(clip)
        clip.frame = bounds
        addSubview(edge)   // last, so it is drawn over everything
        invalidateIntrinsicContentSize()
        let changed = abs(oldHeight - size.height) > 0.5 || groups.contains { g in g.fromRow.map { $0 != g.finalRow } ?? true }
        guard animated, !before.isEmpty, changed, oldHeight > 0 else { glide = nil; finishLeaving(); return false }
        glide = (oldHeight, size.height)
        // Rows that are new or leaving go under the clip (same coordinates), so the footer's edge cuts them off.
        for g in groups where g.fromRow == nil { for v in g.views { clip.addSubview(v) } }
        for l in leaving { for (v, f) in zip(l.views, l.frames) { v.frame = f; clip.addSubview(v) } }
        step(0)
        return true
    }

    /// A hole over `rect` (this view's coordinates): nothing of the menu is drawn there, glass included, so the pointer goes through
    /// to the window under it (macOS's own Adaptive slider, lined up there). Nil closes it.
    func setHole(_ rect: CGRect?) {
        guard let rect else { if layer?.mask != nil { layer?.mask = nil }; return }
        wantsLayer = true
        let mask = CAShapeLayer()
        mask.frame = bounds
        let path = CGMutablePath()
        path.addRect(bounds)
        // The layer's own coordinates run up, as an unflipped view's do: the hole is turned over to match.
        let flippedLayer = layer?.isGeometryFlipped ?? false
        // The capsule's own shape, rounded ends and all: a square hole showed a box of macOS's panel round its slider.
        let r = flippedLayer ? rect : CGRect(x: rect.minX, y: bounds.height - rect.maxY, width: rect.width, height: rect.height)
        let radius = min(r.width, r.height) / 2
        path.addPath(CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil))
        mask.path = path
        mask.fillRule = .evenOdd
        layer?.mask = mask
    }

    /// What identifies a row from one drawing to the next.
    private static func key(of kind: SoundMenuLayout.RowKind, model: SoundMenuModel) -> String {
        switch kind {
        case .title: return "title"
        case .gear: return "gear"
        case .volumeSlider: return "slider"
        case .divider: return "divider"
        case .heading(let t): return "heading:\(t)"
        case .device(let i): return "device:" + (model.devices.indices.contains(i) ? model.devices[i].name : "\(i)")
        case .choice(let section, let index):
            let rows = section == AppleSoundPanel.listeningHeading ? model.listening
                : section == AppleSoundPanel.spatialHeading ? model.spatial : model.conversation
            return "choice:\(section):" + (rows.indices.contains(index) ? rows[index].title : "\(index)")
        case .app(let i): return "app:" + (model.apps.indices.contains(i) ? model.apps[i].bundleID : "\(i)")
        case .block: return "block"
        case .footer(let i): return "footer:" + (model.footerTitles.indices.contains(i) ? model.footerTitles[i] : "\(i)")
        case .notice: return "notice"
        case .adaptiveSlider: return "adaptiveSlider"
        }
    }

    /// Shows the glide `p` of the way (0 to 1): the height, the rows that were there moving from where they were, new rows fading in.
    func step(_ p: CGFloat) {
        guard let glide else { return }
        let h = glide.fromHeight + (glide.toHeight - glide.fromHeight) * p
        size = NSSize(width: SoundMenuMetrics.width, height: h)
        frame.size = size
        material.frame = bounds; baseLift.frame = bounds; solid.frame = bounds; edge.frame = bounds
        for g in groups {
            guard let from = g.fromRow else { continue }   // a new row stands where it will end up; the footer uncovers it
            let r = CGRect(x: from.minX + (g.finalRow.minX - from.minX) * p, y: from.minY + (g.finalRow.minY - from.minY) * p,
                           width: from.width + (g.finalRow.width - from.width) * p, height: from.height + (g.finalRow.height - from.height) * p)
            for (v, f) in zip(g.views, g.finalFrames) {
                if g.key == "block" { v.frame = r } else { v.frame = f.offsetBy(dx: r.minX - g.finalRow.minX, dy: r.minY - g.finalRow.minY) }
            }
        }
        // Where the footer's top edge is now: what is appearing or leaving is drawn only above it.
        if let foot = groups.first(where: { $0.key == "footerDivider" }) {
            let from = foot.fromRow ?? foot.finalRow
            let edgeY = from.minY + (foot.finalRow.minY - from.minY) * p
            clip.frame = CGRect(x: 0, y: 0, width: bounds.width, height: max(0, edgeY))
        } else {
            clip.frame = bounds
        }
    }

    private func finishLeaving() {
        for l in leaving { l.views.forEach { $0.removeFromSuperview() } }
        leaving = []
    }

    /// Puts everything where the last drawing left it.
    func finishGlide() {
        guard glide != nil else { return }
        if var g = glide { g.fromHeight = g.toHeight; glide = g }
        step(1)
        finishLeaving()
        clip.frame = bounds
        glide = nil
        invalidateIntrinsicContentSize()
    }

    private func add(_ row: SoundMenuLayout.LaidOutRow, _ model: SoundMenuModel) {
        let f = row.frame
        switch row.kind {
        case .title:
            addSubview(label("Sound", f, size: 13, weight: .bold, color: .labelColor))
        case .gear:
            addSubview(IconButton(symbol: "gearshape", size: 13, weight: .regular, tint: 0.42, added: true, label: "Beta Features", frame: f) { [weak self] in
                self?.controller?.pressGear()
            })
        case .volumeSlider:
            let slider = MenuSlider(frame: f.insetBy(dx: 0, dy: -4))
            slider.value = model.muted ? 0 : model.volume
            slider.spokenLabel = "Volume"
            slider.onChange = { [weak self] v in self?.controller?.setVolume(v) }
            mainSlider = slider
            addSubview(slider)
            let down = IconButton(symbol: "speaker.fill", size: 14.5, tint: 0.49, added: true, label: "Quieter", frame: NSRect(x: 12, y: f.minY - 1, width: 18, height: 18)) { [weak self] in
                self?.controller?.stepVolumeFromIcon(up: false)
            }
            let up = IconButton(symbol: "speaker.wave.3.fill", size: 14, tint: 0.49, added: true, label: "Louder", frame: NSRect(x: f.maxX + 4, y: f.minY - 1, width: 28, height: 18)) { [weak self] in
                self?.controller?.stepVolumeFromIcon(up: true)
            }
            addSubview(down); addSubview(up)
        case .divider:
            let d = NSView(frame: f)
            d.wantsLayer = true
            d.layer?.backgroundColor = cg(SoundText.ink(DisplayAccessibility.current.dividerAlpha))
            addSubview(d)
        case .heading(let title):
            addSubview(label(title, f, size: 12, weight: .semibold, color: .secondaryLabelColor))
        case .block:
            let b = NSView(frame: f)
            b.wantsLayer = true
            // macOS lifts the block by about 20 levels whatever is behind it, so it is added, not laid over.
            b.layer?.backgroundColor = (SoundText.isDark ? NSColor.white.withAlphaComponent(0.078) : NSColor.black.withAlphaComponent(0.05)).cgColor
            if SoundText.isDark { b.layer?.compositingFilter = "plusL" }
            addSubview(b, positioned: .above, relativeTo: baseLift.superview == nil ? material : baseLift)
        case .device(let i):
            guard model.devices.indices.contains(i) else { return }
            let d = model.devices[i]
            let rowView = DeviceRow(frame: f, device: d, expanded: d.name == model.expandedDevice,
                                    expandable: !(model.listening.isEmpty && model.spatial.isEmpty && model.conversation.isEmpty && d.name != model.expandedDevice) && d.kind.isAirPods)
            rowView.onPick = { [weak self] in self?.controller?.pickOutput(d) }
            rowView.onToggle = { [weak self] in self?.controller?.toggleExpanded(d.name) }
            addSubview(rowView)
        case .choice(let section, let index):
            let rows = rows(of: section, in: model)
            guard rows.indices.contains(index) else { return }
            let c = rows[index]
            let v = ChoiceRow(frame: f, choice: c)
            v.onPick = { [weak self] in self?.controller?.pickChoice(c) }
            addSubview(v)
        case .app(let i):
            guard model.apps.indices.contains(i) else { return }
            let app = model.apps[i]
            let v = AppVolumeRowView(frame: f, app: app)
            v.onVolume = { [weak self] value in self?.controller?.setAppVolume(bundleID: app.bundleID, value) }
            v.onToggleMute = { [weak self] in self?.controller?.toggleAppMute(bundleID: app.bundleID) }
            appRows[app.bundleID] = v
            addSubview(v)
        case .notice:
            addSubview(label(model.notice ?? "", f, size: 12, weight: .regular, color: .systemOrange, wraps: true))
        case .adaptiveSlider:
            let slider = AdaptiveSliderRow(frame: f, level: model.adaptiveLevel ?? 0.5)
            slider.onPick = { [weak self] in self?.controller?.adaptiveSliderPressed() }
            slider.onHover = { [weak self] in self?.controller?.adaptiveSliderHovered() }
            adaptiveSlider = slider
            addSubview(slider)
        case .footer(let i):
            let titles = model.footerTitles
            guard titles.indices.contains(i) else { return }
            let b = TextButton(frame: f, title: titles[i]) { [weak self] in self?.controller?.pressSettings(i) }
            addSubview(b)
        }
    }

    private func rows(of section: String, in model: SoundMenuModel) -> [AppleChoiceRow] {
        switch section {
        case AppleSoundPanel.listeningHeading: return model.listening
        case AppleSoundPanel.spatialHeading: return model.spatial
        default: return model.conversation
        }
    }

    /// How many lines (1 or 2) `text` takes as the notice draws it: a label like the one `add` makes for it, asked how tall it is
    /// at the notice's width.
    static func noticeLines(_ text: String) -> Int {
        let l = NSTextField(labelWithString: text)
        l.font = .systemFont(ofSize: 12, weight: .regular)
        l.lineBreakMode = .byWordWrapping
        l.maximumNumberOfLines = 2
        let width = SoundMenuMetrics.width - 2 * SoundMenuMetrics.sideInset
        let height = l.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: .greatestFiniteMagnitude)).height ?? 0
        return height > 1.5 * SoundMenuMetrics.noticeLineHeight ? 2 : 1
    }

    private func label(_ text: String, _ frame: CGRect, size: CGFloat, weight: NSFont.Weight, color: NSColor, wraps: Bool = false) -> NSTextField {
        let l = NSTextField(labelWithString: text)
        l.font = .systemFont(ofSize: size, weight: weight)
        l.textColor = color
        l.frame = frame
        l.lineBreakMode = wraps ? .byWordWrapping : .byTruncatingTail
        l.maximumNumberOfLines = wraps ? 2 : 1
        return l
    }
}

/// A row that lights up under the pointer and reports a click.
class HoverRow: NSView {
    var onPick: (() -> Void)?
    private var hovering = false { didSet { needsDisplay = true } }
    /// Whether the row is lit. (A press that began on the row keeps it lit while the pointer is off it, as macOS's does.)
    var isLit: Bool { hovering }
    private var pressed = false { didSet { if !pressed { dim(false) } } }
    /// The Battery menu's rows: the content (text, badge, glyph) goes to 0.8 while the button is held on the row (measured), and back
    /// to full strength the moment the pointer is dragged off it (the light stays, as the Sound menu's does).
    var dimsWhenPressed = false
    private func dim(_ on: Bool) {
        guard dimsWhenPressed else { return }
        subviews.forEach { $0.alphaValue = on ? Self.pressedAlpha : 1 }
    }
    static let pressedAlpha: CGFloat = 0.8
    var highlightable = true
    /// How much white the hovered row gets.
    var hoverAlpha: CGFloat = 0.09
    /// The highlight's corner radius.
    var cornerRadius: CGFloat = 8

    override var isFlipped: Bool { true }

    // ── VoiceOver: macOS's rows are buttons and checkboxes with a name; so are these ──
    /// What VoiceOver says for the row. Nil leaves the row out of what it reads.
    var spokenTitle: String?
    /// Whether the row is on, for a row that is a checkbox (the output in use, a chosen mode); nil for a plain button.
    var spokenIsOn: Bool?
    override func isAccessibilityElement() -> Bool { spokenTitle != nil }
    /// A row is one thing to VoiceOver: its icons and text are not read apart.
    override func accessibilityChildren() -> [Any]? { spokenTitle != nil ? [] : super.accessibilityChildren() }
    override func accessibilityRole() -> NSAccessibility.Role? { spokenIsOn == nil ? .button : .checkBox }
    override func accessibilityLabel() -> String? { spokenTitle }
    override func accessibilityValue() -> Any? { spokenIsOn.map { $0 ? 1 : 0 } }
    override func accessibilityPerformPress() -> Bool {
        guard highlightable, let onPick else { return false }
        onPick()
        return true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { hovering = highlightable }
    override func mouseExited(with event: NSEvent) { if !pressed { hovering = false } }
    override func mouseDown(with event: NSEvent) { pressed = highlightable; dim(pressed) }
    override func mouseDragged(with event: NSEvent) {
        guard pressed else { return }
        dim(bounds.contains(convert(event.locationInWindow, from: nil)))
    }
    override func mouseUp(with event: NSEvent) {
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        pressed = false
        if !inside { hovering = false }
        if highlightable, inside { onPick?() }
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard hovering else { return }
        SoundText.ink(hoverAlpha).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: cornerRadius, yRadius: cornerRadius).fill()
    }
}

/// The round badge behind an output's glyph. Its colour is resolved in the appearance the menu is in (a dynamic colour turned into a
/// layer colour where the view is built comes out in the wrong one).
final class BadgeView: NSView {
    var fill: NSColor { didSet { needsDisplay = true } }
    init(frame: NSRect, fill: NSColor) {
        self.fill = fill
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = frame.height / 2
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { effectiveAppearance.performAsCurrentDrawingAppearance { layer?.backgroundColor = fill.cgColor } }
    override func viewDidChangeEffectiveAppearance() { needsDisplay = true }
}

final class DeviceRow: HoverRow {
    var onToggle: (() -> Void)?
    private let expanded: Bool

    init(frame: NSRect, device: SoundMenuModel.Device, expanded: Bool, expandable: Bool) {
        self.expanded = expanded
        super.init(frame: frame)
        spokenTitle = device.name
        spokenIsOn = device.isSelected
        let circle = BadgeView(frame: NSRect(x: 9, y: 3, width: 26, height: 26),
                               fill: device.isSelected ? NSColor.systemBlue : SoundText.ink(dark: 0.16, light: 0.07))
        let glyph = NSImageView(frame: NSRect(x: 4, y: 4, width: 18, height: 18))
        glyph.image = symbol(SoundGlyphs.output(device.kind), size: 13, weight: .medium)
        glyph.contentTintColor = device.isSelected ? .white : SoundText.ink(0.55)
        circle.addSubview(glyph)
        addSubview(circle)

        let name = NSTextField(labelWithString: device.name)
        name.font = .systemFont(ofSize: 13)
        name.textColor = SoundText.primary
        name.lineBreakMode = .byTruncatingTail
        let hasBattery = device.battery != nil
        name.frame = NSRect(x: 41, y: hasBattery ? 1.5 : 8.5, width: 220, height: 18)
        addSubview(name)
        if let b = device.battery {
            var x: CGFloat = 41
            // The pair of buds is drawn together, with one reading, only when macOS lists one reading for them. When both buds report,
            // macOS draws each with its own, also when they say the same (measured: 100% and 100%).
            let pair = b.left != nil && b.right == nil
            // (symbol, point size, drawn width, where the percentage starts): macOS's glyphs are larger than a text-sized one.
            let readings: [(String, CGFloat, CGFloat, CGFloat, CGFloat, Int?)] = device.kind == .airpodsMax
                ? [("airpods.max", 12, 17, 1, 19, b.left ?? b.right)]   // one battery, and no case
                : pair
                ? [("airpods.pro", 12, 17, 2.85, 20.9, b.left), ("airpods.pro.gen3.chargingcase.wireless.fill", 11.5, 14, 0.4, 16.4, b.case_)]
                : [("airpods.pro.left", 11, 8, 2, 12, b.left), ("airpods.pro.right", 11, 8, 2, 12, b.right),
                   ("airpods.pro.gen3.chargingcase.wireless.fill", 11.5, 14, 0.4, 16.4, b.case_)]
            for (glyph, size, width, dx, textAt, level) in readings {
                guard let level else { continue }
                let icon = NSImageView(frame: NSRect(x: x + dx, y: 18.5, width: width, height: 14))
                icon.image = symbol(glyph, size: size)
                icon.imageScaling = .scaleNone
                icon.contentTintColor = SoundText.ink(0.5)
                addSubview(icon)
                let l = NSTextField(labelWithString: "\(level)%")
                l.font = .systemFont(ofSize: 11)
                l.textColor = .secondaryLabelColor
                l.sizeToFit()
                l.frame.origin = NSPoint(x: x + textAt, y: 17.5)
                addSubview(l)
                x += textAt + l.frame.width + 6
            }
        }
        if expandable {
            let chev = IconButton(symbol: "chevron.down", size: 11, weight: .regular, tint: 0.4, frame: NSRect(x: 268, y: 3, width: 26, height: 26)) { [weak self] in self?.onToggle?() }
            addSubview(chev)
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }
}

/// Adaptive Audio's slider, drawn where macOS's own menu has it, its knob at macOS's level. macOS's slider can be read (where its knob
/// is drawn) but not set from outside (measured: no Accessibility value or action, and events sent to Control Center do not move it),
/// so a click here opens macOS's own Sound menu, where it is dragged.
final class AdaptiveSliderRow: HoverRow {

    private typealias M = SoundMenuMetrics
    var level: Double { didSet { needsDisplay = true; knob.frame = knobFrame } }
    /// The pointer came onto the slider: macOS's own is put under it.
    var onHover: (() -> Void)?
    /// While macOS's own slider is under the hole cut over this one, Anode's knob is not drawn: the hole is a point inside the capsule
    /// and the knob is its full height, so a strip of it would show above and below the hole where it sat.
    var macOSSliderUnder = false { didSet { knob.isHidden = macOSSliderUnder } }
    var knobIsShown: Bool { !knob.isHidden }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        onHover?()
    }
    private let knob = NSImageView()

    init(frame: NSRect, level: Double) {
        self.level = min(1, max(0, level))
        super.init(frame: frame)
        hoverAlpha = 0   // a slider is not a row that lights up
        spokenTitle = "Adaptive Audio level"
        knob.image = ListeningGlyphs.image(for: "Adaptive") ?? symbol(SoundGlyphs.choice("Adaptive"), size: 12)
        knob.imageScaling = .scaleProportionallyDown
        knob.wantsLayer = true
        knob.layer?.cornerRadius = M.adaptiveSliderKnobSize.height / 2
        knob.layer?.backgroundColor = NSColor.white.cgColor   // macOS's knob: a white pill, its glyph black, in either appearance
        knob.contentTintColor = .black
        addSubview(knob)
        knob.frame = knobFrame
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Where the knob is drawn: its middle between the end icons' inner edges, `level` of the way.
    var knobFrame: CGRect {
        let start = M.adaptiveSliderLeftIconX + M.adaptiveSliderIconSize, end = M.adaptiveSliderRightIconX
        let x = start + CGFloat(min(1, max(0, level))) * (end - start)
        let s = M.adaptiveSliderKnobSize
        return CGRect(x: x - s.width / 2, y: (bounds.height - s.height) / 2, width: s.width, height: s.height)
    }

    /// macOS's capsule, which the end icons and the knob sit in: as tall as the knob, in the middle of the row.
    var trackFrame: CGRect {
        let h = M.adaptiveSliderKnobSize.height
        return CGRect(x: M.adaptiveSliderTrackX, y: (bounds.height - h) / 2, width: M.adaptiveSliderTrackWidth, height: h)
    }

    override func accessibilityValue() -> Any? { "\(Int((min(1, max(0, level)) * 100).rounded()))%" }

    /// Every press on the slider is the slider's, the knob's too: the knob is a picture over the row, and a press on it went to the
    /// picture, which kept it (the slider did nothing when its knob was pressed or dragged).
    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = superview.map { convert(point, from: $0) } ?? point
        return bounds.contains(local) ? self : nil
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let track = trackFrame, icon = M.adaptiveSliderIconSize
        // The capsule: a little lighter than the block it is on (dark), a little darker (light).
        SoundText.ink(dark: 0.10, light: 0.06).setFill()
        NSBezierPath(roundedRect: track, xRadius: track.height / 2, yRadius: track.height / 2).fill()
        // The end icons, inside it: less of the world on the left, all of it on the right, as macOS's.
        for (name, x) in [("circle.dotted", M.adaptiveSliderLeftIconX), ("circle", M.adaptiveSliderRightIconX)] {
            guard let image = symbol(name, size: icon, weight: .medium) else { continue }
            let tinted = image.copy() as! NSImage
            tinted.lockFocus(); SoundText.ink(dark: 0.9, light: 0.75).set(); NSRect(origin: .zero, size: tinted.size).fill(using: .sourceAtop); tinted.unlockFocus()
            tinted.draw(in: NSRect(x: x, y: track.midY - icon / 2, width: icon, height: icon))
        }
    }
}

final class ChoiceRow: HoverRow {
    init(frame: NSRect, choice: AppleChoiceRow) {
        super.init(frame: frame)
        highlightable = choice.enabled
        spokenTitle = choice.title
        spokenIsOn = choice.isOn
        if choice.isOn {
            let check = NSImageView(frame: NSRect(x: 13.35, y: 3.9, width: 18, height: 18))
            check.image = symbol("checkmark", size: 13, weight: .semibold)
            check.contentTintColor = .labelColor
            addSubview(check)
        }
        let glyph = NSImageView(frame: NSRect(x: 42, y: 4, width: 20, height: 20))
        glyph.image = ListeningGlyphs.image(for: choice.title) ?? symbol(SoundGlyphs.choice(choice.title), size: 14)
        glyph.imageScaling = .scaleNone
        if SoundText.isDark { glyph.wantsLayer = true; glyph.layer?.compositingFilter = "plusL" }   // added to what is behind, as macOS's are
        glyph.contentTintColor = NSColor.white.withAlphaComponent(choice.enabled ? 0.30 : 0.16)
        addSubview(glyph)
        let l = NSTextField(labelWithString: choice.title)
        l.font = .systemFont(ofSize: 13)
        l.textColor = choice.enabled ? SoundText.primary : SoundText.ink(0.3)
        l.frame = NSRect(x: 67, y: 5.5, width: 220, height: 18)
        addSubview(l)
    }

    required init?(coder: NSCoder) { fatalError("not used") }
}

final class TextButton: HoverRow {
    /// macOS's highlight on these rows reaches to 6 pt from the panel's edges (the text stays where it is), is 2 pt taller than
    /// the row, and is brighter than the one on the output rows (all measured).
    /// `textOffset` moves the text without moving the highlight.
    init(frame: NSRect, title: String, textOffset: CGPoint = .zero, action: @escaping () -> Void) {
        super.init(frame: frame.insetBy(dx: -6, dy: -1))
        onPick = action
        spokenTitle = title
        hoverAlpha = 0.16
        let l = NSTextField(labelWithString: title)
        l.font = .systemFont(ofSize: 13)
        l.textColor = SoundText.primary
        l.frame = NSRect(x: 6 + textOffset.x, y: 2 + textOffset.y, width: frame.width, height: 18)
        addSubview(l)
    }

    required init?(coder: NSCoder) { fatalError("not used") }
}

/// The mute button of an app row: the speaker with its level in thirds, like the one in the menu bar, or slashed while muted.
final class MuteButton: NSView {
    private let image = NSImageView()
    var onPress: (() -> Void)?
    /// What VoiceOver says for the button ("Mute Safari").
    var spokenLabel: String?
    override func isAccessibilityElement() -> Bool { spokenLabel != nil }
    override func accessibilityChildren() -> [Any]? { spokenLabel != nil ? [] : super.accessibilityChildren() }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { spokenLabel }
    override func accessibilityPerformPress() -> Bool { onPress?(); return onPress != nil }
    init(frame: NSRect, symbol: String, tint: CGFloat) {
        super.init(frame: frame)
        image.frame = bounds
        image.imageScaling = .scaleProportionallyDown
        addSubview(image)
        set(symbol: symbol, tint: tint)
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    func set(symbol name: String, tint: CGFloat) {
        image.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12, weight: .regular))
        image.contentTintColor = SoundText.ink(tint)
    }
    override func mouseDown(with event: NSEvent) { onPress?() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// One app of the "Apps" section, on one line as tall as an output row: its icon (hover for its name), a mute button showing the
/// level, a slider from 0 to 100 %, and the percentage. The icon and the sound line share one centre.
final class AppVolumeRowView: NSView {
    var onVolume: ((Double) -> Void)?
    var onToggleMute: (() -> Void)?
    let bundleID: String
    private let icon: NSImageView
    private let muteButton: MuteButton
    private let slider: MenuSlider
    private let percent: NSTextField

    override var isFlipped: Bool { true }

    init(frame: NSRect, app: AppVolumeRow) {
        bundleID = app.bundleID
        icon = NSImageView(frame: NSRect(x: 9, y: 3, width: 26, height: 26))
        muteButton = MuteButton(frame: NSRect(x: 41, y: 7, width: 20, height: 18), symbol: app.muteSymbol, tint: 0.5)
        slider = MenuSlider(frame: NSRect(x: 65, y: 4, width: frame.width - 65 - 46, height: 24))   // room round the knob for its shadow
        percent = NSTextField(labelWithString: "")
        super.init(frame: frame)
        icon.image = Self.icon(for: app.bundleID)
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.toolTip = app.name   // the name is only the tooltip: the row has no room, and the icon says which app it is
        addSubview(icon)
        muteButton.onPress = { [weak self] in self?.onToggleMute?() }
        addSubview(muteButton)
        slider.compact = true
        slider.onChange = { [weak self] v in
            self?.onVolume?(v)
            self?.percent.stringValue = AppVolumeRow(bundleID: "", name: "", volume: v, muted: false).percentText
        }
        addSubview(slider)
        percent.font = .systemFont(ofSize: 11)
        percent.alignment = .right
        percent.frame = NSRect(x: frame.width - 46 + 4, y: 9, width: 38, height: 14)
        addSubview(percent)
        update(app, animated: false)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Shows `app`'s state. Muting glides the knob to zero and unmuting glides it back, rather than jumping.
    func update(_ app: AppVolumeRow, animated: Bool) {
        icon.alphaValue = app.muted ? 0.55 : 1
        icon.toolTip = app.name
        muteButton.set(symbol: app.muteSymbol, tint: app.muted ? 0.8 : 0.5)
        slider.dimmed = app.muted
        slider.spokenLabel = "\(app.name) volume"
        muteButton.spokenLabel = app.muted ? "Unmute \(app.name)" : "Mute \(app.name)"
        if abs(slider.value - app.sliderPosition) > 0.0005 {
            if animated { slider.glide(to: app.sliderPosition) } else { slider.value = app.sliderPosition }
        }
        percent.stringValue = app.muted ? "Muted" : app.percentText
        percent.textColor = SoundText.ink(app.muted ? 0.4 : 0.55)
    }

    /// The app's own icon, or the generic one when it cannot be found.
    private static func icon(for bundleID: String) -> NSImage {
        // An app that is a bare executable is named by its path: its icon is its running app's.
        if let path = LooseApp.executablePath(from: bundleID),
           let icon = NSWorkspace.shared.runningApplications.first(where: { $0.executableURL?.path == path })?.icon { return icon }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) { return NSWorkspace.shared.icon(forFile: url.path) }
        return NSWorkspace.shared.icon(for: .applicationBundle)
    }
}

final class IconButton: NSView {
    private let action: () -> Void

    /// `added`: drawn added to what is behind it, as macOS draws its secondary icons (about the same lift on any backdrop).
    /// What VoiceOver says for the button.
    private let spokenLabel: String?
    override func isAccessibilityElement() -> Bool { spokenLabel != nil }
    override func accessibilityChildren() -> [Any]? { spokenLabel != nil ? [] : super.accessibilityChildren() }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { spokenLabel }
    override func accessibilityPerformPress() -> Bool { action(); return true }

    init(symbol name: String, size: CGFloat = 12, weight: NSFont.Weight = .semibold, tint: CGFloat = 0.6, added: Bool = false,
         label: String? = nil, frame: NSRect, action: @escaping () -> Void) {
        self.action = action
        self.spokenLabel = label
        super.init(frame: frame)
        let v = NSImageView(frame: bounds)
        v.image = symbol(name, size: size, weight: weight)
        v.contentTintColor = SoundText.ink(tint)
        v.imageScaling = .scaleProportionallyDown
        if added, SoundText.isDark { v.wantsLayer = true; v.layer?.compositingFilter = "plusL" }
        addSubview(v)
    }

    required init?(coder: NSCoder) { fatalError("not used") }
    override func mouseDown(with event: NSEvent) { action() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The glass bubble a held slider knob becomes, drawn as macOS 27's: a dark ring, a clear body a little lighter than what is
/// behind it, a bright rim along the top and bottom edges, light gathered at the top and the bottom and less in the middle, and
/// the track showing through. (Measured on macOS's own lens: body about 90 against 72 behind, rim about 140, ring about 36.)
final class LensView: NSView {
    enum Shape: Equatable {
        case pressed(scale: CGFloat)
        case releasing(scale: CGFloat, ring: CGFloat, knob: CGFloat)
    }
    var shape: Shape = .pressed(scale: 1) { didSet { if shape != oldValue { needsDisplay = true } } }
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }   // the slider under it takes the mouse

    override func draw(_ dirtyRect: NSRect) {
        let scale: CGFloat, ring: CGFloat, knob: CGFloat
        switch shape {
        case .pressed(let s): scale = s; ring = 1; knob = 0
        case .releasing(let s, let r, let k): scale = s; ring = r; knob = k
        }
        // Anchored at the top left: it grows out toward the lower right (macOS's does).
        let box = NSRect(x: 0, y: 0, width: bounds.width * scale, height: bounds.height * scale)
        guard box.width > 2, box.height > 2 else { return }
        let outer = NSBezierPath(roundedRect: box, xRadius: box.height * 0.5, yRadius: box.height * 0.5)
        let ctx = NSGraphicsContext.current
        ctx?.saveGraphicsState()
        outer.addClip()
        NSColor(white: 1, alpha: 0.085 * ring).setFill(); box.fill()
        // Light gathers at the top and the bottom edge, and is least in the middle.
        NSGradient(colorsAndLocations: (NSColor(white: 1, alpha: 0.09 * ring), 0), (NSColor(white: 0, alpha: 0.03 * ring), 0.38),
                   (NSColor(white: 0, alpha: 0.03 * ring), 0.62), (NSColor(white: 1, alpha: 0.09 * ring), 1))?.draw(in: box, angle: 90)
        // (The track is seen through the glass: the slider's own track is under it, so nothing is added for it.)
        // The bright rim, strongest along the top and the bottom, almost none at the sides.
        let rim = NSBezierPath(rect: box)
        rim.append(NSBezierPath(roundedRect: box.insetBy(dx: 1.3, dy: 1.3), xRadius: box.height * 0.5 - 1.3, yRadius: box.height * 0.5 - 1.3))
        rim.windingRule = .evenOdd
        ctx?.saveGraphicsState(); rim.addClip()
        NSGradient(colorsAndLocations: (NSColor(white: 1, alpha: 0.55 * ring), 0), (NSColor(white: 1, alpha: 0.06 * ring), 0.22),
                   (NSColor(white: 1, alpha: 0.0), 0.5), (NSColor(white: 1, alpha: 0.06 * ring), 0.78), (NSColor(white: 1, alpha: 0.55 * ring), 1))?.draw(in: box, angle: 90)
        ctx?.restoreGraphicsState()
        // Letting go: the solid knob comes in over it.
        if knob > 0 {
            NSColor(white: 0.89, alpha: knob).setFill()
            let k = box.insetBy(dx: box.width * 0.115, dy: box.height * 0.125)
            NSBezierPath(roundedRect: k, xRadius: k.height * 0.47, yRadius: k.height * 0.47).fill()
        }
        ctx?.restoreGraphicsState()
        // The thin dark ring round the glass.
        if ring > 0 {
            NSColor(white: 0, alpha: 0.6 * ring).setStroke()
            let line = NSBezierPath(roundedRect: box.insetBy(dx: 0.5, dy: 0.5), xRadius: box.height * 0.5 - 0.5, yRadius: box.height * 0.5 - 0.5)
            line.lineWidth = 1
            line.stroke()
        }
    }
}

/// The volume slider: a rounded track filled up to a round handle.
extension Notification.Name { static let menuSliderDragEnded = Notification.Name("dev.anode.menuSliderDragEnded") }

final class MenuSlider: NSView {
    /// Where the knob is meant to be. It is drawn at `shown`, which follows it at once, or glides after it (`glide(to:)`).
    var value: Double = 0 { didSet { if glideTimer == nil { shown = value }; needsDisplay = true } }
    private var shown: Double = 0 { didSet { positionLens() } }
    private var glideFrom = 0.0
    private var glideStart: CFTimeInterval = 0
    private var glideTimer: Timer?

    /// Moves the knob to `target` the way macOS's things move (the curve of `SoundMenuMotion`), instead of jumping.
    func glide(to target: Double, progress: @escaping (Double) -> Double = SoundMenuMotion.progress(at:),
               settle: Double = SoundMenuMotion.settleSeconds) {
        glideTimer?.invalidate()
        glideFrom = shown
        glideStart = CACurrentMediaTime()
        let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] t in
            guard let self else { t.invalidate(); return }
            let elapsed = CACurrentMediaTime() - self.glideStart
            if elapsed >= settle {
                t.invalidate(); self.glideTimer = nil; self.shown = self.value
            } else {
                self.shown = self.glideFrom + (self.value - self.glideFrom) * progress(elapsed)
            }
            self.needsDisplay = true
        }
        RunLoop.main.add(timer, forMode: .common)
        glideTimer = timer
        value = target
    }

    private func stopGlide() { glideTimer?.invalidate(); glideTimer = nil; shown = value }
    var onChange: ((Double) -> Void)?

    // ── VoiceOver: a slider with a name and a value, which it can step up and down ──
    /// What VoiceOver says for the slider ("Volume"). Nil leaves it out.
    var spokenLabel: String?
    /// The value as VoiceOver says it; the percentage of the track when not given.
    var spokenValue: (() -> String)?
    override func isAccessibilityElement() -> Bool { spokenLabel != nil }
    override func accessibilityRole() -> NSAccessibility.Role? { .slider }
    override func accessibilityLabel() -> String? { spokenLabel }
    override func accessibilityValue() -> Any? { spokenValue?() ?? "\(Int((value * 100).rounded())) percent" }
    override func accessibilityPerformIncrement() -> Bool { nudge(0.05) }
    override func accessibilityPerformDecrement() -> Bool { nudge(-0.05) }
    private func nudge(_ step: Double) -> Bool {
        let v = min(1, max(0, value + step))
        value = v
        onChange?(v); onEnd?(v)
        return true
    }
    /// The pointer was let go, with the value the knob ended on (for a setting that is written once, not on every step of a drag).
    var onEnd: ((Double) -> Void)?
    /// The slider of an app row: the same drawing as the volume slider, smaller, and dimmed while that app is muted.
    var compact = false { didSet { needsDisplay = true } }
    var dimmed = false { didSet { needsDisplay = true } }
    private var thumb: CGFloat { compact ? 14 : 20 }
    private var knobHeight: CGFloat { compact ? 12 : 16 }

    // ── The lens: held, macOS 27's knob becomes a glass bubble, bigger than the knob, with the track showing through ──
    private var lens: LensView?
    private var lensTimer: Timer?
    private var lensStart: CFTimeInterval = 0
    /// True while the knob is held; the lens itself outlives it for the moment it takes to turn back into the knob.
    private(set) var lensVisible = false
    var lensFrame: NSRect { lens?.frame ?? .zero }
    /// The lens is as much bigger than the knob as macOS's (26 x 20.5 against 20 x 16 on the main slider).
    private var lensFactor: CGSize { CGSize(width: LensMotion.heldSize.width / 20, height: LensMotion.heldSize.height / 16) }

    private func lensRect() -> NSRect {
        let w = thumb * lensFactor.width, h = knobHeight * lensFactor.height
        let centre = CGFloat(shown) * (bounds.width - thumb) + thumb / 2
        return NSRect(x: centre - w / 2, y: bounds.midY - h / 2, width: w, height: h)
    }

    private func positionLens() { if let lens { lens.frame = lensRect() } }

    private func showLens() {
        lensTimer?.invalidate()
        lens?.removeFromSuperview()
        let view = LensView(frame: lensRect())
        view.shape = .pressed(scale: LensMotion.startScale)
        addSubview(view)
        lens = view
        lensVisible = true
        needsDisplay = true
        runLens(from: CACurrentMediaTime()) { [weak self] t in
            guard let self, let view = self.lens else { return false }
            let scale = LensMotion.pressScale(at: t)
            view.shape = .pressed(scale: scale)
            return !LensMotion.isGrown(at: t)
        }
    }

    private func hideLens() {
        guard lensVisible, lens != nil else { return }
        lensVisible = false
        runLens(from: CACurrentMediaTime()) { [weak self] t in
            guard let self, let view = self.lens else { return false }
            if LensMotion.isReleased(at: t) {
                view.removeFromSuperview(); self.lens = nil; self.needsDisplay = true
                return false
            }
            let r = LensMotion.release(at: t)
            view.shape = .releasing(scale: r.scale, ring: r.ring, knob: r.knob)
            return true
        }
    }

    /// Calls `step` (with the seconds since `start`) at 120 Hz until it says to stop.
    private func runLens(from start: CFTimeInterval, _ step: @escaping (TimeInterval) -> Bool) {
        lensTimer?.invalidate()
        lensStart = start
        _ = step(0)
        let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] t in
            guard let self else { t.invalidate(); return }
            if !step(CACurrentMediaTime() - self.lensStart) { t.invalidate(); if self.lensTimer === t { self.lensTimer = nil } }
        }
        RunLoop.main.add(timer, forMode: .common)
        lensTimer = timer
    }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let trackH: CGFloat = compact ? 4 : 6, knobH = knobHeight
        let track = NSRect(x: 0, y: bounds.midY - trackH / 2, width: bounds.width, height: trackH)
        SoundText.ink(dark: dimmed ? 0.08 : 0.13, light: dimmed ? 0.04 : 0.057).setFill()
        NSBezierPath(roundedRect: track, xRadius: trackH / 2, yRadius: trackH / 2).fill()
        let x = CGFloat(shown) * (bounds.width - thumb)
        var filled = track; filled.size.width = x + thumb / 2
        // Under the lens the track is the glass's own (its band): the filled part stops where the lens begins.
        if let lens { filled.size.width = max(0, min(filled.size.width, lens.frame.minX - track.minX)) }
        SoundText.ink(dimmed ? 0.16 : 0.33).setFill()
        NSBezierPath(roundedRect: filled, xRadius: trackH / 2, yRadius: trackH / 2).fill()
        // While the knob is held it is the glass lens (a view over this one) and the solid knob is not drawn.
        if lens != nil { return }
        // macOS's knob is a rounded shape (20 wide and 16 tall for the main slider), not a circle.
        // On light glass the knob is white with a soft shadow (measured: 255 against 233 for the grey it was); on dark, 0.89 without.
        let knob = NSBezierPath(roundedRect: NSRect(x: x, y: bounds.midY - knobH / 2, width: thumb, height: knobH),
                                xRadius: knobH * 0.47, yRadius: knobH * 0.47)
        if SoundText.isDark {
            NSColor(white: dimmed ? 0.62 : 0.89, alpha: 1).setFill()
            knob.fill()
        } else {
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = NSColor(white: 0, alpha: compact ? 0.22 : 0.28)
            shadow.shadowBlurRadius = compact ? 2 : 3
            shadow.shadowOffset = NSSize(width: 0, height: 1)   // this view is flipped: positive is down
            shadow.set()
            NSColor(white: dimmed ? 0.85 : 1, alpha: 1).setFill()
            knob.fill()
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    /// How many sliders are being dragged. While any is, the menu is not drawn again (that would replace the slider under the
    /// pointer and end the drag); what changed is drawn when the pointer is let go.
    private(set) static var activeDrags = 0
    static func dragBegan() { activeDrags += 1 }
    static func dragEnded() {
        activeDrags = max(0, activeDrags - 1)
        if activeDrags == 0 { NotificationCenter.default.post(name: .menuSliderDragEnded, object: nil) }
    }
    private var dragging = false

    override func mouseDown(with event: NSEvent) {
        if dragging { endDrag() }   // a press with no release before it: put the pointer settings back first
        stopGlide()
        dragging = true
        Self.dragBegan()
        showLens()
        // Pressed on the track, away from the knob: the knob slides to the press (macOS's does), instead of jumping.
        let far = abs(target(for: event) - shown) * Double(bounds.width - thumb) > Double(thumb) / 2
        move(to: event, gliding: far)
    }
    override func mouseDragged(with event: NSEvent) { move(to: event, gliding: glideTimer != nil) }
    override func mouseUp(with event: NSEvent) { endDrag() }
    private func endDrag() {
        guard dragging else { return }
        dragging = false
        hideLens()
        onEnd?(value)
        Self.dragEnded()
    }
    override func viewWillMove(toSuperview newSuperview: NSView?) {
        if newSuperview == nil { endDrag() }   // taken out mid-drag: the drag is over
        super.viewWillMove(toSuperview: newSuperview)
    }

    private func target(for event: NSEvent) -> Double {
        let x = convert(event.locationInWindow, from: nil).x
        return min(1, max(0, Double((x - thumb / 2) / (bounds.width - thumb))))
    }

    private func move(to event: NSEvent, gliding: Bool = false) {
        let target = target(for: event)
        if gliding {
            glide(to: target, progress: LensMotion.clickGlideProgress(at:), settle: LensMotion.clickGlideSettle)
        } else {
            value = target
        }
        // The knob first: drawn now and sent to the screen now. Changing the volume is a call into the audio system, and a drawing
        // that waited for the end of this event (after it) showed the knob a step behind the pointer.
        displayIfNeeded()
        CATransaction.flush()
        onChange?(target)
    }
}

/// How the app builds the Sound menu. Nothing of it runs until its setting is on (Beta Features).
enum SoundMenuRuntime {

    /// The menu over the real Mac.
    static func live(settings: Settings = .shared, driver: SystemPanelDriving = SystemPanelDriver(),
                     openBetaFeatures: @escaping () -> Void = {}) -> SoundMenuController {
        make(settings: settings, outputs: CoreAudioOutputs(), driver: driver, statusBar: SystemStatusBarHost(),
             native: NativeMenuExtraIcon.sound(), panel: SoundMenuPanel(), openBetaFeatures: openBetaFeatures)
    }

    static func make(settings: Settings, outputs: AudioOutputs, driver: SystemPanelDriving, statusBar: StatusItemHosting,
                     native: NativeIconHosting, panel: SoundMenuPanel, openBetaFeatures: @escaping () -> Void = {}) -> SoundMenuController {
        let controller = SoundMenuController(settings: settings, outputs: outputs, driver: driver,
                                             batteries: currentAccessoryBatteries, accessibility: { AXIsProcessTrusted() },
                                             statusBar: statusBar, presenter: panel, native: native, openBetaFeatures: openBetaFeatures)
        panel.controller = controller
        controller.start()
        return controller
    }
}

/// A view that only cuts off what is in it: it answers no click itself, and passes them to what is under it.
final class ClipView: NSView {
    override var isFlipped: Bool { true }
    override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true; layer?.masksToBounds = true }
    required init?(coder: NSCoder) { fatalError("not used") }
    override func hitTest(_ point: NSPoint) -> NSView? { let v = super.hitTest(point); return v === self ? nil : v }
}

/// The hairline around the panel. It draws and answers no clicks.
final class EdgeView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
