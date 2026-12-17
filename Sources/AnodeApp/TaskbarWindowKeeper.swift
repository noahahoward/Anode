import AppKit
import ApplicationServices
import PowerKit

/// Keeps the front window out from under the bar. The real Dock is hidden while the bar is on, so no window manager (Anode's,
/// Rectangle, Magnet, macOS's own) is told to stop above it: this shortens a window that ends under the bar, a moment after
/// it stopped moving. It watches only the front app's focused window through accessibility notifications, so it costs
/// nothing while no window is moving.
final class TaskbarWindowKeeper {
    private let reserved: () -> ScreenInsets
    private let isBarShowing: () -> Bool
    private var observer: AXObserver?
    private var observedPID: pid_t?
    private var observedApp: AXUIElement?
    private var observedWindow: AXUIElement?
    private var settle: Timer?
    private var tokens: [NSObjectProtocol] = []
    /// A window that will not shrink (an app's own minimum) is tried a few times, then left.
    private var attempts = 0
    private var attemptsSince = Date.distantPast
    private(set) var isStarted = false
    /// Whether it shortens windows that end under the bar. Off, it still follows the front window, only to tell when that window
    /// goes full screen or comes back.
    var shrinksWindows = true
    /// Told when the front app's focused window on the main screen goes full screen or stops being. A full-screen window that
    /// has no Space of its own (a browser's full-screen video) never changes the Space or the front app, so nothing else tells.
    var onFullScreenChange: ((Bool) -> Void)?
    private var frontIsFullScreen = false

    init(reserved: @escaping () -> ScreenInsets, isBarShowing: @escaping () -> Bool) {
        self.reserved = reserved
        self.isBarShowing = isBarShowing
    }

    func start() {
        guard !isStarted else { return }
        isStarted = true
        let ws = NSWorkspace.shared.notificationCenter
        tokens.append(ws.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            self?.attachToFrontApp()
        })
        tokens.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                             object: nil, queue: .main) { [weak self] _ in self?.scheduleFit() })
        attachToFrontApp()
    }

    func stop() {
        guard isStarted else { return }
        isStarted = false
        settle?.invalidate(); settle = nil
        for t in tokens { NSWorkspace.shared.notificationCenter.removeObserver(t); NotificationCenter.default.removeObserver(t) }
        tokens = []
        detach()
    }

    /// The bar's height or visibility changed: look at the front window again.
    func barChanged() { if isStarted { scheduleFit() } }

    // ── Following the front window ──────────────────────────────────────────

    private func attachToFrontApp() {
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
            detach()
            return
        }
        if observedPID != app.processIdentifier {
            detach()
            var made: AXObserver?
            guard AXObserverCreate(app.processIdentifier, keeperCallback, &made) == .success, let made else { return }
            let element = AXUIElementCreateApplication(app.processIdentifier)
            let refcon = Unmanaged.passUnretained(self).toOpaque()
            for name in [kAXFocusedWindowChangedNotification, kAXMainWindowChangedNotification, kAXWindowCreatedNotification] {
                AXObserverAddNotification(made, element, name as CFString, refcon)
            }
            CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(made), .commonModes)
            observer = made
            observedPID = app.processIdentifier
            observedApp = element
        }
        watchFocusedWindow()
        scheduleFit()
    }

    /// Moves and resizes of the focused window are what to hear; a new focused window replaces the old one.
    fileprivate func watchFocusedWindow() {
        guard let observer, let app = observedApp else { return }
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        if let old = observedWindow {
            for name in [kAXMovedNotification, kAXResizedNotification] { AXObserverRemoveNotification(observer, old, name as CFString) }
            observedWindow = nil
        }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &value) == .success,
              let window = value, CFGetTypeID(window) == AXUIElementGetTypeID() else { return }
        let element = window as! AXUIElement
        for name in [kAXMovedNotification, kAXResizedNotification] {
            AXObserverAddNotification(observer, element, name as CFString, refcon)
        }
        observedWindow = element
    }

    private func setFullScreen(_ value: Bool) {
        guard value != frontIsFullScreen else { return }
        frontIsFullScreen = value
        onFullScreenChange?(value)
    }

    private func detach() {
        setFullScreen(false)
        if let observer { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes) }
        observer = nil
        observedPID = nil
        observedApp = nil
        observedWindow = nil
    }

    // ── Fitting ─────────────────────────────────────────────────────────────

    /// One look soon after the last change: a window manager moves and resizes in several steps, and a window being dragged by
    /// hand is left until the button is up. A move or resize is looked at almost at once (`quick`), so a window that was zoomed
    /// or tiled under the bar is shortened before the person sees it settle there; a change of window or screen waits a little
    /// longer for things to settle.
    fileprivate func scheduleFit(quick: Bool = false) {
        settle?.invalidate()
        settle = Timer.scheduledTimer(withTimeInterval: quick ? 0.02 : 0.25, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.settle = nil
            if NSEvent.pressedMouseButtons != 0 { return self.scheduleFit(quick: false) }
            self.fit()
        }
    }

    private func fit() {
        if observedWindow == nil { watchFocusedWindow() }
        guard let window = observedWindow, let screen = NSScreen.screens.first else { return setFullScreen(false) }
        let v = DockAX.values(window, [kAXSubroleAttribute, kAXPositionAttribute, kAXSizeAttribute, "AXFullScreen"])
        guard v[0] as? String == kAXStandardWindowSubrole, let pv = v[1], let sv = v[2] else { return setFullScreen(false) }
        var origin = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(pv as! AXValue, .cgPoint, &origin), AXValueGetValue(sv as! AXValue, .cgSize, &size) else {
            return setFullScreen(false)
        }
        // Full screen on the main screen: the bar stands aside, as the Dock does.
        let fullScreen = (v[3] as? Bool) == true && origin.x >= -1 && origin.x < screen.frame.width
        setFullScreen(fullScreen)
        let insets = reserved()
        // A Dock that floats over windows (auto-hide) reserves nothing, so no window is moved for it.
        guard shrinksWindows, !fullScreen, isBarShowing(), !insets.isZero else { return }
        // The window server's coordinates for the main screen start at its top-left corner, which is (0, 0).
        let area = CGRect(x: 0, y: 0, width: screen.frame.width, height: screen.frame.height)
        guard let fitted = TaskbarWindowFit.fitted(CGRect(origin: origin, size: size), screen: area, reserved: insets) else {
            attempts = 0
            return
        }
        if Date().timeIntervalSince(attemptsSince) > 3 { attempts = 0; attemptsSince = Date() }
        attempts += 1
        guard attempts <= 3 else { return }
        // A Dock on the left (or the top) moves the window's origin as well: moved first, so it is not left under the shelf
        // with only its far edge cut off.
        if fitted.origin != origin {
            var newOrigin = fitted.origin
            if let position = AXValueCreate(.cgPoint, &newOrigin) {
                AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, position)
            }
        }
        var newSize = fitted.size
        guard let value = AXValueCreate(.cgSize, &newSize) else { return }
        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, value)
    }

    deinit { stop() }
}

private func keeperCallback(observer: AXObserver, element: AXUIElement, notification: CFString, refcon: UnsafeMutableRawPointer?) {
    guard let refcon else { return }
    let keeper = Unmanaged<TaskbarWindowKeeper>.fromOpaque(refcon).takeUnretainedValue()
    let name = notification as String
    if name == kAXFocusedWindowChangedNotification as String || name == kAXMainWindowChangedNotification as String
        || name == kAXWindowCreatedNotification as String {
        keeper.watchFocusedWindow()
    }
    keeper.scheduleFit(quick: name == kAXMovedNotification as String || name == kAXResizedNotification as String)
}
