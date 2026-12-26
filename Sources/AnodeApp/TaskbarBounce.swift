import AppKit
import QuartzCore
import PowerKit

/// The Dock's launch bounce for an app that is starting: the icon hops up and down until the app has finished starting.
/// The hop goes above the bar, so the icon is drawn by a small panel of its own over the bar's tile (which stops drawing it
/// meanwhile); the panel takes no clicks and is gone when the hop ends.
final class TaskbarBounce {
    private struct Run {
        let panel: NSPanel
        /// The layer that hops: it is hidden by an animation of its own at the end of the hop, so a busy main thread cannot let
        /// the icon start another hop before the panel is taken down.
        let layer: CALayer?
        let start: Date
        let bundleID: String?
        /// When the panel goes, once the app is up: the end of the hop it is in. Nil while the app is still starting.
        var endsAt: Date?
    }

    /// One hop: up and down with no rest, 0.70 s each, measured on the real Dock.
    static let hop: TimeInterval = 0.7
    /// An app up before its first hop ends still gets that one hop (the real Dock gives a fast app exactly one).
    static let minimum: TimeInterval = 0.7
    /// An app that never finishes starting does not bounce forever.
    static let timeout: TimeInterval = 20
    /// How high the icon jumps, as a share of its own height: 20 pt for the real Dock's 72 pt icon frame (58 pt of art), which is 0.28 of
    /// the frame.
    static let heightRatio: CGFloat = 0.28

    private var runs: [String: Run] = [:]
    private var timer: Timer?
    /// The paths of the icons being bounced, for the bar to leave undrawn.
    var onChange: (Set<String>) -> Void = { _ in }

    /// When the bounce ends, as seconds after it started: nil while the app is still starting; once it is up, the end of the hop
    /// it is in (never before the first hop's end); at the timeout, then. Pure, for tests.
    static func endTime(elapsed: TimeInterval, launched: Bool) -> TimeInterval? {
        if elapsed >= timeout { return elapsed }
        guard launched else { return nil }
        let hops = max(minimum / hop, (elapsed / hop).rounded(.up))
        return min(hops * hop, timeout)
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
            if let badge { DockBadgeArt.draw(badge, near: iconRect) }
        }
    }

    func start(item: TaskbarItem, frame: NSRect, image: NSImage) {
        guard let path = item.url?.path, runs[path] == nil else { return }
        let jump = (frame.height * Self.heightRatio).rounded()
        // Room for the pill, which sticks out past the icon's top-right corner.
        let over = item.badge == nil ? 0 : DockBadgeArt.overhang(icon: frame.height)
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

        // A parabola: up fast and slowing, down speeding up, and straight into the next hop (the real Dock's hop has no rest).
        let hop = CAKeyframeAnimation(keyPath: "transform.translation.y")
        hop.values = [0, jump, 0]
        hop.keyTimes = [0, 0.5, 1]
        hop.timingFunctions = [CAMediaTimingFunction(controlPoints: 1 / 3, 2 / 3, 2 / 3, 1),
                               CAMediaTimingFunction(controlPoints: 1 / 3, 0, 2 / 3, 1 / 3)]
        hop.duration = Self.hop
        hop.repeatCount = .infinity
        picture.layer?.add(hop, forKey: "hop")

        runs[path] = Run(panel: panel, layer: picture.layer, start: Date(), bundleID: item.bundleID)
        onChange(Set(runs.keys))
        if timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 0.02, repeats: true) { [weak self] _ in self?.tick() }
        }
    }

    func stopAll() {
        for run in runs.values { run.panel.orderOut(nil); run.panel.contentView = nil }
        runs = [:]
        timer?.invalidate(); timer = nil
        onChange([])
    }

    private func tick() {
        let now = Date()
        var finished: [String] = []
        for (path, run) in runs {
            if run.endsAt == nil {
                let launched = run.bundleID.map { id in
                    NSRunningApplication.runningApplications(withBundleIdentifier: id).contains { !$0.isTerminated && $0.isFinishedLaunching }
                } ?? false
                if let end = Self.endTime(elapsed: now.timeIntervalSince(run.start), launched: launched) {
                    let endsAt = run.start.addingTimeInterval(end)
                    runs[path]?.endsAt = endsAt
                    if let layer = run.layer {
                        let hide = CABasicAnimation(keyPath: "opacity")
                        hide.fromValue = 1
                        hide.toValue = 0
                        hide.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + max(0, endsAt.timeIntervalSinceNow)
                        hide.duration = 0.001
                        hide.fillMode = .both
                        hide.isRemovedOnCompletion = false
                        layer.add(hide, forKey: "hide")
                    }
                }
            }
            if let end = runs[path]?.endsAt, now >= end { finished.append(path) }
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
