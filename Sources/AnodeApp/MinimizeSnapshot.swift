import AppKit

/// A minimized window cannot be captured, and the Dock shows it as its own picture, so the picture is taken before: when the pointer
/// goes down on the top-left corner of a window (where the minimize button is) always, and on a click anywhere in a window at most
/// every few seconds, which is what Command-M (no event Anode may listen to) and the green and yellow buttons of an app's own
/// menu fall back on. The picture goes into `WindowPreviews`, which the Dock replica draws minimized tiles from. Nothing runs
/// between clicks, and nothing without Screen Recording (the tile then shows the app's icon, as before).
final class MinimizeSnapshot {
    /// The window's top-left corner where its three buttons are, in points.
    static let buttonCorner = CGSize(width: 90, height: 30)

    /// Windows of apps the person hid (while the hidden list is locked) are never captured.
    var skipsWindows: (pid_t) -> Bool = { _ in false }
    private var monitors: [Any] = []

    func start() {
        guard monitors.isEmpty else { return }
        // Mouse events need no permission of their own (key events would: Input Monitoring).
        monitors = [NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in self?.pointerDown() }].compactMap { $0 }
    }

    func stop() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors = []
    }

    /// The windows on screen, front to back, that are ordinary windows (layer 0).
    private static func windows() -> [(id: CGWindowID, pid: pid_t, bounds: CGRect)] {
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return info.compactMap { entry in
            guard (entry[kCGWindowLayer as String] as? Int) == 0,
                  let number = entry[kCGWindowNumber as String] as? Int,
                  let pid = entry[kCGWindowOwnerPID as String] as? Int32,
                  let dict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dict) else { return nil }
            return (CGWindowID(number), pid, bounds)
        }
    }

    /// The longest a picture is left before a click in the same window takes another.
    static let refreshEvery: TimeInterval = 5
    private var lastTaken: [CGWindowID: Date] = [:]

    private func pointerDown() {
        guard ScreenRecordingAccess.isGranted else { return }
        // Window-server coordinates: origin top-left, as the pointer in `CGEvent`.
        guard let point = CGEvent(source: nil)?.location else { return }
        guard let window = Self.windows().first(where: { $0.bounds.contains(point) }), window.pid != getpid(), !skipsWindows(window.pid) else { return }
        let onButtons = point.x - window.bounds.minX <= Self.buttonCorner.width && point.y - window.bounds.minY <= Self.buttonCorner.height
        let now = Date()
        if !onButtons, let last = lastTaken[window.id], now.timeIntervalSince(last) < Self.refreshEvery { return }
        lastTaken[window.id] = now
        if lastTaken.count > 200 { lastTaken = lastTaken.filter { now.timeIntervalSince($0.value) < Self.refreshEvery } }
        WindowPreviews.shared.refresh([window.id])
    }
}
