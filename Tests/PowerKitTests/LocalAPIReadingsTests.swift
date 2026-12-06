import XCTest
@testable import PowerKit

/// What the API says, from synthetic snapshots: that unknown is `null` and never 0 or NaN, that time left is the figure the
/// menu bar shows, and that modelled figures never mix into measured ones.
final class LocalAPIReadingsTests: XCTestCase {

    // ── Fixtures ────────────────────────────────────────────────────────────

    private func pack() -> BatteryScale {
        BatteryScale(fullChargeCapacity_mAh: 6202, designCapacity_mAh: 6249,
                     nominalVoltage_V: BatteryScale.seedNominalVoltage_V, isCalibrated: false)
    }

    private func draining(percent: Int = 61, timeRemaining: Int? = nil) -> Battery.State {
        Battery.State(percent: percent, isCharging: false, onAC: false, cycleCount: 20, voltage_mV: 11878,
                      amperage_mA: -347, remainingCapacity_mAh: 6202 * Double(percent) / 100, timeRemaining_min: timeRemaining)
    }

    private func charging(percent: Int = 60) -> Battery.State {
        Battery.State(percent: percent, isCharging: true, onAC: true, cycleCount: 20, voltage_mV: 12469,
                      amperage_mA: 3000, remainingCapacity_mAh: 6202 * Double(percent) / 100, timeRemaining_min: nil)
    }

    private func snapshot(_ state: Battery.State?, watts: Double = 8, full: Bool = true, apps: [AppDrain] = [],
                          systemApps: [SystemAttribution.Row] = [], gpuApps: [SystemAttribution.Row] = [],
                          target: ChargeTarget.Level? = nil) -> PowerMonitor.Snapshot {
        PowerMonitor.Snapshot(
            drains: [], apps: apps, systemApps: systemApps, gpuApps: gpuApps,
            systemAttributionAge: 12, isFullSample: full,
            attributed_W: 0, rails: [], gpu_W: nil, fast_W: 0,
            measured_W: nil, measuredAge: nil, smoothed_W: watts, isCalibrated: true,
            smcTotal_W: watts, smcGain: 1, cpuRail_W: nil,
            display_W: nil, memory_W: nil, storage_W: nil, usb_W: nil,
            usbHasUnmeasured: false, usbHasRemembered: false, usbDevices: [],
            displayIsMeasured: false, baseline_W: nil, didJump: false,
            residual_W: 0, rawResidual_W: 0,
            scale: pack(), state: state,
            coverage: 1, denied: 0, readable: 1, attempted: 1, interval: 2,
            chargeTarget: target)
    }

    private func rate(pctHr: Double = 10, charge: Double = 60) -> DisplayedRate {
        DisplayedRate(pctHr: pctHr, chargePercent: charge, anchorAwake: PowerMonitor.awakeSeconds(),
                      source: .allTime, windowSpan: 3600, pacePctHr: nil)
    }

    private func app(_ name: String, pctHr: Double, watts: Double = 1) -> AppDrain {
        AppDrain(identity: AppIdentity(name: name, bundleID: nil, isApp: true), joules: 1, watts: watts, percentPerHour: pctHr,
                 processCount: 2, pids: [1, 2], cpuPercent: 3, memoryBytes: 1 << 20, diskReadPerSec: 0, diskWrittenPerSec: 0)
    }

    private func attribution(_ name: String, pctHr: Double) -> SystemAttribution.Row {
        SystemAttribution.Row(bundleID: "", name: name, watts: 0.3, percentPerHour: pctHr, cpu_ms: 100, gpu_ms: 0,
                              cpuRate_msPerS: 1, gpuRate_msPerS: 0, isSystem: true)
    }

    private func number(_ any: Any?) -> Double? { (any as? NSNumber)?.doubleValue }

    /// The whole thing through the real JSON writer and back: what a program on the other end receives.
    private func roundTrip(_ dict: [String: Any], file: StaticString = #filePath, line: UInt = #line) throws -> [String: Any] {
        let data = LocalAPIResponse.json(dict).body
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any], file: file, line: line)
    }

    // ── Battery ─────────────────────────────────────────────────────────────

    func testMinutesToEmptyIsTheFigureTheMenuBarShows() throws {
        let r = rate()
        let expected = try XCTUnwrap(r.timeRemaining_hr()) * 60
        let out = LocalAPIReadings.battery(LocalAPIReadingsInput(power: snapshot(draining()), powerAge: 3, displayedRate: r))
        XCTAssertEqual(try XCTUnwrap(number(out["minutesToEmpty"])), expected, accuracy: 0.5)
        XCTAssertEqual(out["state"] as? String, "discharging")
        XCTAssertEqual(out["drainPercentPerHour"] as? Double, 10)
    }

    func testOnTheChargerThereIsNoTimeToEmptyAndNoDrain() {
        let out = LocalAPIReadings.battery(LocalAPIReadingsInput(power: snapshot(charging()), displayedRate: rate()))
        XCTAssertTrue(out["minutesToEmpty"] is NSNull)
        XCTAssertTrue(out["drainPercentPerHour"] is NSNull)
        XCTAssertEqual(out["state"] as? String, "charging")
    }

    func testChargingGivesTimeToTheTarget() throws {
        let snap = snapshot(charging(), target: ChargeTarget.Level(percent: 80, isLearnedLimit: true))
        let out = LocalAPIReadings.battery(LocalAPIReadingsInput(power: snap))
        XCTAssertNotNil(number(out["minutesToTarget"]))
        XCTAssertEqual(number(out["targetPercent"]), 80)
        XCTAssertEqual((out["estimated"] as? [String])?.contains("minutesToEmpty"), true)
    }

    func testMacOSsOwnEstimateIsNullWhenThereIsNone() {
        XCTAssertTrue(LocalAPIReadings.battery(LocalAPIReadingsInput(power: snapshot(draining(timeRemaining: nil))))["macOSMinutesRemaining"] is NSNull)
        XCTAssertEqual(LocalAPIReadings.battery(LocalAPIReadingsInput(power: snapshot(draining(timeRemaining: 45))))["macOSMinutesRemaining"] as? Int, 45)
    }

    func testNoBatteryReadingIsSaidPlainly() {
        let out = LocalAPIReadings.battery(LocalAPIReadingsInput(power: snapshot(nil), powerAge: 9))
        XCTAssertEqual(out["available"] as? Bool, false)
        XCTAssertNotNil(out["reason"])
        XCTAssertEqual(out["ageSeconds"] as? Double, 9)
    }

    // ── Charger ─────────────────────────────────────────────────────────────

    func testChargerWattsComeFromTheAdapterInput() throws {
        var s = charging()
        s.adapterInput_mW = 18_770
        s.adapterWatts = 20
        let out = LocalAPIReadings.charger(LocalAPIReadingsInput(power: snapshot(s), powerAge: 2))
        XCTAssertEqual(out["connected"] as? Bool, true)
        XCTAssertEqual(number(out["inputWatts"]), 18.77)
        XCTAssertEqual(number(out["ratedWatts"]), 20)
        let packWatts = Double(s.amperage_mA) * Double(s.voltage_mV) / 1_000_000
        XCTAssertEqual(try XCTUnwrap(number(out["usedWatts"])), 18.77 - packWatts, accuracy: 0.01)
    }

    func testAnInputOfZeroIsNotMeasuredYetAndOnBatteryThereIsNoCharger() {
        var s = charging()
        s.adapterInput_mW = 0
        XCTAssertTrue(LocalAPIReadings.charger(LocalAPIReadingsInput(power: snapshot(s)))["inputWatts"] is NSNull)
        let off = LocalAPIReadings.charger(LocalAPIReadingsInput(power: snapshot(draining())))
        XCTAssertEqual(off["connected"] as? Bool, false)
        XCTAssertTrue(off["ratedWatts"] is NSNull)
    }

    // ── System ──────────────────────────────────────────────────────────────

    private func systemSnapshot(cpu: Double = 16.4, gpu: Double = 5, down: Double = 14_500, rpm: Double = 2318,
                                sensors: Bool = true) -> SystemMetrics.Snapshot {
        var s = SystemMetrics.Snapshot(
            cpu: CPUUsage.Sample(total: cpu, user: 12, system: 4, idle: 83, interval: 2),
            memory: MemoryUsage.Sample(total: 34_359_738_368, used: 20_000_000_000, wired: 5_000_000_000,
                                       compressed: 3_000_000_000, app: 12_000_000_000, free: 14_359_738_368),
            gpu: GPUUsage.Sample(utilization: gpu, rendererUtilization: nil, inUseMemory: nil, allocatedMemory: nil),
            network: NetworkThroughput.Sample(bytesInPerSec: down, bytesOutPerSec: 340_000, interfaces: [], measured: [], interval: 2),
            disk: DiskActivity.Sample(bytesReadPerSec: 3_145_728, bytesWrittenPerSec: 1_048_576, devices: [], interval: 2),
            cpuTemperature: 48.2, gpuTemperature: 44.1,
            fans: [FanInfo(index: 0, currentRPM: rpm, minRPM: 2317, maxRPM: 7826, targetRPM: nil)])
        s.sensorsSampled = sensors
        return s
    }

    func testSystemSectionHasEachFigureInItsOwnUnit() throws {
        let out = LocalAPIReadings.system(LocalAPIReadingsInput(system: systemSnapshot(), systemAge: 1.5, swapUsedBytes: 1024))
        XCTAssertEqual(number((out["cpu"] as? [String: Any])?["percent"]), 16.4)
        XCTAssertEqual(number((out["gpu"] as? [String: Any])?["percent"]), 5)
        XCTAssertEqual(number((out["network"] as? [String: Any])?["downBytesPerSec"]), 14_500)
        XCTAssertEqual(number((out["memory"] as? [String: Any])?["swapUsedBytes"]), 1024)
        XCTAssertEqual(number((out["temperatures"] as? [String: Any])?["cpuCelsius"]), 48.2)
        XCTAssertEqual(((out["fans"] as? [[String: Any]])?.first)?["rpm"] as? Double, 2318)
        XCTAssertEqual(out["ageSeconds"] as? Double, 1.5)
    }

    func testSensorsThatWereNotReadAreNullNotZero() {
        let out = LocalAPIReadings.system(LocalAPIReadingsInput(system: systemSnapshot(sensors: false)))
        XCTAssertTrue((out["temperatures"] as? [String: Any])?["cpuCelsius"] is NSNull)
        XCTAssertTrue(out["fans"] is NSNull)
    }

    func testSSDReportsWhatTheDriveSaysAndInventsNoHealth() {
        let drive = NVMeHealth.Sample(criticalWarning: 0, temperatureK: 313, availableSpare: 100, availableSpareThreshold: 10,
                                      percentageUsed: 1, dataUnitsRead: 0, dataUnitsWritten: 0, hostReadCommands: 0,
                                      hostWriteCommands: 0, controllerBusyTimeMinutes: 0, powerCycles: 0, powerOnHours: 0,
                                      unsafeShutdowns: 0, mediaErrors: 0, errorLogEntries: 0)
        let ssd = LocalAPIReadings.system(LocalAPIReadingsInput(system: systemSnapshot(), ssd: drive))["ssd"] as? [String: Any]
        XCTAssertEqual(ssd?["lifeUsedPercent"] as? Int, 1)
        XCTAssertEqual(ssd?["availableSparePercent"] as? Int, 100)
        XCTAssertNil(ssd?["healthPercent"])
    }

    /// THE defect this API must not have: `JSONSerialization` raises on NaN, so one reading with nothing under it would take
    /// the app down while it answered a question.
    func testNotANumberAnywhereComesOutAsNullAndTheReplyIsValidJSON() throws {
        var s = charging()
        s.adapterInput_mW = .infinity
        s.temperature_C = .nan
        let power = snapshot(s, watts: .nan)
        let input = LocalAPIReadingsInput(power: power, powerAge: .nan, fullPower: power, fullPowerAge: .infinity,
                                          system: systemSnapshot(cpu: .nan, gpu: .infinity, down: .nan, rpm: .nan),
                                          systemAge: .nan, displayedRate: rate(pctHr: .nan), swapUsedBytes: .nan)
        let battery = try roundTrip(LocalAPIReadings.battery(input))
        XCTAssertTrue(battery["systemWatts"] is NSNull)
        XCTAssertTrue(battery["celsius"] is NSNull)
        XCTAssertTrue(battery["ageSeconds"] is NSNull)
        let charger = try roundTrip(LocalAPIReadings.charger(input))
        XCTAssertTrue(charger["inputWatts"] is NSNull)
        let system = try roundTrip(LocalAPIReadings.system(input))
        XCTAssertTrue((system["cpu"] as? [String: Any])?["percent"] is NSNull)
        XCTAssertTrue((system["gpu"] as? [String: Any])?["percent"] is NSNull)
        XCTAssertTrue(((system["fans"] as? [[String: Any]])?.first)?["rpm"] is NSNull)
        XCTAssertTrue((system["memory"] as? [String: Any])?["swapUsedBytes"] is NSNull)
        _ = try roundTrip(LocalAPIReadings.apps(input, limit: 5))
    }

    // ── Apps ────────────────────────────────────────────────────────────────

    func testAppsFromALightSampleIsNullWithAReason() {
        let out = LocalAPIReadings.apps(LocalAPIReadingsInput(fullPower: snapshot(draining(), full: false), fullPowerAge: 4), limit: 5)
        XCTAssertTrue(out["apps"] is NSNull)
        XCTAssertNotNil(out["reason"])
        XCTAssertTrue(LocalAPIReadings.apps(LocalAPIReadingsInput(), limit: 5)["apps"] is NSNull)
    }

    func testAppsAreSortedLimitedAndKeepModelledRowsApart() throws {
        let snap = snapshot(draining(), apps: [app("Low", pctHr: 1), app("High", pctHr: 9), app("Mid", pctHr: 4)],
                            systemApps: [attribution("WindowServer", pctHr: 2)], gpuApps: [attribution("Safari", pctHr: 1.5)])
        let out = LocalAPIReadings.apps(LocalAPIReadingsInput(fullPower: snap, fullPowerAge: 7), limit: 2)
        let apps = try XCTUnwrap(out["apps"] as? [[String: Any]])
        XCTAssertEqual(apps.map { $0["name"] as? String }, ["High", "Mid"])
        let modelled = try XCTUnwrap(out["modelled"] as? [String: Any])
        XCTAssertEqual((modelled["systemProcesses"] as? [[String: Any]])?.first?["name"] as? String, "WindowServer")
        XCTAssertEqual((modelled["gpuShare"] as? [[String: Any]])?.first?["name"] as? String, "Safari")
        XCTAssertFalse(apps.contains { ($0["name"] as? String) == "WindowServer" }, "a modelled row is never added to the measured ones")
        XCTAssertEqual(out["ageSeconds"] as? Double, 7)
    }

    // ── Metrics ─────────────────────────────────────────────────────────────

    private func descriptor(_ id: String) -> MetricDescriptor {
        MetricDescriptor(id: MetricID(id), title: id, shortTitle: id, unit: .percent, category: "Test", higherIsWorse: false)
    }

    func testStatusReadingsAndNotANumberBecomeNullWithTheirWordsKept() throws {
        let registry = MetricRegistry()
        let state = charging()
        registry.register(descriptor("t.status")) { MetricValue.status("Holding") }
        registry.register(descriptor("t.pair")) { MetricValue.onAC(state, value: 0) }
        registry.register(descriptor("t.nan")) { MetricValue.onAC(state, value: .nan) }
        registry.register(descriptor("t.real")) { MetricValue(42, unit: .percent, isEstimate: true) }
        registry.register(descriptor("t.none")) { nil }
        let list = try XCTUnwrap(try roundTrip(LocalAPIReadings.metrics(registry: registry))["metrics"] as? [[String: Any]])
        func entry(_ id: String) -> [String: Any]? { list.first { $0["id"] as? String == id } }
        XCTAssertTrue(entry("t.status")?["value"] is NSNull)
        XCTAssertEqual(entry("t.status")?["text"] as? String, "Holding")
        XCTAssertTrue(entry("t.pair")?["value"] is NSNull)
        XCTAssertTrue(entry("t.nan")?["value"] is NSNull)
        XCTAssertEqual(number(entry("t.real")?["value"]), 42)
        XCTAssertEqual(entry("t.real")?["isEstimate"] as? Bool, true)
        XCTAssertTrue(entry("t.none")?["value"] is NSNull)
        XCTAssertTrue(entry("t.none")?["text"] is NSNull)
    }

    // ── Settings ────────────────────────────────────────────────────────────

    func testSettingsListsWhatWasSetAndDropsBytesAndTheChargeRecord() throws {
        let (defaults, name) = try TestDefaults.make(owner: "LocalAPIReadings", test: #function)
        defer { TestDefaults.destroy(defaults, name) }
        defaults.set(true, forKey: "anode.keepAwakeEnabled")
        defaults.set(80, forKey: "anode.chargeLimit")
        defaults.set(["a", "b"], forKey: "anode.gameHUDExtraApps")
        defaults.set(Data([1, 2, 3]), forKey: "anode.someBlob")
        defaults.set("record", forKey: "anode.chargeRestoreRecord")
        let out = LocalAPIReadings.settings(Settings(defaults: defaults))
        let settings = try XCTUnwrap(out["settings"] as? [String: Any])
        XCTAssertEqual(settings["keepAwakeEnabled"] as? Bool, true)
        XCTAssertEqual(settings["chargeLimit"] as? Int, 80)
        XCTAssertEqual(settings["gameHUDExtraApps"] as? [String], ["a", "b"])
        XCTAssertNil(settings["someBlob"])
        XCTAssertNil(settings["chargeRestoreRecord"])
        XCTAssertNotNil(out["note"])
        _ = try roundTrip(out)
    }
}
