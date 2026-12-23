import AppKit
import ApplicationServices
import PowerKit

// ── Dock window previews (Beta Features) ────────────────────────────────────
//
// Rest the pointer on a running app's Dock icon and a small panel of its windows appears
// above the icon, Windows-taskbar style: click a window to bring it forward, or close it
// from its own button. DockDoor was the reference for behaviour (GPL-3.0; no code taken).
//
// How the hover is known, measured before writing this: the Dock's icon list posts
// `AXSelectedChildrenChanged` as the pointer moves onto an icon, about 5 ms after the move,
// so nothing polls while the pointer is elsewhere. That notification is not enough on its
// own: after the pointer left the Dock it still named the last icon, so every show is
// checked against where the pointer actually is.
//
// Each Dock icon reports its frame, its app's bundle URL and whether it is running, which is
// all that is needed to anchor the panel and list the windows. Needs Accessibility (the same
// grant the window switcher uses); previews need Screen Recording.

/// Which edge of the screen the Dock is on.
enum DockEdge: String {
    case bottom, left, right

    static var current: DockEdge {
        DockEdge(rawValue: UserDefaults(suiteName: "com.apple.dock")?.string(forKey: "orientation") ?? "") ?? .bottom
    }
}

/// How a row of window previews is laid out: each tile as tall as `previewHeight` and as wide as
/// its window's shape asks (within limits), so a tall window is a narrow tile and a wide one a
/// wide tile, never a fixed square with empty sides. Shared by the Dock popup and the ⌘Tab
/// switcher, which differ only in these numbers.
struct PreviewLayout {
    var previewHeight: CGFloat
    var minPreviewWidth: CGFloat
    var maxPreviewWidth: CGFloat
    /// Around the preview, and the title row under it.
    var tileInset: CGFloat
    var labelHeight: CGFloat
    var spacing: CGFloat
    var padding: CGFloat
    /// How small tiles may get to fit a long list, before it simply wraps further.
    var minScale: CGFloat

    var tileHeight: CGFloat { previewHeight + labelHeight + 2 * tileInset }

    /// Each tile's frame (origin top-left within the panel) and the panel's size, for windows
    /// of the given width/height `aspects`: one row while it fits, then every tile smaller (down
    /// to `minScale`), then more rows, shrinking again if the rows are taller than `limit`.
    /// Pure, for tests.
    func layout(aspects: [CGFloat], limit: CGSize) -> (frames: [CGRect], size: CGSize) {
        guard !aspects.isEmpty else { return ([], .zero) }
        let base = aspects.map { a -> CGFloat in
            let width = previewHeight * (a.isFinite && a > 0 ? a : 1)
            return min(max(width, minPreviewWidth), maxPreviewWidth) + 2 * tileInset
        }
        let room = limit.width - 2 * padding
        let total = base.reduce(0, +)
        let gaps = spacing * CGFloat(base.count - 1)

        func place(_ scale: CGFloat) -> (frames: [CGRect], size: CGSize) {
            let tileH = tileHeight * scale
            var frames: [CGRect] = []
            var x = padding, y = padding, widest: CGFloat = 0
            for w in base.map({ $0 * scale }) {
                if x > padding, x + w > padding + room {      // no room left in this row
                    x = padding
                    y += tileH + spacing
                }
                frames.append(CGRect(x: x, y: y, width: w, height: tileH))
                x += w + spacing
                widest = max(widest, x - spacing)
            }
            return (frames, CGSize(width: widest + padding, height: y + tileH + padding))
        }

        var scale: CGFloat = total + gaps > room ? max(minScale, (room - gaps) / total) : 1
        var placed = place(scale)
        // Whole steps of 5%: subtracting 0.05 repeatedly lands just under the floor.
        var steps = 0
        while placed.size.height > limit.height, scale > minScale, steps < 40 {
            steps += 1
            scale = max(minScale, scale - 0.05)
            placed = place(scale)
        }
        return placed
    }
}

/// The Dock's auto-hide switch, through the private CoreDock calls (looked up by name; absent
/// means nothing is ever changed). Measured on macOS 27: switching it takes ~4 ms, needs no
/// Dock restart and no permission, the Dock slides up and stays, and no window moved or
/// resized either way. It IS the user's stored preference (`com.apple.dock autohide` read 0
/// while off), which is why `DockHold` records every change it makes.
enum DockAutoHide {
    private typealias Set = @convention(c) (Bool) -> Void
    private typealias Get = @convention(c) () -> Bool
    private static let framework = dlopen(
        "/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_NOW)
    private static let setter: Set? = dlsym(framework, "CoreDockSetAutoHideEnabled").map { unsafeBitCast($0, to: Set.self) }
    private static let getter: Get? = dlsym(framework, "CoreDockGetAutoHideEnabled").map { unsafeBitCast($0, to: Get.self) }

    /// nil when the calls are not there.
    static var isEnabled: Bool? { getter?() }

    @discardableResult
    static func set(_ on: Bool) -> Bool {
        guard let setter else { return false }
        setter(on)
        return true
    }
}

/// Keeps an auto-hiding Dock up while a preview is open, so the preview is not left floating
/// over the space the Dock slid out of. Turns auto-hide off on open and back on on close —
/// only ever undoing its own change, and only for someone who uses auto-hide at all.
///
/// Because the switch is the user's stored preference, a crash while holding would leave
/// their Dock pinned up. So the hold is written down BEFORE auto-hide is turned off, cleared
/// after it is turned back on, and a hold still written down at launch is undone then.
final class DockHold {
    static let recordKey = "anode.dockHeldUp"
    static let extraDelayKey = "anode.dockSwitchExtraDelay"

    private let defaults: UserDefaults
    private let isEnabled: () -> Bool?
    private let setEnabled: (Bool) -> Bool
    private let isDockClear: () -> Bool
    private var releaseTimer: Timer?
    private var settleTimer: Timer?
    private(set) var isHolding = false

    /// How long `releaseThen` waits for the Dock to be gone before going ahead anyway, so a
    /// stuck state can never turn a click into nothing.
    static let settleTimeout: TimeInterval = 3
    static let settlePoll: TimeInterval = 0.02

    init(defaults: UserDefaults = .standard,
         isEnabled: @escaping () -> Bool? = { DockAutoHide.isEnabled },
         setEnabled: @escaping (Bool) -> Bool = { DockAutoHide.set($0) },
         isDockClear: @escaping () -> Bool = { DockHold.dockIsGone() }) {
        self.defaults = defaults
        self.isEnabled = isEnabled
        self.setEnabled = setEnabled
        self.isDockClear = isDockClear
    }

    /// Has the Dock stopped taking room from every screen? This, not the auto-hide flag, is what a
    /// window manager reads when it sizes a window: `visibleFrame` shrinks by the Dock's height
    /// while the Dock is up (measured: 1130 -> 1023 pt) and returns when it has slid away, a moment
    /// after auto-hide is switched back on. A few points are allowed for the strip that stays to
    /// summon the Dock.
    static func screensHaveNoDockInset(tolerance: CGFloat = 6) -> Bool {
        NSScreen.screens.allSatisfy { s in
            let f = s.frame, v = s.visibleFrame
            return v.minX - f.minX <= tolerance && f.maxX - v.maxX <= tolerance && v.minY - f.minY <= tolerance
        }
    }

    /// Is the Dock gone, by both of the two things that can say so: the screens' usable area has
    /// its room back, and the Dock's own icon strip has left the screens. The second is there
    /// because the first is only as current as the app asking (a plain command-line probe never
    /// saw it change even with the Dock pinned up), while the strip's position is read from the
    /// Dock itself. When the strip cannot be read, only the first is used.
    static func dockIsGone() -> Bool {
        screensHaveNoDockInset() && !dockStripOnScreen()
    }

    /// Is the Dock's icon strip (its list, from accessibility) showing on any screen? In the
    /// window server's coordinates, where a hidden Dock's list sits below, or beside, the screen.
    static func dockStripOnScreen(tolerance: CGFloat = 6) -> Bool {
        guard let strip = dockStripFrame() else { return false }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return NSScreen.screens.contains { s in
            let frame = ScreenState.cgFrame(of: s, primaryHeight: primaryHeight)
            let overlap = frame.intersection(strip)
            return !overlap.isNull && overlap.width > tolerance && overlap.height > tolerance
        }
    }

    /// The Dock's icon list as a rectangle in the window server's coordinates (top-left origin), or nil when it cannot be
    /// read. A hidden Dock's list sits just outside the screen.
    static func dockStripFrame() -> CGRect? {
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first
        else { return nil }
        let app = AXUIElementCreateApplication(dock.processIdentifier)
        var children: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXChildrenAttribute as CFString, &children) == .success,
              let list = (children as? [AXUIElement])?.first(where: {
                  var role: CFTypeRef?
                  AXUIElementCopyAttributeValue($0, kAXRoleAttribute as CFString, &role)
                  return (role as? String) == kAXListRole
              }) else { return nil }
        var position: CFTypeRef?, size: CFTypeRef?
        AXUIElementCopyAttributeValue(list, kAXPositionAttribute as CFString, &position)
        AXUIElementCopyAttributeValue(list, kAXSizeAttribute as CFString, &size)
        var origin = CGPoint.zero, extent = CGSize.zero
        guard let position, let size,
              AXValueGetValue(position as! AXValue, .cgPoint, &origin),
              AXValueGetValue(size as! AXValue, .cgSize, &extent) else { return nil }
        return CGRect(origin: origin, size: extent)
    }

    /// Do `action` once the Dock is really gone. With no hold in force there is nothing to wait
    /// for and it runs at once. Otherwise auto-hide is switched back on FIRST, and `action` waits
    /// until the screens' usable area is back to full size (or `settleTimeout`): a window manager
    /// that sizes windows from the usable area at the moment of the switch — Rectangle, as it was
    /// reported — then sees the same area it would with the Dock hidden all along.
    func releaseThen(_ action: @escaping () -> Void) {
        settleTimer?.invalidate()
        settleTimer = nil
        guard isHolding else { return action() }
        releaseNow()
        let deadline = Date().addingTimeInterval(Self.settleTimeout)
        func poll() {
            if isDockClear() || Date() >= deadline {
                settleTimer = nil
                // A pause on top of the Dock being gone, for finding how long whatever resizes
                // windows needs. Zero unless set: `defaults write dev.anode.app anode.dockSwitchExtraDelay 1.5`.
                let extra = max(0, min(10, defaults.double(forKey: Self.extraDelayKey)))
                if extra > 0 {
                    settleTimer = Timer.scheduledTimer(withTimeInterval: extra, repeats: false) { [weak self] _ in
                        self?.settleTimer = nil
                        action()
                    }
                } else {
                    action()
                }
            } else {
                settleTimer = Timer.scheduledTimer(withTimeInterval: Self.settlePoll, repeats: false) { _ in poll() }
            }
        }
        poll()
    }

    /// Undo a hold a crash (or a force-quit) left behind. Call once at launch.
    func recover() {
        guard defaults.bool(forKey: Self.recordKey) else { return }
        _ = setEnabled(true)
        defaults.removeObject(forKey: Self.recordKey)
    }

    func hold() {
        releaseTimer?.invalidate()
        releaseTimer = nil
        guard !isHolding, isEnabled() == true else { return }
        defaults.set(true, forKey: Self.recordKey)
        defaults.synchronize()
        guard setEnabled(false) else {
            defaults.removeObject(forKey: Self.recordKey)
            return
        }
        isHolding = true
    }

    /// Let go — after a moment, so moving from one app's icon to the next (the panel closes,
    /// then the next opens) does not flip the preference twice.
    func release(after delay: TimeInterval = 0.4) {
        guard isHolding else { return }
        releaseTimer?.invalidate()
        if delay <= 0 { return releaseNow() }
        releaseTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            self?.releaseNow()
        }
    }

    func releaseNow() {
        releaseTimer?.invalidate()
        releaseTimer = nil
        guard isHolding else { return }
        _ = setEnabled(true)
        isHolding = false
        defaults.removeObject(forKey: Self.recordKey)
    }
}

final class DockPreviews {

    /// How long the pointer rests on an icon before its panel opens — every icon, every time:
    /// moving to another app closes the open panel and waits again (asked for; it used to
    /// switch at once).
    static let hoverDelay: TimeInterval = 0.25
    /// How long the pointer may be off the icon, the panel and the gap between them before
    /// the panel closes. The gap counts as inside on its own (`keepsPanelOpen`), so this only
    /// absorbs jitter; at 0.25 s the panel lingered ~335 ms after the pointer left (measured),
    /// which read as not going away.
    static let leaveGrace: TimeInterval = 0.08
    /// How often the pointer is checked while a panel is open (and only then).
    static let trackInterval: TimeInterval = 0.03
    /// The pointer counts as on an icon this far outside its frame.
    static let slack: CGFloat = 4

    private struct Hover: Equatable {
        let pid: pid_t
        /// The icon, in the window server's coordinates (origin top-left).
        let icon: CGRect
    }

    private let settings: Settings
    private var settingToken: AnyObject?
    private var holdToken: AnyObject?
    private var launchToken: NSObjectProtocol?
    private var retryTimer: Timer?
    private var observer: AXObserver?
    private var dockList: AXUIElement?
    /// The Dock process the observer is attached to, and how many hover events it has delivered since.
    private var attachedPID: pid_t?
    private var eventsSinceAttach = 0
    private var healthTimer: Timer?
    private var lastUnmatched: String?
    /// Looked at from time to time while attached: see `healthCheck`.
    static let healthInterval: TimeInterval = 20

    private var pending: Hover?
    private var shown: Hover?
    private var showTimer: Timer?
    private var trackTimer: Timer?
    private var outsideSince: Date?
    /// The panel's outline before a close made it smaller. The panel re-centres on the icon
    /// with fewer tiles, which left the pointer — still where the ✕ was — outside it, and the
    /// panel closed itself. The old outline counts as inside until the pointer leaves it.
    private var formerOutline: CGRect?
    /// Where the pointer was last seen on the shown app's icon, and when: the apex of the
    /// "menu aim" triangle (`isAiming`).
    private var lastOnIcon: (point: CGPoint, at: Date)?
    /// How long after leaving the icon a pointer inside the aim triangle still counts as on
    /// its way to the panel.
    static let aimWindow: TimeInterval = 0.5
    private var clickMonitor: Any?
    /// Every pointer move while a panel is open, so the Dock is held the instant the pointer heads
    /// for the panel instead of on the next tick of the timer: a fast flick could cover the gap
    /// and let the Dock start sliding away first.
    private var moveMonitor: Any?
    private var lastPointer: CGPoint?
    /// The hold started from the icon by a rush for the panel is kept this long, so the timer does
    /// not take it back in the instant before the pointer is clear of the icon.
    private var rushHoldUntil = Date.distantPast
    static let rushHoldSeconds: TimeInterval = 0.4
    /// How far up, in points between two pointer events, counts as rushing for the panel.
    static let rushPoints: CGFloat = 8
    /// Every left click while attached, to see Dock icon clicks (`iconClicked`). A global
    /// monitor only observes; the click goes on to the Dock untouched.
    private var iconClickMonitor: Any?
    /// Every left press while attached, to see that an icon was pressed (`iconPressed`).
    private var pressMonitor: Any?
    /// The icon that was just clicked. Its popup stays away until the pointer has left that icon and
    /// come back: the click opens the app, which is what the popup was a preview of.
    private var suppressed: Hover?
    private let panel = DockPreviewPanel()
    private let dockHold = DockHold()
    private var terminateToken: NSObjectProtocol?

    var isRunning: Bool { observer != nil }

    init(settings: Settings = .shared) {
        self.settings = settings
        dockHold.recover()
        terminateToken = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.dockHold.releaseNow() }
        panel.onOpen = { [weak self] window in
            guard let self else { return }
            self.hide()
            // Order of operations: auto-hide back on, the Dock gone, THEN the window — so what
            // sizes the window on the switch sees an auto-hidden Dock, as without this feature.
            self.dockHold.releaseThen { WindowActivator.bringForward(window) }
        }
        panel.onClose = { [weak self] window in
            WindowActivator.close(window)
            // The app may ask about unsaved changes first; look again once it has had a moment.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { self?.reshow() }
        }
        settingToken = settings.observe(Settings.Key.dockPreviewsEnabled) { [weak self] in self?.apply() }
        holdToken = settings.observe(Settings.Key.dockPreviewsHoldDock) { [weak self] in
            guard let self, !self.settings.dockPreviewsHoldDock else { return }
            self.dockHold.releaseNow()
        }
        // The Dock is a process like any other and is restarted (by `killall Dock`, or a crash);
        // the observer dies with the old one.
        launchToken = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard app?.bundleIdentifier == "com.apple.dock" else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                self?.detach()
                self?.apply()
            }
        }
        apply()
    }

    deinit {
        detach()
        dockHold.releaseNow()
        if let t = launchToken { NSWorkspace.shared.notificationCenter.removeObserver(t) }
        if let t = terminateToken { NotificationCenter.default.removeObserver(t) }
    }

    /// Attach or detach to match the setting; retry every two seconds while it is on but
    /// cannot attach yet (Accessibility not granted), so a grant works without a relaunch.
    func apply() {
        guard settings.dockPreviewsEnabled else {
            detach()
            return
        }
        if observer == nil { attach() }
        if observer == nil {
            guard retryTimer == nil else { return }
            // Only while attaching to the Dock keeps failing; a retry a second late is the same retry.
            retryTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.apply() }
                .coalescing(tolerance: 1)
        } else {
            retryTimer?.invalidate()
            retryTimer = nil
        }
    }

    static func log(_ text: String) { FeatureLog.append("dock-previews.log", text) }

    private func attach() {
        guard AccessibilityAccess.isTrusted else { return logOnce("attach: Accessibility not granted yet") }
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first
        else { return logOnce("attach: no Dock process") }
        let app = AXUIElementCreateApplication(dock.processIdentifier)
        var children: CFTypeRef?
        let read = AXUIElementCopyAttributeValue(app, kAXChildrenAttribute as CFString, &children)
        guard read == .success, let list = (children as? [AXUIElement])?.first(where: { Self.role(of: $0) == kAXListRole })
        else { return logOnce("attach: the Dock's icon list is not readable (AX error \(read.rawValue))") }
        var made: AXObserver?
        let created = AXObserverCreate(dock.processIdentifier, dockObserverCallback, &made)
        guard created == .success, let made else { return logOnce("attach: AXObserverCreate failed (\(created.rawValue))") }
        let added = AXObserverAddNotification(made, list, kAXSelectedChildrenChangedNotification as CFString,
                                              Unmanaged.passUnretained(self).toOpaque())
        guard added == .success else { return logOnce("attach: AXObserverAddNotification failed (\(added.rawValue))") }
        // Common modes, not just the default one: in a tracking mode (a menu open, a drag) a source that is
        // only in the default mode is not serviced, and the hover events wait.
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(made), .commonModes)
        observer = made
        dockList = list
        attachedPID = dock.processIdentifier
        eventsSinceAttach = 0
        lastAttachFailure = nil
        iconClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in
            self?.iconClicked()
        }
        pressMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
            self?.iconPressed()
        }
        healthTimer?.invalidate()
        // A restarted Dock is noticed up to 2 s later than before; the check has no visible effect of its own.
        healthTimer = Timer.scheduledTimer(withTimeInterval: Self.healthInterval, repeats: true) { [weak self] _ in
            self?.healthCheck()
        }.coalescing(tolerance: Self.healthInterval * 0.4)
        Self.log("attached to the Dock (pid \(dock.processIdentifier))")
    }

    /// A failure is written once, not every two seconds while it persists.
    private var lastAttachFailure: String?
    private func logOnce(_ text: String) {
        guard lastAttachFailure != text else { return }
        lastAttachFailure = text
        Self.log(text)
    }

    /// Should the connection to the Dock be made again? When the Dock is a different process from the
    /// one attached to (it was restarted and the launch was missed), or its icon list no longer answers
    /// (the observer is listening to something that no longer exists). Pure, for tests.
    static func shouldReattach(attachedPID: pid_t?, currentPID: pid_t?, listAnswers: Bool) -> Bool {
        guard let attachedPID else { return false }
        return currentPID != attachedPID || !listAnswers
    }

    private func healthCheck() {
        guard observer != nil, let dockList else { return }
        let currentPID = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first?.processIdentifier
        var role: CFTypeRef?
        let answers = AXUIElementCopyAttributeValue(dockList, kAXRoleAttribute as CFString, &role) == .success
        if Self.shouldReattach(attachedPID: attachedPID, currentPID: currentPID, listAnswers: answers) {
            Self.log("health check: stale connection (attached pid \(attachedPID.map(String.init) ?? "?"), Dock pid "
                     + "\(currentPID.map(String.init) ?? "none"), list answers: \(answers)); attaching again")
            detach()
            apply()
        }
    }

    private func detach() {
        retryTimer?.invalidate()
        retryTimer = nil
        healthTimer?.invalidate()
        healthTimer = nil
        hide()
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        observer = nil
        dockList = nil
        attachedPID = nil
        if let iconClickMonitor { NSEvent.removeMonitor(iconClickMonitor) }
        iconClickMonitor = nil
        if let pressMonitor { NSEvent.removeMonitor(pressMonitor) }
        pressMonitor = nil
        suppressed = nil
    }

    /// A press on an app's icon, whether its popup is up, about to come up, or not: the popup goes (the
    /// press also closes an open one) and does not come back while the pointer stays on that icon.
    private func iconPressed() {
        guard let hover = currentHover(requirePointer: true) else { return }
        // The owner is opening this app: if Ultra Low Power Mode has it stopped it is continued now, before anything asks it
        // for windows. (Its preview never opens while it is stopped: `WindowCatalog.windows(of:)` lists none for it.)
        UltraQuiet.activated(pid: hover.pid)
        suppressed = hover
        pending = nil
        showTimer?.invalidate()
        showTimer = nil
        if shown != nil { hide() }
    }

    /// Is the popup for an icon held back? While the pointer is still on the icon that was clicked.
    /// Pure, for tests.
    static func holdsPopupBack(clicked icon: CGRect?, pointer: CGPoint, slack: CGFloat) -> Bool {
        guard let icon else { return false }
        return icon.insetBy(dx: -slack, dy: -slack).contains(pointer)
    }

    // ── Clicking an icon: bring back the tiled layout ───────────────────────

    /// How long after the click the layout is raised: the Dock has to have brought the app
    /// forward first, so its window is on top and the others land just under it.
    static let groupRaiseDelay: TimeInterval = 0.3

    private func iconClicked() {
        // With real window groups on, only groups bring windows together: the guess from positions stands down.
        guard settings.dockRaisesTileGroup, !settings.windowGroupsEnabled,
              let hover = currentHover(requirePointer: true) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.groupRaiseDelay) {
            Self.raiseTileGroup(of: hover.pid)
        }
    }

    /// The clicked app's front window, and every window tiled with it, raised (others under it,
    /// keeping their order). The app itself the Dock has already brought forward.
    static func raiseTileGroup(of pid: pid_t) {
        let windows = WindowCatalog.current()
        guard let front = windows.first(where: { $0.pid == pid }),
              let group = TileGroups.group(containing: front.id, windows: windows,
                                           screens: TileGroups.usableAreas()) else { return }
        // Back to front, so each raise lands over the ones before it and the order holds.
        for member in group.dropFirst().reversed() where member.pid != pid {
            WindowActivator.raiseWithoutActivating(member)
        }
    }

    /// Run `action` with the Dock let go of: if a preview is holding the Dock up, close it, switch
    /// auto-hide back on and wait for the Dock to be gone first (see `DockHold.releaseThen`). Used by
    /// anything that sizes a window, since macOS will not make a window taller than the room above a
    /// pinned Dock, and the window would stay short once the Dock went.
    func runWithDockReleased(_ action: @escaping () -> Void) {
        if dockHold.isHolding { hide() }
        dockHold.releaseThen(action)
    }

    // ── Hover ───────────────────────────────────────────────────────────────

    fileprivate func selectionChanged() {
        // With the taskbar on, the bar tells which app the pointer is on (`showFromBar`); the real Dock under it must not open
        // a second panel for the same hover.
        if TaskbarRuntime.current?.isRunning == true { return }
        eventsSinceAttach += 1
        if eventsSinceAttach == 1 { Self.log("first hover event since attaching") }
        // Which app, NOT whether the pointer is on its icon yet. With an auto-hiding Dock this
        // arrives at the first touch of the screen edge, while the Dock still reports its icons
        // below the screen (measured: icon top 1174, pointer 1167), and no second notification
        // follows because the selected icon does not change. The pointer is checked when the
        // delay is up instead (`confirm`).
        // The icon just clicked stays quiet while the pointer is on it, and is forgotten once the pointer
        // has left it, so hovering it again brings the popup back.
        if let held = suppressed {
            if Self.holdsPopupBack(clicked: held.icon, pointer: Self.pointerInWindowServerCoordinates(), slack: Self.slack) { return }
            suppressed = nil
        }
        guard let hover = currentHover(requirePointer: false) else {
            // Off the apps (a gap, a folder, the Trash, or off the Dock): nothing to open. An open
            // panel is left to the tracking, which gives the pointer time to reach it.
            pending = nil
            showTimer?.invalidate()
            return
        }
        guard hover.pid != shown?.pid else { return }
        // Already waiting on this icon: a repeat must not restart the wait.
        if hover.pid == pending?.pid, showTimer?.isValid == true { return }
        // Crossing a neighbouring icon on the way up to the open panel (a diagonal) is not a
        // switch: keep the panel, and switch only if the pointer is still on the new icon when
        // the delay is up. Anything else closes the panel at once.
        if shown != nil, !aimingAtPanel() { hide() }
        pending = hover
        confirm(after: Self.hoverDelay, triesLeft: Self.confirmTries)
    }

    /// How many more times, 0.1 s apart, to wait for a sliding Dock to settle under the pointer.
    static let confirmTries = 6

    private func confirm(after delay: TimeInterval, triesLeft: Int) {
        showTimer?.invalidate()
        showTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            guard let self, let pending = self.pending else { return }
            if let fresh = self.currentHover(requirePointer: true), fresh.pid == pending.pid {
                if Self.holdsPopupBack(clicked: self.suppressed?.icon, pointer: Self.pointerInWindowServerCoordinates(),
                                       slack: Self.slack) { return }
                if self.shown != nil { self.hide() }
                self.show(fresh)
            } else if triesLeft > 0, self.currentHover(requirePointer: false)?.pid == pending.pid {
                self.confirm(after: 0.1, triesLeft: triesLeft - 1)
            }
        }
    }

    /// The running app the Dock has selected, and its icon's frame read now. With
    /// `requirePointer`, only if the pointer is actually on that icon: after the pointer leaves
    /// the Dock, the Dock still names the last icon it was on.
    private func currentHover(requirePointer: Bool = true) -> Hover? {
        guard let dockList else { return nil }
        var selected: CFTypeRef?
        guard AXUIElementCopyAttributeValue(dockList, kAXSelectedChildrenAttribute as CFString, &selected) == .success,
              let item = (selected as? [AXUIElement])?.first,
              Self.subrole(of: item) == "AXApplicationDockItem" else { return nil }
        var url: CFTypeRef?
        AXUIElementCopyAttributeValue(item, kAXURLAttribute as CFString, &url)
        guard let bundle = (url as? URL)?.standardizedFileURL,
              let app = NSWorkspace.shared.runningApplications.first(where: {
                  $0.bundleURL?.standardizedFileURL == bundle
              }) else {
            // A running app's Dock icon that matches no running app: say so, once per distinct item.
            if let url = url as? URL, url.path != lastUnmatched {
                lastUnmatched = url.path
                Self.log("hover: no running app matches the Dock item \(url.path)")
            }
            return nil
        }
        let icon = Self.frame(of: item)
        guard !requirePointer || pointerIsOn(icon) else { return nil }
        return Hover(pid: app.processIdentifier, icon: icon)
    }

    private func pointerIsOn(_ icon: CGRect) -> Bool {
        icon.insetBy(dx: -Self.slack, dy: -Self.slack).contains(Self.pointerInWindowServerCoordinates())
    }

    // ── The panel ───────────────────────────────────────────────────────────

    private func show(_ hover: Hover) {
        guard let app = NSRunningApplication(processIdentifier: hover.pid) else { return hide() }
        let windows = WindowCatalog.windows(of: app)
        guard Self.shouldShowPanel(windowCount: windows.count) else { return hide() }
        shown = hover
        // No hold yet: the pointer is on the icon, where the Dock is up anyway, and a click on
        // the icon must happen with auto-hide ON — with it off, macOS fitted the clicked app's
        // window to the room left above the pinned Dock and it stayed short (reproduced: Brave
        // 1130 -> 1019 pt tall). `track` holds the Dock once the pointer heads for the panel.
        panel.present(windows, iconInWindowServer: hover.icon, edge: DockEdge.current)
        onShown?()
        // Fresh pictures of what is on screen; minimized windows keep their last one.
        WindowPreviews.shared.refresh(windows.filter { !$0.isOffScreen }.map(\.id)) { [weak self] id, image in
            self?.panel.setThumbnail(image, for: id)
        }
        startTracking()
    }

    // ── The taskbar's entry ─────────────────────────────────────────────────

    /// The taskbar is drawn over the Dock, so the Dock never sees the pointer and never reports a hover: the bar says which
    /// app the pointer is on instead. The same wait, the same panel, the same closing as for the real Dock. With the
    /// previews off nothing opens. The Dock is hidden while the bar is on and must stay hidden, so nothing holds it up.
    /// Called when the panel has just opened, so the bar can take down anything it showed for the same icon.
    var onShown: (() -> Void)?

    func showFromBar(pid: pid_t, iconInWindowServer: CGRect) {
        guard settings.dockPreviewsEnabled else { return }
        let hover = Hover(pid: pid, icon: iconInWindowServer)
        guard hover.pid != shown?.pid else { return }
        if hover.pid == pending?.pid, showTimer?.isValid == true { return }
        if shown != nil, !aimingAtPanel() { hide() }
        pending = hover
        showTimer?.invalidate()
        showTimer = Timer.scheduledTimer(withTimeInterval: Self.hoverDelay, repeats: false) { [weak self] _ in
            guard let self, let pending = self.pending, pending == hover else { return }
            guard self.pointerIsOn(pending.icon) else { return }
            if self.shown != nil { self.hide() }
            self.show(pending)
        }
    }

    /// A preview panel is open (the Dock replica stays shown while one is).
    var isShowingPreview: Bool { shown != nil }

    /// A preview is open for this app (not for another one the pointer has since moved on to).
    func isShowingPreview(forPid pid: pid_t) -> Bool { shown?.pid == pid }

    /// The pointer left the bar's icon: a wait that has not finished is dropped. An open panel is left to its own tracking,
    /// which gives the pointer time to reach it.
    func hideFromBar() {
        guard shown == nil else { return }
        pending = nil
        showTimer?.invalidate()
        showTimer = nil
    }

    /// Close the panel now, open or not, and drop any wait: a right-click menu is about to open and the panel must not sit
    /// beside it. (`hideFromBar` leaves an open panel to its own tracking; this does not.)
    func closeForMenu() {
        hide()
    }

    /// A preview of one window is a picture of what the app already shows, and a hover that opens
    /// something on every icon is noise, so the panel opens only for an app with two or more
    /// windows (minimized and hidden ones count: they are what a preview is for). Pure, for tests.
    static func shouldShowPanel(windowCount: Int) -> Bool { windowCount >= 2 }

    /// After a close: list the app's windows again, or go when fewer than two are left.
    private func reshow() {
        guard let shown, let app = NSRunningApplication(processIdentifier: shown.pid) else { return }
        let windows = WindowCatalog.windows(of: app)
        if !Self.shouldShowPanel(windowCount: windows.count) { hide() } else {
            formerOutline = panel.frameInWindowServer
            panel.present(windows, iconInWindowServer: shown.icon, edge: DockEdge.current)
        }
    }

    private func hide() {
        showTimer?.invalidate()
        showTimer = nil
        trackTimer?.invalidate()
        trackTimer = nil
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
        if let moveMonitor { NSEvent.removeMonitor(moveMonitor) }
        moveMonitor = nil
        lastPointer = nil
        rushHoldUntil = .distantPast
        outsideSince = nil
        formerOutline = nil
        lastOnIcon = nil
        pending = nil
        shown = nil
        panel.dismiss()
        dockHold.release()
    }

    /// While the panel is up — and only then — follow the pointer, and close on a click
    /// anywhere that is not the panel (an icon click opens the app; a right-click opens the
    /// Dock's menu, which the panel must not cover).
    private func startTracking() {
        outsideSince = nil
        if trackTimer == nil {
            trackTimer = Timer.scheduledTimer(withTimeInterval: Self.trackInterval, repeats: true) { [weak self] _ in
                self?.track()
            }
        }
        if clickMonitor == nil {
            clickMonitor = NSEvent.addGlobalMonitorForEvents(
                matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in self?.hide() }
        }
        if moveMonitor == nil {
            moveMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] _ in
                self?.pointerMoved()
            }
        }
    }

    private func pointerMoved() {
        guard let shown else { return }
        let pointer = Self.pointerInWindowServerCoordinates()
        let rushing = lastPointer.map { $0.y - pointer.y >= Self.rushPoints } ?? false
        lastPointer = pointer
        guard settings.dockPreviewsHoldDock else { return }
        if Self.wantsDockHeld(pointer: pointer, icon: shown.icon, panel: panel.frameInWindowServer,
                              rushingUp: rushing, slack: Self.slack) {
            if shown.icon.insetBy(dx: -Self.slack, dy: -Self.slack).contains(pointer) {
                rushHoldUntil = Date().addingTimeInterval(Self.rushHoldSeconds)
            }
            holdDock()
        }
    }

    /// With the taskbar on, the real Dock is hidden by auto-hide on purpose and nothing may switch auto-hide off: that would
    /// bring the native Dock up in front of the preview.
    private func holdDock() {
        guard TaskbarRuntime.current?.isRunning != true else { return }
        dockHold.hold()
    }

    /// Should the Dock be held up with the pointer here? Yes in the panel and on the way to it, and
    /// — only while the pointer is rushing upward, which a click is not — from the top half of the
    /// icon, so a fast flick cannot get past before the hold lands. Never on the lower part of the
    /// icon, or on it while it is still: a click there must happen with auto-hide ON (with it off,
    /// macOS cut the clicked app's window short). Window-server coordinates (y down). Pure, for tests.
    static func wantsDockHeld(pointer: CGPoint, icon: CGRect, panel: CGRect?, rushingUp: Bool,
                              slack: CGFloat) -> Bool {
        let iconZone = icon.insetBy(dx: -slack, dy: -slack)
        if iconZone.contains(pointer) {
            return rushingUp && pointer.y < icon.minY + icon.height / 2
        }
        return keepsPanelOpen(pointer: pointer, icon: icon, panel: panel, slack: slack)
    }

    private func track() {
        guard let shown else { return hide() }
        let pointer = Self.pointerInWindowServerCoordinates()
        if shown.icon.insetBy(dx: -Self.slack, dy: -Self.slack).contains(pointer) { lastOnIcon = (pointer, Date()) }
        var inside = Self.keepsPanelOpen(pointer: pointer, icon: shown.icon,
                                         panel: panel.frameInWindowServer, slack: Self.slack)
            || aimingAtPanel()
        if let former = formerOutline {
            if former.contains(pointer) { inside = true } else { formerOutline = nil }
        }
        // The icon may have moved since (the Dock finishing its slide, or magnifying): ask the
        // Dock before counting the pointer as gone. Only on this path, so it costs nothing
        // while the pointer is over the panel.
        if !inside, let fresh = currentHover(), fresh.pid == shown.pid {
            self.shown = fresh
            inside = true
        }
        // The Dock is held up only while the pointer is in the panel or on its way there, and let go
        // the moment it is back on the icon.
        if settings.dockPreviewsHoldDock {
            let onIcon = shown.icon.insetBy(dx: -Self.slack, dy: -Self.slack).contains(pointer)
            if inside && !onIcon { holdDock() } else if onIcon && Date() >= rushHoldUntil { dockHold.releaseNow() }
        }
        if inside {
            outsideSince = nil
        } else if let since = outsideSince {
            if Date().timeIntervalSince(since) >= Self.leaveGrace { hide() }
        } else {
            outsideSince = Date()
        }
    }

    /// Is the pointer somewhere that keeps the panel open: the icon, the panel, or the gap
    /// between them (the band spanning both)? Window-server coordinates. Pure, for tests.
    static func keepsPanelOpen(pointer: CGPoint, icon: CGRect, panel: CGRect?, slack: CGFloat) -> Bool {
        let iconZone = icon.insetBy(dx: -slack, dy: -slack)
        if iconZone.contains(pointer) { return true }
        guard let panel, !panel.isEmpty else { return false }
        if panel.insetBy(dx: -slack, dy: -slack).contains(pointer) { return true }
        // The corridor between them: where the two overlap side to side, the whole span from
        // one to the other (a panel above a bottom Dock), or the same turned for a side Dock.
        let across = CGRect(x: max(iconZone.minX, panel.minX), y: min(iconZone.minY, panel.minY),
                            width: min(iconZone.maxX, panel.maxX) - max(iconZone.minX, panel.minX),
                            height: max(iconZone.maxY, panel.maxY) - min(iconZone.minY, panel.minY))
        let along = CGRect(x: min(iconZone.minX, panel.minX), y: max(iconZone.minY, panel.minY),
                           width: max(iconZone.maxX, panel.maxX) - min(iconZone.minX, panel.minX),
                           height: min(iconZone.maxY, panel.maxY) - max(iconZone.minY, panel.minY))
        return (across.width > 0 && across.contains(pointer)) || (along.height > 0 && along.contains(pointer))
    }

    private func aimingAtPanel() -> Bool {
        guard let last = lastOnIcon, Date().timeIntervalSince(last.at) < Self.aimWindow,
              let frame = panel.frameInWindowServer else { return false }
        return Self.isAiming(pointer: Self.pointerInWindowServerCoordinates(), from: last.point,
                             panel: frame, edge: DockEdge.current)
    }

    /// Is the pointer inside the triangle from where it left the icon (`from`) to the panel's
    /// near edge — on its way to the panel, whatever it crosses? Window-server coordinates
    /// (y down). Pure, for tests.
    static func isAiming(pointer: CGPoint, from apex: CGPoint, panel: CGRect, edge: DockEdge) -> Bool {
        let (a, b): (CGPoint, CGPoint)
        switch edge {
        case .bottom: (a, b) = (CGPoint(x: panel.minX, y: panel.maxY), CGPoint(x: panel.maxX, y: panel.maxY))
        case .left: (a, b) = (CGPoint(x: panel.minX, y: panel.minY), CGPoint(x: panel.minX, y: panel.maxY))
        case .right: (a, b) = (CGPoint(x: panel.maxX, y: panel.minY), CGPoint(x: panel.maxX, y: panel.maxY))
        }
        func side(_ p: CGPoint, _ q: CGPoint, _ r: CGPoint) -> CGFloat {
            (p.x - r.x) * (q.y - r.y) - (q.x - r.x) * (p.y - r.y)
        }
        let d1 = side(pointer, apex, a), d2 = side(pointer, a, b), d3 = side(pointer, b, apex)
        let negative = d1 < 0 || d2 < 0 || d3 < 0, positive = d1 > 0 || d2 > 0 || d3 > 0
        return !(negative && positive)
    }

    // ── Helpers ─────────────────────────────────────────────────────────────

    static func pointerInWindowServerCoordinates() -> CGPoint {
        let p = NSEvent.mouseLocation
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return CGPoint(x: p.x, y: primaryHeight - p.y)
    }

    private static func role(of e: AXUIElement) -> String? {
        var v: CFTypeRef?
        AXUIElementCopyAttributeValue(e, kAXRoleAttribute as CFString, &v)
        return v as? String
    }

    private static func subrole(of e: AXUIElement) -> String? {
        var v: CFTypeRef?
        AXUIElementCopyAttributeValue(e, kAXSubroleAttribute as CFString, &v)
        return v as? String
    }

    private static func frame(of e: AXUIElement) -> CGRect {
        var position: CFTypeRef?, size: CFTypeRef?
        AXUIElementCopyAttributeValue(e, kAXPositionAttribute as CFString, &position)
        AXUIElementCopyAttributeValue(e, kAXSizeAttribute as CFString, &size)
        var origin = CGPoint.zero, extent = CGSize.zero
        if let position { AXValueGetValue(position as! AXValue, .cgPoint, &origin) }
        if let size { AXValueGetValue(size as! AXValue, .cgSize, &extent) }
        return CGRect(origin: origin, size: extent)
    }
}

private func dockObserverCallback(observer: AXObserver, element: AXUIElement, notification: CFString,
                                  refcon: UnsafeMutableRawPointer?) {
    guard let refcon else { return }
    Unmanaged<DockPreviews>.fromOpaque(refcon).takeUnretainedValue().selectionChanged()
}

// ── The panel ───────────────────────────────────────────────────────────────

final class DockPreviewPanel {

    /// Every preview is this tall; its width follows its window's shape, so a portrait window
    /// is a narrow tile rather than a wide box with empty sides.
    static let previewHeight: CGFloat = 120
    static let minPreviewWidth: CGFloat = 48
    static let maxPreviewWidth: CGFloat = 300
    /// Around the preview, and the title row under it (as `DockPreviewTile` lays them out).
    static let tileInset: CGFloat = 3
    static let labelHeight: CGFloat = 18
    static var tileHeight: CGFloat { previewHeight + labelHeight + 2 * tileInset }
    static let spacing: CGFloat = 3
    static let padding: CGFloat = 4
    /// Between the icon and the panel.
    static let gap: CGFloat = 6
    static let screenMargin: CGFloat = 8

    var onOpen: ((SwitchableWindow) -> Void)?
    var onClose: ((SwitchableWindow) -> Void)?

    private var window: NSPanel?
    private var tiles: [DockPreviewTile] = []

    /// The panel's frame in the window server's coordinates, while it is on screen.
    var frameInWindowServer: CGRect? {
        guard let window, window.isVisible else { return nil }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let f = window.frame
        return CGRect(x: f.minX, y: primaryHeight - f.maxY, width: f.width, height: f.height)
    }

    /// The Dock popup's tile shape, as the shared layout takes it.
    static var shape: PreviewLayout {
        PreviewLayout(previewHeight: previewHeight, minPreviewWidth: minPreviewWidth,
                      maxPreviewWidth: maxPreviewWidth, tileInset: tileInset, labelHeight: labelHeight,
                      spacing: spacing, padding: padding, minScale: 0.5)
    }

    static func layout(aspects: [CGFloat], limit: CGSize) -> (frames: [CGRect], size: CGSize) {
        shape.layout(aspects: aspects, limit: limit)
    }

    /// Where the panel goes: beside the icon on the Dock's side, centred on it, and kept on
    /// `screen` (all in Cocoa coordinates, origin bottom-left). Pure, for tests.
    static func placement(size: CGSize, icon: CGRect, edge: DockEdge, screen: CGRect) -> CGRect {
        var origin: CGPoint
        switch edge {
        case .bottom: origin = CGPoint(x: icon.midX - size.width / 2, y: icon.maxY + gap)
        case .left: origin = CGPoint(x: icon.maxX + gap, y: icon.midY - size.height / 2)
        case .right: origin = CGPoint(x: icon.minX - gap - size.width, y: icon.midY - size.height / 2)
        }
        origin.x = min(max(origin.x, screen.minX + screenMargin), screen.maxX - screenMargin - size.width)
        origin.y = min(max(origin.y, screen.minY + screenMargin), screen.maxY - screenMargin - size.height)
        return CGRect(origin: origin, size: size)
    }

    func present(_ windows: [SwitchableWindow], iconInWindowServer icon: CGRect, edge dockEdge: DockEdge) {
        // On the bar the previews are always centred above the tile. On the Dock replica they follow the Dock's side, like the
        // real Dock's: above a bottom Dock's shelf, beside a side Dock's.
        let onBar = TaskbarRuntime.current?.isRunning == true && Settings.shared.taskbarStyle != .dock
        let edge: DockEdge = onBar ? .bottom : dockEdge
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let iconRect = CGRect(x: icon.minX, y: primaryHeight - icon.maxY, width: icon.width, height: icon.height)
        let screen = NSScreen.screens.first { $0.frame.contains(CGPoint(x: iconRect.midX, y: iconRect.midY)) }
            ?? NSScreen.main
        guard let screen else { return }
        let area = screen.frame
        let limit = edge == .bottom
            ? CGSize(width: area.width - 2 * Self.screenMargin, height: area.height * 0.5)
            : CGSize(width: area.width * 0.5, height: area.height - 2 * Self.screenMargin)
        let (frames, size) = Self.layout(aspects: windows.map { $0.bounds.width / max(1, $0.bounds.height) },
                                         limit: limit)

        let panel = window ?? makePanel()
        window = panel
        let content = panel.contentView!
        tiles.forEach { $0.removeFromSuperview() }
        tiles = zip(windows, frames).map { w, f in
            // Flipped: the layout counts rows down from the top.
            let frame = NSRect(x: f.minX, y: size.height - f.maxY, width: f.width, height: f.height)
            let tile = DockPreviewTile(frame: frame, window: w, icon: SwitcherPanel.appIcon(for: w.pid))
            if let image = WindowPreviews.shared.image(for: w.id) { tile.setThumbnail(image) }
            tile.onOpen = { [weak self] in self?.onOpen?(w) }
            tile.onClose = { [weak self] in self?.onClose?(w) }
            content.addSubview(tile)
            return tile
        }
        panel.setFrame(Self.placement(size: size, icon: iconRect, edge: edge, screen: area), display: true)
        panel.invalidateShadow()
        panel.orderFrontRegardless()
    }

    func setThumbnail(_ image: CGImage, for id: CGWindowID) {
        tiles.first { $0.target.id == id }?.setThumbnail(image)
    }

    func dismiss() {
        window?.orderOut(nil)
        tiles.forEach { $0.removeFromSuperview() }
        tiles = []
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        // Above the Dock (which sits at its own level, 20) so the panel is never under it.
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .transient, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.canHide = false   // opening it must not un-hide Anode (see `ClipboardPanel`)
        panel.becomesKeyOnlyIfNeeded = true
        let background = NSVisualEffectView()
        background.material = .hudWindow
        background.blendingMode = .behindWindow
        background.state = .active
        background.maskImage = RoundedMask.image(radius: 10)
        panel.contentView = background
        return panel
    }
}

/// One window in the Dock panel: its preview, its title, and a close button that shows on hover.
final class DockPreviewTile: NSView {

    let target: SwitchableWindow
    var onOpen: (() -> Void)?
    var onClose: (() -> Void)?

    private let preview = NSImageView()
    private let label: NSTextField
    let closeButton: NSButton
    /// Asked once, on the first hover: only a window with a close button of its own gets an ✕.
    private lazy var closable = WindowActivator.canClose(target)
    private var hovering = false { didSet { closeButton.isHidden = !(hovering && closable); needsDisplay = true } }

    init(frame: NSRect, window: SwitchableWindow, icon: NSImage?) {
        target = window
        let title = window.title.isEmpty ? window.appName : window.title
        label = NSTextField(labelWithString: window.desktop.map { "\($0) — \(title)" }
                            ?? (window.isOffScreen ? "\(title) — not on screen" : title))
        closeButton = NSButton(image: NSImage(systemSymbolName: "xmark.circle.fill",
                                              accessibilityDescription: "Close window") ?? NSImage(),
                               target: nil, action: nil)
        super.init(frame: frame)
        let labelHeight = DockPreviewPanel.labelHeight, inset = DockPreviewPanel.tileInset

        preview.frame = NSRect(x: inset, y: labelHeight + inset, width: frame.width - 2 * inset,
                               height: frame.height - labelHeight - 2 * inset)
        preview.imageScaling = .scaleProportionallyUpOrDown
        preview.image = icon
        preview.alphaValue = window.isOffScreen ? 0.6 : 1
        addSubview(preview)

        label.frame = NSRect(x: inset, y: 2, width: frame.width - 2 * inset, height: labelHeight - 2)
        label.font = .systemFont(ofSize: 11)
        label.textColor = .white
        label.alignment = .center
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)

        closeButton.isBordered = false
        closeButton.contentTintColor = .white
        closeButton.symbolConfiguration = .init(pointSize: 15, weight: .regular)
        closeButton.frame = NSRect(x: frame.width - 24, y: frame.height - 24, width: 20, height: 20)
        closeButton.target = self
        closeButton.action = #selector(closeClicked)
        closeButton.isHidden = true
        closeButton.toolTip = "Close window (or middle-click the preview)"
        addSubview(closeButton)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func setThumbnail(_ image: CGImage) {
        preview.image = NSImage(cgImage: image, size: NSSize(width: image.width / 2, height: image.height / 2))
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self))
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // Taken here so the click's mouse-up comes back to this tile.
    override func mouseDown(with event: NSEvent) {}

    /// A middle click closes the window without switching to it, as on the Windows taskbar.
    override func otherMouseDown(with event: NSEvent) {}
    override func otherMouseUp(with event: NSEvent) {
        guard event.buttonNumber == 2, closable,
              bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onClose?()
    }

    override func mouseUp(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onOpen?()
    }

    @objc private func closeClicked() { onClose?() }

    override func draw(_ dirtyRect: NSRect) {
        guard hovering else { return }
        NSColor.white.withAlphaComponent(0.18).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 7, yRadius: 7).fill()
    }
}
