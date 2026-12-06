import Foundation

// What the local API says, built from the snapshots the app already holds, with no side effects: the same inputs always
// give the same JSON, so every rule here is tested with synthetic snapshots.
//
// Rules every section follows:
//   · a reading that is not known is `null`, never 0 (and never NaN: `LocalAPIJSON` turns those into `null` too);
//   · units are in the names (`minutesToEmpty`, `inputWatts`, `celsius`);
//   · an estimate is named as one;
//   · every section says how old its readings are (`ageSeconds`);
//   · figures that are modelled rather than measured stay in fields of their own and are never added into measured ones.
// Within `/v1` fields are only ever added.

public struct LocalAPIReadingsInput {
    public var power: PowerMonitor.Snapshot?
    public var powerAge: TimeInterval?
    /// The last snapshot that carried the per-process sweep (a light one has no app rows), for `apps`.
    public var fullPower: PowerMonitor.Snapshot?
    public var fullPowerAge: TimeInterval?
    public var system: SystemMetrics.Snapshot?
    public var systemAge: TimeInterval?
    public var displayedRate: DisplayedRate?
    public var swapUsedBytes: Double?
    public var ssd: NVMeHealth.Sample?

    public init(power: PowerMonitor.Snapshot? = nil, powerAge: TimeInterval? = nil,
                fullPower: PowerMonitor.Snapshot? = nil, fullPowerAge: TimeInterval? = nil,
                system: SystemMetrics.Snapshot? = nil, systemAge: TimeInterval? = nil,
                displayedRate: DisplayedRate? = nil, swapUsedBytes: Double? = nil, ssd: NVMeHealth.Sample? = nil) {
        self.power = power
        self.powerAge = powerAge
        self.fullPower = fullPower
        self.fullPowerAge = fullPowerAge
        self.system = system
        self.systemAge = systemAge
        self.displayedRate = displayedRate
        self.swapUsedBytes = swapUsedBytes
        self.ssd = ssd
    }
}

public enum LocalAPIReadings {

    private static let null = NSNull()

    /// `value` or `null`: a Swift optional does not survive being put in a dictionary of `Any`.
    private static func orNull(_ value: Any?) -> Any { value ?? null }

    private static func rounded(_ x: Double?, _ places: Int = 2) -> Double? {
        guard let x, x.isFinite else { return nil }
        let f = pow(10.0, Double(places))
        return (x * f).rounded() / f
    }

    // ── Battery ─────────────────────────────────────────────────────────────

    public static func battery(_ i: LocalAPIReadingsInput) -> [String: Any] {
        guard let p = i.power, let s = p.state else {
            return ["available": false, "reason": "Anode has no battery reading yet, or this Mac has no battery.",
                    "ageSeconds": orNull(i.powerAge)]
        }
        let draining = p.direction == .draining
        let rate = i.displayedRate
        let toEmpty: Double? = draining && rate?.canQuoteTime == true ? rate?.timeRemaining_hr().map { $0 * 60 } : nil
        let estimate = p.chargeEstimate
        let percent = p.scale.chargePercent(s)
        let state: String
        switch p.direction {
        case .charging: state = "charging"
        case .draining: state = "discharging"
        case .acIdle:
            if s.fullyCharged || s.percent >= 99 { state = "full" }
            else if p.isHeldAtChargeLimit { state = "held-at-limit" }
            else { state = "plugged-in" }
        }
        return [
            "available": true,
            "percent": orNull(rounded(percent, 1)),
            "state": state,
            "minutesToEmpty": orNull(rounded(toEmpty, 1)),
            "minutesToTarget": orNull(rounded(estimate.map { $0.hours * 60 }, 1)),
            "targetPercent": orNull(rounded(estimate?.target.percent, 1)),
            "macOSMinutesRemaining": orNull(s.timeRemaining_min),
            "estimated": ["minutesToEmpty", "minutesToTarget"],
            "drainPercentPerHour": orNull(rounded(draining ? rate?.pctHr : nil)),
            "recentDrainPercentPerHour": orNull(rounded(draining ? rate?.recentPctHr : nil)),
            "systemWatts": orNull(rounded(p.smoothed_W)),
            "cycleCount": s.cycleCount,
            "healthPercent": orNull(rounded(p.scale.health * 100, 1)),
            "celsius": orNull(rounded(s.temperature_C, 1)),
            "voltageMillivolts": s.voltage_mV,
            "amperageMilliamps": s.amperage_mA,
            "ageSeconds": orNull(rounded(i.powerAge, 1)),
        ]
    }

    // ── Charger ─────────────────────────────────────────────────────────────

    public static func charger(_ i: LocalAPIReadingsInput) -> [String: Any] {
        guard let p = i.power, let s = p.state else {
            return ["available": false, "reason": "Anode has no battery reading yet.", "ageSeconds": orNull(i.powerAge)]
        }
        let connected = s.onAC || s.adapterPresent
        // 0 is "not measured yet": right after plugging in the gauge reads 0 until its next batch.
        let input_mW = connected ? s.adapterInput_mW.flatMap { $0 > 0 ? $0 : nil } : nil
        // Used is derived, as the menu bar's pair derives it: what comes in less what goes into the pack.
        let packWatts_mW = Double(s.amperage_mA) * Double(s.voltage_mV) / 1000
        return [
            "available": true,
            "connected": connected,
            "ratedWatts": orNull(connected ? s.adapterWatts : nil),
            "inputWatts": orNull(rounded(input_mW.map { $0 / 1000 })),
            "usedWatts": orNull(rounded(input_mW.map { ($0 - packWatts_mW) / 1000 })),
            "cannotKeepUp": p.isDischargingOnAC,
            "ageSeconds": orNull(rounded(i.powerAge, 1)),
        ]
    }

    // ── System ──────────────────────────────────────────────────────────────

    public static func system(_ i: LocalAPIReadingsInput) -> [String: Any] {
        guard let m = i.system else {
            return ["available": false, "reason": "Anode has not sampled the system yet.", "ageSeconds": orNull(i.systemAge)]
        }
        var memory: [String: Any]?
        if let mem = m.memory {
            let pressure: Any = {
                switch mem.pressureLevel {
                case 1?: return "normal"
                case 2?: return "warning"
                case 4?: return "critical"
                default: return null
                }
            }()
            memory = ["usedPercent": orNull(rounded(mem.usedPercent, 1)), "totalBytes": mem.total, "usedBytes": mem.used,
                      "pressure": pressure, "swapUsedBytes": orNull(i.swapUsedBytes)]
        }
        let sensors = m.sensorsSampled
        var ssd: [String: Any]?
        if let d = i.ssd {
            // What the drive itself reports. There is no "health" figure invented from it: the wear counter reads 0 for
            // years, and a percentage made from it would say more than the drive does.
            ssd = ["lifeUsedPercent": Int(d.percentageUsed), "availableSparePercent": Int(d.availableSpare),
                   "criticalWarning": Int(d.criticalWarning), "celsius": orNull(rounded(d.temperatureC, 1))]
        }
        return [
            "available": true,
            "cpu": ["percent": orNull(rounded(m.cpu?.total, 1))],
            "memory": orNull(memory),
            "gpu": ["percent": orNull(rounded(m.gpu?.utilization, 1))],
            "network": ["downBytesPerSec": orNull(rounded(m.network?.bytesInPerSec, 0)),
                        "upBytesPerSec": orNull(rounded(m.network?.bytesOutPerSec, 0))],
            "disk": ["readBytesPerSec": orNull(rounded(m.disk?.bytesReadPerSec, 0)),
                     "writeBytesPerSec": orNull(rounded(m.disk?.bytesWrittenPerSec, 0))],
            "temperatures": ["cpuCelsius": orNull(sensors ? rounded(m.cpuTemperature, 1) : nil),
                             "gpuCelsius": orNull(sensors ? rounded(m.gpuTemperature, 1) : nil),
                             "hottestDieCelsius": orNull(sensors ? rounded(m.peakTemperature, 1) : nil)],
            "fans": sensors ? m.fans.map { ["index": $0.index, "rpm": orNull(rounded($0.currentRPM, 0)),
                                            "minRpm": orNull(rounded($0.minRPM, 0)), "maxRpm": orNull(rounded($0.maxRPM, 0))] as [String: Any] }
                            : null,
            "ssd": orNull(ssd),
            "ageSeconds": orNull(rounded(i.systemAge, 1)),
        ]
    }

    // ── Apps ────────────────────────────────────────────────────────────────

    /// The same rows the main window's process list holds, measured ones apart from modelled ones.
    public static func apps(_ i: LocalAPIReadingsInput, limit: Int) -> [String: Any] {
        guard let p = i.fullPower, p.isFullSample else {
            return ["apps": null, "reason": "Anode has not made a full sweep of the processes yet.",
                    "ageSeconds": orNull(i.fullPowerAge)]
        }
        let measured = p.apps.sorted { $0.percentPerHour > $1.percentPerHour }.prefix(max(0, limit)).map { a -> [String: Any] in
            ["name": a.name, "percentPerHour": orNull(rounded(a.percentPerHour)), "watts": orNull(rounded(a.watts, 3)),
             "cpuPercent": orNull(rounded(a.cpuPercent, 1)), "memoryBytes": a.memoryBytes, "processCount": a.processCount]
        }
        func rows(_ r: [SystemAttribution.Row]) -> [[String: Any]] {
            r.sorted { $0.percentPerHour > $1.percentPerHour }.prefix(max(0, limit)).map {
                ["name": $0.name, "percentPerHour": orNull(rounded($0.percentPerHour)), "watts": orNull(rounded($0.watts, 3))]
            }
        }
        return [
            "apps": measured,
            "modelled": ["systemProcesses": rows(p.systemApps), "gpuShare": rows(p.gpuApps),
                         "ageSeconds": orNull(rounded(p.systemAttributionAge, 1))],
            "ageSeconds": orNull(rounded(i.fullPowerAge, 1)),
        ]
    }

    // ── Metrics ─────────────────────────────────────────────────────────────

    /// Every metric the registry holds, by its ID. The registry's values are translated, not passed through: a status
    /// ("Charging", "Holding", "Full", "On AC", or the pair of watts on the charger) carries 0 inside the app, and time left
    /// on the charger is not a number at all. Those are `null`, with the words kept in `text`.
    public static func metrics(registry: MetricRegistry, powerAge: TimeInterval? = nil, systemAge: TimeInterval? = nil) -> [String: Any] {
        let list = registry.allDescriptors().map { d -> [String: Any] in
            let v = registry.value(for: d.id)
            let numeric = v.flatMap { $0.isOnACReading || $0.isWord || !$0.value.isFinite ? nil : $0.value }
            return ["id": d.id.rawValue, "title": d.title, "unit": String(describing: d.unit), "category": d.category,
                    "value": orNull(numeric), "text": orNull(v?.text), "isEstimate": v?.isEstimate ?? false]
        }
        return ["metrics": list, "powerAgeSeconds": orNull(rounded(powerAge, 1)), "systemAgeSeconds": orNull(rounded(systemAge, 1)),
                "ageSeconds": orNull(rounded([powerAge, systemAge].compactMap { $0 }.max(), 1))]
    }

    // ── Settings ────────────────────────────────────────────────────────────

    /// What the person has set. Anode keeps no list of every setting with its default, so a setting never changed is not here.
    /// Values that are not plain JSON (a block of bytes) are left out, as is the record Charge Control keeps of macOS's own
    /// charge settings, which is not a setting.
    public static func settings(_ s: Settings) -> [String: Any] {
        var out: [String: Any] = [:]
        for (key, value) in s.storedValues() where key != "chargeRestoreRecord" && isPlain(value) { out[key] = value }
        return ["settings": out,
                "note": "Settings you have not changed are not listed; they have their default."]
    }

    private static func isPlain(_ v: Any) -> Bool {
        switch v {
        case is String, is NSNumber: return true
        case let a as [Any]: return a.allSatisfy(isPlain)
        case let d as [String: Any]: return d.values.allSatisfy(isPlain)
        default: return false
        }
    }
}
