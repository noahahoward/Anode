import AppKit
import QuartzCore
import PowerKit

/// The Dock's launch bounce for an app clicked on the bar: the icon hops up and down until the app has finished starting.
/// The hop goes above the bar, so the icon is drawn by a small panel of its own over the bar's tile (which stops drawing it
/// meanwhile); the panel takes no clicks and is gone when the hop ends.
final class TaskbarBounce {
    private struct Run {
        let panel: NSPanel
        let start: Date
        let bundleID: String?
    }

    /// One hop: up, down, then a short rest.
    static let hop: TimeInterval = 0.7
    /// It never stops before two hops, so a fast launch still reads as a bounce.
    static let minimum: TimeInterval = 1.4
    /// An app that never finishes starting does not bounce forever.
    static let timeout: TimeInterval = 20
    /// How high the icon jumps, as a share of its own height.
    static let heightRatio: CGFloat = 0.6

    private var runs: [String: Run] = [:]
    private var timer: Timer?
    /// The paths of the icons being bounced, for the bar to leave undrawn.
    var onChange: (Set<String>) -> Void = { _ in }

    /// Whether the bounce is over: the app is up and has finished launching, after at least two hops and at the end of a hop;
    /// or too long has passed. Pure, for tests.
    static func isDone(elapsed: TimeInterval, launched: Bool) -> Bool {
        if elapsed >= timeout { return true }
        guard launched, elapsed >= minimum else { return false }
        let intoHop = elapsed.truncatingRemainder(dividingBy: hop)
        return intoHop < 0.12 || hop - intoHop < 0.02
    }

    /// Draws the icon and, when the app has a count, its pill, so the pill goes up and down with the icon.
    private final class Art: NSView {
        let image: NSImage
        let badge: String?
        let iconRect: CGRect
        let tile: CGFloat
        init(frame: NSRect, image: NSImage, badge: String?, iconRect: CGRect, tile: CGFloat) {
            self.image = image; self.badge = badge; self.iconRect = iconRect; self.tile = tile
            super.init(frame: frame)
            wantsLayer = true
        }
        required init?(coder: NSCoder) { fatalError() }
        override func draw(_ dirtyRect: NSRect) {
            image.draw(in: iconRect, from: .zero, operation: .sourceOver, fraction: 1)
            if let badge { DockBadgeArt.draw(badge, near: iconRect, tile: tile) }
        }
    }

    func start(item: TaskbarItem, frame: NSRect, image: NSImage) {
        guard let path = item.url?.path, runs[path] == nil else { return }
        let jump = (frame.height * Self.heightRatio).rounded()
        // Room for the pill, which sticks out past the icon's top-right corner.
        let over = item.badge == nil ? 0 : DockBadgeArt.overhang(tile: frame.height)
        let panel = NSPanel(contentRect: NSRect(x: frame.minX, y: frame.minY, width: frame.width + over, height: frame.height + jump + over),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.canHide = false
        panel.isReleasedWhenClosed = false
        let content = NSView(frame: NSRect(origin: .zero, size: panel.frame.size))
        content.wantsLayer = true
        // The art is the icon's size plus the room for the pill, with the icon at the panel's bottom-left as before.
        let picture = Art(frame: NSRect(x: 0, y: 0, width: frame.width + over, height: frame.height + over), image: image,
                          badge: item.badge, iconRect: NSRect(x: 0, y: 0, width: frame.width, height: frame.height), tile: frame.height)
        content.addSubview(picture)
        panel.contentView = content
        panel.orderFrontRegardless()

        // Up fast and slowing, down speeding up, a rest, again.
        let hop = CAKeyframeAnimation(keyPath: "transform.translation.y")
        hop.values = [0, jump, 0, 0]
        hop.keyTimes = [0, 0.33, 0.66, 1]
        hop.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeIn),
                               CAMediaTimingFunction(name: .linear)]
        hop.duration = Self.hop
        hop.repeatCount = .infinity
        picture.layer?.add(hop, forKey: "hop")

        runs[path] = Run(panel: panel, start: Date(), bundleID: item.bundleID)
        onChange(Set(runs.keys))
        if timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in self?.tick() }
        }
    }

    func stopAll() {
        for run in runs.values { run.panel.orderOut(nil); run.panel.contentView = nil }
        runs = [:]
        timer?.invalidate(); timer = nil
        onChange([])
    }

    private func tick() {
        var finished: [String] = []
        for (path, run) in runs {
            let launched = run.bundleID.map { id in
                NSRunningApplication.runningApplications(withBundleIdentifier: id).contains { !$0.isTerminated && $0.isFinishedLaunching }
            } ?? false
            if Self.isDone(elapsed: Date().timeIntervalSince(run.start), launched: launched) { finished.append(path) }
        }
        for path in finished {
            runs[path]?.panel.orderOut(nil)
            runs[path]?.panel.contentView = nil
            runs[path] = nil
        }
        if !finished.isEmpty { onChange(Set(runs.keys)) }
        if runs.isEmpty { timer?.invalidate(); timer = nil }
    }
}
