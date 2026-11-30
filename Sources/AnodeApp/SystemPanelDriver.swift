import AppKit
import ApplicationServices
import PowerKit
import ScreenCaptureKit

// ── Using macOS's own Sound and Battery panels, unseen ──────────────────────
//
// The order of the steps and what they report is `SystemPanelPress` (PowerKit, tested). This file carries the steps out
// through Accessibility and nothing else: it finds macOS's menu bar item, presses it, moves the panel that opens to the left
// of the screen the moment it exists, reads or presses a row, closes the panel, and keeps a still picture of the idle icon
// over macOS's icon while all that goes on (macOS lights the icon while its panel is open).
//
// Facts it relies on, all measured on macOS 27:
//   • macOS's menu bar items belong to `com.apple.MenuBarAgent` (`AXExtrasMenuBar`); their panels are windows of
//     `com.apple.controlcenter` with subrole `AXSystemDialog`, 522 x 1102 pt, mostly transparent.
//   • The window's position can be set, and the change holds; pressing a row works while it is off the screen.
//   • A refusal is a separate window of Control Center, subrole `AXDialog`, with an OK button.
//   • Pressing a row and closing the panel at once still applies the change.

/// What the controller needs from the live driver; tests give it a fake.
protocol SystemPanelDriving: AnyObject {
    /// Runs one job and reports once. Jobs run one at a time, in the order they were given.
    func run(_ kind: SystemPanelKind, job: SystemPanelPress.Job, done: @escaping (SystemPanelOutcome) -> Void)
    /// Forgets every job waiting, and ends the one running: macOS's panel is closed and the cover over its icon comes down.
    func cancelAll()
    /// A panel of macOS's own that the person opened (not one of Anode's reads) is closed, and so is the volume pill if it is up: macOS
    /// closes one menu bar menu for the next, and an Anode menu opening in place of a click macOS never saw has to do that part itself.
    func closePanelOpenedByPerson()
    /// Opens macOS's own panel for the person, where it is and as it is (nothing covers it or moves it): for what only it can do,
    /// such as dragging Adaptive Audio's slider.
    func showPanelToPerson(_ kind: SystemPanelKind)
    /// Adaptive Audio's slider (see `AdaptiveSliderAlignment`): opens macOS's Sound panel and moves it so its slider's left end icon
    /// lies on `leftIcon` (top-left global points), under a still picture of `cover` with `hole` left out of it. Reports whether it
    /// is in place.
    func armAdaptiveSlider(leftIcon: CGRect, cover: CGRect, hole: CGRect, done: @escaping (Bool) -> Void)
    /// Puts it away: the level macOS's knob is at, then macOS's panel closed and the pictures down. Nil when it was not out.
    @discardableResult func disarmAdaptiveSlider() -> Double?
    /// Whether macOS's panel is still open under the slider (a click anywhere else closes it).
    var adaptiveSliderPanelOpen: Bool { get }
    /// Whether macOS's panel is free (no reading or press of Anode's using it): the slider is put under Anode's only then.
    var panelIsFree: Bool { get }
}

extension SystemPanelDriving {
    func closePanelOpenedByPerson() {}
    func showPanelToPerson(_ kind: SystemPanelKind) {}
    func armAdaptiveSlider(leftIcon: CGRect, cover: CGRect, hole: CGRect, done: @escaping (Bool) -> Void) { done(false) }
    @discardableResult func disarmAdaptiveSlider() -> Double? { nil }
    var adaptiveSliderPanelOpen: Bool { false }
    var panelIsFree: Bool { true }
}

/// Whether a still picture of macOS's icon is over the icon now. A click on the icon then lands on that picture, and the click
/// handler (which runs on another thread) must still take it for a click on the icon.
final class CoverPresence {
    static let shared = CoverPresence()
    private let lock = NSLock()
    private var count = 0
    var isCovered: Bool { lock.lock(); defer { lock.unlock() }; return count > 0 }
    func shown() { lock.lock(); count += 1; lock.unlock() }
    func hidden() { lock.lock(); count = max(0, count - 1); lock.unlock() }
}

/// A still picture of part of the screen, shown over the live thing it is a picture of. Over macOS's icon it hides the lit look
/// the icon takes while macOS's panel is open; over the place macOS's panel first appears it hides that panel's first frames
/// (it opens where the person's own menu is about to be, and is moved off the screen a moment later).
final class IconCover {

    private let level: Int
    private let tag: String

    /// `level` is the window level it is shown at.
    init(level: Int, tag: String = "") { self.level = level; self.tag = tag }

    private var window: NSWindow?
    private var image: NSImage?
    private var imageFrame = CGRect.zero
    private var takenAt = Date.distantPast

    /// The rect, in whole points (top-left global), the picture covers: the icon with room each side for the pill macOS lights
    /// round it (measured at 120 fps: a narrower cover left the pill's edges showing for three frames), as tall as the pill.
    static func rect(for frame: CGRect) -> CGRect { IconCoverGeometry.rect(for: frame) }

    /// Takes the idle picture, unless one of the same place is under `maxAge` seconds old. Needs Screen Recording; without
    /// it there is no picture and no cover, and the icon shows its lit look for a moment.
    func prepare(frame: CGRect, maxAge: TimeInterval = 5, exact: Bool = false, leavingOut: Set<CGWindowID> = []) async {
        var cover = exact ? frame : Self.rect(for: frame)
        // Never a picture of a place off the screen: it would come out shorter than its window and be stretched over it.
        if let main = NSScreen.screens.first { cover = cover.intersection(CGRect(origin: .zero, size: main.frame.size)) }
        guard !cover.isNull, !cover.isEmpty else { image = nil; return }
        if imageFrame == cover, Date().timeIntervalSince(takenAt) < maxAge, image != nil { return }
        guard ScreenRecordingAccess.isGranted, #available(macOS 14.0, *) else { image = nil; return }
        // The picture must be what is on the screen. ScreenCaptureKit's picture of the bar is lighter than the bar toward its lower
        // edge (measured: 145 against 122 at the bottom rows, whatever the configuration), which showed as a patch round the icon.
        // The display's own image of the rect is exact (measured: identical rows). Only when nothing is left out of it.
        if leavingOut.isEmpty, let shot = Self.displayImage(of: cover) {
            image = NSImage(cgImage: shot, size: cover.size)
            imageFrame = cover
            takenAt = Date()
            return
        }
        guard let (band, origin, scale) = await BarPictures.captureBand(of: cover, height: cover.maxY + 2, leavingOut: leavingOut) else {
            image = nil; return
        }
        let crop = CGRect(x: (cover.minX - origin.x) * scale, y: (cover.minY - origin.y) * scale,
                          width: cover.width * scale, height: cover.height * scale)
        guard let cut = band.cropping(to: crop) else { image = nil; return }
        image = NSImage(cgImage: cut, size: cover.size)
        imageFrame = cover
        takenAt = Date()
    }

    /// What the first display shows in `rect` (top-left global points), as the display itself composes it. The symbol is looked up
    /// by name: the call is not offered to new code any more, but is still there, and nil here sends the caller to ScreenCaptureKit.
    static func displayImage(of rect: CGRect) -> CGImage? {
        typealias Capture = @convention(c) (UInt32, CGRect) -> Unmanaged<CGImage>?
        guard let handle = dlopen(nil, RTLD_NOW), let symbol = dlsym(handle, "CGDisplayCreateImageForRect") else { return nil }
        let capture = unsafeBitCast(symbol, to: Capture.self)
        guard let shot = capture(CGMainDisplayID(), rect)?.takeRetainedValue(), shot.width > 0, shot.height > 0 else { return nil }
        return shot
    }

    /// `hole` (top-left global points): a part left out of the picture, where what is under it shows (macOS's Adaptive slider, under
    /// Anode's).
    func show(hole: CGRect? = nil) {
        guard let image, imageFrame != .zero, let screen = NSScreen.screens.first else { return }
        let r = NSRect(x: imageFrame.minX, y: screen.frame.height - imageFrame.minY - imageFrame.height,
                       width: imageFrame.width, height: imageFrame.height)
        let w = window ?? NSWindow(contentRect: r, styleMask: [.borderless], backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.ignoresMouseEvents = true
        w.canHide = false   // opening it must not un-hide Anode (see `ClipboardPanel`)
        w.isReleasedWhenClosed = false
        w.animationBehavior = .none   // a window that zooms in is a visible change in itself
        // Over macOS's own menu bar items (measured): one level under the shielding level.
        w.level = NSWindow.Level(rawValue: level)
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        let view = NSImageView(frame: NSRect(origin: .zero, size: r.size))
        view.image = image
        view.imageScaling = .scaleAxesIndependently
        if let hole {
            // The picture with a hole: an even-odd mask of the whole view and the hole (the view's own coordinates run up).
            view.wantsLayer = true
            let local = CGRect(x: hole.minX - imageFrame.minX, y: imageFrame.maxY - hole.maxY, width: hole.width, height: hole.height)
            let path = CGMutablePath(); path.addRect(view.bounds)
            let radius = min(local.width, local.height) / 2   // the slider's capsule, rounded ends and all
            path.addPath(CGPath(roundedRect: local, cornerWidth: radius, cornerHeight: radius, transform: nil))
            let mask = CAShapeLayer(); mask.path = path; mask.fillRule = .evenOdd
            view.layer?.mask = mask
        }
        w.contentView = view
        w.setFrame(r, display: false)
        w.orderFrontRegardless()
        // Drawn and sent to the window server NOW: the next thing the driver does is a call into another process that blocks
        // this thread, and a picture that only appears after it is no cover at all.
        w.displayIfNeeded()
        CATransaction.flush()
        window = w
        if !isUp { isUp = true; CoverPresence.shared.shown() }
    }

    /// Whether a picture was taken (`prepare`): without one, `show` shows nothing.
    var hasPicture: Bool { image != nil && imageFrame != .zero }

    func hide() {
        window?.orderOut(nil)
        if isUp { isUp = false; CoverPresence.shared.hidden() }
    }

    private var isUp = false
}

final class SystemPanelDriver: SystemPanelDriving {

    private struct Queued { let kind: SystemPanelKind; let job: SystemPanelPress.Job; let done: (SystemPanelOutcome) -> Void }

    static let menuBarAgent = "com.apple.MenuBarAgent"
    static let controlCenter = "com.apple.controlcenter"
    static let offScreenX: CGFloat = -4000

    private var queue: [Queued] = []
    private var busy = false
    /// Changes whenever a job starts or ends: anything that was waiting for the job before knows, when it wakes, that it is stale.
    private var token = 0
    private var uncoverWork: DispatchWorkItem?
    /// Over macOS's menu bar icon: above everything of the menu bar (measured).
    private let cover = IconCover(level: Int(CGShieldingWindowLevel()) - 1)
    /// Over the place macOS's panel appears: above that panel (level 101), below Anode's own menu.
    private let panelCover = IconCover(level: SoundMenuPanel.level - 1, tag: "panel")
    private let log: (String) -> Void

    // The job in flight.
    private var machine: SystemPanelPress?
    private var current: Queued?
    private var item: AXUIElement?
    private var itemFrame = CGRect.zero
    private var route = SystemPanelRoute.menuExtra
    private var observer: AXObserver?
    private var ccElement: AXUIElement?
    /// Alert windows already answered in this job, by identity: the OK press is not instant, and the same window must not be
    /// reported (or answered) twice.
    private var answeredAlerts = Set<CFHashCode>()

    init(log: @escaping (String) -> Void = { _ in }) { self.log = log }

    // ── Queue ───────────────────────────────────────────────────────────────

    func run(_ kind: SystemPanelKind, job: SystemPanelPress.Job, done: @escaping (SystemPanelOutcome) -> Void) {
        // macOS's panel under the Adaptive slider is the same panel a job opens: it is put away first.
        if sliderArmed { endSlider() }
        queue.append(Queued(kind: kind, job: job, done: done))
        startNext()
    }

    // ── Adaptive Audio's slider, under Anode's ──────────────────────────────
    // Measured (macOS 27.3): the slider can only be moved by a real drag on it; macOS's panel can be moved anywhere and its slider
    // moves with it; a drag through a hole in a window above it reaches it; a click anywhere else closes the panel.

    private var sliderArmed = false

    func armAdaptiveSlider(leftIcon: CGRect, cover coverRect: CGRect, hole: CGRect, done: @escaping (Bool) -> Void) {
        guard !busy, queue.isEmpty, !sliderArmed else { sliderLog("not now, macOS's panel is in use"); done(false); return }
        guard AXIsProcessTrusted(), ScreenRecordingAccess.isGranted else { sliderLog("needs Accessibility and Screen Recording"); done(false); return }
        guard let found = locate(.sound) else { sliderLog("macOS's Sound icon was not found"); done(false); return }
        // Only an icon of the menu bar opens the panel where it can be moved under Anode's (a Control Center route never shows it).
        guard found.route == .menuExtra else { sliderLog("macOS's Sound panel opens through Control Center here"); done(false); return }
        busy = true; sliderArmed = true; sliderPanelPressed = false
        token += 1
        uncoverWork?.cancel(); uncoverWork = nil
        let mine = token
        item = found.item; itemFrame = found.frame; route = found.route
        ccElement = Self.application(Self.controlCenter)
        Task { @MainActor in
            await self.cover.prepare(frame: self.itemFrame, maxAge: 0.5)
            // Over where macOS's panel opens and where it is moved to (Anode's menu), with Anode's own menu left out of the picture.
            let region = coverRect.union(Self.panelRegion(for: self.itemFrame))
            await self.panelCover.prepare(frame: region, maxAge: 0, exact: true, leavingOut: self.ownMenuWindowIDs())
            guard mine == self.token, self.sliderArmed else { return }   // put away while the pictures were taken: a newer arm decides
            // Without the picture over it, macOS's panel would be seen whole: not opened at all.
            guard self.panelCover.hasPicture else { self.sliderLog("no picture to hide macOS's panel under"); self.endSlider(); done(false); return }
            self.cover.show()
            self.panelCover.show(hole: hole)
            self.sliderLog("opening macOS's panel under Anode's slider")
            self.sliderPanelPressed = true
            AXUIElementPerformAction(found.item, kAXPressAction as CFString)
            self.poll(timeout: SystemPanelTiming.openTimeout, every: 0.03, until: { self.panelWindow().flatMap(Self.sliderPictures) != nil }) { ok in
                guard ok, let window = self.panelWindow(), let pictures = Self.sliderPictures(window) else {
                    self.sliderLog("macOS's panel or its slider did not appear"); self.endSlider(); done(false); return
                }
                let d = AdaptiveSliderAlignment.offset(macLeftIcon: pictures.left, anodeLeftIcon: leftIcon)
                let f = Self.frame(of: window)
                var p = CGPoint(x: (f.minX + d.dx).rounded(), y: (f.minY + d.dy).rounded())
                if let v = AXValueCreate(.cgPoint, &p) { AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, v) }
                self.poll(timeout: 0.6, every: 0.03, until: {
                    self.panelWindow().flatMap(Self.sliderPictures).map { AdaptiveSliderAlignment.inPlace(macLeftIcon: $0.left, anodeLeftIcon: leftIcon) } ?? false
                }) { inPlace in
                    guard inPlace else { self.sliderLog("could not be put in place"); self.endSlider(); done(false); return }
                    // All of macOS's menu has to be under the picture: anything of it past the picture's edge would be seen.
                    guard let window = self.panelWindow(), let content = Self.contentFrame(of: window),
                          region.insetBy(dx: -1, dy: -1).contains(content) else {
                        self.sliderLog("macOS's menu would show past the picture over it"); self.endSlider(); done(false); return
                    }
                    self.sliderLog("in place")
                    done(true)
                }
            }
        }
    }

    @discardableResult func disarmAdaptiveSlider() -> Double? {
        guard sliderArmed else { return nil }
        let level = panelWindow().flatMap(Self.sliderPictures).flatMap { AppleSoundPanel.adaptiveLevel(pictures: [$0.left, $0.knob, $0.right]) }
        endSlider()
        return level
    }

    var adaptiveSliderPanelOpen: Bool { sliderArmed && panelWindow() != nil }
    var panelIsFree: Bool { !busy && queue.isEmpty && !sliderArmed }

    /// Whether the press that opens macOS's panel under the slider has gone out (it may still be on its way when the slider is put away).
    private var sliderPanelPressed = false

    private func sliderLog(_ line: String) { FeatureLog.append("sound-menu.log", "Adaptive slider: " + line) }

    /// Puts it away. macOS's panel is moved off the screen before it is closed (it fades out where it is, which was under the menu's glass),
    /// and the picture over it stays, and the panel stays Anode's (busy), until it has gone. One still on its way is waited for and closed.
    private func endSlider() {
        guard sliderArmed else { return }
        sliderArmed = false
        token += 1
        let mine = token
        func finished() {
            guard mine == token else { return }
            panelCover.hide()
            // macOS lights its icon for a moment after its panel goes: the icon is uncovered a beat later, as after a job.
            let work = DispatchWorkItem { [weak self] in self?.cover.hide() }
            uncoverWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
            busy = false
            token += 1
            startNext()
        }
        func close(_ window: AXUIElement) {
            Self.moveOffScreen(window)
            if let item { AXUIElementPerformAction(item, kAXPressAction as CFString) }
            poll(timeout: 1, every: 0.03, until: { self.panelWindow() == nil }) { _ in finished() }
        }
        if let window = panelWindow() { close(window); return }
        guard sliderPanelPressed else { finished(); return }
        poll(timeout: SystemPanelTiming.openTimeout, every: 0.03, until: { self.panelWindow() != nil }) { opened in
            if opened, let window = self.panelWindow() { close(window) } else { finished() }
        }
    }

    /// Where macOS's menu is drawn in its mostly see-through panel window. The window holds one group as big as itself (measured: both
    /// 522 x 1102), so what is drawn is that group's children (the volume slider, the list, the buttons at the bottom), with the menu's
    /// own margins round them: the title line above the slider, the glass at the sides and the bottom (measured: the children span
    /// 1264...1572 x 78.5...603.5, the menu 41...612 or so).
    private static func contentFrame(of window: AXUIElement) -> CGRect? {
        let size = frame(of: window).size
        var level = (attribute(window, kAXChildrenAttribute) as? [AXUIElement]) ?? []
        while level.count == 1, frame(of: level[0]).size == size { level = (attribute(level[0], kAXChildrenAttribute) as? [AXUIElement]) ?? [] }
        let frames = level.map(frame(of:)).filter { !$0.isEmpty }
        guard let first = frames.first else { return nil }
        let drawn = frames.dropFirst().reduce(first) { $0.union($1) }
        return CGRect(x: drawn.minX - 8, y: drawn.minY - 40, width: drawn.width + 16, height: drawn.height + 56)
    }

    /// The slider's three pictures in macOS's open panel (see `AppleSoundPanel.adaptiveLevel`): the end icons and the knob, the knob
    /// the biggest. Nil unless there are exactly three.
    private static func sliderPictures(_ window: AXUIElement) -> (left: CGRect, knob: CGRect, right: CGRect)? {
        var found: [CGRect] = []
        func walk(_ e: AXUIElement, _ depth: Int) {
            guard depth < 8, found.count <= 3 else { return }
            if string(e, kAXRoleAttribute) == "AXImage", string(e, "AXIdentifier").hasPrefix(AppleSoundPanel.devicePrefix) { found.append(frame(of: e)) }
            for c in (attribute(e, kAXChildrenAttribute) as? [AXUIElement]) ?? [] { walk(c, depth + 1) }
        }
        walk(window, 0)
        guard found.count == 3, let k = found.indices.max(by: { found[$0].width * found[$0].height < found[$1].width * found[$1].height }) else { return nil }
        let ends = found.indices.filter { $0 != k }.map { found[$0] }.sorted { $0.midX < $1.midX }
        return (ends[0], found[k], ends[1])
    }

    private func startNext() {
        guard !busy, !queue.isEmpty else { return }
        busy = true
        token += 1
        uncoverWork?.cancel(); uncoverWork = nil
        let next = queue.removeFirst()
        current = next
        let mine = token
        Task { @MainActor in await self.begin(next, token: mine) }
    }

    private func finishJob(_ outcome: SystemPanelOutcome) {
        removeObserver()
        panelCover.hide()
        answeredAlerts.removeAll()
        let done = current?.done
        token += 1
        current = nil; machine = nil; busy = false
        done?(outcome)
        startNext()
    }

    /// The pill macOS draws under the menu bar for a moment after a volume key is a window of the menu bar agent (`volume-system-banner`
    /// in Accessibility). macOS puts it away from the inside when the person's click opens a panel; Anode takes that click, and the pill
    /// cannot be put away from outside: its window ignores being moved, and its one control refuses a press (measured). So it is covered,
    /// as macOS's panel is for its first frames: a still picture of what is under it, taken with the pill left out, over it until it ends.
    private let bannerCover = IconCover(level: SoundMenuPanel.level - 1, tag: "volume pill")
    private var bannerWatch: DispatchWorkItem?

    /// The pill on the screen now: its window and where it is.
    private static func volumeBanner() -> (id: CGWindowID, frame: CGRect)? {
        guard let pid = pid(of: menuBarAgent),
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { return nil }
        // The agent's windows above the menu bar are the pill and nothing else (its panels are Control Center's).
        for w in list where (w[kCGWindowOwnerPID as String] as? Int32) == pid && (w[kCGWindowLayer as String] as? Int) == 101 {
            guard let b = w[kCGWindowBounds as String] as? [String: Double], let id = w[kCGWindowNumber as String] as? Int else { continue }
            return (CGWindowID(id), CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0))
        }
        return nil
    }

    func dismissVolumeBanner() {
        guard ScreenRecordingAccess.isGranted, let pill = Self.volumeBanner() else { return }
        log("covering macOS's volume pill")
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.bannerCover.prepare(frame: pill.frame, maxAge: 0, exact: true, leavingOut: self.ownMenuWindowIDs().union([pill.id]))
            // The pill may have ended while the picture was taken.
            guard Self.volumeBanner() != nil else { return }
            self.bannerCover.show()
            self.watchBanner(until: Date().addingTimeInterval(3))
        }
    }

    /// Takes the picture down once the pill is gone (it runs out in a second and a half).
    private func watchBanner(until limit: Date) {
        bannerWatch?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if Self.volumeBanner() != nil, Date() < limit { self.watchBanner(until: limit) } else { self.bannerCover.hide() }
        }
        bannerWatch = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: work)
    }

    func showPanelToPerson(_ kind: SystemPanelKind) {
        guard let found = locate(kind) else { return }
        log("opening macOS's own panel for the person")
        AXUIElementPerformAction(found.item, kAXPressAction as CFString)
    }

    /// A menu a right click on one of the bar's icons opened (see `MenuBarContextMenu`): Escape is the only thing that closes it.
    private func contextMenuIsOpen() -> Bool {
        guard let pid = Self.pid(of: Self.controlCenter),
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { return false }
        let windows = list.compactMap { w -> MenuBarContextMenu.Window? in
            guard let owner = w[kCGWindowOwnerPID as String] as? Int32, let layer = w[kCGWindowLayer as String] as? Int,
                  let b = w[kCGWindowBounds as String] as? NSDictionary, let bounds = CGRect(dictionaryRepresentation: b) else { return nil }
            return .init(ownerPID: owner, layer: layer, bounds: bounds)
        }
        // Accessibility is asked only when a window could be one: macOS's own panel is a window of the same kind, and is told apart
        // by being listed there.
        guard MenuBarContextMenu.isOpen(windows: windows, owner: pid, panelIsOpen: false) else { return false }
        return MenuBarContextMenu.isOpen(windows: windows, owner: pid, panelIsOpen: panelWindow() != nil)
    }

    func closePanelOpenedByPerson() {
        dismissVolumeBanner()
        // A job of Anode's own has its panel on the screen for an instant before it is moved off: it is not the person's.
        guard !busy, queue.isEmpty else { return }
        // A context menu of a bar icon (a right click) stays up when a click on the icon is taken for Anode's menu, which macOS
        // never saw: macOS would have closed it with that click. Escape closes it; the menus ignore an Escape sent before they open.
        if contextMenuIsOpen() {
            log("closing the context menu the person opened, with Escape")
            for down in [true, false] { CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: down)?.post(tap: .cghidEventTap) }
            return
        }
        guard panelOnScreen(), let panel = panelWindow() else { return }
        let panelRight = Self.frame(of: panel).maxX
        guard let agent = Self.application(Self.menuBarAgent), let bar = Self.element(Self.attribute(agent, "AXExtrasMenuBar")) else { return }
        // The panel's right edge is 10.5 pt past the right edge of the icon it hangs from (see `panelRegion`).
        let owner = children(of: bar).flatMap { children(of: $0) }.first { abs(Self.frame(of: $0).maxX + 10.5 - panelRight) < 3 }
        if let owner {
            log("closing macOS's panel the person opened, by pressing its icon")
            AXUIElementPerformAction(owner, kAXPressAction as CFString)
        } else {
            // Not hanging from an icon (a Control Center route): Escape closes it.
            log("closing macOS's panel the person opened, with Escape")
            for down in [true, false] { CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: down)?.post(tap: .cghidEventTap) }
        }
    }

    func cancelAll() {
        queue.removeAll()
        if sliderArmed { endSlider(); return }
        guard busy else { return }
        if panelWindow() != nil, let item { AXUIElementPerformAction(item, kAXPressAction as CFString) }
        cover.hide()
        finishJob(.failed(.panelDidNotOpen))
        queue.removeAll()
    }

    // ── Starting a job ──────────────────────────────────────────────────────

    @MainActor private func begin(_ job: Queued, token mine: Int) async {
        guard AXIsProcessTrusted() else { machineStart(job, accessibility: false, personHasPanelOpen: false); return }
        guard let found = locate(job.kind) else { finishJob(.failed(.noMenuExtra)); return }
        item = found.item; itemFrame = found.frame; route = found.route
        ccElement = Self.application(Self.controlCenter)
        await cover.prepare(frame: itemFrame, maxAge: 0.5)
        guard mine == token else { return }   // cancelled while the picture was being taken
        // The first frames of macOS's panel are hidden too. When Anode's own menu is already up the cover goes under it, and the
        // picture is taken without that menu: the menu's glass blurs what is under it, so a bright panel there (even for two frames,
        // measured at 120 fps) lightens the menu.
        await panelCover.prepare(frame: Self.panelRegion(for: itemFrame), maxAge: 0, exact: true, leavingOut: ownMenuWindowIDs())
        guard mine == token else { return }
        machineStart(job, accessibility: true, personHasPanelOpen: panelOnScreen())
    }

    @MainActor private func machineStart(_ job: Queued, accessibility: Bool, personHasPanelOpen: Bool) {
        var m = SystemPanelPress(job: job.job, route: accessibility ? route : .menuExtra,
                                 personHasPanelOpen: personHasPanelOpen, accessibility: accessibility)
        let actions = m.start()
        machine = m
        perform(actions)
    }

    private func feed(_ event: SystemPanelPress.Event) {
        guard var m = machine else { return }
        let actions = m.handle(event)
        machine = m
        perform(actions)
    }

    // ── Carrying out the steps ──────────────────────────────────────────────

    private func perform(_ actions: [SystemPanelPress.Action]) {
        for action in actions {
            switch action {
            case .coverIcon:
                cover.show()
                panelCover.show()
            case .openPanel: openPanel()
            case .openSection(let id): openSection(id)
            case .movePanelOffScreen: movePanel()
            case .readTree: readTree()
            case .pressRow(let row): pressRow(row)
            case .dismissAlert: pressAlertButtons()
            case .closePanel: closePanel()
            case .waitForAlert(let seconds):
                let mine = token
                DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
                    guard let self, self.token == mine else { return }
                    self.answerAlerts()
                    self.feed(.alertWindowElapsed)
                }
            case .uncoverIcon(let delay):
                // Cancelled when the next job starts: a late hide must not take down the next job's cover.
                let work = DispatchWorkItem { [weak self] in self?.cover.hide() }
                uncoverWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
            case .finish(let outcome): finishJob(outcome)
            }
        }
    }

    private func openPanel() {
        installObserver()
        guard let item else { feed(.openTimedOut); return }
        // A beat after the covers went up, so they are on the screen before macOS's panel is.
        let mine = token
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
            guard let self, self.machine != nil, self.token == mine else { return }
            AXUIElementPerformAction(item, kAXPressAction as CFString)
            self.poll(timeout: SystemPanelTiming.openTimeout, until: { self.panelWindow() != nil },
                      then: { ok in self.feed(ok ? .opened : .openTimedOut) })
        }
    }

    private func openSection(_ id: String) {
        guard let window = panelWindow(), let button = find(in: window, where: { Self.string($0, "AXIdentifier") == id }) else {
            feed(.openTimedOut); return
        }
        AXUIElementPerformAction(button, kAXPressAction as CFString)
        // The rows of the section replace Control Center's modules: wait for one that is not a module.
        poll(timeout: SystemPanelTiming.openTimeout,
             until: { self.panelWindow().map { w in self.find(in: w, where: { Self.string($0, "AXIdentifier").hasPrefix("sound-device-")
                                                    || Self.string($0, "AXIdentifier").hasPrefix("energy-mode-") }) != nil } ?? false },
             then: { ok in self.feed(ok ? .sectionOpened : .openTimedOut) })
    }

    private func movePanel() {
        guard let window = panelWindow() else { return }
        noteSide(of: window)
        Self.moveOffScreen(window)
    }

    /// Where macOS put the window of its panel (read just before it is moved away) says which side of its icon it opens on; Anode's
    /// menu opens on the same one, and the picture over macOS's first frames lies there. A window already moved says nothing.
    private func noteSide(of window: AXUIElement) {
        guard itemFrame != .zero else { return }
        let x = Self.frame(of: window).minX
        guard x > Self.offScreenX + 1000 else { return }
        PanelSides.shared.learn(windowMinX: x, icon: itemFrame)
        log("macOS opened its panel for the icon at x \(Int(itemFrame.minX)) with the window at x \(Int(x))")
    }

    private func readTree() {
        guard let window = panelWindow() else { feed(.rowMissing); return }
        feed(.treeRead(Self.tree(of: window, depth: 0)))
    }

    private func pressRow(_ row: SystemPanelRow) {
        var matcher = SystemPanelRowMatcher(row)
        guard let window = panelWindow(),
              let element = find(in: window, where: {
                  // Only a row that can be pressed (a button, or a toggle row; macOS's own Settings buttons have no id), under the
                  // heading the row names: "Off" is in three sections.
                  matcher.accepts(role: Self.string($0, kAXRoleAttribute), identifier: Self.string($0, "AXIdentifier"),
                                  description: Self.string($0, kAXDescriptionAttribute))
              }) else { feed(.rowMissing); return }
        AXUIElementPerformAction(element, kAXPressAction as CFString)
        feed(.rowPressed)
    }

    private func closePanel() {
        guard let target = closingItem() else { feed(.closed); return }
        guard panelWindow() != nil else {
            // No panel to close: pressing the icon now would OPEN one. If it is only late, give it a moment, then put it away.
            poll(timeout: 1.5, until: { self.panelWindow() != nil }, then: { appeared in
                guard appeared else { self.feed(.closed); return }
                self.movePanel()
                AXUIElementPerformAction(target, kAXPressAction as CFString)
                self.poll(timeout: 1.0, until: { self.panelWindow() == nil }, then: { _ in self.feed(.closed) })
            })
            return
        }
        AXUIElementPerformAction(target, kAXPressAction as CFString)
        poll(timeout: 1.0, until: { self.panelWindow() == nil }, then: { ok in
            if !ok, self.panelWindow() != nil, let again = self.closingItem() { AXUIElementPerformAction(again, kAXPressAction as CFString) }
            self.feed(.closed)
        })
    }

    /// The item that closes the panel: pressing the icon again, which for the Control Center route is Control Center's own.
    private func closingItem() -> AXUIElement? { item }

    // ── Alerts ──────────────────────────────────────────────────────────────

    /// macOS's refusal is its own window ("Failed to set listening mode"). It is answered only when it has exactly one button
    /// (an acknowledgement: there is no choice to make for the person) and only while a job of Anode's is running; any other
    /// dialog of Control Center is left alone, where the person can see it. Each window is answered and reported once.
    private func answerAlerts() {
        guard machine != nil, let cc = ccElement else { return }
        for window in windows(of: cc) where Self.string(window, kAXSubroleAttribute) == "AXDialog" {
            let key = CFHash(window)
            guard !answeredAlerts.contains(key) else { continue }
            let kids = children(of: window)
            let buttons = kids.filter { Self.string($0, kAXRoleAttribute) == "AXButton" }
            guard buttons.count == 1 else { continue }
            answeredAlerts.insert(key)
            let texts = kids.filter { Self.string($0, kAXRoleAttribute) == "AXStaticText" }.map { Self.string($0, kAXValueAttribute) }
            AXUIElementPerformAction(buttons[0], kAXPressAction as CFString)
            if !texts.isEmpty { feed(.alert(texts.joined(separator: " / "))) }
        }
    }

    /// The step the state machine asks for after an alert: the OK was already pressed by `answerAlerts`; press any single
    /// button of an alert still showing, without reporting again.
    private func pressAlertButtons() {
        guard machine != nil, let cc = ccElement else { return }
        for window in windows(of: cc) where Self.string(window, kAXSubroleAttribute) == "AXDialog" {
            let buttons = children(of: window).filter { Self.string($0, kAXRoleAttribute) == "AXButton" }
            if buttons.count == 1 { AXUIElementPerformAction(buttons[0], kAXPressAction as CFString) }
        }
    }

    private func installObserver() {
        removeObserver()
        guard let cc = ccElement, let pid = Self.pid(of: Self.controlCenter) else { return }
        var created: AXObserver?
        let callback: AXObserverCallback = { _, element, _, refcon in
            // The panel is moved off the screen the moment it exists; an alert is answered. Nothing else is touched, and
            // nothing at all outside a job.
            guard let refcon else { return }
            let driver = Unmanaged<SystemPanelDriver>.fromOpaque(refcon).takeUnretainedValue()
            guard driver.machine != nil else { return }
            switch SystemPanelDriver.string(element, kAXSubroleAttribute) {
            case "AXSystemDialog":
                driver.noteSide(of: element)
                SystemPanelDriver.moveOffScreen(element)
            case "AXDialog": driver.answerAlerts()
            default: break
            }
        }
        guard AXObserverCreate(pid, callback, &created) == .success, let obs = created else { return }
        AXObserverAddNotification(obs, cc, kAXWindowCreatedNotification as CFString, Unmanaged.passUnretained(self).toOpaque())
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .defaultMode)
        observer = obs
    }

    private func removeObserver() {
        if let obs = observer {
            if let cc = ccElement { AXObserverRemoveNotification(obs, cc, kAXWindowCreatedNotification as CFString) }
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .defaultMode)
        }
        observer = nil
    }

    deinit { removeObserver() }

    // ── Finding things ──────────────────────────────────────────────────────

    private func locate(_ kind: SystemPanelKind) -> (item: AXUIElement, frame: CGRect, route: SystemPanelRoute)? {
        guard let agent = Self.application(Self.menuBarAgent),
              let bar = Self.element(Self.attribute(agent, "AXExtrasMenuBar")) else { return nil }
        let items = children(of: bar).flatMap { children(of: $0) }
        func item(_ id: String) -> (AXUIElement, CGRect)? {
            items.first { Self.string($0, "AXIdentifier") == id }.map { ($0, Self.frame(of: $0)) }
        }
        let own = kind == .sound ? "com.apple.menuextra.sound" : "com.apple.menuextra.battery"
        if let (e, f) = item(own) { return (e, f, .menuExtra) }
        let section = kind == .sound ? "controlcenter-volume" : "controlcenter-battery"
        if let (e, f) = item("com.apple.menuextra.controlcenter") { return (e, f, .controlCenter(section: section)) }
        return nil
    }

    /// Control Center's panel window, wherever it is.
    private func panelWindow() -> AXUIElement? {
        guard let cc = ccElement ?? Self.application(Self.controlCenter) else { return nil }
        return windows(of: cc).first { Self.string($0, kAXSubroleAttribute) == "AXSystemDialog" }
    }

    /// True when a panel of Control Center is on the screen at its own place: the person opened it.
    /// Fails closed: when the window list cannot be read, the person is assumed to have it open and nothing is touched.
    /// Where macOS's panel first appears for an icon at `item`: its right edge 10.5 pt past the icon's, or (far to the left of the
    /// bar) its left edge 10.5 pt before it (`MenuPanelPlacement`), 2 pt under the menu bar, with room around it for the shadow. The
    /// panel is at most 560 pt tall. Where the side is not known yet the region takes in both.
    static func panelRegion(for item: CGRect) -> CGRect {
        MenuPanelPlacement.region(for: item, sides: PanelSides.shared.sidesToCover(for: item), width: 309, screen: PanelSides.shared.screenFrame)
    }

    /// The window of Anode's own Sound menu, when it is on the screen.
    private func ownMenuWindowIDs() -> Set<CGWindowID> {
        let me = ProcessInfo.processInfo.processIdentifier
        let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]) ?? []
        return Set(list.compactMap { w in
            guard (w[kCGWindowOwnerPID as String] as? Int32) == me, (w[kCGWindowLayer as String] as? Int) == SoundMenuPanel.level else { return nil }
            return (w[kCGWindowNumber as String] as? Int).map { CGWindowID($0) }
        })
    }

    private func panelOnScreen() -> Bool {
        guard let pid = Self.pid(of: Self.controlCenter) else { return false }   // no Control Center: nothing to be open
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { return true }
        return list.contains { w in
            guard (w[kCGWindowOwnerPID as String] as? Int32) == pid, (w[kCGWindowLayer as String] as? Int) == 101 else { return false }
            guard let b = w[kCGWindowBounds as String] as? [String: Any], let x = b["X"] as? Double else { return true }
            return x > -1000
        }
    }

    private func find(in root: AXUIElement, where match: (AXUIElement) -> Bool, depth: Int = 0) -> AXUIElement? {
        if match(root) { return root }
        guard depth < 16 else { return nil }
        for child in children(of: root) { if let hit = find(in: child, where: match, depth: depth + 1) { return hit } }
        return nil
    }

    private func poll(timeout: TimeInterval, every interval: TimeInterval = 0.004, until condition: @escaping () -> Bool,
                      then finish: @escaping (Bool) -> Void) {
        let deadline = Date().addingTimeInterval(timeout)
        let mine = token
        func step() {
            guard mine == token else { return }   // the job this was waiting for is over
            if condition() { finish(true); return }
            if Date() >= deadline { finish(false); return }
            DispatchQueue.main.asyncAfter(deadline: .now() + interval) { step() }
        }
        step()
    }

    // ── Accessibility helpers ───────────────────────────────────────────────

    private static func pid(of bundle: String) -> pid_t? { NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first?.processIdentifier }

    private static func application(_ bundle: String) -> AXUIElement? {
        guard let pid = pid(of: bundle) else { return nil }
        let e = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(e, 0.5)
        return e
    }

    private static func attribute(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
    }

    private static func string(_ e: AXUIElement, _ name: String) -> String { attribute(e, name).map { "\($0)" } ?? "" }

    private func children(of e: AXUIElement) -> [AXUIElement] { (Self.attribute(e, kAXChildrenAttribute) as? [AXUIElement]) ?? [] }

    private func windows(of app: AXUIElement) -> [AXUIElement] { (Self.attribute(app, kAXWindowsAttribute) as? [AXUIElement]) ?? [] }

    private static func frame(of e: AXUIElement) -> CGRect {
        var r = CGRect.zero
        if let ref = attribute(e, "AXFrame"), CFGetTypeID(ref) == AXValueGetTypeID() {
            let v = ref as! AXValue   // checked by type id just above
            if AXValueGetType(v) == .cgRect { AXValueGetValue(v, .cgRect, &r) }
        }
        return r
    }

    /// An `AXUIElement` out of an attribute, or nil when the value is anything else.
    private static func element(_ ref: CFTypeRef?) -> AXUIElement? {
        guard let ref, CFGetTypeID(ref) == AXUIElementGetTypeID() else { return nil }
        return (ref as! AXUIElement)   // checked by type id just above
    }

    private static func moveOffScreen(_ window: AXUIElement) {
        var p = CGPoint(x: offScreenX, y: frame(of: window).minY)
        if let v = AXValueCreate(.cgPoint, &p) { AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, v) }
    }

    private static func tree(of e: AXUIElement, depth: Int) -> AXNode {
        let kids = depth < 16 ? (attribute(e, kAXChildrenAttribute) as? [AXUIElement] ?? []).map { tree(of: $0, depth: depth + 1) } : []
        return AXNode(role: string(e, kAXRoleAttribute), subrole: string(e, kAXSubroleAttribute), identifier: string(e, "AXIdentifier"),
                      description: string(e, kAXDescriptionAttribute), value: string(e, kAXValueAttribute),
                      enabled: string(e, kAXEnabledAttribute) != "0", frame: frame(of: e), children: kids)
    }
}
