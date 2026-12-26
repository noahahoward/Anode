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
    /// The pointer reached the Dock's edge of another display: the Dock moves there (as the real Dock does).
    var hop: (NSScreen) -> Void = { _ in }
    /// 0 hidden … 1 shown.
    var onFraction: (Double) -> Void = { _ in }
    /// Check the window is where the plan says: called when a slide ends and on every timer check.
    var verify: () -> Void = {}
    private var monitors: [Any] = []
    private var slideTicker: FrameTicker?
    private var checkTimer: Timer?

    init(autohide: Bool, delay: TimeInterval) {
        plan = DockReplicaRevealPlan(autohide: autohide, delay: delay, now: Date())
    }

    var fraction: Double { plan.fraction(now: Date()) }
    var autohide: Bool { plan.autohide }

    /// The person's own setting changed (or is read again): follow it.
    func configure(autohide: Bool, delay: TimeInterval) {
        plan.configure(autohide: autohide, delay: delay, now: Date())
        // With a second display the pointer is watched even when the Dock stays up, to follow it from display to display.
        if plan.autohide || NSScreen.screens.count > 1 { startListening() } else { stopListening() }
        step()
    }

    func stop() {
        stopListening()
        slideTicker?.stop(); slideTicker = nil
        hopTimer?.invalidate(); hopTimer = nil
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

    private func touchesEdge(_ mouse: NSPoint, _ screen: CGRect) -> Bool {
        switch edge() {
        case .bottom: return mouse.y <= screen.minY + 1.5 && mouse.x >= screen.minX && mouse.x <= screen.maxX
        case .left: return mouse.x <= screen.minX + 1.5 && mouse.y >= screen.minY && mouse.y <= screen.maxY
        case .right: return mouse.x >= screen.maxX - 1.5 && mouse.y >= screen.minY && mouse.y <= screen.maxY
        }
    }

    /// How long the pointer rests against another display's Dock edge before an always-showing Dock moves there.
    private static let hopDwell: TimeInterval = 0.6
    private var hopSince: Date?
    private var hopTimer: Timer?

    /// Move the Dock to the display whose Dock edge the pointer touches. An auto-hiding Dock goes at once (it is hidden and comes
    /// up there after its delay); one that stays up waits for the pointer to rest on the edge.
    private func followPointer(_ mouse: NSPoint, now: Date) {
        guard let current = screenFrame(), !touchesEdge(mouse, current),
              let target = NSScreen.screens.first(where: { $0.frame != current && touchesEdge(mouse, $0.frame) }) else {
            hopSince = nil
            return
        }
        if plan.autohide { hopSince = nil; return hop(target) }
        let since = hopSince ?? now
        hopSince = since
        if now.timeIntervalSince(since) >= Self.hopDwell { hopSince = nil; return hop(target) }
        hopTimer?.invalidate()
        hopTimer = Timer.scheduledTimer(withTimeInterval: Self.hopDwell, repeats: false) { [weak self] _ in self?.step() }
    }

    /// Look at the pointer now. `byTimer`: no pointer event came, the timer looked.
    func step(byTimer: Bool = false) {
        let now = Date()
        let mouse = NSEvent.mouseLocation
        followPointer(mouse, now: now)
        var atEdge = false, onShelf = false
        if let screen = screenFrame() { atEdge = touchesEdge(mouse, screen) }
        if let shelf = shownFrame(), let screen = screenFrame() {
            onShelf = DockReplicaRevealPlan.dockArea(shelf: shelf, screen: screen, edge: edge()).contains(mouse)
        }
        let isHeld = held()
        let wasShown = plan.isShown
        plan.update(pointerAtEdge: atEdge, pointerOnShelf: onShelf, held: isHeld, now: now)
        note(wasShown: wasShown, held: isHeld, atEdge: atEdge, onShelf: onShelf, mouse: mouse, byTimer: byTimer)
        onFraction(plan.fraction(now: now))
        if byTimer { verify() }
        scheduleFollowUps(now: now, held: isHeld)
    }

    private var lastHeld = false

    /// Every show and hide, and every change of the hold, with what the plan was fed: a shelf that did something odd is then
    /// explained by the log, not by a guess (the pointer's place, whether it was at the edge or on the shelf, what was holding it).
    private func note(wasShown: Bool, held: Bool, atEdge: Bool, onShelf: Bool, mouse: NSPoint, byTimer: Bool) {
        guard plan.autohide else { return }
        let shown = plan.isShown
        guard shown != wasShown || held != lastHeld else { return }
        let state = shown != wasShown ? (shown ? "shown" : "hidden") : "still \(shown ? "shown" : "hidden")"
            + (byTimer && shown != wasShown ? " by the timer (no pointer event came)" : "")
        FeatureLog.append("taskbar.log", "reveal: \(state); at edge \(atEdge), on shelf \(onShelf), held \(held)"
                          + (held != lastHeld ? " (was \(lastHeld))" : "")
                          + ", pointer (\(Int(mouse.x)), \(Int(mouse.y))), edge \(edge()), delay \(plan.delay)")
        lastHeld = held
    }

    private func scheduleFollowUps(now: Date, held: Bool) {
        checkTimer?.invalidate(); checkTimer = nil
        // Look again with no pointer event too: a hold (a preview, a menu) ends on its own, and the pointer can leave without an
        // event reaching us (moved by another program, or a menu being tracked); either would leave the shelf up.
        if let next = plan.nextCheck() ?? plan.recheck(held: held, now: now) {
            let t = Timer(fire: next, interval: 0, repeats: false) { [weak self] _ in self?.step(byTimer: true) }
            RunLoop.main.add(t, forMode: .common)
            checkTimer = t
        }
        // A slide that is over leaves no ticker behind: a stalled display link must not stop the next slide from starting.
        if !plan.isSliding(now: now), let ticker = slideTicker {
            ticker.stop(); slideTicker = nil
            FeatureLog.append("taskbar.log", "reveal: a slide ticker was still running after its slide ended; stopped")
        }
        if plan.isSliding(now: now), slideTicker == nil {
            // One step per frame of the shelf's own display (120 a second on a ProMotion screen), not a 60 Hz timer.
            var frames = 0
            let began = Date()
            let ticker = FrameTicker { [weak self] _ in
                guard let self else { return }
                let now = Date()
                frames += 1
                self.onFraction(self.plan.fraction(now: now))
                if !self.plan.isSliding(now: now) {
                    self.slideTicker?.stop(); self.slideTicker = nil
                    self.verify()
                    // Frames per second the slide really ran at: 120 on a ProMotion display, 60 otherwise.
                    let took = now.timeIntervalSince(began)
                    FeatureLog.append("taskbar.log", "reveal: slide ran \(frames) frames in \(String(format: "%.3f", took)) s"
                                      + " (\(String(format: "%.0f", Double(frames) / max(took, 0.001))) per second)")
                }
            }
            slideTicker = ticker
            let frame = screenFrame()
            ticker.start(screen: NSScreen.screens.first { $0.frame == frame } ?? NSScreen.main)
        }
    }
}
