import AppKit
import PowerKit

/// Feeds the pointer to `DockReplicaRevealPlan` and animates the shelf's slide. Only listens while the person's Dock auto-hides,
/// and only watches the pointer (a listen-only monitor); it never reads a key.
final class DockReplicaReveal {
    private var plan: DockReplicaRevealPlan
    /// The shelf's place when shown, in AppKit screen coordinates, and the screen's frame: where the pointer counts as "at the edge".
    var shownFrame: () -> CGRect? = { nil }
    var screenFrame: () -> CGRect? = { nil }
    var held: () -> Bool = { false }
    /// Which screen edge the shelf lives on: the pointer touching that edge reveals it.
    var edge: () -> DockOrientation = { .bottom }
    /// 0 hidden … 1 shown.
    var onFraction: (Double) -> Void = { _ in }
    private var monitors: [Any] = []
    private var slideTimer: Timer?
    private var checkTimer: Timer?

    init(autohide: Bool, delay: TimeInterval) {
        plan = DockReplicaRevealPlan(autohide: autohide, delay: delay, now: Date())
    }

    var fraction: Double { plan.fraction(now: Date()) }
    var autohide: Bool { plan.autohide }

    /// The person's own setting changed (or is read again): follow it.
    func configure(autohide: Bool, delay: TimeInterval) {
        plan.configure(autohide: autohide, delay: delay, now: Date())
        if plan.autohide { startListening() } else { stopListening() }
        step()
    }

    func stop() {
        stopListening()
        slideTimer?.invalidate(); slideTimer = nil
    }

    private func startListening() {
        guard monitors.isEmpty else { return }
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged]
        if let g = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in self?.step() }) { monitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] e in self?.step(); return e }) { monitors.append(l) }
    }

    private func stopListening() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors = []
        checkTimer?.invalidate(); checkTimer = nil
    }

    /// Look at the pointer now.
    func step() {
        let now = Date()
        let mouse = NSEvent.mouseLocation
        var atEdge = false, onShelf = false
        if let screen = screenFrame() {
            switch edge() {
            case .bottom: atEdge = mouse.y <= screen.minY + 1.5 && mouse.x >= screen.minX && mouse.x <= screen.maxX
            case .left: atEdge = mouse.x <= screen.minX + 1.5 && mouse.y >= screen.minY && mouse.y <= screen.maxY
            case .right: atEdge = mouse.x >= screen.maxX - 1.5 && mouse.y >= screen.minY && mouse.y <= screen.maxY
            }
        }
        if let shelf = shownFrame(), let screen = screenFrame() {
            onShelf = DockReplicaRevealPlan.dockArea(shelf: shelf, screen: screen, edge: edge()).contains(mouse)
        }
        plan.update(pointerAtEdge: atEdge, pointerOnShelf: onShelf, held: held(), now: now)
        onFraction(plan.fraction(now: now))
        scheduleFollowUps(now: now)
    }

    private func scheduleFollowUps(now: Date) {
        checkTimer?.invalidate(); checkTimer = nil
        if let next = plan.nextCheck() {
            let t = Timer(fire: next, interval: 0, repeats: false) { [weak self] _ in self?.step() }
            RunLoop.main.add(t, forMode: .common)
            checkTimer = t
        }
        if plan.isSliding(now: now), slideTimer == nil {
            slideTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
                guard let self else { return timer.invalidate() }
                let now = Date()
                self.onFraction(self.plan.fraction(now: now))
                if !self.plan.isSliding(now: now) { timer.invalidate(); self.slideTimer = nil }
            }
        }
    }
}
