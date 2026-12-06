import XCTest
@testable import AnodeApp
@testable import PowerKit

/// The backend over fakes: reads come from the registry and are taken fresh only when stale, callers who ask together share
/// one sample, nothing is forced in Ultra Low Power Mode, and a change is checked against the switch again as it is made.
final class LiveLocalAPIBackendTests: XCTestCase {

    private final class FakeCharge: ChargeAPIControlling {
        var calls: [String] = []
        var outcome: LocalAPIOutcome = .done
        var apiState = ChargeAPIState(running: true, statusText: "holding", limitAsSet: 80, limitInForce: 70, reason: "ready by",
                                      fullChargeRequested: false, softDrainRequested: false, hardDrainRunning: false,
                                      readyByEnabled: true, readyByMinutesAfterMidnight: 420, weekScheduleOn: false,
                                      helperAvailable: true, batteryPercent: 64, cablePresent: true)
        func apiSetLimit(_ percent: Int) -> LocalAPIOutcome { calls.append("limit \(percent)"); return outcome }
        func apiSetFullCharge(_ on: Bool) -> LocalAPIOutcome { calls.append("full \(on)"); return outcome }
        func apiSetSoftDrain(_ on: Bool) -> LocalAPIOutcome { calls.append("drain \(on)"); return outcome }
        func apiSetReadyBy(on: Bool, minutesAfterMidnight: Int?) -> LocalAPIOutcome {
            calls.append("readyBy \(on) \(minutesAfterMidnight.map(String.init) ?? "-")"); return outcome
        }
    }

    private final class FakeKeep: KeepAwakeAPIControlling {
        var calls: [String] = []
        var apiState = KeepAwakeAPIState(enabledInSettings: true, mode: nil, endsAt: nil, startedByProgram: false)
        func apiStartNeverSleep(minutes: Int?) -> LocalAPIOutcome { calls.append("start \(minutes.map(String.init) ?? "-")"); return .done }
        func apiStop() -> LocalAPIOutcome { calls.append("stop"); return .done }
    }

    private var defaults: UserDefaults!
    private var suiteName: String!
    private var settings: Settings!
    private var registry: MetricRegistry!
    private var charge: FakeCharge!
    private var keep: FakeKeep!
    private var sampleCalls: [(attribution: Bool, Void)] = []
    private var pendingSamples: [() -> Void] = []
    private var finishSamplesAtOnce = false
    private var ultra = false
    private var lines: [String] = []

    override func setUpWithError() throws {
        (defaults, suiteName) = try TestDefaults.make(owner: "LiveLocalAPIBackend", test: name)
        settings = Settings(defaults: defaults)
        registry = MetricRegistry()
        charge = FakeCharge()
        keep = FakeKeep()
        sampleCalls = []; pendingSamples = []; finishSamplesAtOnce = false; ultra = false; lines = []
    }

    override func tearDownWithError() throws { TestDefaults.destroy(defaults, suiteName) }

    private func backend() -> LiveLocalAPIBackend {
        LiveLocalAPIBackend(charge: { [charge] in charge }, keepAwake: { [keep] in keep },
                            registry: registry, settings: settings,
                            sampleNow: { [unowned self] attribution, done in
                                sampleCalls.append((attribution, ()))
                                if finishSamplesAtOnce { done() } else { pendingSamples.append(done) }
                            },
                            anodeVersion: "9.9.9", ultraOn: { [unowned self] in ultra }, ssd: { nil },
                            log: { [unowned self] in lines.append($0) })
    }

    private func state() -> Battery.State {
        Battery.State(percent: 61, isCharging: false, onAC: false, cycleCount: 20, voltage_mV: 11878, amperage_mA: -347,
                      remainingCapacity_mAh: 3800, timeRemaining_min: nil)
    }

    private func push(power: Bool = true, system: Bool = true) {
        if power {
            registry.update(with: PowerMonitor.Snapshot(
                drains: [], apps: [], systemApps: [], gpuApps: [], systemAttributionAge: nil, isFullSample: true,
                attributed_W: 0, rails: [], gpu_W: nil, fast_W: 0, measured_W: nil, measuredAge: nil, smoothed_W: 8,
                isCalibrated: true, smcTotal_W: 8, smcGain: 1, cpuRail_W: nil, display_W: nil, memory_W: nil, storage_W: nil,
                usb_W: nil, usbHasUnmeasured: false, usbHasRemembered: false, usbDevices: [], displayIsMeasured: false,
                baseline_W: nil, didJump: false, residual_W: 0, rawResidual_W: 0,
                scale: BatteryScale(fullChargeCapacity_mAh: 6202, designCapacity_mAh: 6249,
                                    nominalVoltage_V: BatteryScale.seedNominalVoltage_V, isCalibrated: false),
                state: state(), coverage: 1, denied: 0, readable: 1, attempted: 1, interval: 2))
        }
        if system {
            registry.update(system: SystemMetrics.Snapshot(
                cpu: CPUUsage.Sample(total: 10, user: 6, system: 4, idle: 90, interval: 2), memory: nil, gpu: nil,
                network: nil, disk: nil, cpuTemperature: nil, gpuTemperature: nil, fans: []))
        }
    }

    /// Runs a read or a change and waits (spinning the main run loop, which the backend answers on).
    private func ask(_ route: LocalAPIRoute, change: Bool = false, caller: LocalAPIPeer = LocalAPIPeer(pid: 42, name: "tester"),
                     stillAllowed: @escaping () -> Bool = { true }, b: LiveLocalAPIBackend? = nil) -> LocalAPIResponse {
        let backend = b ?? self.backend()
        let done = expectation(description: "reply")
        var out: LocalAPIResponse?
        let finish: (LocalAPIResponse) -> Void = { out = $0; done.fulfill() }
        if change { backend.handleChange(route, caller: caller, stillAllowed: stillAllowed, completion: finish) }
        else { backend.handle(route, caller: caller, completion: finish) }
        wait(for: [done], timeout: 5)
        return out!
    }

    private func object(_ r: LocalAPIResponse) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: r.body) as? [String: Any])
    }

    // ── Reads ───────────────────────────────────────────────────────────────

    func testIndexNamesTheVersionTheSwitchAndEveryPath() throws {
        let o = try object(ask(.index))
        XCTAssertEqual(o["anode"] as? String, "9.9.9")
        XCTAssertEqual(o["api"] as? Int, 1)
        XCTAssertEqual(o["changesAllowed"] as? Bool, false)
        XCTAssertEqual((o["paths"] as? [Any])?.count, LocalAPIRouter.table.count)
    }

    func testAFreshEnoughBatteryReadIsAnsweredWithoutSampling() throws {
        push()
        let o = try object(ask(.battery))
        XCTAssertEqual(o["available"] as? Bool, true)
        XCTAssertNotNil(o["ageSeconds"] as? Double)
        XCTAssertTrue(sampleCalls.isEmpty)
    }

    func testAStaleSystemReadTakesOneSampleEvenForTwoCallersAtOnce() throws {
        let b = backend()
        let first = expectation(description: "first"), second = expectation(description: "second")
        var replies: [LocalAPIResponse] = []
        b.handle(.system, caller: LocalAPIPeer()) { replies.append($0); first.fulfill() }
        b.handle(.system, caller: LocalAPIPeer()) { replies.append($0); second.fulfill() }
        // Let both reach the backend on the main queue before the sample ends.
        let reached = expectation(description: "reached")
        DispatchQueue.main.async { DispatchQueue.main.async { reached.fulfill() } }
        wait(for: [reached], timeout: 5)
        XCTAssertEqual(sampleCalls.count, 1)
        XCTAssertEqual(sampleCalls.first?.attribution, false, "the system rollup is for the app list only")
        push(power: false)
        pendingSamples.forEach { $0() }
        wait(for: [first, second], timeout: 5)
        XCTAssertEqual(replies.count, 2)
        XCTAssertEqual(sampleCalls.count, 1)
    }

    func testAskingForAppsAsksForTheSystemRollupAndNothingElseDoes() {
        finishSamplesAtOnce = true
        _ = ask(.apps(limit: 5))
        XCTAssertEqual(sampleCalls.first?.attribution, true)
        sampleCalls = []
        _ = ask(.metrics)
        XCTAssertEqual(sampleCalls.first?.attribution, false)
    }

    private func completeSystem() -> SystemMetrics.Snapshot {
        SystemMetrics.Snapshot(
            cpu: CPUUsage.Sample(total: 10, user: 6, system: 4, idle: 90, interval: 2),
            memory: MemoryUsage.Sample(total: 16 << 30, used: 8 << 30, wired: 1 << 30, compressed: 1 << 30, app: 6 << 30, free: 8 << 30),
            gpu: GPUUsage.Sample(utilization: 3, rendererUtilization: nil, inUseMemory: nil, allocatedMemory: nil),
            network: NetworkThroughput.Sample(bytesInPerSec: 1, bytesOutPerSec: 1, interfaces: [], measured: [], interval: 2),
            disk: DiskActivity.Sample(bytesReadPerSec: 1, bytesWrittenPerSec: 1, devices: [], interval: 2),
            cpuTemperature: 40, gpuTemperature: 40, fans: [])
    }

    /// THE defect the review found: with the window closed a tick reads only what a widget shows, so a system section a second
    /// old can hold none of the CPU, the GPU or the sensors, and the API answered null readings with a small age.
    func testASystemSectionThatIsYoungButIncompleteIsTakenAgain() throws {
        push()                       // young, and only the CPU in it
        XCTAssertFalse(try XCTUnwrap(registry.latestSystem()).isComplete)
        let b = backend()
        let replied = expectation(description: "reply")
        b.handle(.system, caller: LocalAPIPeer()) { _ in replied.fulfill() }
        let reached = expectation(description: "reached")
        DispatchQueue.main.async { DispatchQueue.main.async { reached.fulfill() } }
        wait(for: [reached], timeout: 5)
        XCTAssertEqual(sampleCalls.count, 1, "asked for a fresh, complete sample")
        pendingSamples.forEach { $0() }
        wait(for: [replied], timeout: 5)
    }

    func testACompleteYoungSystemSectionIsAnsweredWithoutSampling() throws {
        push(power: true, system: false)
        registry.update(system: completeSystem())
        XCTAssertTrue(try XCTUnwrap(registry.latestSystem()).isComplete)
        let o = try object(ask(.system))
        XCTAssertTrue(sampleCalls.isEmpty)
        XCTAssertEqual((o["cpu"] as? [String: Any])?["percent"] as? Double, 10)
    }

    func testSensorsThatWereNotReadMakeTheSectionIncomplete() {
        var s = completeSystem()
        s.sensorsSampled = false
        XCTAssertFalse(s.isComplete)
    }

    func testLiveReadsAndMetricsCarryAnAge() throws {
        finishSamplesAtOnce = true
        XCTAssertEqual(try object(ask(.charge))["ageSeconds"] as? Int, 0)
        XCTAssertEqual(try object(ask(.keepAwake))["ageSeconds"] as? Int, 0)
        XCTAssertEqual(try object(ask(.settings))["ageSeconds"] as? Int, 0)
        push(power: true, system: false)
        registry.update(system: completeSystem())
        let m = try object(ask(.metrics))
        XCTAssertNotNil(m["powerAgeSeconds"] as? Double)
        XCTAssertNotNil(m["systemAgeSeconds"] as? Double)
        XCTAssertNotNil(m["ageSeconds"] as? Double)
    }

    func testNothingIsForcedInUltraLowPowerModeAndTheAgeIsStillSaid() throws {
        ultra = true
        let o = try object(ask(.system))
        XCTAssertTrue(sampleCalls.isEmpty)
        XCTAssertEqual(o["available"] as? Bool, false)
        XCTAssertTrue(o.keys.contains("ageSeconds"))
    }

    func testChargeAndKeepAwakeAreReadWithoutSampling() throws {
        let c = try object(ask(.charge))
        XCTAssertEqual(c["limitAsSet"] as? Int, 80)
        XCTAssertEqual(c["limitInForce"] as? Int, 70)
        XCTAssertEqual(c["reason"] as? String, "ready by")
        XCTAssertEqual((c["readyBy"] as? [String: Any])?["time"] as? String, "07:00")
        let k = try object(ask(.keepAwake))
        XCTAssertEqual(k["enabledInSettings"] as? Bool, true)
        XCTAssertTrue(k["mode"] is NSNull)
        XCTAssertTrue(sampleCalls.isEmpty)
    }

    func testAMissingControllerIsSaidNotCrashed() throws {
        let b = LiveLocalAPIBackend(charge: { nil }, keepAwake: { nil }, registry: registry, settings: settings,
                                    sampleNow: { _, done in done() }, anodeVersion: "1", ssd: { nil }, log: { _ in })
        XCTAssertEqual(try object(ask(.charge, b: b))["available"] as? Bool, false)
        let refused = ask(.setChargeLimit(percent: 80), change: true, b: b)
        XCTAssertEqual(refused.status, 409)
    }

    // ── Changes ─────────────────────────────────────────────────────────────

    func testAChangeReachesTheControllerAndTheReplyHasTheStateAfterwards() throws {
        let r = ask(.setChargeLimit(percent: 85), change: true)
        XCTAssertEqual(r.status, 200)
        XCTAssertEqual(charge.calls, ["limit 85"])
        let o = try object(r)
        XCTAssertEqual(o["result"] as? String, "done")
        XCTAssertEqual((o["charge"] as? [String: Any])?["limitAsSet"] as? Int, 80, "the state as the controller reports it")
        XCTAssertTrue(lines.contains { $0.contains("tester(42)") && $0.contains("set charge limit 85") && $0.contains("done") })
    }

    func testEachChangeRouteReachesTheRightMethod() {
        _ = ask(.setChargeFull(on: true), change: true)
        _ = ask(.setSoftDrain(on: false), change: true)
        _ = ask(.setReadyBy(on: true, minutesAfterMidnight: 420), change: true)
        _ = ask(.setKeepAwake(on: true, minutes: 60), change: true)
        _ = ask(.setKeepAwake(on: false, minutes: nil), change: true)
        XCTAssertEqual(charge.calls, ["full true", "drain false", "readyBy true 420"])
        XCTAssertEqual(keep.calls, ["start 60", "stop"])
    }

    func testARefusalIs409WithItsCodeAndIsLoggedWithTheCallersName() throws {
        charge.outcome = .refused(code: "needs_helper", message: "Needs the helper.")
        let r = ask(.setChargeLimit(percent: 77), change: true, caller: LocalAPIPeer(pid: 123, name: "curl"))
        XCTAssertEqual(r.status, 409)
        XCTAssertEqual((try object(r)["error"] as? [String: String])?["code"], "needs_helper")
        XCTAssertTrue(lines.contains { $0.contains("curl(123)") && $0.contains("refused") && $0.contains("needs_helper") })
    }

    func testTheSwitchTurnedOffOnTheWayMeansNothingIsDone() throws {
        let r = ask(.setChargeLimit(percent: 80), change: true, stillAllowed: { false })
        XCTAssertEqual(r.status, 403)
        XCTAssertEqual((try object(r)["error"] as? [String: String])?["code"], "changes_off")
        XCTAssertTrue(charge.calls.isEmpty)
        XCTAssertTrue(lines.contains { $0.contains("refused") })
    }

    func testAChangeSentDownTheReadingPathIsNotDone() {
        let r = ask(.setChargeLimit(percent: 80))
        XCTAssertEqual(r.status, 500)
        XCTAssertTrue(charge.calls.isEmpty)
    }
}
