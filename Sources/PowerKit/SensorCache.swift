import Foundation

/// A time-bounded cache over one full temperature sweep.
///
/// `Sensors.temperatures()` re-reads every classified SMC key through the
/// AppleSMC user client. MEASURED on this machine (MacBook Pro, M5 Pro, macOS
/// 27): 256 readings, 90 ms of wall clock and 10 ms of CPU per call, because
/// each key costs two IOKit round trips and the connection is serialized. The
/// Sensors pane called it inline on the main thread on every UI tick — 2 s by
/// default — so having that pane open blocked the UI for 90 ms out of every
/// 2 s and burned 0.5% of a core, in an app whose whole-process idle cost with
/// the window closed is 0.19% of a core.
///
/// `SystemMetrics` already refuses to touch the SMC more than once every 5 s,
/// and reads through this cache too (`shared`): one sweep serves the tick, the
/// Sensors pane, the ledger's temperature bar and the picked sensor's line, so
/// they cannot disagree and nobody pays for the same keys twice.
///
/// The first sweep of a run also has to walk every key the SMC has to find the
/// sensors among them, which takes longer than a sweep. `warm` does it when the
/// window opens, so that a sensor tab has its readings by the time it is picked.
///
/// The clock and the sweep are injectable so the caching rule can be tested
/// without an SMC: whether a sweep is issued must not depend on what hardware
/// the test happens to run on.
///
/// Shaped like `NetworkAttribution` on purpose — `latest`, `age`, and a refresh
/// the caller drives off the main thread — because it is the same problem: an
/// expensive sampler that a view wants to read on every tick.
public final class SensorCache: @unchecked Sendable {

    /// The app's one cache over the real SMC.
    public static let shared = SensorCache(inventory: Sensors.inventory)

    /// One sweep and when it was made.
    public struct Sweep {
        public let inventory: Sensors.Inventory
        public let temperatures: [SensorReading]
        public let at: Date
    }

    /// Guards the cached list. Held only for the assignment and the reads, never
    /// across a sweep.
    private let state = NSLock()
    /// Serializes sweeps. Separate from `state` so that a second caller waiting
    /// its turn does not also block anything trying to draw the previous list.
    private let gate = NSLock()

    private let interval: TimeInterval
    private let now: () -> Date
    private let sweep: () -> Sensors.Inventory

    private var last: Sweep?

    public init(interval: TimeInterval = 5,
                now: @escaping () -> Date = Date.init,
                inventory: @escaping () -> Sensors.Inventory) {
        self.interval = interval
        self.now = now
        self.sweep = inventory
    }

    public convenience init(interval: TimeInterval = 5,
                            now: @escaping () -> Date = Date.init,
                            sweep: @escaping () -> [SensorReading]) {
        self.init(interval: interval, now: now, inventory: {
            let readings = sweep()
            return Sensors.Inventory(keysTotal: readings.count, keysDecoded: readings.count,
                                     readings: readings, fans: [], rejected: [])
        })
    }

    /// The last sweep, or nil before the first one has landed.
    ///
    /// nil is NOT an empty reading list: "we have not read the SMC yet" and
    /// "this machine reports no readable sensors" are different facts, and a
    /// caller that renders them the same way is asserting something it has not
    /// measured.
    public var latest: [SensorReading]? { latestSweep?.temperatures }

    /// The last sweep whole, the fans included; nil before the first one.
    public var latestSweep: Sweep? {
        state.lock(); defer { state.unlock() }
        return last
    }

    /// How old the cached list is, or nil when there is no list yet.
    public var age: TimeInterval? {
        state.lock(); defer { state.unlock() }
        return last.map { now().timeIntervalSince($0.at) }
    }

    /// True when a sweep is due — no reading yet, or one older than `interval`.
    public var isStale: Bool {
        state.lock(); defer { state.unlock() }
        return staleLocked()
    }

    /// Sweep unless the cache is still fresh, and return what it holds afterwards.
    ///
    /// NEVER call this on the main thread: a sweep is 90 ms of blocked IOKit.
    @discardableResult
    public func refreshIfStale() -> [SensorReading]? { sweepIfStale().temperatures }

    /// Sweep now if there is no reading, or none younger than `age`. For the window opening: off the main thread, like
    /// `refreshIfStale`. A tab asking meanwhile waits for this sweep and does not make another.
    public func warm(ifOlderThan age: TimeInterval) {
        if let has = self.age, has < age { return }
        _ = sweepIfStale()
    }

    /// `refreshIfStale`, giving the whole sweep and its time, by which a caller knows whether it is a new one.
    public func sweepIfStale() -> Sweep {
        if let fresh = freshSweep { return fresh }

        gate.lock(); defer { gate.unlock() }
        // Re-checked after taking the gate: two callers can both see a stale
        // cache, and the second must not issue a second sweep of a key set the
        // first has just re-read.
        if let fresh = freshSweep { return fresh }

        let inventory = sweep()
        let fresh = Sweep(inventory: inventory, temperatures: inventory.temperatures, at: now())
        state.lock()
        last = fresh
        state.unlock()
        return fresh
    }

    private var freshSweep: Sweep? {
        state.lock(); defer { state.unlock() }
        return staleLocked() ? nil : last
    }

    private func staleLocked() -> Bool {
        guard let last else { return true }
        return now().timeIntervalSince(last.at) >= interval
    }
}
