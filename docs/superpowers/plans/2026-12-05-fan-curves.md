# Fan Curves Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A temperature-to-fan-speed curve the person draws in the Fans tab, run by Anode through the helper, that gives the fans back to macOS on every failure.

**Architecture:** Pure curve maths, chip limits, engine and cadence live in `PowerKit` (testable without hardware). A small `FanCurveController` in `AnodeApp` exists only while Curve is on: one adaptive low-priority timer reads a narrow set of die sensors, asks the engine what to do, and sends leased targets through the existing `HelperConnection`. The helper (protocol 6) gains a leased target and a fans-only release, and drops a lapsed lease by itself.

**Tech Stack:** Swift, SwiftPM, XCTest, AppKit, existing `FanHelperServer` / `HelperConnection` / `Settings`.

**Spec:** `docs/superpowers/specs/2026-12-05-fan-curves-design.md` (approved by the owner 2026-12-05). Read it first; this plan only adds names and order.

## Global Constraints

- Swift, SwiftPM, macOS 13+, ad-hoc signed, **no new dependencies**.
- **Agents only edit.** Subagents never run `swift build`, `swift test` or `./test.sh`. Nothing is built or tested until the one combined run in Task 9. **No test runs, no commits, no push until the owner says push** (repo `CLAUDE.md`). Steps below therefore say "write" and never "run".
- Default is **off**, never changed by an update; new settings keys, existing keys untouched.
- Off costs nothing: no controller object, thread, timer, sensor read, notification observer or helper traffic exists while Curve is not selected.
- Average well under 0.1% of one core with the curve on and the Mac cool; a wakeup no more than about every 5 s then (cool), every 2 s when warm.
- Guard rail: the curve's last point is 100% at or below the chip's limit; limit is **90 °C** for every chip; engine backstop ceiling **95 °C**; macOS thermal state serious or critical means 100% at once.
- The helper never holds the fans for a client that stopped refreshing: lease lapse releases **the fans only** (never a discharge, Ready By plan or Low Power Mode).
- Leased targets go only to a helper that has said protocol **6 or more**.
- Tests use temporary settings (`throwawaySettings(owner:)` / `TestDefaults.make`) and stubs. Never `Settings.shared`, `UserDefaults.standard`, the real helper, socket or fans (`NoSharedSettingsInTestsTests` scans for it).
- Never put a tester's name or words like "friend" in a commit, comment or test.
- The working tree already holds uncommitted local-API work in `Settings.swift`, `main.swift`, `SystemMetrics.swift`, `Package.swift`, `build-app.sh`, `CHANGELOG.md`, `UPDATE-NOTE.md` and others. Edits here are additive; revert or reformat nothing of it. Version, changelog and update note are decided with the owner at push time (new feature: middle number).

## Review Focus

1. **Frozen Anode, helper still connected, a discharge running:** the lease lapses, the fans go back to macOS, the charger stays cut. (Task 4)
2. **Sensor lost at 40 °C, back at 97 °C:** the engine holds 100% at once; the 10 s settling wait is for ordinary temperatures only. (Task 3)
3. **Chip name empty, unreadable or new (for example "Apple M6 Max"):** the limit is 90 °C, never a crash and never "no limit". (Task 1)
4. **A saved curve that is garbage (NaN, one point, unsorted, nine points, last point at 60%, undecodable data):** it is conformed or replaced by the standard curve and never runs unsafe. (Task 2)
5. **Curve switched off, or a manual slider moved, while a Hard Drain runs:** only the fans are released; the charger stays cut. (Tasks 4 and 6)

---

### Task 1: Chip limits

**Files:**
- Create: `Sources/PowerKit/ChipThermalLimits.swift`
- Test: `Tests/PowerKitTests/ChipThermalLimitsTests.swift`

**Interfaces:**
- Produces: `public enum ChipThermalLimits { public static let defaultFullSpeedByC: Double; public static let knownChips: [String]; public static func fullSpeedByC(chip: String) -> Double }`. The value is never above 90 for any input.

- [ ] **Step 1: Write the tests.** `testEveryListedChipResolvesToNinety` (all of: Apple M1, M1 Pro, M1 Max, M1 Ultra, M2, M2 Pro, M2 Max, M2 Ultra, M3, M3 Pro, M3 Max, M3 Ultra, M4, M4 Pro, M4 Max, M5, M5 Pro, M5 Max, M5 Ultra, M6, "Apple A18 Pro" → 90, each name checked to be in `knownChips`); `testAnUnlistedOrEmptyChipIsNinety` ("Apple M6 Max", "Apple M9 Ultra", "", "Intel(R) Core(TM) i9" → 90); `testNoEntryIsAboveNinety` (every known chip ≤ 90).
- [ ] **Step 2: Implement** the table as a dictionary `[String: Double]` keyed by the exact brand string, every value `defaultFullSpeedByC` (90). Lookup is an exact match, trimmed; a miss returns the default. A comment says Apple publishes no limit, 90 is the owner's choice, and an entry may be lowered but only raised with measured evidence recorded beside it.

### Task 2: Curve model, editing rules, settings

**Files:**
- Create: `Sources/PowerKit/FanCurve.swift`
- Modify: `Sources/PowerKit/Settings.swift` (mirror `fanSyncEnabled` at every place it appears: `Key`, `Default`, property, the change-diff notify near line 1629, and the snapshot near line 1848)
- Test: `Tests/PowerKitTests/FanCurveTests.swift`, `Tests/PowerKitTests/FanCurveSettingsTests.swift`

**Interfaces:**
- Produces:
  - `public struct FanCurvePoint: Codable, Equatable { public var temperatureC: Double; public var percent: Double }`
  - `public struct FanCurve: Codable, Equatable` with `points: [FanCurvePoint]`, `static let minPoints = 2`, `static let maxPoints = 8`, `static let temperatureRange: ClosedRange<Double> = 30...100`, `static let standard` (55 °C→40, 70→60, 80→80, 88→100).
  - `func percent(at temperatureC: Double) -> Double` (linear between points; below the first point = first point's percent; above the last = 100).
  - `func temperature(forPercent p: Double) -> Double?` (used by the cadence).
  - `enum Problem: Equatable { tooFewPoints, tooManyPoints, notSorted, notFinite, percentOutOfRange, notMonotonic, lastPointNotFull, lastPointTooHot }` and `func problems(limitC: Double) -> [Problem]`.
  - `func conformed(limitC: Double) -> FanCurve` (drops non-finite points, sorts, clamps percents to 0…100 and temperatures to the range, makes percents non-decreasing, caps at 8, sets the last point to 100% at `min(its temperature, limitC)`, and returns `standard` conformed when fewer than 2 points remain).
  - `func moving(_ index: Int, to: FanCurvePoint, limitC: Double) -> FanCurve`, `func inserting(_ point: FanCurvePoint, limitC: Double) -> FanCurve`, `func removing(_ index: Int, limitC: Double) -> FanCurve`: each result is already conformed; a move cannot cross a neighbour's temperature or drop below the left neighbour's percent; the last point can only move along 100%; removing below 2 points is a no-op.
  - `public enum FanCurveSensor: String, Codable, CaseIterable { case hottestDie, cpuAverage, gpuAverage }`
  - Settings: `fanCurveEnabled: Bool` (default false, key `"fanCurveEnabled"`), `fanCurve: FanCurve` (stored as JSON string under `"fanCurvePoints"`; default `.standard`; an undecodable value reads as `.standard`), `fanCurveSensor: FanCurveSensor` (default `.hottestDie`, key `"fanCurveSensor"`).
- Consumes: nothing.

- [ ] **Step 1: Write `FanCurveTests`:** interpolation (60 °C on the standard curve = 46.67, below 55 → 40, above 88 → 100); `conformed` on each Review-Focus-4 input (NaN point, one point, unsorted, nine points, last point at 60%, last point at 95 °C with limit 90 → last at 90 and 100%, percent 120 and −5); `problems(limitC: 90)` on the standard curve is empty and on `[(60, 20), (95, 100)]` is `[.lastPointTooHot]`; `moving` cannot pass a neighbour or lower a percent beneath the left neighbour; `removing` at 2 points changes nothing; every result of every editing function satisfies `problems(limitC:) == []`.
- [ ] **Step 2: Write `FanCurveSettingsTests`:** off by default; round trip through a second `Settings` on the same throwaway suite; storage names frozen (`"fanCurveEnabled"`, `"fanCurvePoints"`, `"fanCurveSensor"` read back from the raw defaults); garbage under `"fanCurvePoints"` reads as `.standard`; an existing `fanControlEnabled` value is untouched by reading or writing these.
- [ ] **Step 3: Implement** `FanCurve.swift` and the three settings with the signatures above.

### Task 3: Engine and cadence

**Files:**
- Create: `Sources/PowerKit/FanCurveEngine.swift`, `Sources/PowerKit/FanCurveState.swift`
- Test: `Tests/PowerKitTests/FanCurveEngineTests.swift`, `Tests/PowerKitTests/FanCurveStateTests.swift`

**Interfaces:**
- Consumes: `FanCurve`, `ChipThermalLimits`.
- Produces:
  - `public enum FanThermalPressure: Int, Comparable { case nominal, fair, serious, critical }` (init from `ProcessInfo.ThermalState` lives in the controller, not here).
  - `public struct FanCurveInput: Equatable { public var selectedC: Double?; public var peakDieC: Double?; public var age: TimeInterval; public var pressure: FanThermalPressure }`
  - `public struct FanCurveEngine { public static let ceilingC = 95.0; static let staleAfter: TimeInterval = 8; static let settleAfterLoss: TimeInterval = 10; static let fallMarginC = 3.0; static let fallPercentPerSecond = 2.0; init(curve: FanCurve, limitC: Double); mutating func step(_ input: FanCurveInput, now: Date) -> FanCurveDecision; mutating func reset() }`
  - `public enum FanCurveDecision: Equatable { case hold(percent: Double); case release(FanCurveWait) }`
  - `public enum FanCurveWait: Equatable { case noSensor, settling }`
  - `public enum FanCurveCadence { static let cool: TimeInterval = 5; static let warm: TimeInterval = 2; static func interval(selectedC: Double?, previousC: Double?, curve: FanCurve) -> TimeInterval; static func lease(for interval: TimeInterval) -> TimeInterval }` (warm when `selectedC` ≥ `curve.temperature(forPercent: 50)` or rose ≥ 2 °C since `previousC`; `lease = max(10, 3 × interval)`).
  - `public enum FanCurveState: Equatable { off, starting, running(percent: Double), waiting(FanCurveWait), unavailable(FanCurveUnavailable) }`, `public enum FanCurveUnavailable: Equatable { helperMissing, helperTooOld, fanControlOff, noFans, fanless }`, and `var words: String` for the strip (one plain sentence each, no jargon).
- Behaviour pinned: a plausible reading is 15…130 °C and `age ≤ staleAfter`, else `.release(.noSensor)`; target = `curve.percent(at: selectedC)`; rise is immediate; fall evaluates `curve.percent(at: selectedC + fallMarginC)` and descends at most `fallPercentPerSecond` × elapsed seconds; `peakDieC ≥ ceilingC` or pressure ≥ serious gives `.hold(100)` immediately and bypasses settling; after any `.release(.noSensor)` the next holds wait until readings have been good for `settleAfterLoss` (`.release(.settling)`); the first ever good reading holds at once.

- [ ] **Step 1: Write the tests:** rise at once from 40% to 80% when the temperature jumps; fall limited to 2%/s (10 s later at most 20 points lower) and held until 3 °C below the point; ceiling at 95.0 gives 100 with no smoothing; `.serious` and `.critical` give 100 and `.fair` changes nothing; stale (age 9) and implausible (NaN, 5, 140) release as `noSensor`; Review Focus 2 (lost at 40, back at 97 → `hold(100)` on the first reading) and the ordinary case (lost, back at 50 → `.release(.settling)` for 10 s, then hold); cadence cases (cool 5 s, in the upper half 2 s, rise of 2 °C 2 s; lease 15 s at 5 s and 10 s at 2 s); every `FanCurveState.words` non-empty and none contains "sudo" or "root".
- [ ] **Step 2: Implement** the engine as a value type with no clock of its own (time arrives as `now`), plus cadence and state.

### Task 4: Helper lease and fans-only release (protocol 6)

**Files:**
- Modify: `Sources/PowerKit/FanControl.swift` (`FanCommand`), `Sources/PowerKit/FanDaemon.swift` (`protocolVersion`), `Sources/PowerKit/FanHelperService.swift` (`handle`, `run`, `dropClient`, a new lease), `Sources/AnodeApp/HelperConnection.swift`
- Test: `Tests/PowerKitTests/FanHelperLeaseTests.swift`; update any existing test that pins `protocolVersion == 5`

**Interfaces:**
- Produces:
  - `FanCommand.setLeasedTarget(FanTarget, leaseSeconds: Double)` and `FanCommand.releaseFans`. A new case rather than a field on `setTarget`, on purpose: a protocol 5 helper closes the connection on a command it does not know, which hands the fans back, where an extra field on `setTarget` would be silently dropped with its lease.
  - `FanDaemon.protocolVersion = 6`, with the history comment (6: `setLeasedTarget`, `releaseFans`; a helper that speaks less closes the connection on them, so the app sends them only to one that has said 6).
  - `FanHelperServer.maxLeaseSeconds = 60`, `minLeaseSeconds = 2`; a lease outside that is refused with no write. `private(set) var leaseDeadline: Date?`, using the server's existing `var now: () -> Date`.
  - `HelperConnection.static func speaksFanLease(version: Int?) -> Bool { (version ?? 1) >= 6 }`
- Behaviour pinned: `setLeasedTarget` writes like `setTarget` (same clamp, same read-back) and, only on success, sets `leaseDeadline = now() + leaseSeconds` (a new one replaces the old); plain `setTarget`, `releaseAll`, `releaseFans`, `dropClient` and shutdown clear it; `run()` adds the deadline to the poll timeout only while it is set (so an idle or manually-held helper still has no timed wake); when `now() ≥ leaseDeadline` the loop calls `releaseFans()` (never `release()`), logs the reason, and clears the deadline; `releaseFans` command answers with the `releaseFans()` reply and does not touch the charger.

- [ ] **Step 1: Write `FanHelperLeaseTests`** with `FakeFans` and a movable `server.now`: a leased target holds; refreshing before the deadline extends it; no refresh → after the deadline the fans are back (hardware shows the held target released) and the log says why; a lease below 2 or above 60 or NaN is refused and writes nothing; a plain `setTarget` after a leased one clears the deadline (no later release); **Review Focus 1:** with the fake charge hardware from the charge helper tests cutting the charger (a discharge), a lapsed lease releases the fans and leaves the charger cut; `releaseFans` with a discharge running leaves it cut (Review Focus 5) and `releaseAll` still reconnects it; the poll timeout used is nil when no lease and no hold exist (the "no wakeups when idle" property, via whatever the server exposes for its next timeout; extract a small `func nextWakeMilliseconds() -> Int32` if none does); `speaksFanLease(version: 5) == false`, `6 == true`, `nil == false`.
- [ ] **Step 2: Implement** the two commands, the version bump with its comment, the lease deadline and expiry in `run()`, and `speaksFanLease`.

### Task 5: Narrow die reader

**Files:**
- Modify: `Sources/PowerKit/Sensors.swift` (add beside `fansNow`)
- Create: `Sources/PowerKit/DieSummary.swift`
- Test: `Tests/PowerKitTests/DieSummaryTests.swift`

**Interfaces:**
- Produces:
  - `Sensors.dieReadingsNow() -> [SensorReading]`: reads only the keys already classified as die temperatures (prefixes `Tp`, `Te`, `Tg`), from the Store's discovered list, never the full sweep; empty when no SMC.
  - `Sensors.isDieKey(_ key: String) -> Bool` (pure).
  - `public struct DieSummary { public init(); public mutating func update(_ readings: [(key: String, value: Double)], now: Date) -> (peak: Double?, cpuMean: Double?, gpuMean: Double?) }`: values outside 15…130 are ignored; a key keeps its last good value for `DieTemperatureFilter.holdSeconds` after it goes missing; **no averaging over time**.

- [ ] **Step 1: Write the tests:** `isDieKey` true for `Tp01`, `Te04`, `Tg0f`, false for `TB0T`, `Ts0P`, `F0Ac`; summary peak, CPU mean (`Tp`+`Te`) and GPU mean (`Tg`); a dead slot (8.4) and a decode error (200) are ignored; a vanished key is held 12 s and then dropped; no readings → all nil.
- [ ] **Step 2: Implement** both, reusing the Store's existing lock and connection. Add a comment recording the cost reason (a full sweep is about 90 ms wall and 10 ms CPU; this reads only the die keys) with the measured figure filled in at Task 9.

### Task 6: Curve controller

**Files:**
- Create: `Sources/AnodeApp/FanCurveController.swift`, `Sources/PowerKit/FanCurveEvidence.swift`
- Modify: `Sources/AnodeApp/HelperConnection.swift` (a `Holder` case `.fanCurve`), `Sources/AnodeApp/main.swift` (start at launch; additive only)
- Test: `Tests/PowerKitTests/FanCurveControllerTests.swift`, `Tests/PowerKitTests/FanCurveEvidenceTests.swift`

**Interfaces:**
- Consumes: Tasks 1–5.
- Produces:
  - `protocol FanCurveEnvironment` with: `now() -> Date`; `readDies() -> [(key: String, value: Double)]`; `fans() -> [FanInfo]` (index, current, limits); `pressure() -> FanThermalPressure`; `helper: FanCurveWire`; `schedule(after: TimeInterval, _ tick: @escaping () -> Void) -> Cancellable`; `observePressure(_ changed: @escaping () -> Void) -> Cancellable`; `observeSleep(will:did:) -> Cancellable`; `chip: String`; `appendEvidence(_ line: String)`.
  - `protocol FanCurveWire: AnyObject { var helperVersion: Int? { get }; var isConnected: Bool { get }; func connect(_ done: @escaping (Bool) -> Void); func send(_ c: FanCommand, _ done: @escaping (FanReply) -> Void); func disconnect() }` (the real one wraps `HelperConnection.shared` with holder `.fanCurve`).
  - `final class FanCurveController { init(settings: Settings, env: FanCurveEnvironment); func start(); func stop(releasing: Bool); func noteManualWrite(); private(set) var state: FanCurveState; var onStateChange: (() -> Void)? }`
  - `public enum FanCurveEvidence { static func line(chip: String, peakDieC: Double?, pressure: FanThermalPressure, at: Date) -> String }`
- Behaviour pinned: nothing is created or observed before `start()`; `start()` with no installed or reachable helper, fan control off, no fans, or protocol < 6 sets the matching `.unavailable` state and schedules nothing (no prompt, no install); otherwise it connects, takes a first reading, and a good one holds at once while none keeps the fans with macOS; each tick reads dies through `DieSummary`, picks the selected figure, steps the engine, converts percent to rpm per fan with `FanPolicy.rpm(fraction:limits:)` (each fan's own range), sends `setLeasedTarget` for every fan (the lease from `FanCurveCadence.lease`, refreshed even when unchanged), and schedules the next tick using `FanCurveCadence.interval` with leeway; `.release(...)` from the engine sends `releaseFans` and sets `.waiting`; a failed or refused send sets `.waiting(.helperUnreachable-equivalent)` words and retries on the next tick (never a tight loop); `stop(releasing: true)` and `noteManualWrite()` send `releaseFans` (never `releaseAll`), cancel the timer and every observer, drop the `.fanCurve` holder and set `.off`, and a manual write also stores `fanCurveEnabled = false`; sleep cancels the timer and wake ticks at once; a pressure change ticks at once and, when not nominal, appends one `FanCurveEvidence.line`; `state` changes notify only when the value changes.

- [ ] **Step 1: Write the tests** with a fake environment (fake clock, scripted dies, recording wire, manual scheduler): off means no controller work (**no scheduled tick, no observer, no wire call exists before `start()`**, and after `stop` the scheduler and observers are all cancelled); the unavailable cases (helper missing, version 5, fan control off, no fans) send nothing and schedule nothing; a cool steady run schedules 5 s ticks and sends a refresh each tick with lease 15; a hot run schedules 2 s ticks with lease 10; two fans with different limits get different rpm for the same percent; the sensor going missing sends `releaseFans` and recovery waits 10 s (and holds at once above 95 °C); `noteManualWrite` sends `releaseFans`, never `releaseAll`, and turns the stored switch off (Review Focus 5); sleep cancels the timer and wake ticks once; a refused send is retried on the next tick only; the state callback fires once per change; evidence line contains the chip, temperature, state and an ISO date and is appended only on a non-nominal change.
- [ ] **Step 2: Implement** the controller and the real environment (a `DispatchSourceTimer`-backed scheduler on one private serial queue at `.utility` quality of service, re-armed as a single shot with 25% leeway; `Sensors.dieReadingsNow`; `ProcessInfo.thermalStateDidChangeNotification`; `SystemSleepWatch`; the evidence file beside the app's existing log in Application Support, one line per call). In `main.swift`, after settings load, call `start()` only when `fanCurveEnabled && fanControlEnabled`; add nothing else at launch.

### Task 7: Fans tab: mode, graph editor, status

**Files:**
- Create: `Sources/AnodeApp/FanCurveEditorView.swift`, `Sources/PowerKit/FanCurveEditorGeometry.swift`
- Modify: `Sources/AnodeApp/FanControlPanel.swift`, the Hardware tab's fan slider path (find the `.setTarget` senders with `grep -rn setTarget Sources/AnodeApp`), `README.md`
- Test: `Tests/PowerKitTests/FanCurveEditorGeometryTests.swift`, `Tests/PowerKitTests/FanCurvePanelTests.swift`

**Interfaces:**
- Consumes: `FanCurve` editing functions, `FanCurveController`, `ChipThermalLimits`.
- Produces: `public struct FanCurveEditorGeometry { init(size: CGSize); func viewPoint(for: FanCurvePoint) -> CGPoint; func curvePoint(for: CGPoint) -> FanCurvePoint; func hitTest(_ p: CGPoint, in: FanCurve) -> Int? }`; `FanCurveEditorView: NSView` (draws the curve, a dashed line at the chip limit, a live marker at the current temperature and target, edits by drag, add on click of the line, remove on double click; stops redrawing when not visible).

- [ ] **Step 1: Write the tests:** geometry round trips and the hit radius; the panel (built on `throwawaySettings(owner:)`) shows three modes (macOS decides, Manual, Curve), Curve is disabled with the `FanCurveState.words` reason when the controller reports `.unavailable`, choosing Curve sets `fanCurveEnabled` and starts the controller, choosing another mode stops it with release; a manual slider write and the Hardware tab's slider and ❄︎ each call `noteManualWrite()`; the editor never offers an edit that fails `problems(limitC:)`; the strip text for each `FanCurveState` appears.
- [ ] **Step 2: Implement** the geometry and the view, add the mode control and editor to the panel (new code in the new files; the panel only embeds them and forwards the three events), choose the sensor with a small popup (`FanCurveSensor`), and add one README sentence. The Fans tab must not add any timer of its own: it reads the controller's state and the existing tick.

### Task 8: Docs and release notes (at push time only)

**Files:**
- Modify: `CHANGELOG.md`, `UPDATE-NOTE.md`, `build-app.sh` (`VERSION`), `docs/API.md` (one line: fan curves cannot be reached through the API, like fan control)

- [ ] **Step 1: With the owner, at push time,** pick the version (middle number, with the local-API changes in the same tree), add the changelog entry (what a person sees: the curve, the guard rail, that it gives the fans back to macOS when Anode stops, that the helper must be updated once for it), rewrite the two-sentence update note, and tag and release per the repo `CLAUDE.md`. Do not do this before the owner says push.

### Task 9: One combined build, test and hardware check (only after the owner says push)

- [ ] **Step 1: Build once** (`swift build`), fix compile errors across everything the other tasks touched, together.
- [ ] **Step 2: `./clone-stats.sh`**, commit `docs/clone-counts.csv`, then **`./test.sh --full`**; it must pass before any push. Check `NoSharedSettingsInTestsTests` and the uninstall check still pass (a new `fanCurve*` setting and the evidence log file must be listed by the uninstall if it removes Anode's data; add them to `Uninstall.swift` and its tests when so).
- [ ] **Step 3: `./update.sh`**, confirm `BSSourceCommit` equals `git rev-parse --short HEAD`, the running process matches the installed binary, and the helper update (one password) took: the Fans tab offers Curve.
- [ ] **Step 4: Resource measurement.** With Curve on and the Mac cool, measure Anode's average CPU over 10 minutes with `top`/`sample` (and the history database) against Curve off, and the helper while a lease is active. Fill the measured full-sweep and narrow-read costs into the `Sensors.dieReadingsNow` comment. Target: well under 0.1% of one core. A miss is a bug to fix, not a number to explain.
- [ ] **Step 5: Hardware checks by the owner** with the stress tool: idle fans sit at the curve's low end; under load they climb with the temperature and reach full speed by 90 °C; quitting Anode, `kill -9` of Anode, and `kill -STOP` of Anode each give the fans back to macOS (the last within the lease); switching Curve off or moving a slider during a Hard Drain leaves the drain running; record what the 92 °C case now does; and check whether macOS ever raises a fan above a low target the helper wrote.

---

## Self-review

- **Spec coverage:** goals and modes (Tasks 2, 6, 7); curve rules, guard rail, ceiling, rise/fall, default curve, sensors (2, 3, 5); per-chip table including A18 Pro and M6, unknown chips, fanless (1, 6); safety items 1–8 (4, 6, 3); helper change and protocol gating (4); resource budget, off-means-nothing, cadence, narrow read, evidence log (3, 5, 6, 9); across-launch resume, resume after release, separate controller, fans-only lapse (6, 4); settings off by default and frozen names (2); not reachable from the local API (8); testing and hardware check (all, 9).
- **Calls I made beyond the spec:** a new `setLeasedTarget` command and a `releaseFans` command (fail-safe on an old helper, and keeps a Hard Drain alive); `releaseFans` for curve-off as well as for lease lapse; lease bounds 2…60 s in the helper; the controller's environment protocol so everything is testable without hardware.
- **Types:** `FanCurve`, `FanCurveEngine`, `FanCurveInput`, `FanCurveDecision`, `FanCurveWait`, `FanCurveState`, `FanCurveUnavailable`, `FanCurveCadence`, `FanCurveSensor`, `ChipThermalLimits`, `DieSummary`, `FanCurveController` and `FanCurveEnvironment` are each defined once above and used with the same spelling in later tasks.
