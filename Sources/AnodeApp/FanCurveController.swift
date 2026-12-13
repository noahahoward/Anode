import Foundation
import PowerKit

// ── The fan curve's loop ────────────────────────────────────────────────────
//
// What runs while Curve is on, and nothing at all while it is not: there is no controller until the person switches
// the curve on (`FanCurveHost`), and no timer, observer or helper traffic until `start()`.
//
// One slow timer. Each tick reads the die temperatures (a narrow read, not the full sweep), asks the engine what the
// curve wants, and sends a LEASED target for every fan; the helper hands the fans back by itself, fans only, if the
// leases stop coming (a frozen Anode). Everything that could leave the fans low on a hot chip releases them to macOS
// instead of keeping the last value.
//
// The loop runs on its own queue, off the main thread, and sends through `sendFromAnyThread`, so a busy main thread
// does not stop the cooling. Its environment is a protocol so the whole loop is tested with a fake clock, fake
// sensors and a recording helper, and never touches the person's real settings, helper or fans.

/// Something to cancel: a timer, an observer.
protocol FanCurveCancellable {
    func cancel()
}

/// The helper, as the curve sees it.
protocol FanCurveWire: AnyObject {
    /// What the connected helper speaks; nil when not connected.
    var helperVersion: Int? { get }
    /// Claim the socket for the curve (main thread inside) and say whether a helper answered.
    func connect(_ done: @escaping (Bool) -> Void)
    /// Any thread. The answer arrives on the main thread in the real one.
    func send(_ command: FanCommand, _ done: @escaping (FanReply) -> Void)
    /// Let go of the curve's claim on the socket.
    func disconnect()
}

/// Everything the loop touches outside itself.
protocol FanCurveEnvironment: AnyObject {
    var chip: String { get }
    var helperInstalled: Bool { get }
    var wire: FanCurveWire { get }
    func now() -> Date
    func readDies() -> [(key: String, value: Double)]
    func fans() -> [FanInfo]
    func pressure() -> FanThermalPressure
    /// Run on the loop's own queue.
    func run(_ work: @escaping () -> Void)
    /// Run on the loop's own queue and wait. Never called from that queue.
    func runSync(_ work: () -> Void)
    func schedule(after seconds: TimeInterval, leeway: TimeInterval, _ tick: @escaping () -> Void) -> FanCurveCancellable
    func observePressure(_ changed: @escaping () -> Void) -> FanCurveCancellable
    func observeSleep(will: @escaping () -> Void, did: @escaping () -> Void) -> FanCurveCancellable
    /// Tell whoever draws the state (the main thread in the real one).
    func notify(_ work: @escaping () -> Void)
    func appendEvidence(_ line: String)
    /// One line of the hold's own record (`FanHoldTrace`). Never throws and never blocks the loop for long.
    func trace(_ line: String)
}

extension FanCurveEnvironment {
    func trace(_ line: String) {}
}

final class FanCurveController {

    private let settings: Settings
    private let env: FanCurveEnvironment

    // Loop-queue state.
    private var active = false
    private var engine: FanCurveEngine
    private var dies = DieSummary()
    private var timer: FanCurveCancellable?
    private var pressureWatch: FanCurveCancellable?
    private var sleepWatch: FanCurveCancellable?
    private var limits: [(index: Int, limits: FanPolicy.Limits)] = []
    private var previousC: Double?
    private var lastPeakC: Double?
    private var lastPercent = 0.0
    private var held = false
    private var needsReconnect = false
    private var lastSent: [Int: Double] = [:]
    private var lastSentAt = Date.distantPast
    private var lastPressure: FanThermalPressure = .nominal
    /// For the trace: when the last look was, and how long the loop planned to wait for this one.
    private var lastLookAt: Date?
    private var plannedWait: TimeInterval?

    private let stateLock = NSLock()
    private var currentState: FanCurveState = .off

    /// Told on the main thread, and only when the state's value changes.
    var onStateChange: (() -> Void)?

    var state: FanCurveState {
        stateLock.lock(); defer { stateLock.unlock() }
        return currentState
    }

    private var shownTemperature: Double?
    private var shownProtection: FanCurveProtection?

    /// Why the fans are at full speed regardless of the held temperature (the hottest die over its limit, or macOS under
    /// serious thermal pressure); nil when nothing outranks the hold.
    var protection: FanCurveProtection? {
        stateLock.lock(); defer { stateLock.unlock() }
        return shownProtection
    }

    private func setProtection(_ new: FanCurveProtection?) {
        stateLock.lock()
        let changed = shownProtection != new
        shownProtection = new
        stateLock.unlock()
        guard changed else { return }
        env.notify { [weak self] in self?.onStateChange?() }
    }

    /// The temperature the curve last followed, for the marker in the editor; nil when it has none.
    var followedTemperatureC: Double? {
        stateLock.lock(); defer { stateLock.unlock() }
        return shownTemperature
    }

    /// The person edited the curve (or the sensor) while it runs: the next look follows the new one.
    func settingsChanged() {
        env.run { [self] in
            guard active else { return }
            engine.setHold(settings.fanHold)
        }
    }

    init(settings: Settings, env: FanCurveEnvironment) {
        self.settings = settings
        self.env = env
        let limit = ChipThermalLimits.fullSpeedByC(chip: env.chip)
        self.engine = FanCurveEngine(limitC: limit, hold: settings.fanHold)
    }

    // MARK: Starting and stopping

    /// Check that the curve can run and, if so, start it. Prompts for nothing and installs nothing: a missing, old or
    /// unreachable helper, no fan control, or no fans is a state the strip reports.
    func start() {
        env.run { [self] in
            guard !active else { return }
            guard settings.fanControlEnabled else { return set(.unavailable(.fanControlOff)) }
            guard env.helperInstalled else { return set(.unavailable(.helperMissing)) }
            // Only fans with a range the helper would accept (the strip filters the same way): one with a bad range
            // would have every send refused and the strip flapping.
            let fans = env.fans().filter { $0.maxRPM > $0.minRPM && $0.minRPM > 0 }
            guard !fans.isEmpty else { return set(.unavailable(.noFans)) }
            limits = fans.map { ($0.index, FanPolicy.Limits(minRPM: $0.minRPM, maxRPM: $0.maxRPM)) }
            engine = FanCurveEngine(limitC: ChipThermalLimits.fullSpeedByC(chip: env.chip), hold: settings.fanHold)
            // A hold carries on from the speed the fans have now (macOS's), so starting it is not a jump.
            let now = fans.map { f in
                f.currentRPM <= 0 ? 0 : max(1, (f.currentRPM - f.minRPM) / (f.maxRPM - f.minRPM) * 100)
            }
            let top = now.max()
            if let top { engine.seed(percent: top) }
            active = true
            lastLookAt = nil
            plannedWait = nil
            env.trace(FanHoldTrace.event(
                "start chip=\(env.chip) target=\(settings.fanHold.targetC) maxC=\(engine.fullSpeedC) "
                + "gain=\(settings.fanHold.aggressiveness.rawValue) sensor=\(settings.fanCurveSensor.rawValue) "
                + "seed=\(top.map { String(format: "%.1f", $0) } ?? "-") fans=\(fans.count)", at: env.now()))
            set(.starting)
            // The observers are cheap and wait for the notices whether or not the helper answers yet.
            pressureWatch = env.observePressure { [weak self] in self?.env.run { self?.pressureChanged() } }
            sleepWatch = env.observeSleep(
                will: { [weak self] in
                    self?.env.run {
                        self?.env.trace(FanHoldTrace.event("sleep", at: self?.env.now() ?? Date()))
                        self?.timer?.cancel(); self?.timer = nil
                    }
                },
                did: { [weak self] in self?.env.run { self?.wokeUp() } })
            env.wire.connect { [self] ok in env.run { self.connected(ok) } }
        }
    }

    private func connected(_ ok: Bool) {
        guard active else { return }
        guard ok else {
            needsReconnect = true
            set(.waiting(.helperUnreachable))
            return arm(after: FanCurveCadence.cool)
        }
        guard HelperConnection.speaksFanLease(version: env.wire.helperVersion) else {
            shutDown(releasing: false)
            return set(.unavailable(.helperTooOld))
        }
        needsReconnect = false
        tick()
    }

    /// Stop: cancel the timer and every observer, give the fans back if asked, let go of the socket.
    func stop(releasing: Bool) {
        env.runSync { [self] in
            guard active else { return set(.off) }
            shutDown(releasing: releasing)
            set(.off)
        }
    }

    /// A manual fan write is about to happen (a slider, full speed). The curve gives its fans back (fans only) and
    /// turns itself off. Waits for the loop, so no leased target can follow the manual one.
    func noteManualWrite() {
        var wasActive = false
        env.runSync { [self] in
            guard active else { return }
            wasActive = true
            // Fans only, and BEFORE the manual write that follows (the link takes commands in order, and this waits for
            // the loop): the manual write takes back the one fan it is about to set, and the release has already
            // given back every other fan the curve held, which on a two-fan Mac would otherwise stay pinned with no
            // lease at the curve's last speed.
            shutDown(releasing: true)
            set(.off)
        }
        if wasActive { settings.fanCurveEnabled = false }
    }

    private func shutDown(releasing: Bool) {
        env.trace(FanHoldTrace.event("stop releasing=\(releasing) held=\(held)", at: env.now()))
        setProtection(nil)
        timer?.cancel(); timer = nil
        pressureWatch?.cancel(); pressureWatch = nil
        sleepWatch?.cancel(); sleepWatch = nil
        if releasing, held { env.wire.send(.releaseFans) { _ in } }
        held = false
        active = false
        lastSent = [:]
        lastSentAt = .distantPast
        engine.reset()
        dies = DieSummary()
        previousC = nil
        env.wire.disconnect()
    }

    // MARK: The loop

    private func arm(after seconds: TimeInterval) {
        plannedWait = seconds
        timer?.cancel()
        timer = env.schedule(after: seconds, leeway: seconds * 0.25) { [weak self] in
            self?.env.run { self?.tick() }
        }
    }

    private func tick() {
        guard active else { return }
        timer?.cancel(); timer = nil
        guard settings.fanControlEnabled else {
            shutDown(releasing: true)
            return set(.unavailable(.fanControlOff))
        }
        guard env.helperInstalled else {
            shutDown(releasing: true)
            return set(.unavailable(.helperMissing))
        }
        if needsReconnect {
            needsReconnect = false
            env.wire.connect { [self] ok in env.run { self.connected(ok) } }
            return
        }

        let now = env.now()
        let planned = plannedWait
        plannedWait = nil
        let readings = env.readDies()
        let summary = dies.update(readings, now: now)
        let selected: Double?
        switch settings.fanCurveSensor {
        case .hottestDie: selected = summary.peak
        case .cpuAverage: selected = summary.cpuMean
        case .gpuAverage: selected = summary.gpuMean
        }
        lastPeakC = summary.peak
        stateLock.lock(); shownTemperature = selected; stateLock.unlock()
        let input = FanCurveInput(selectedC: selected, peakDieC: summary.peak, age: 0, pressure: env.pressure())
        var interval = FanCurveCadence.interval(selectedC: selected, previousC: previousC, hold: engine.hold)
        previousC = selected

        let pressure = input.pressure
        let decision = engine.step(input, now: now)
        if pressure >= .serious {
            setProtection(.thermalPressure)
        } else if let peak = summary.peak, peak >= FanCurveEngine.ceilingC {
            setProtection(.hotDie(peakC: peak))
        } else {
            setProtection(nil)
        }
        // While the speed is still on its way (a hold's smooth change) it is looked at every second, so each second's
        // step is small and the fans never move in jumps.
        if engine.isEasing { interval = min(interval, FanCurveCadence.hottest) }
        let nextWait: TimeInterval
        let outcome: String
        switch decision {
        case .hold(let percent):
            hold(percent, interval: interval, now: now)
            arm(after: interval)
            nextWait = interval
            outcome = String(format: "hold %.1f", percent)
        case .release(let why):
            if held { env.wire.send(.releaseFans) { _ in }; held = false; lastSent = [:] }
            set(.waiting(why))
            arm(after: FanCurveCadence.cool)
            nextWait = FanCurveCadence.cool
            outcome = "release \(why)"
        }
        let top = readings.filter { $0.value.isFinite }.sorted { $0.value > $1.value }.prefix(3).map { (key: $0.key, value: $0.value) }
        env.trace(FanHoldTrace.line(FanHoldTrace.Look(
            at: now, sinceLast: lastLookAt.map { now.timeIntervalSince($0) }, planned: planned,
            sensor: settings.fanCurveSensor.rawValue, selectedC: selected, peakC: summary.peak,
            cpuC: summary.cpuMean, gpuC: summary.gpuMean, top: Array(top), pressure: pressure, outcome: outcome,
            note: engine.note, wantedPercent: engine.wantedPercent, next: nextWait)))
        lastLookAt = now
    }

    private func hold(_ percent: Double, interval: TimeInterval, now: Date) {
        lastPercent = percent
        let lease = FanCurveCadence.lease(for: interval)
        var rpms: [Int: Double] = [:]
        for (index, l) in limits { rpms[index] = FanHold.rpm(forPercent: percent, limits: l).rounded() }
        // Unchanged targets are sent again only as often as the lease needs: a third of it.
        let renewalDue = now.timeIntervalSince(lastSentAt) >= lease / 3 - 0.001
        guard rpms != lastSent || renewalDue || !held else { return }
        for (index, rpm) in rpms.sorted(by: { $0.key < $1.key }) {
            env.wire.send(.setLeasedTarget(FanTarget(index: index, rpm: rpm), leaseSeconds: lease)) { [weak self] reply in
                self?.env.run { self?.answered(reply) }
            }
        }
        lastSent = rpms
        lastSentAt = now
        held = true
    }

    /// The helper's answer. Running is shown only once a target was taken; a refusal or no answer is the helper not
    /// being there, and the next tick connects again.
    private func answered(_ reply: FanReply) {
        guard active else { return }
        if reply.ok {
            set(.running(percent: lastPercent))
        } else {
            env.trace(FanHoldTrace.event("helper refused or did not answer a target", at: env.now()))
            held = false
            lastSent = [:]
            needsReconnect = true
            set(.waiting(.helperUnreachable))
        }
    }

    private func pressureChanged() {
        guard active else { return }
        let now = env.pressure()
        guard now != lastPressure else { return }
        lastPressure = now
        env.trace(FanHoldTrace.event("thermalState=\(now.label)", at: env.now()))
        if now != .nominal {
            env.appendEvidence(FanCurveEvidence.line(chip: env.chip, peakDieC: lastPeakC, pressure: now, at: env.now()))
        }
        tick()
    }

    private func wokeUp() {
        guard active else { return }
        env.trace(FanHoldTrace.event("wake", at: env.now()))
        dies = DieSummary()
        lastSent = [:]
        tick()
    }

    private func set(_ new: FanCurveState) {
        stateLock.lock()
        let changed = currentState != new
        currentState = new
        stateLock.unlock()
        guard changed else { return }
        env.notify { [weak self] in self?.onStateChange?() }
    }
}
