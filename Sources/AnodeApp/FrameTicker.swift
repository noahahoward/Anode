import AppKit
import QuartzCore

/// Calls `tick` once per frame of a screen while it runs: 120 times a second on a ProMotion display, where a repeating `Timer`
/// only reaches 60. It follows the screen, not a window, so it keeps going while a window is parked past the screen's edge
/// (a view's display link pauses then). Before macOS 14, or without a screen, it falls back to a 60 Hz timer.
/// `tick` gets the seconds since the previous tick.
final class FrameTicker: NSObject {
    private let tick: (TimeInterval) -> Void
    private var link: AnyObject?
    private var timer: Timer?
    private var last: CFTimeInterval = 0

    init(_ tick: @escaping (TimeInterval) -> Void) { self.tick = tick }

    var isRunning: Bool { link != nil || timer != nil }

    func start(screen: NSScreen?) {
        guard !isRunning else { return }
        last = CACurrentMediaTime()
        if #available(macOS 14, *), let screen {
            let l = screen.displayLink(target: self, selector: #selector(fire(_:)))
            l.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            l.add(to: .main, forMode: .common)
            link = l
        } else {
            timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.advance() }
            if let t = timer { RunLoop.main.add(t, forMode: .common) }
        }
    }

    func stop() {
        if #available(macOS 14, *) { (link as? CADisplayLink)?.invalidate() }
        link = nil
        timer?.invalidate()
        timer = nil
    }

    @available(macOS 14.0, *)
    @objc private func fire(_ l: CADisplayLink) { advance() }

    private func advance() {
        let now = CACurrentMediaTime()
        let dt = now - last
        last = now
        tick(dt)
    }

    deinit { stop() }
}
