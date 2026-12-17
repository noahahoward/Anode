import AppKit
import ApplicationServices
import Carbon.HIToolbox
import PowerKit

// ── Window actions (Beta Features) ──────────────────────────────────────────
//
// Put the front window in a half, a third, a quarter, the whole screen, the middle, or on the
// next display, from the keyboard. Rectangle (MIT, Ryan Hanson, itself based on Spectacle) was
// read for how this is done and what it gets right; this is written for Anode, with the same
// default shortcuts so a hand that knows Rectangle already knows this.
//
// What Rectangle does, and what is kept:
// - the window is moved through accessibility: size, then position, then size again (the first size
//   lets a window that would not fit at its old position be placed; the last corrects a window that
//   clamped the first), with the app's "enhanced user interface" switched off for the moment, because
//   an app that animates its own resizes (Terminal, some Electron apps) otherwise lands short;
// - a window that cannot be that size (a minimum size, or fixed) ends up as close as it can and is
//   kept on screen;
// - the size a window had before its first action is remembered, so Restore puts it back.
//
// What is different, and is the reason for writing it:
// - the usable area of a screen. Rectangle derives it from the Dock's auto-hide PREFERENCE and the
//   Dock's icon strip, so whenever the Dock is pinned up (which Anode's Dock previews do while a
//   preview is open) it takes the Dock's height off every window: measured 1130 -> 1027 pt, and the
//   window stays short once the Dock goes. Here the area is the screen below the menu bar whenever
//   the USER'S setting is auto-hide, which Anode knows even while it is holding the Dock up.
//
// The shortcuts are the user's to change (`ShortcutStore`) and are heard through one event tap
// (`KeybindCenter`), which sees a key before the system or another app does, so a chosen shortcut
// overrides macOS's own and Rectangle's. (The system's hot key service was tried first and does not:
// it reports success for Control-Right and the system switches desktop anyway.) Moving another app's
// window needs Accessibility, which the tap needs too.

/// What can be done to a window.
enum WindowAction: String, CaseIterable {
    case leftHalf, rightHalf, topHalf, bottomHalf
    case topLeft, topRight, bottomLeft, bottomRight
    case firstThird, centerThird, lastThird, firstTwoThirds, lastTwoThirds
    case maximize, maximizeHeight, center, restore
    case nextDisplay, previousDisplay

    var title: String {
        switch self {
        case .leftHalf: return "Left half"
        case .rightHalf: return "Right half"
        case .topHalf: return "Top half"
        case .bottomHalf: return "Bottom half"
        case .topLeft: return "Top left"
        case .topRight: return "Top right"
        case .bottomLeft: return "Bottom left"
        case .bottomRight: return "Bottom right"
        case .firstThird: return "First third"
        case .centerThird: return "Center third"
        case .lastThird: return "Last third"
        case .firstTwoThirds: return "First two thirds"
        case .lastTwoThirds: return "Last two thirds"
        case .maximize: return "Maximize"
        case .maximizeHeight: return "Maximize height"
        case .center: return "Center"
        case .restore: return "Restore"
        case .nextDisplay: return "Next display"
        case .previousDisplay: return "Previous display"
        }
    }

    /// Rectangle's own defaults (Control-Option), so the shortcuts you know still work.
    var shortcut: (key: Int, modifiers: Int, label: String) {
        let co = controlKey | optionKey, cos = controlKey | optionKey | shiftKey, coc = controlKey | optionKey | cmdKey
        switch self {
        case .leftHalf: return (kVK_LeftArrow, co, "⌃⌥←")
        case .rightHalf: return (kVK_RightArrow, co, "⌃⌥→")
        case .topHalf: return (kVK_UpArrow, co, "⌃⌥↑")
        case .bottomHalf: return (kVK_DownArrow, co, "⌃⌥↓")
        case .topLeft: return (kVK_ANSI_U, co, "⌃⌥U")
        case .topRight: return (kVK_ANSI_I, co, "⌃⌥I")
        case .bottomLeft: return (kVK_ANSI_J, co, "⌃⌥J")
        case .bottomRight: return (kVK_ANSI_K, co, "⌃⌥K")
        case .firstThird: return (kVK_ANSI_D, co, "⌃⌥D")
        case .centerThird: return (kVK_ANSI_F, co, "⌃⌥F")
        case .lastThird: return (kVK_ANSI_G, co, "⌃⌥G")
        case .firstTwoThirds: return (kVK_ANSI_E, co, "⌃⌥E")
        case .lastTwoThirds: return (kVK_ANSI_T, co, "⌃⌥T")
        case .maximize: return (kVK_Return, co, "⌃⌥↩")
        case .maximizeHeight: return (kVK_UpArrow, cos, "⌃⌥⇧↑")
        case .center: return (kVK_ANSI_C, co, "⌃⌥C")
        case .restore: return (kVK_Delete, co, "⌃⌥⌫")
        case .nextDisplay: return (kVK_RightArrow, coc, "⌃⌥⌘→")
        case .previousDisplay: return (kVK_LeftArrow, coc, "⌃⌥⌘←")
        }
    }
}

/// Where a window goes. All pure, in the window server's coordinates (origin top-left, y down), the
/// same ones accessibility uses, so nothing is flipped on the way to a window.
enum WindowGeometry {

    /// The part of a screen windows are placed in, as a rectangle in the window server's coordinates.
    ///
    /// With auto-hide the Dock takes no room, so this is the screen below the menu bar, WHATEVER
    /// `visibleFrame` says: it shrinks while the Dock is up, and while Anode holds the Dock up for a
    /// preview, which would put every window the height of the Dock short. Without auto-hide the Dock
    /// is part of the user's layout and `visibleFrame` is right.
    ///
    /// `screenFrame` and `visibleFrame` are AppKit's (origin bottom-left); `primaryHeight` flips them.
    ///
    /// `reserved` is the strip along each edge something of Anode's own covers (the taskbar) that the Dock no
    /// longer reserves: windows are placed clear of it, whatever the Dock setting.
    static func usableArea(screenFrame: CGRect, visibleFrame: CGRect, userAutoHidesDock: Bool,
                           primaryHeight: CGFloat, reserved: ScreenInsets = .zero) -> CGRect {
        var area: CGRect
        if userAutoHidesDock {
            let menuBar = max(0, screenFrame.maxY - visibleFrame.maxY)
            area = CGRect(x: screenFrame.minX, y: screenFrame.minY, width: screenFrame.width,
                          height: screenFrame.height - menuBar)
        } else {
            area = visibleFrame
        }
        // AppKit's coordinates: the bottom strip raises the area's bottom edge.
        area = CGRect(x: area.minX + reserved.left, y: area.minY + reserved.bottom,
                      width: max(0, area.width - reserved.left - reserved.right),
                      height: max(0, area.height - reserved.bottom - reserved.top))
        return CGRect(x: area.minX, y: primaryHeight - area.maxY, width: area.width, height: area.height)
    }

    /// The frame `action` gives a window currently at `frame`, within `area`. nil for the actions that
    /// are not a rectangle on one screen (restore, display moves). Whole points, with the last part
    /// taking the remainder, so two halves or three thirds always meet and never leave a gap.
    static func frame(for action: WindowAction, from frame: CGRect, in area: CGRect) -> CGRect? {
        let x = area.minX, y = area.minY, w = area.width, h = area.height
        let halfW = (w / 2).rounded(.down), halfH = (h / 2).rounded(.down)
        let third = (w / 3).rounded(.down), twoThirds = (w * 2 / 3).rounded(.down)
        switch action {
        case .leftHalf: return CGRect(x: x, y: y, width: halfW, height: h)
        case .rightHalf: return CGRect(x: x + halfW, y: y, width: w - halfW, height: h)
        case .topHalf: return CGRect(x: x, y: y, width: w, height: halfH)
        case .bottomHalf: return CGRect(x: x, y: y + halfH, width: w, height: h - halfH)
        case .topLeft: return CGRect(x: x, y: y, width: halfW, height: halfH)
        case .topRight: return CGRect(x: x + halfW, y: y, width: w - halfW, height: halfH)
        case .bottomLeft: return CGRect(x: x, y: y + halfH, width: halfW, height: h - halfH)
        case .bottomRight: return CGRect(x: x + halfW, y: y + halfH, width: w - halfW, height: h - halfH)
        case .firstThird: return CGRect(x: x, y: y, width: third, height: h)
        case .centerThird: return CGRect(x: x + third, y: y, width: third, height: h)
        case .lastThird: return CGRect(x: x + 2 * third, y: y, width: w - 2 * third, height: h)
        case .firstTwoThirds: return CGRect(x: x, y: y, width: twoThirds, height: h)
        case .lastTwoThirds: return CGRect(x: x + w - twoThirds, y: y, width: twoThirds, height: h)
        case .maximize: return area
        case .maximizeHeight: return CGRect(x: frame.minX, y: y, width: frame.width, height: h)
        case .center:
            let size = CGSize(width: min(frame.width, w), height: min(frame.height, h))
            return CGRect(x: x + ((w - size.width) / 2).rounded(.down), y: y + ((h - size.height) / 2).rounded(.down),
                          width: size.width, height: size.height)
        case .restore, .nextDisplay, .previousDisplay: return nil
        }
    }

    /// `frame` carried from one screen's usable area to another's, keeping where it sits and how much of
    /// the screen it takes, so a window half the height of one display is half the height of the next.
    static func carried(_ frame: CGRect, from source: CGRect, to destination: CGRect) -> CGRect {
        guard source.width > 0, source.height > 0 else { return frame }
        let sx = destination.width / source.width, sy = destination.height / source.height
        var r = CGRect(x: destination.minX + (frame.minX - source.minX) * sx,
                       y: destination.minY + (frame.minY - source.minY) * sy,
                       width: min(frame.width * sx, destination.width), height: min(frame.height * sy, destination.height))
        r.origin.x = min(max(r.minX, destination.minX), destination.maxX - r.width)
        r.origin.y = min(max(r.minY, destination.minY), destination.maxY - r.height)
        return CGRect(x: r.minX.rounded(), y: r.minY.rounded(), width: r.width.rounded(), height: r.height.rounded())
    }

    /// A window that could not be made `wanted` (it has a minimum size) ends up `actual`; keep it inside
    /// `area`, with the edge the action was aimed at kept where it was meant to be.
    static func kept(_ actual: CGRect, wanted: CGRect, in area: CGRect) -> CGRect {
        var r = actual
        // Aim for the same side: a window placed at the right edge that came out wider grows leftward.
        if wanted.maxX >= area.maxX - 0.5 { r.origin.x = wanted.maxX - r.width }
        if wanted.maxY >= area.maxY - 0.5 { r.origin.y = wanted.maxY - r.height }
        r.origin.x = min(max(r.minX, area.minX), max(area.minX, area.maxX - r.width))
        r.origin.y = min(max(r.minY, area.minY), max(area.minY, area.maxY - r.height))
        return r
    }

    /// The screen a window is mostly on: the one its frame overlaps most, or the one nearest its centre.
    static func screenIndex(for frame: CGRect, in areas: [CGRect]) -> Int? {
        guard !areas.isEmpty else { return nil }
        let overlaps = areas.map { a -> CGFloat in
            let i = a.intersection(frame)
            return i.isNull ? 0 : i.width * i.height
        }
        if let best = overlaps.max(), best > 0 { return overlaps.firstIndex(of: best) }
        let c = CGPoint(x: frame.midX, y: frame.midY)
        return areas.indices.min { distance(c, areas[$0]) < distance(c, areas[$1]) }
    }

    private static func distance(_ p: CGPoint, _ r: CGRect) -> CGFloat {
        let dx = max(r.minX - p.x, 0, p.x - r.maxX), dy = max(r.minY - p.y, 0, p.y - r.maxY)
        return hypot(dx, dy)
    }
}

/// One window, through accessibility.
///
/// A window of THIS process is never touched through accessibility. The accessibility server answers a request
/// for one of our own windows from a thread of its own and then waits on the main thread, while the main
/// thread, mid display-cycle, waits on a view lock that request holds: a deadlock, measured twice on
/// 2026-11-05 (main thread in `NSViewHierarchyLock lockForReading`, the drag queue in `AXUIElementSetAttributeValue`
/// → `-[NSWindow _setFrameCommon:]`) that froze the app and, with its event taps, the whole Mac. The drag
/// snapper reaches here from a background queue, which is what made it possible. So our own windows are
/// read and moved with `NSWindow` itself, on the main thread, and every other app's through accessibility.
struct AccessibleWindow {
    let element: AXUIElement
    let pid: pid_t
    /// Set for a window of this process; `element` is then a placeholder that is never queried.
    var local: NSWindow? = nil

    static var ownPID: pid_t { ProcessInfo.processInfo.processIdentifier }

    static func own(_ window: NSWindow) -> AccessibleWindow {
        AccessibleWindow(element: AXUIElementCreateApplication(ownPID), pid: ownPID, local: window)
    }

    /// Run `body` on the main thread and wait for it (straight away if already there). Nothing on the main
    /// thread ever waits for the queues that call this, so the wait cannot close a loop.
    static func onMain<T>(_ body: () -> T) -> T {
        Thread.isMainThread ? body() : DispatchQueue.main.sync { body() }
    }

    /// Screen coordinates, y down from the top of the primary display (accessibility's), from AppKit's, y up.
    static func accessibilityFrame(_ f: NSRect) -> CGRect {
        let h = NSScreen.screens.first?.frame.height ?? 0
        return CGRect(x: f.minX, y: h - f.maxY, width: f.width, height: f.height)
    }

    static func appKitFrame(_ f: CGRect) -> NSRect {
        let h = NSScreen.screens.first?.frame.height ?? 0
        return NSRect(x: f.minX, y: h - f.maxY, width: f.width, height: f.height)
    }

    /// The window with keyboard focus in the front app, if it is one that can be moved.
    static func front() -> AccessibleWindow? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        // A stopped app answers nothing: asking it for its focused window waits until it times out.
        if UltraQuiet.isFrozen(pid: app.processIdentifier) { return nil }
        if app.processIdentifier == ownPID {
            return onMain {
                guard let w = NSApp.keyWindow ?? NSApp.mainWindow, w.isVisible, !w.isSheet,
                      !w.styleMask.contains(.fullScreen) else { return nil }
                return AccessibleWindow.own(w)
            }
        }
        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &focused) == .success,
              let window = focused, CFGetTypeID(window) == AXUIElementGetTypeID() else { return nil }
        let w = AccessibleWindow(element: window as! AXUIElement, pid: app.processIdentifier)
        // A sheet or a full-screen window is not something to place.
        if w.string(kAXSubroleAttribute) == kAXSheetRole as String { return nil }
        if w.bool("AXFullScreen") == true { return nil }
        return w
    }

    var frame: CGRect? {
        if let local { return Self.onMain { Self.accessibilityFrame(local.frame) } }
        guard let p = point(kAXPositionAttribute), let s = size(kAXSizeAttribute) else { return nil }
        return CGRect(origin: p, size: s)
    }

    var isResizable: Bool {
        if let local { return Self.onMain { local.styleMask.contains(.resizable) } }
        var settable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(element, kAXSizeAttribute as CFString, &settable) == .success && settable.boolValue
    }

    var windowID: CGWindowID? {
        if let local { return Self.onMain { local.windowServerID } }
        typealias GetWindow = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
        guard let sym = dlsym(dlopen(nil, RTLD_NOW), "_AXUIElementGetWindow") else { return nil }
        var id: CGWindowID = 0
        return unsafeBitCast(sym, to: GetWindow.self)(element, &id) == .success && id != 0 ? id : nil
    }

    /// Place the window and return the frame it actually took. Size, then position, then size, with the
    /// app's enhanced user interface off for the duration (see the header).
    @discardableResult
    func setFrame(_ frame: CGRect) -> CGRect? {
        if let local {
            return Self.onMain {
                local.setFrame(Self.appKitFrame(frame), display: true)
                return Self.accessibilityFrame(local.frame)
            }
        }
        let app = AXUIElementCreateApplication(pid)
        var enhanced: CFTypeRef?
        let hadEnhanced = AXUIElementCopyAttributeValue(app, "AXEnhancedUserInterface" as CFString, &enhanced) == .success
            && (enhanced as? Bool) == true
        if hadEnhanced { AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanFalse) }
        defer { if hadEnhanced { AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue) } }
        if isResizable { setSize(frame.size) }
        setPosition(frame.origin)
        if isResizable { setSize(frame.size) }
        return self.frame
    }

    private func setSize(_ s: CGSize) {
        var v = s
        if let value = AXValueCreate(.cgSize, &v) { AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, value) }
    }

    private func setPosition(_ p: CGPoint) {
        var v = p
        if let value = AXValueCreate(.cgPoint, &v) { AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, value) }
    }

    private func point(_ attribute: String) -> CGPoint? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &v) == .success, let v else { return nil }
        var p = CGPoint.zero
        return AXValueGetValue(v as! AXValue, .cgPoint, &p) ? p : nil
    }

    private func size(_ attribute: String) -> CGSize? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &v) == .success, let v else { return nil }
        var s = CGSize.zero
        return AXValueGetValue(v as! AXValue, .cgSize, &s) ? s : nil
    }

    private func string(_ attribute: String) -> String? {
        var v: CFTypeRef?
        AXUIElementCopyAttributeValue(element, attribute as CFString, &v)
        return v as? String
    }

    private func bool(_ attribute: String) -> Bool? {
        var v: CFTypeRef?
        AXUIElementCopyAttributeValue(element, attribute as CFString, &v)
        return v as? Bool
    }
}

/// Does the user keep the Dock hidden? The setting they chose, not what the Dock is doing at this
/// moment: while Anode holds the Dock up for a preview the stored preference reads "off", and a window
/// placed then must still be sized for the Dock they actually want.
enum DockIntent {
    static func userAutoHidesDock(isEnabled: Bool? = DockAutoHide.isEnabled,
                                  heldByAnode: Bool = UserDefaults.standard.bool(forKey: DockHold.recordKey)) -> Bool {
        heldByAnode ? true : (isEnabled ?? false)
    }
}

/// Carries out the actions.
final class WindowSnapper {

    private let settings: Settings
    private let prefs: WindowPrefs
    private var settingToken: AnyObject?
    /// What each window was last given by an action, for pressing the same one again (see `WindowGeometry.nextStep`).
    private var lastPlacements: [CGWindowID: WindowGeometry.LastPlacement] = [:]
    /// The frame a window had before its first action here, for Restore. Keyed by window number.
    private var restoreFrames: [CGWindowID: CGRect] = [:]
    private(set) var isRunning = false
    private static let owner = "windowActions"

    init(settings: Settings = .shared, prefs: WindowPrefs = .shared) {
        self.settings = settings
        self.prefs = prefs
        settingToken = settings.observe(Settings.Key.windowSnapperEnabled) { [weak self] in self?.apply() }
        apply()
    }

    /// Listen while the setting is on. The shortcuts are the user's (see `ShortcutStore`), and go through the
    /// event tap in `KeybindCenter` rather than the system's hot key service, so they override macOS's own.
    func apply() {
        if settings.windowSnapperEnabled {
            guard !isRunning else { return }
            KeybindCenter.shared.register(owner: Self.owner, commands: ShortcutCommands.window) { [weak self] id in
                if let action = WindowAction.allCases.first(where: { $0.commandID == id }) { self?.perform(action) }
            }
            isRunning = true
        } else {
            KeybindCenter.shared.unregister(owner: Self.owner)
            isRunning = false
        }
    }

    // ── Doing it ────────────────────────────────────────────────────────────

    /// The usable area of every screen, in the order macOS lists them, for the user's Dock setting.
    static func usableAreas() -> [CGRect] {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let autoHide = DockIntent.userAutoHidesDock()
        let reserved = TaskbarRuntime.reservedInsets
        return NSScreen.screens.enumerated().map { index, screen in
            WindowGeometry.usableArea(screenFrame: screen.frame, visibleFrame: screen.visibleFrame,
                                      userAutoHidesDock: autoHide, primaryHeight: primaryHeight,
                                      reserved: index == 0 ? reserved : .zero)
        }
    }

    /// Screens left to right, then top to bottom: the order "next display" goes in.
    static func displayOrder(_ areas: [CGRect]) -> [Int] {
        areas.indices.sorted { (areas[$0].minX, areas[$0].minY) < (areas[$1].minX, areas[$1].minY) }
    }

    func perform(_ action: WindowAction) {
        // A preview holding the Dock up would make macOS cut the window short; let go of it first.
        if let previews = (NSApp.delegate as? AppDelegate)?.dockPreviews {
            previews.runWithDockReleased { [weak self] in self?.place(action) }
        } else {
            place(action)
        }
    }

    private func place(_ action: WindowAction) {
        guard AccessibilityAccess.isTrusted, let window = AccessibleWindow.front() else {
            NSSound.beep()
            return
        }
        place(action, on: window, restoreFrame: nil, pointer: nil)
    }

    /// A window dropped on a snap zone: placed on the screen the POINTER is on (the window may still be
    /// mostly on the one it came from), with the frame it was dragged from as what Restore returns to.
    /// Lets go of a Dock held up for a preview first, like every placement.
    func placeDragged(_ action: WindowAction, on window: AccessibleWindow, restoreFrame: CGRect, pointer: CGPoint) {
        let go = { [weak self] in self?.place(action, on: window, restoreFrame: restoreFrame, pointer: pointer) }
        if let previews = (NSApp.delegate as? AppDelegate)?.dockPreviews {
            previews.runWithDockReleased { go() }
        } else {
            go()
        }
    }

    func place(_ action: WindowAction, on window: AccessibleWindow, restoreFrame: CGRect?, pointer: CGPoint?) {
        guard let current = window.frame else { return }
        let id = window.windowID
        let areas = Self.usableAreas()
        // The screen: under the pointer for a drop, otherwise where the window mostly is.
        let pointerScreen = pointer.flatMap { SnapZones.screenIndex(of: $0, in: WindowDragSnapper.screenFrames()) }
        guard let here = pointerScreen ?? WindowGeometry.screenIndex(for: current, in: areas) else { return }
        if let restoreFrame { remember(id, restoreFrame) }

        var target: CGRect?
        switch action {
        case .restore:
            guard let id, let saved = restoreFrames[id] else { NSSound.beep(); return }
            target = saved
            restoreFrames[id] = nil
        case .nextDisplay, .previousDisplay:
            let order = Self.displayOrder(areas)
            guard order.count > 1, let at = order.firstIndex(of: here) else { NSSound.beep(); return }
            let step = action == .nextDisplay ? 1 : order.count - 1
            let there = order[(at + step) % order.count]
            remember(id, current)
            target = WindowGeometry.carried(current, from: areas[here], to: areas[there])
            apply(target!, to: window, in: areas[there])
            return
        default:
            // Pressed again on a window still where it was put, a half steps to two thirds, then a third. A drop
            // from a drag (which has a restore frame) never cycles.
            var step = action
            if prefs.cycles, restoreFrame == nil, let id {
                step = WindowGeometry.nextStep(for: action, last: lastPlacements[id], current: current)
            }
            target = WindowGeometry.placement(for: step, from: current, in: areas[here], gap: CGFloat(prefs.gap))
            remember(id, current)
            if let target {
                apply(target, to: window, in: areas[here])
                if let id { lastPlacements[id] = .init(pressed: action, step: step, frame: window.frame ?? target) }
                if lastPlacements.count > 200 { lastPlacements.removeValue(forKey: lastPlacements.keys.first!) }
            }
            return
        }
        if let target { apply(target, to: window, in: areas[here]) }
    }

    /// The first frame seen for a window is what Restore returns to; later actions do not overwrite it.
    private func remember(_ id: CGWindowID?, _ frame: CGRect) {
        guard let id, restoreFrames[id] == nil else { return }
        restoreFrames[id] = frame
        if restoreFrames.count > 200 { restoreFrames.removeValue(forKey: restoreFrames.keys.first!) }
    }

    private func apply(_ target: CGRect, to window: AccessibleWindow, in area: CGRect) {
        guard let actual = window.setFrame(target) else { return }
        // A window with a minimum size came out bigger than asked: keep it inside, aimed at its edge.
        if abs(actual.width - target.width) > 1 || abs(actual.height - target.height) > 1 {
            let kept = WindowGeometry.kept(actual, wanted: target, in: area)
            if kept != actual { window.setFrame(CGRect(origin: kept.origin, size: actual.size)) }
        }
    }
}
