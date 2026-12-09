# Fan curves: fans that follow the temperature, desktop-style

> **Changed 2026-12-08 (1.35.0):** the drawn curve (everything below about the editor, the points, the 65 °C rule, the
> fall margin and the curve sensor choice's use in it) was removed. What is left is the hold: a target, a maximum (the
> temperature the fans are at 100% by, the chip's own point by default) and Gentle, Mid or Hard. The hold section near the
> end is the current design; a hold that starts on a hot chip climbs at no more than 4 points a second for its first
> minute, and a running fan stops after the chip has been 4 °C under the target for 30 seconds.


Status: draft for the owner's approval. Nothing is built.

## Intent and why
The owner uses a MacBook like a desktop. They saw the CPU at 92 °C with the fans only just above minimum: macOS puts
silence ahead of cooling, and 90 °C is far past where quiet fans are acceptable. They want fans that react to temperature
the way a desktop's do, with the owner setting the behaviour.

So this is a **cooling-first** curve, not a quiet one. The person draws a temperature-to-speed line, and Anode makes the fans
follow it.

## Goals
- The person sets a temperature-to-speed curve (points on a graph) and Anode keeps the fans on it.
- The fans speed up at once when it gets hot and come down slowly, so they do not hunt around a threshold.
- If Anode quits, crashes, freezes or loses its sensor, the fans go back to macOS. **Safety is the first priority**
  (owner's words: "if anode is quit/crashes, fans should go back to macos. safety #1 here").
- Works on every Mac that already has fan control (one fan or two).

## Non-goals (first version)
- No curve that keeps working with Anode closed. (A helper-side loop was considered and set aside; see Approaches.)
- No per-fan curves, per-app curves, schedules, or profiles that switch by power source. One curve drives every fan.
- No sensors other than the chip's: no SSD, battery or arbitrary SMC temperatures.
- No change to the manual slider's behaviour.
- Not reachable from the local API or its Claude connector (fan control already is not, and stays that way).
- Nothing changes for a person who never turns it on.

## Anti-goals (a failure even if it works)
- Fans held low while the chip is hot, in any state: Anode frozen, sensor unreadable, helper old, curve edited badly.
- Anything that asks for sudo or a password in the base app, or installs the helper unasked.
- An update that changes an existing setting, or turns the curve on for someone.
- Anode costing anything at all when the curve is off, or more than a very small amount when it is on (see "Resource
  budget"). The owner's words: "VERY low. and only use resources if the feature is enabled."
- A test that touches the person's real settings, their helper, or their fans.

## Constraints
- Swift, SwiftPM, macOS 13+, ad-hoc signed, no new dependencies.
- Fan writes need the Anode helper (root). The curve works only when the helper is installed and the fan-control switch in
  the Fans tab is on, like the manual slider. "No sudo in base app" holds: nothing runs a sudo command, and the existing
  Install Anode Helper button is the only way in.
- The helper clamps every target to the fan's reported min and max, and refuses implausible limits (`FanPolicy`). That stays.
- A helper that does not know a field ignores it. `FanTarget` is `Codable`, so a protocol 5 helper would **accept a leased
  target and silently drop the lease**. The app must therefore send leased targets only to a helper that has said
  protocol 6 or higher, and never fall back to unleased ones for the curve.
- Updates keep existing settings: the curve is a new key, off by default, and its default curve applies to new setups only.
- Version, changelog, update note and tag follow the repo's `CLAUDE.md`. This is a new feature, so the middle number moves.
  It is not decided here.

## Approaches considered
- **A. Anode runs the loop.** Anode reads the temperature and sends targets through the existing helper. Smallest change,
  no helper loop. Alone, it leaves one hole: a frozen but still-connected Anode leaves the fans pinned at the last target,
  because the helper deliberately holds a fan for as long as its client stays connected.
- **B. The helper runs the loop.** The helper reads temperatures itself and keeps working with Anode closed. Most
  desktop-like, but a bigger protocol change and more root code, and it reverses the current rule that the helper gives
  fans back when its client goes. Set aside: the owner wants the fans back with macOS when Anode is not running.
- **C. A first, B later**, with the curve maths as plain testable code either side could run.

**Picked by the owner: A, plus a helper lease** (the lease closes the frozen-Anode hole). The curve maths still lives in
`PowerKit` as pure code, so moving it into the helper later stays open. (C was recommended; the owner's answer to the
safety question fixed A.)

## Design (the owner's decisions are marked; the rest are my calls)

### Behaviour
- **Three modes in the Fans tab:** *macOS decides* (today's default, writes nothing), *Manual* (today's sliders), and
  *Curve*. Curve and Manual cannot both be on. Any manual fan write (the Fans-tab slider, the Hardware tab's slider, ❄︎
  full speed) turns the curve off, and the strip says so. My call: the person's hand wins.
- **Curve points:** temperature in °C on one axis, fan speed on the other, as a **percentage of each fan's own range**
  (0% = off, 1% = that fan's reported minimum, 100% = its maximum). This keeps one curve valid for one- and two-fan Macs and for fans
  with different ranges, and it matches `FanPolicy.fraction`. 0% is OFF and 1% is the fan's minimum (see below).
- **Editing:** drag points; add and remove points (between 2 and 8). A point cannot go lower than the point to its left, so
  the curve never dips as it gets hotter. The last point is a speed, at least the previous one. Below the first point the fan
  runs at the first point's speed. Above the last point it runs at 100%.
- **Off, and the jump (decided with the owner after the first graphs):** a fan cannot run slower than its reported
  minimum, so the speed scale has one jump in it: 0% is OFF, meaning the fans are STOPPED; 1% is the fan's reported
  minimum, 100% its maximum, and nothing sits between off and the minimum. A point under 0.5% is made 0, under 1% made 1;
  between two points anything above 0 is at least the minimum. Owner's rules: from 65 °C the fans are on at least at the
  minimum (an off point above 64 °C is brought back to 64, the engine never stops a fan at 65 °C on the chosen sensor or
  the hottest die, or under any macOS thermal pressure), and they are at maximum by 90 °C (the chip table). The stop is
  a leased `setLeasedTarget` of 0 rpm (protocol 7): the helper's plain `setTarget` still clamps to the minimum, and a
  lapsed lease gives the fan back to macOS like any other. The fall limiter and 3 °C margin still apply, so a fan comes
  down to the minimum at its own pace and then stops. The curve looks every 2 s from 50 °C up. Whether a forced 0 really
  stops a fan on a given Mac is checked on the hardware; macOS itself parks the fans on this Mac when cool.
- **Default curve** (new setups only), a starting point to tune on the owner's Mac: off up to 50 °C, then the minimum and
  on up to 35% at 65 °C, 70% at 78 °C, 100% at 88 °C. Chosen so the 92 °C case that started this is at full speed.
- **Sensor:** *Hottest chip die* (default; the hot spot the owner reacted to) with *CPU average* and *GPU average* as
  alternatives. All three already exist in `SystemMetrics`.
- **Guard rail (owner decision: 90 °C is a good limit in general, and the limit is per chip):** the editor does not allow a
  curve that is below 100% at or above the chip's "full speed by" temperature. The last point must be 100% and at or below
  that temperature, and the editor won't let you drag it past. Everything below is the person's to shape. See "Chip
  limits" for the temperature. A saved curve that breaks the rule (an older save, or a chip entry that later got
  stricter) is not run as saved: the engine raises its last point to the limit and says so in the strip.
- **Hard ceiling:** 95 °C on the hottest die is the engine's own backstop, whatever the curve or the chip table says: the
  target is 100%, with no smoothing, and it is not a setting.
- **Rise and fall (smooth, not stepped):** the speed moves toward what the curve asks, never jumping to it. A rise eases
  in (63% of the gap in 2 seconds) and is never faster than 20 points of the range per second, however fast the
  temperature climbs; a fall waits until the temperature
  has stayed below the point by a 3 °C margin and then goes at most 2 points per second. The temperature is not averaged
  (the 8-second-smoothed die figure would delay a ramp-up by seconds); the easing is on the speed. At the chip's limit
  there is no ease, only the 20-point limit (full speed in five seconds). Not limited: the first reading, the first
  reading after a lost sensor, the 95 °C ceiling and serious thermal pressure, which are full speed at once.
- **How often it looks:** the hotter the chip, the faster the speed can change, so the more often it is read: every 5 s
  below 50 °C (15 °C under the point where the fans can no longer be stopped), then a straight line down to once a second
  at the curve's full-speed point, and never slower than every 2 s while the temperature is climbing. The cost is in the
  hot case only, where the fans are working anyway; the lease stays at least 10 s.

### Safety (everything here releases the fans to macOS, never to a low value)
1. **Anode quits or crashes:** the helper hands the fans back when the connection closes (existing behaviour, kept).
2. **Anode freezes with the connection still open (new):** every curve target carries a **lease** (about 10 to 15 seconds
   when the curve is busy; see "Resource budget" for how it follows the refresh cadence).
   Anode sends the current target again before the lease ends even when it has not changed. If the helper hears nothing before
   the lease ends, it releases the fans itself, with the same release code as a disconnect. The lease timer exists only
   while a leased hold is outstanding. A manual slider hold has no lease and the helper's idle behaviour is unchanged
   otherwise.
3. **The curve loop does not run on the main thread**, so a main-thread freeze does not stop the cooling. If the whole
   process stalls, the lease does the job.
   **A lease that lapses releases the fans only** (the fan release path, not the full disconnect path). It must not end a
   Hard Drain or discharge, drop a Ready By plan, or put Low Power Mode back: a frozen Anode should not abort those.
4. **The sensor is missing, stale (no good reading for several seconds) or implausible:** release to macOS and tell the
   person in the strip. Never keep the last value.
5. **Helper older than protocol 6:** the Curve mode is unavailable and the strip says the helper needs updating, with the
   existing Install/Update Anode Helper button. No password is asked unprompted (the existing helper offer rule already only
   offers an update to someone who installed the helper, once per build).
6. **Sleep, wake and the curve being switched off** release or resume through the existing paths; builder to confirm the
   helper's own sleep handling covers fans, and add what is missing.
7. **macOS reports a serious or critical thermal state:** the target is 100% at once, whatever the curve and the chip table
   say. This needs no per-chip number. It is driven by the system's thermal-state notification
   (`ProcessInfo.thermalStateDidChangeNotification`), so it adds no polling. It holds until the state is back to normal or
   fair, then the curve takes over again through the usual fall limiter.
8. **Unknown, to check on hardware before release:** whether macOS's own thermal management ever raises a fan above a low
   target the helper has written. Do not rely on it either way.

### Chip limits (the guard rail's temperature, per chip)
- **Apple publishes no maximum die temperature or throttle point for any chip**, so no per-chip numbers can be sourced.
  Community reports put throttling at roughly 100 to 107 °C, with measured peaks of about 99 to 105 °C under load. The
  owner decided that **90 °C is the limit in general**, about 10 °C of margin below the lowest reported onset.
- **One entry per chip, one value for now.** A small table in `PowerKit`, keyed by the chip name Anode already reads
  (`machdep.cpu.brand_string`, for example "Apple M3 Max"), gives each chip its "full speed by" temperature. Every entry is
  **90 °C** today. The entries are: M1, M1 Pro, M1 Max, M1 Ultra; M2, M2 Pro, M2 Max, M2 Ultra; M3, M3 Pro, M3 Max,
  M3 Ultra; M4, M4 Pro, M4 Max; M5, M5 Pro, M5 Max, M5 Ultra; M6; and A18 Pro. **Any chip not in the table, including
  M6 Pro, M6 Max, M6 Ultra and later chips, gets the default of 90 °C.** Any entry may be lower than 90 °C; none may be
  higher unless there is measured evidence for it, recorded where the entry is.
- **Chip names are matched exactly as Apple writes them, not guessed:** a name that does not match an entry uses the
  default, and a test lists every name above and checks it resolves.
- **Fanless chips never see the feature.** The A18 Pro (MacBook Neo) and the fanless Airs have no fan, so the Curve mode
  does not appear and nothing runs. Their entries exist so the table is complete if a fan-equipped model ever ships.
- **Evidence for later:** while the curve is on, each time macOS's thermal state leaves normal, Anode writes one line
  (chip, hottest die temperature, state, time) to a small log. It is written only on that notification, so it costs nothing
  between events and nothing at all when the curve is off. After some real use, per-chip numbers can be set from
  measurements instead of the general limit.

### Helper change (protocol 5 to 6)
- `FanTarget` (or a new command next to `setTarget`) gains an optional lease in seconds. Absent means today's behaviour.
- The helper's loop wakes for the lease deadline only while a leased hold exists, so the "no wakeups when idle" property
  stays. The lease is bounded (a maximum in the helper), and a new target refreshes it.
- Bump `FanDaemon.protocolVersion` to 6, with the comment for it saying what a helper at 5 would do (accept and drop the
  lease), so the app sends leased targets only to 6 or more.
- Reinstalling the helper is one password prompt, as for every earlier bump.

### App parts
- **Curve engine (`PowerKit`, no UI, no hardware):** curve, validation, target for a temperature, rise/fall limiter, ceiling,
  missing-sensor rule. All of it testable without a helper.
- **Curve controller (`AnodeApp`):** off the main thread, driven by the adaptive timer in "Resource budget", sends targets
  with the lease, handles the release cases above. The full sensor sweep costs about 80 ms wall and 9.5 ms CPU (see the
  note in `SystemMetrics.fansAreDriven`), so it needs a cheaper hottest-die read or the existing 5-second cache; builder to
  measure and choose, and to keep the sensor reading alive when the window is hidden and the curve is on, without making
  any other part of Anode read more often.
- **Fans tab:** the mode control, the graph editor, a live marker for the current temperature and the target, and the
  one-line reason whenever the curve has released the fans.
- **Settings:** a new key for the curve mode and one for the curve's points, off by default, never changed by an update.

### Resource budget (owner requirement: very low, and nothing at all unless the curve is on)
- **Off means nothing runs.** With Curve not selected there is no thread, no timer, no extra sensor reading, no helper
  traffic and no lease timer in the helper. Anode with the feature present but off must measure the same as Anode without
  it. The controller is created only when Curve is switched on and torn down when it is switched off.
- **On means a slow, adaptive heartbeat, not a fast loop.** One timer with generous leeway so macOS can coalesce its wakeups,
  at a low quality-of-service. Starting design, to tune by measurement:
  - Cool and steady (below the curve's first point, or the target unchanged): read and refresh about every 5 seconds, which
    is the sensor cache interval Anode already uses, so no extra sensor sweeps.
  - Warm and rising, or in the upper half of the curve: every 2 seconds, so the fans can ramp up quickly.
  - The lease follows the cadence (about 3 times the longest refresh interval, so one missed refresh is not a release,
    and short enough to bound a frozen Anode); the builder picks the numbers and states the longest time a frozen Anode can
    leave the fans where they are.
  - If Anode already reads the temperature for the window or a widget, the curve reuses that reading instead of reading again.
  - Nothing runs while the Mac is asleep or the lid-closed machine has nothing to cool; it resumes on wake.
- **Only the data it needs.** A narrow read of the hottest die (or the chosen CPU or GPU figure), not the 80 ms full sweep.
  The builder measures the narrow read against the full sweep and reports both.
- **Sends only what changes, plus the refresh.** No target is written when it is unchanged except as the lease refresh.
- **A number, not a promise.** Target: average well under 0.1% of one core with the curve on and the machine cool, and a
  wakeup no more than about every 5 seconds then. Measure before and after with the method already used for Anode's battery
  cost (`sample` / `top`, and the history database), report the real figures to the owner, and treat a miss as a bug to fix,
  not a number to explain. Also measure the helper while a leased hold is active.
- **Tests for "off costs nothing":** with Curve off, a test confirms no controller object, timer or thread exists.

### Testing
- Engine: exhaustive unit tests (points, edges, monotonic rule, ceiling, rise/fall, missing sensor).
- Helper lease: unit tests with a fake clock for refresh, lapse, bound, and "no lease means no timer".
- Protocol gating: the app sends no leased target to a helper below 6.
- All new tests use temporary settings and stubs. Nothing touches the person's real settings, helper or fans (the stubs and
  tripwire from the "tests wiped real settings" fix apply).
- Hardware check by the owner after the build, using the existing stress tool: at idle the fans sit at the curve's low end;
  under load they climb with the temperature; quitting Anode, `kill -9` of Anode, and `kill -STOP` of Anode each give the
  fans back to macOS (the last within the lease). Record what the 92 °C case now does.
- Per `CLAUDE.md`: agents edit only, one combined build and test at the end, no tests or push until the owner says push.

### Calls made after the builder check (mine, for the owner to check)
- **Curve stays on across launches.** The saved mode is a real setting: after login, a restart or `update.sh`, the curve
  starts again by itself, with no prompt, if the helper is installed, current and reachable and the fan-control switch is
  on. Until the first good temperature reading the fans stay with macOS. If any of those is missing, the strip says which,
  and nothing is installed or asked for. (This is what "use it like a desktop" needs.)
- **The curve resumes by itself after it released the fans** for a missing sensor or an unreachable helper, once readings
  have been good for about 10 seconds, so a flapping sensor does not take and release the fans over and over. The strip
  shows the state: *Curve: running*, *Curve: waiting for a sensor*, *Curve: helper needs updating*, and so on. A curve the
  person turned off, or one a manual write turned off, does not resume.
- **After a lease lapse the app cannot be told.** The controller treats the next accepted leased target as re-taking the
  fans and shows *running* only when a reply confirms it. A long stall that recovers therefore goes back to the curve on
  its own.
- **A separate curve controller, not a new `FanSession` mode.** It sends through the same helper connection as everything
  else (the helper serves one client), reports its state to the session on the main thread, and is stopped by any manual
  fan write, which the session tells it about. Share the connection's serial queue; do not open a second one.

## Left to the builder
- Exact limiter numbers, the cheapest way to read the hottest die often, the graph editor's drawing details, the wording of
  the strip and the helper notice, and where the Hardware tab shows that a curve is active.
- Whether the lease belongs on `setTarget` or a new command, as long as the version gating above holds.


## Hold a temperature (second mode)

Added after the drawn curve was found to hunt: temperature up, fans up, temperature down, fans down, for ever. A drawn
line turns every reading straight into a speed, so any steepness near the temperature the chip settles at feeds the
delay in the loop back into itself. The second mode is a setpoint instead. The person sets a target (50 to 85 °C, whole
degrees) and how hard to fight for it (Gentle, Mid, Hard), and nothing else.

- The fans come on at the minimum one degree over the target. Within a degree of it nothing moves. The 65 °C rule of the
  drawn curve does not apply here: the person's target is the rule. macOS thermal pressure still keeps the fans on.
- Over the target the speed climbs over time, by more each second the further over it is (`riseGain`, at most 20 points a
  second). There is no jump on a reading and no proportional kick: a hot chip at the start climbs from the speed the fans
  had (macOS's) over seconds. At full speed it stays there until the chip is back at the target.
- Under the target the speed drifts down (`fallGain`, at most 100/30 points a second): full speed takes about 30 seconds
  to come down, as macOS lets the fans go, while activation is fast.
- Every change is eased (63% of the way in 1.5 s, so about 5 s to arrive), and while it is on its way the loop looks once a
  second, so the fans move in small steps and not one step per look.
- A running fan stops when the chip has been 4 °C under the target for 30 seconds, and comes on a degree over it. (It was 20 °C under at first:
  the fans then ran at their minimum on a chip that was plainly cool, which the person saw as the fans starting early.) A
  fan cannot go slower than its minimum, so a light load swings slowly between on and off around the target. The 30
  seconds keep a dip while the fans are still catching up with a load from stopping them, which would restart them.
- Unchanged: the 95 °C ceiling, full speed by the chip's limit, a lost sensor gives the fans back, the lease, and the
  looking cadence (5 s until 15 °C under the target, once a second 10 °C over it).
- Gains (points of the fan range per second per degree, rise / fall): Gentle 0.12 / 0.15, Mid 0.35 / 0.25, Hard 1.0 / 0.5.
  Chosen on a thermal model with the fans in the loop (heat capacity 15 to 120 J/°C, sensor delay 2 to 8 s, 60 to 150 W,
  looks every 1 to 5 s): Gentle and Mid never hunted in any of them; Hard never hunted with readings up to 4 s old.
  `FanHoldTests` runs the same loop.
