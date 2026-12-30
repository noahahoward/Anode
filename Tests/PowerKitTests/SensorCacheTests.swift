import XCTest
@testable import PowerKit

/// The Sensors pane used to call `Sensors.temperatures()` inline on every UI tick,
/// which is a full ~270-key AppleSMC sweep — 90 ms of wall clock and 10 ms of CPU
/// on this machine — on the main thread, twice a second's worth of the app's entire
/// idle budget. `SensorCache` is the rule that stopped it, and the rule is what
/// these tests pin: whether a sweep is issued must depend only on the clock, never
/// on the hardware the tests happen to run on. So the sweep and the clock are both
/// fakes here and no SMC is opened at all.
final class SensorCacheTests: XCTestCase {

    /// A sweep that counts how many times it was asked to read the SMC.
    private final class FakeSMC {
        private(set) var sweeps = 0
        var value: Double = 50
        func sweep() -> [SensorReading] {
            sweeps += 1
            return [SensorReading(key: "Tp00", name: "CPU performance sensor 1",
                                  kind: .temperature, value: value, unit: "°C")]
        }
    }

    /// A clock the test moves by hand. Real time in a cache test would make the
    /// answer depend on how long the test itself took.
    private final class FakeClock {
        var now = Date(timeIntervalSince1970: 1_000_000)
        func advance(_ s: TimeInterval) { now += s }
    }

    private func makeCache(interval: TimeInterval = 5)
        -> (SensorCache, FakeSMC, FakeClock) {
        let smc = FakeSMC(), clock = FakeClock()
        let cache = SensorCache(interval: interval,
                                now: { clock.now },
                                sweep: { smc.sweep() })
        return (cache, smc, clock)
    }

    // ── The rule ────────────────────────────────────────────────────────────

    func testNoSweepUntilAsked() {
        let (cache, smc, _) = makeCache()
        XCTAssertEqual(smc.sweeps, 0, "constructing the cache must not touch the SMC")
        XCTAssertNil(cache.latest)
        XCTAssertTrue(cache.isStale)
    }

    func testFirstRefreshSweeps() {
        let (cache, smc, _) = makeCache()
        XCTAssertEqual(cache.refreshIfStale()?.count, 1)
        XCTAssertEqual(smc.sweeps, 1)
        XCTAssertFalse(cache.isStale)
    }

    /// The whole point: a second ask inside the window issues no SMC traffic.
    func testSecondRefreshInsideTheWindowDoesNotSweep() {
        let (cache, smc, clock) = makeCache()
        cache.refreshIfStale()
        clock.advance(4.9)
        cache.refreshIfStale()
        XCTAssertEqual(smc.sweeps, 1)
    }

    func testRefreshSweepsAgainOnceTheWindowHasPassed() {
        let (cache, smc, clock) = makeCache()
        cache.refreshIfStale()
        clock.advance(5.0)
        XCTAssertTrue(cache.isStale)
        cache.refreshIfStale()
        XCTAssertEqual(smc.sweeps, 2)
    }

    /// The shape the pane actually drives: a tick every 2 s over 10 s. Before the
    /// fix that was 5 sweeps — one per tick, on the main thread. The 5 s window
    /// makes it 2.
    func testTickCadenceIssuesOneSweepPerWindowNotOnePerTick() {
        let (cache, smc, clock) = makeCache()
        for _ in 0..<5 {
            cache.refreshIfStale()
            clock.advance(2)
        }
        XCTAssertEqual(smc.sweeps, 2, "5 ticks at 2 s across a 5 s window is 2 sweeps")
    }

    // ── What the cache reports ──────────────────────────────────────────────

    func testLatestServesTheCachedListWithoutSweeping() {
        let (cache, smc, clock) = makeCache()
        cache.refreshIfStale()
        smc.value = 91            // the SMC moved, but nobody asked for a re-read
        clock.advance(1)
        XCTAssertEqual(cache.latest?.first?.value, 50)
        XCTAssertEqual(smc.sweeps, 1)
    }

    func testRefreshPublishesTheNewList() {
        let (cache, smc, clock) = makeCache()
        cache.refreshIfStale()
        smc.value = 91
        clock.advance(6)
        cache.refreshIfStale()
        XCTAssertEqual(cache.latest?.first?.value, 91)
    }

    /// nil and [] are different claims. "Not read yet" must never render as "this
    /// machine has no readable sensors" — that is a measurement nobody has made.
    func testUnreadIsNilNotEmpty() {
        let (cache, _, _) = makeCache()
        XCTAssertNil(cache.latest)
        XCTAssertNil(cache.age)
    }

    func testEmptySweepIsRecordedAsEmptyNotAsUnread() {
        let clock = FakeClock()
        let cache = SensorCache(interval: 5, now: { clock.now }, sweep: { [] })
        cache.refreshIfStale()
        XCTAssertEqual(cache.latest?.isEmpty, true,
                       "a machine that genuinely reports nothing is a measurement, not a gap")
    }

    func testAgeTracksTheClock() {
        let (cache, _, clock) = makeCache()
        cache.refreshIfStale()
        clock.advance(3)
        XCTAssertEqual(cache.age ?? -1, 3, accuracy: 0.001)
    }

    // ── The window opening ──────────────────────────────────────────────────

    func testWarmingReadsOnceAndTheTabThatFollowsReadsNothing() {
        let (cache, smc, clock) = makeCache()
        cache.warm(ifOlderThan: 60)
        XCTAssertEqual(smc.sweeps, 1)
        clock.advance(2)
        XCTAssertEqual(cache.refreshIfStale()?.count, 1)
        XCTAssertEqual(smc.sweeps, 1)
    }

    /// A window uncovered again and again must not sweep each time.
    func testWarmingAgainReadsOnlyWhenTheLastSweepIsOld() {
        let (cache, smc, clock) = makeCache()
        cache.warm(ifOlderThan: 60)
        clock.advance(59)
        cache.warm(ifOlderThan: 60)
        XCTAssertEqual(smc.sweeps, 1)
        clock.advance(1)
        cache.warm(ifOlderThan: 60)
        XCTAssertEqual(smc.sweeps, 2)
    }

    private func sweep(at: Date) -> SensorCache.Sweep {
        let fan = FanInfo(index: 0, currentRPM: 2000, minRPM: 1000, maxRPM: 6000, targetRPM: nil)
        let cpu = SensorReading(key: "Tp00", name: "CPU", kind: .temperature, value: 50, unit: "°C")
        let all = Sensors.Inventory(keysTotal: 1, keysDecoded: 1, readings: [cpu], fans: [fan], rejected: [])
        return .init(inventory: all, temperatures: all.temperatures, at: at)
    }

    /// A tab picked before its first tick shows the opening's sweep, not "waiting"; never one too old to pass as current.
    func testASampleWithoutSensorsIsFilledFromAYoungSweepOnly() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let metrics = SystemMetrics(sensors: makeCache().0)
        let skipped = metrics.sample(needs: [])
        let young = skipped.filled(from: sweep(at: now - 30), noOlderThan: 60, now: now)
        XCTAssertTrue(young.sensorsSampled)
        XCTAssertEqual(young.fans.count, 1)
        XCTAssertEqual(young.cpuTemperature, 50)
        XCTAssertFalse(skipped.filled(from: sweep(at: now - 61), noOlderThan: 60, now: now).sensorsSampled)
        XCTAssertFalse(skipped.filled(from: nil, noOlderThan: 60, now: now).sensorsSampled)
        let own = metrics.sample(needs: .sensors)
        XCTAssertTrue(own.filled(from: sweep(at: now), noOlderThan: 60, now: now).fans.isEmpty, "a sample's own sensors stay")
    }

    /// The tick and the panes share one cache, so a tick after the pane's sweep reads nothing.
    func testTheTickReadsThroughTheSameCache() {
        let (cache, smc, _) = makeCache()
        cache.refreshIfStale()
        let metrics = SystemMetrics(sensors: cache)
        XCTAssertEqual(metrics.sample(needs: .sensors).cpuTemperature, 50)
        _ = metrics.sample(needs: .sensors)
        XCTAssertEqual(smc.sweeps, 1)
    }

    /// `Sensors.temperatures()` is a whole sweep. Called from the window's drawing it stopped the main thread for 90 ms a tick.
    func testTheAppNeverSweepsOutsideTheCache() throws {
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/AnodeApp")
        for file in try FileManager.default.contentsOfDirectory(at: app, includingPropertiesForKeys: nil) where file.pathExtension == "swift" {
            for line in try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
            where !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") {
                for call in ["temperatures", "inventory", "all", "hottest", "cpuTemperature", "gpuTemperature"] {
                    XCTAssertNil(line.range(of: "\\bSensors\\.\(call)\\(", options: .regularExpression), "\(file.lastPathComponent): \(line)")
                }
            }
        }
    }

    func testOpeningTheWindowWarmsTheSensors() throws {
        let main = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/AnodeApp/main.swift"), encoding: .utf8)
        XCTAssertTrue(main.contains("if awake { self.warmSensors(); self.refresh() }"))
    }

    // ── Concurrency ─────────────────────────────────────────────────────────

    /// The SMC user client is one serialized resource. Several threads that all see
    /// a stale cache must still produce one sweep between them, or the fix trades a
    /// main-thread stall for a queue of 90 ms background sweeps.
    func testConcurrentRefreshesIssueOneSweep() {
        let clock = FakeClock()
        let counter = FakeSMC()
        let counterLock = NSLock()
        let cache = SensorCache(interval: 5, now: { clock.now }, sweep: {
            counterLock.lock(); defer { counterLock.unlock() }
            Thread.sleep(forTimeInterval: 0.02)   // stand in for the 90 ms sweep
            return counter.sweep()
        })

        DispatchQueue.concurrentPerform(iterations: 8) { _ in
            cache.refreshIfStale()
        }
        XCTAssertEqual(counter.sweeps, 1)
    }
}
