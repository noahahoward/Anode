import Foundation
import PowerKit

// The local API's answers, from the running app.
//
// Reads come from `MetricRegistry`, which the app's sampling already fills, so a number here is the number the menu bar shows.
// A reading older than `LocalAPI.ratesStaleAfter` is taken fresh first, through the app's own sampling queue (`sampleNow`),
// and callers who ask together share one sample (`FreshSampleGate`). Changes go to the two controllers' API methods, on the
// main thread, after the switch for changes has been looked at once more. Every change and refusal is written to api.log.

final class LiveLocalAPIBackend: LocalAPIBackend {

    /// Take a fresh, complete sample; `attribution` also names system processes (for the app list). Calls back on the main thread.
    typealias SampleNow = (_ attribution: Bool, @escaping () -> Void) -> Void

    private let charge: () -> ChargeAPIControlling?
    private let keepAwake: () -> KeepAwakeAPIControlling?
    private let registry: MetricRegistry
    private let settings: Settings
    private let sampleNow: SampleNow
    private let anodeVersion: String
    private let ultraOn: () -> Bool
    private let log: (String) -> Void
    private let ssd: () -> NVMeHealth.Sample?
    private let gate = FreshSampleGate()
    /// Callers waiting for the sample that is running. Main thread.
    private var waiting: [() -> Void] = []

    /// `charge` and `keepAwake` are asked for each time: the controllers are made after this, and either may not exist.
    init(charge: @escaping () -> ChargeAPIControlling?, keepAwake: @escaping () -> KeepAwakeAPIControlling?,
         registry: MetricRegistry, settings: Settings, sampleNow: @escaping SampleNow, anodeVersion: String,
         ultraOn: @escaping () -> Bool = { UltraQuiet.isOn }, ssd: @escaping () -> NVMeHealth.Sample? = { NVMeHealth.read() },
         log: @escaping (String) -> Void) {
        self.charge = charge
        self.keepAwake = keepAwake
        self.registry = registry
        self.settings = settings
        self.sampleNow = sampleNow
        self.anodeVersion = anodeVersion
        self.ultraOn = ultraOn
        self.ssd = ssd
        self.log = log
    }

    // ── Reads ───────────────────────────────────────────────────────────────

    func handle(_ route: LocalAPIRoute, caller: LocalAPIPeer, completion: @escaping (LocalAPIResponse) -> Void) {
        DispatchQueue.main.async { [self] in
            switch route {
            case .index:     completion(.json(index()))
            case .settings:  completion(.json(withAge(LocalAPIReadings.settings(settings))))
            case .charge:    completion(.json(chargeJSON()))
            case .keepAwake: completion(.json(keepAwakeJSON()))
            case .battery:
                ensureFresh(isStale: { [self] in powerIsStale }) { [self] in completion(.json(LocalAPIReadings.battery(input()))) }
            case .charger:
                ensureFresh(isStale: { [self] in powerIsStale }) { [self] in completion(.json(LocalAPIReadings.charger(input()))) }
            case .system:
                ensureFresh(isStale: { [self] in systemIsStale }) { [self] in completion(.json(LocalAPIReadings.system(input()))) }
            case .apps(let limit):
                ensureFresh(attribution: true, isStale: { [self] in appsAreStale }) { [self] in
                    completion(.json(LocalAPIReadings.apps(input(), limit: limit)))
                }
            case .metrics:
                ensureFresh(isStale: { [self] in systemIsStale || appsAreStale }) { [self] in
                    completion(.json(LocalAPIReadings.metrics(registry: registry, powerAge: registry.latestSnapshotAge(),
                                                              systemAge: registry.latestSystemAge())))
                }
            case .status:
                ensureFresh(isStale: { [self] in powerIsStale || systemIsStale }) { [self] in completion(.json(statusJSON())) }
            case .setChargeLimit, .setChargeFull, .setSoftDrain, .setReadyBy, .setKeepAwake:
                completion(.failure(status: 500, code: "internal", message: "A change was sent down the reading path."))
            }
        }
    }

    private func isOld(_ age: TimeInterval?) -> Bool { (age ?? .infinity) > LocalAPI.ratesStaleAfter }

    private var powerIsStale: Bool { isOld(registry.latestSnapshotAge()) }
    /// Old, OR taken without reading everything: with the window closed a tick reads only what a menu bar widget shows, so a
    /// system section a second old can still hold nothing of the CPU, the GPU or the sensors.
    private var systemIsStale: Bool { isOld(registry.latestSystemAge()) || !(registry.latestSystem()?.isComplete ?? false) }
    private var appsAreStale: Bool { isOld(registry.latestFullSnapshot()?.age) }

    /// `then` runs once the readings are fresh enough: at once if they are (or Ultra Low Power Mode forbids measuring, when the
    /// last readings are given with their age), when the sample already running ends, or when one taken for this ends. Every
    /// sample taken here reads everything, so one that finished a moment ago serves every route.
    private func ensureFresh(attribution: Bool = false, isStale: () -> Bool, then: @escaping () -> Void) {
        guard !ultraOn(), isStale() else { return then() }
        switch gate.decide(now: Date()) {
        case .useLatest:
            then()
        case .waitForRunning:
            waiting.append(then)
        case .sampleNow:
            gate.began(at: Date())
            waiting.append(then)
            sampleNow(attribution) { [weak self] in
                guard let self else { return }
                self.gate.finished(at: Date())
                let ready = self.waiting
                self.waiting = []
                ready.forEach { $0() }
            }
        }
    }

    private func input() -> LocalAPIReadingsInput {
        let full = registry.latestFullSnapshot()
        return LocalAPIReadingsInput(power: registry.latestSnapshot(), powerAge: registry.latestSnapshotAge(),
                                     fullPower: full?.snapshot, fullPowerAge: full?.age,
                                     system: registry.latestSystem(), systemAge: registry.latestSystemAge(),
                                     displayedRate: registry.lockedDisplayedRate(),
                                     swapUsedBytes: registry.value(for: .swapUsed)?.value, ssd: ssd())
    }

    private func index() -> [String: Any] {
        ["api": LocalAPI.version, "anode": anodeVersion, "changesAllowed": settings.localAPIChangesAllowed,
         "paths": LocalAPIRouter.table.map { ["method": $0.method, "path": $0.path] }]
    }

    private func statusJSON() -> [String: Any] {
        let i = input()
        var system = LocalAPIReadings.system(i)
        // The summary carries the headline figures; the full set is `/v1/system`.
        for key in ["network", "disk", "fans", "ssd"] { system[key] = nil }
        return ["battery": LocalAPIReadings.battery(i), "charger": LocalAPIReadings.charger(i), "system": system,
                "charge": chargeJSON(), "keepAwake": keepAwakeJSON()]
    }

    private func chargeJSON() -> [String: Any] {
        guard let s = charge()?.apiState else {
            return withAge(["available": false, "reason": "Charge Control is not available in this copy of Anode."])
        }
        let minutes = s.readyByMinutesAfterMidnight
        return withAge(["available": true, "running": s.running, "status": s.statusText, "limitAsSet": s.limitAsSet,
                "limitInForce": s.limitInForce as Any, "reason": s.reason as Any,
                "fullCharge": s.fullChargeRequested, "softDrain": s.softDrainRequested, "hardDrain": s.hardDrainRunning,
                "readyBy": ["enabled": s.readyByEnabled, "time": String(format: "%02d:%02d", minutes / 60, minutes % 60)],
                "weekScheduleOn": s.weekScheduleOn, "helperAvailable": s.helperAvailable,
                "batteryPercent": s.batteryPercent as Any, "chargerConnected": s.cablePresent])
    }

    /// What the controllers say is read as the reply is made: it is not a sample, and its age is nothing.
    private func withAge(_ d: [String: Any]) -> [String: Any] {
        var out = d
        out["ageSeconds"] = 0
        return out
    }

    private func keepAwakeJSON() -> [String: Any] {
        guard let s = keepAwake()?.apiState else {
            return withAge(["available": false, "reason": "Keep Awake is not available in this copy of Anode."])
        }
        return withAge(["available": true, "enabledInSettings": s.enabledInSettings, "mode": s.mode as Any,
                        "endsAt": s.endsAt.map { ISO8601DateFormatter().string(from: $0) } as Any,
                        "secondsLeft": s.endsAt.map { max(0, $0.timeIntervalSinceNow.rounded()) } as Any,
                        "startedByProgram": s.startedByProgram])
    }

    // ── Changes ─────────────────────────────────────────────────────────────

    func handleChange(_ route: LocalAPIRoute, caller: LocalAPIPeer, stillAllowed: @escaping () -> Bool,
                      completion: @escaping (LocalAPIResponse) -> Void) {
        DispatchQueue.main.async { [self] in
            let who = "\(caller.name ?? "unknown")(\(caller.pid.map(String.init) ?? "?"))"
            // The switch may have been turned off since the request arrived.
            guard stillAllowed() else {
                log("\(who) \(Self.describe(route)) → refused: changes are off")
                return completion(.failure(status: 403, code: "changes_off", message: LocalAPIDispatcher.changesOffMessage))
            }
            let outcome = perform(route)
            switch outcome {
            case .done:
                log("\(who) \(Self.describe(route)) → done")
                var reply: [String: Any] = ["result": "done"]
                switch route {
                case .setKeepAwake: reply["keepAwake"] = keepAwakeJSON()
                default: reply["charge"] = chargeJSON()
                }
                completion(.json(reply))
            case .refused(let code, let message):
                log("\(who) \(Self.describe(route)) → refused: \(code)")
                completion(.failure(status: 409, code: code, message: message))
            }
        }
    }

    private func perform(_ route: LocalAPIRoute) -> LocalAPIOutcome {
        let unavailable = LocalAPIOutcome.refused(code: "unavailable", message: "That is not available in this copy of Anode.")
        switch route {
        case .setChargeLimit(let percent): return charge()?.apiSetLimit(percent) ?? unavailable
        case .setChargeFull(let on):       return charge()?.apiSetFullCharge(on) ?? unavailable
        case .setSoftDrain(let on):        return charge()?.apiSetSoftDrain(on) ?? unavailable
        case .setReadyBy(let on, let minutes): return charge()?.apiSetReadyBy(on: on, minutesAfterMidnight: minutes) ?? unavailable
        case .setKeepAwake(let on, let minutes):
            guard let keep = keepAwake() else { return unavailable }
            return on ? keep.apiStartNeverSleep(minutes: minutes) : keep.apiStop()
        default: return unavailable
        }
    }

    static func describe(_ route: LocalAPIRoute) -> String {
        switch route {
        case .setChargeLimit(let p): return "set charge limit \(p)"
        case .setChargeFull(let on): return "charge to full \(on ? "on" : "off")"
        case .setSoftDrain(let on): return "soft drain \(on ? "on" : "off")"
        case .setReadyBy(let on, let m):
            return "ready by \(on ? "on" : "off")" + (m.map { String(format: " %02d:%02d", $0 / 60, $0 % 60) } ?? "")
        case .setKeepAwake(let on, let m): return "keep awake \(on ? "never-sleep" : "off")" + (m.map { " \($0) min" } ?? "")
        default: return "\(route)"
        }
    }
}
