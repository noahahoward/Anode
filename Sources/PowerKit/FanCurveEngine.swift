import Foundation

/// macOS's own thermal pressure, as the hold needs it. Built from `ProcessInfo.ThermalState` by the controller, so
/// this file stays free of anything that needs a running system.
public enum FanThermalPressure: Int, Comparable {
    case nominal = 0, fair, serious, critical

    public static func < (a: FanThermalPressure, b: FanThermalPressure) -> Bool { a.rawValue < b.rawValue }
}

/// One look at the machine, handed to the engine.
public struct FanCurveInput: Equatable {
    /// The figure the person chose to follow (hottest die, CPU average or GPU average); nil when unreadable.
    public var selectedC: Double?
    /// The hottest die whatever was chosen: the engine's ceiling looks at the hot spot.
    public var peakDieC: Double?
    /// How old the reading is.
    public var age: TimeInterval
    public var pressure: FanThermalPressure

    public init(selectedC: Double?, peakDieC: Double?, age: TimeInterval = 0, pressure: FanThermalPressure = .nominal) {
        self.selectedC = selectedC
        self.peakDieC = peakDieC
        self.age = age
        self.pressure = pressure
    }
}

/// Why the fans are with macOS and not the hold.
public enum FanCurveWait: Equatable {
    /// No usable temperature (missing, stale, or not a plausible number).
    case noSensor
    /// The temperature is back and has to stay good for a few seconds before the hold takes the fans again.
    case settling
    /// The helper did not take the last request.
    case helperUnreachable
}

public enum FanCurveDecision: Equatable {
    /// Hold the fans at this percentage of each fan's own range.
    case hold(percent: Double)
    /// Give the fans back to macOS.
    case release(FanCurveWait)
}

/// What the hold wants, step by step. A value type with no clock and no hardware: time comes in as `now`.
///
/// The person picks a target and a maximum. Over the target the speed climbs over time, faster the further over it
/// the chip is (and Hard faster than Gentle); at the maximum it climbs as fast as is allowed, to full speed; under the
/// target it drifts down. Nothing jumps on a reading: only time moves the speed, every change is eased, and a hold that
/// starts on a hot chip climbs slowly from the speed the fans already have, not straight to the answer. The temperature
/// itself is not averaged (a rise delayed by averaging is a chip getting hotter with the fans late). Only the 95 degree
/// ceiling and serious thermal pressure are full speed at once.
///
/// 0% is stopped; anything above 0% is at least the fans' reported minimum, and under any thermal pressure the fans
/// are never stopped.
///
/// Anything that could leave the fans low on a hot chip gives them back to macOS (`release`), never keeps the last
/// value: a missing, stale or implausible reading is `noSensor`. The exceptions run the other way and need no
/// reading: macOS reporting serious or critical thermal pressure, or the hottest die at the ceiling, is full speed at
/// once, with no settling wait.
public struct FanCurveEngine {

    /// At or above this on the hottest die the answer is 100%, whatever the hold or the chip table says.
    public static let ceilingC: Double = 95
    /// The most the hold asks for at the target temperature itself: from there the cap rises in a straight line to 100 at the
    /// maximum, so 100 is only asked for at the maximum (or by the die ceiling and macOS's own pressure).
    public static let speedCapAtTargetPercent: Double = 50
    /// The ceiling must hold this long before it is full speed at once. One die key can read high for a single look
    /// (a sensor glitch, a core's brief spike) while the chip is nowhere near it; a real climb to 95 °C is still there
    /// a second later. The first look at it makes the next one come a second later.
    public static let ceilingConfirmSeconds: TimeInterval = 2
    /// A reading older than this is not a reading.
    public static let staleAfter: TimeInterval = 8
    /// After a lost sensor, readings must stay good this long before the hold takes the fans again.
    public static let settleAfterLoss: TimeInterval = 10
    /// A rise is never faster than this many percentage points per second, whatever the gap or the temperature.
    public static let risePercentPerSecond: Double = 20
    /// For this long after the hold starts (or the sensor comes back) a rise is slower still, so a hold that starts on a
    /// hot chip works up to speed and does not send the fans straight to it.
    public static let startRampSeconds: TimeInterval = 60
    public static let startRisePercentPerSecond: Double = 4
    /// The fastest the speed climbs when the die ceiling is confirmed: two seconds from nothing to full, a ramp and not a
    /// step. (Serious thermal pressure from macOS is still full speed at once.)
    public static let emergencyRisePercentPerSecond: Double = 50
    /// Closer than this to where it is going, the speed is simply there.
    public static let easeSnapPercent: Double = 0.25
    /// Readings outside this are dead slots and decode errors, not temperatures (see `DieTemperatureFilter`).
    public static let plausible: ClosedRange<Double> = DieTemperatureFilter.dieFloor...DieTemperatureFilter.dieCeiling

    /// A running fan stops once the chip is this far under the target (it comes on a degree over it). A fan cannot go
    /// slower than its minimum, so a light load can be over-cooled by it: stopping a few degrees under, not at the
    /// target, keeps that a slow, small swing, and keeps the fans from running on a chip that is plainly cool.
    public static let holdStopMarginC: Double = 4
    /// And it has stayed that far under for this long. A dip under the target while the fans are still catching up with
    /// a load is not a cool chip: stopping then restarts the fans a moment later, and that swing is the cycle this mode
    /// exists to end.
    public static let holdStopAfterSeconds: TimeInterval = 30
    /// Nothing changes within this many degrees of the target, and the fans come on one degree over it.
    public static let holdBandC: Double = 1
    /// A gap between two looks is never counted as longer than this (a wake from sleep must not wind the speed up or
    /// down by the whole gap).
    public static let holdMaxStepSeconds: TimeInterval = 10
    /// The speed covers 63% of the way to where it is going in this many seconds, so a change is complete in about five.
    public static let holdEaseSeconds: Double = 1.5
    /// The most time a single look can count for when the speed goes up (see the rise in `step`).
    public static let riseStepMaxSeconds: TimeInterval = 1
    /// No fall is faster than this, so full speed comes down over about 30 seconds.
    public static let holdFallPercentPerSecond: Double = 100.0 / 30.0

    /// What is held.
    public private(set) var hold: FanHold
    /// The chip's own full-speed point; the hold's maximum is never above it.
    public let limitC: Double
    /// The temperature the fans are at 100% by: the person's maximum, never above the chip's.
    public var fullSpeedC: Double { hold.maxC(limitC: limitC) }

    private var current: Double?
    private var lastAt: Date?
    private var lostSensor = false
    private var goodSince: Date?
    /// The part of the speed that remembers (see `FanHoldAggressiveness.riseGain`), and whether the fans are on (to
    /// stop them only well under the target).
    private var integral = 0.0
    private var holding = false
    /// Since when the chip has been under the stopping point (nil while it is not).
    private var coolSince: Date?
    /// The speed the fans had when the hold started (macOS's own), so the first look carries on from it.
    private var startPercent: Double?
    /// When the hold took the fans (the start of the slow climb).
    private var startedAt: Date?
    /// The chip was already over the target when the hold took the fans: only then is the first minute a slow climb. A
    /// chip that heats up after the hold has started gets the normal rise at once.
    private var startedHot = false
    /// An emergency (the die ceiling, or serious pressure) is on, and what the hold's own speed was when it began. The
    /// emergency winds the speed to full; when it ends the hold goes back to what it was asking for, so the fans start
    /// coming down as soon as the hottest die is under its limit, and not only once the whole chip is under the target.
    private var inEmergency = false
    private var integralBeforeEmergency = 0.0
    /// Since when the hottest die (or the chosen sensor) has been at the ceiling without a break (nil while it is not).
    private var ceilingSince: Date?

    /// The fans are still on their way to the speed that is wanted, so the next look should not wait.
    public private(set) var isEasing = false

    /// Why the last look came out as it did, for the trace: "hold", "ceiling-suspect" (a first look at the ceiling),
    /// "emergency-pressure", "emergency-ceiling", "release-noSensor" or "release-settling".
    public private(set) var note = "hold"
    /// The speed the hold wanted at the last look, before the rise and fall limits (what `.hold` was on its way to).
    public private(set) var wantedPercent = 0.0

    public init(limitC: Double, hold: FanHold) {
        self.limitC = limitC
        self.hold = hold.conformed(limitC: limitC)
    }

    /// The speed the fans are at as the hold starts, in the 0 to 100 scale (0 stopped, 1 the minimum).
    public mutating func seed(percent: Double) {
        startPercent = percent.isFinite ? min(100, max(0, percent)) : nil
    }

    /// The person changed the target, the maximum or how hard while it runs; the speed carries on as it was.
    public mutating func setHold(_ new: FanHold) {
        hold = new.conformed(limitC: limitC)
    }

    /// Forget everything: the next reading is the first one again.
    public mutating func reset() {
        current = nil
        lastAt = nil
        lostSensor = false
        goodSince = nil
        integral = 0
        holding = false
        coolSince = nil
        startedAt = nil
        startedHot = false
        inEmergency = false
        integralBeforeEmergency = 0
        ceilingSince = nil
        isEasing = false
    }

    public mutating func step(_ input: FanCurveInput, now: Date) -> FanCurveDecision {
        let selected = input.selectedC.flatMap { Self.plausible.contains($0) ? $0 : nil }
        let peak = input.peakDieC.flatMap { Self.plausible.contains($0) ? $0 : nil }
        let good = selected != nil && input.age >= 0 && input.age <= Self.staleAfter
        let atCeiling = (peak.map { $0 >= Self.ceilingC } ?? false)
            || (good && (selected.map { $0 >= Self.ceilingC } ?? false))
        if atCeiling {
            if ceilingSince == nil { ceilingSince = now }
        } else {
            ceilingSince = nil
        }
        let ceilingConfirmed = ceilingSince.map { now.timeIntervalSince($0) >= Self.ceilingConfirmSeconds } ?? false
        let emergency = input.pressure >= .serious || ceilingConfirmed
        // A first look at the ceiling is not yet an emergency: look again in a second rather than in five.
        let ceilingSuspect = atCeiling && !emergency

        if good {
            if goodSince == nil { goodSince = now }
        } else {
            goodSince = nil
        }

        isEasing = false
        note = ceilingSuspect ? "ceiling-suspect" : "hold"
        if emergency {
            let pressureNow = input.pressure >= .serious
            note = pressureNow ? "emergency-pressure" : "emergency-ceiling"
            wantedPercent = 100
            // macOS saying serious is full speed at once. A confirmed die ceiling is full speed by a fast climb (two
            // seconds from nothing), so even the last stretch is a ramp: by the time a die is at 95 the hold has already
            // been climbing for seconds, and the fans are never asked for a step.
            let held = current ?? startPercent ?? 0
            let seconds = min(max(0, lastAt.map { now.timeIntervalSince($0) } ?? 1), Self.riseStepMaxSeconds)
            let next = pressureNow ? 100 : min(100, held + Self.emergencyRisePercentPerSecond * seconds)
            startPercent = nil
            if startedAt == nil { startedAt = now }
            if !inEmergency { inEmergency = true; integralBeforeEmergency = integral }
            current = next
            integral = max(integral, next)
            holding = true
            lastAt = now
            isEasing = next < 100
            // A good reading during an emergency is the sensor being back: there is nothing left to settle.
            if good { lostSensor = false } else { lostSensor = true }
            return .hold(percent: next)
        }

        if inEmergency {
            inEmergency = false
            integral = integralBeforeEmergency
        }

        guard good, let temperature = selected else {
            note = "release-noSensor"
            lostSensor = true
            current = nil
            lastAt = nil
            return .release(.noSensor)
        }

        if lostSensor {
            // At or past the maximum the hold is at full speed anyway: waiting would hand a hot chip to macOS.
            let hot = temperature >= fullSpeedC
            guard hot || (goodSince.map { now.timeIntervalSince($0) >= Self.settleAfterLoss } ?? false) else {
                note = "release-settling"
                return .release(.settling)
            }
            lostSensor = false
        }

        // Never stopped under any thermal pressure from macOS. The target is the only other rule: the fans come on a
        // degree over it.
        let tooHotToStop = input.pressure >= .fair
        if current == nil {
            // Starting, or back after the sensor was lost: carry on from the speed the fans had (macOS's, when it is
            // known) so the first look is not a jump, up or down.
            current = startPercent ?? 0
            integral = current ?? 0
            holding = (current ?? 0) > 0
            startPercent = nil
            startedAt = now
            startedHot = temperature > hold.targetC
            coolSince = nil
        }
        let elapsed = lastAt.map { max(0, now.timeIntervalSince($0)) } ?? 1
        let slowStart = startedHot && (startedAt.map { now.timeIntervalSince($0) < Self.startRampSeconds } ?? false)
        let riseCap = slowStart ? Self.startRisePercentPerSecond : Self.risePercentPerSecond
        let target = max(holdSpeed(temperature: temperature, seconds: min(elapsed, Self.holdMaxStepSeconds),
                                   riseCap: riseCap, now: now),
                         tooHotToStop ? 1 : 0)
        wantedPercent = target
        var next: Double
        if let held = current, target < held {
            // Eased, and never faster than the fall: the speed drifts down.
            let gap = held - target
            let step = min(gap * (1 - exp(-elapsed / Self.holdEaseSeconds)), Self.holdFallPercentPerSecond * elapsed)
            next = gap - step < Self.easeSnapPercent ? target : held - step
        } else if let held = current, target > held {
            // Eased: a share of the gap that grows with the time since the last look, so the same rise made of many
            // short looks or a few long ones comes to the same place, and never a jump of the whole gap at once.
            let gap = target - held
            // A rise is worth at most one second of the limit however long it was since the last look: a cool chip is
            // looked at every five seconds, and five seconds of a 20 point limit is a jump of 100. Once the fans are
            // moving the next look is a second away (`isEasing`), so the climb still goes at the limit, as a climb.
            let riseSeconds = min(elapsed, Self.riseStepMaxSeconds)
            let step = min(gap * (1 - exp(-riseSeconds / Self.holdEaseSeconds)), riseCap * riseSeconds)
            next = gap - step < Self.easeSnapPercent ? target : held + step
        } else {
            next = target
        }
        // The easing can land between 0 and 1 where the fans must be on: on is on.
        if tooHotToStop { next = max(next, 1) }
        isEasing = abs(next - target) > 0.01 || ceilingSuspect
        current = next
        lastAt = now
        // 0 is stopped. Anything above 0 is at least the fans' minimum, so coming back on is a jump, and a fan coming
        // down from a higher speed falls to the minimum at its own pace first and only then stops.
        return .hold(percent: next)
    }

    /// The speed that keeps the chip at the target, before the rate limits.
    ///
    /// Within a degree of the target nothing moves. Over it the speed climbs, by more every second the further over it
    /// is (`riseGain`, never more than `riseCap` points a second); under it the speed falls, slowly (`fallGain`, at most
    /// about 30 seconds from full). There is no jump on a reading: only time moves it. It stops moving at the speed that
    /// holds the target for the load there is, so there is nothing left to oscillate. At the maximum it climbs as fast
    /// as `riseCap` allows. The fans come on one degree over the target at their minimum, and a running fan stops when
    /// the chip has stayed `holdStopMarginC` under it for `holdStopAfterSeconds`.
    private mutating func holdSpeed(temperature: Double, seconds: TimeInterval, riseCap: Double, now: Date) -> Double {
        let over = temperature - hold.targetC
        let band = Self.holdBandC
        if temperature >= fullSpeedC {
            integral = min(100, integral + riseCap * seconds)
            holding = true
            coolSince = nil
            return integral
        }
        if over > band {
            let rate = min(riseCap, hold.aggressiveness.riseGain * (over - band))
            let before = integral
            integral = min(100, integral + rate * seconds)
            // Full speed is for the maximum: below it the speed is wound up no further than a line that starts at
            // `speedCapAtTargetPercent` at the target and reaches 100 only at the maximum. A load too big for the fans to
            // hold the target climbs that line as the chip warms, not to 100 on the way. The cap only stops the rise: a
            // speed already above it (the chip was at the maximum and has cooled, but is still over the target) is kept,
            // as it always was, until the chip is back at the target.
            let span = fullSpeedC - hold.targetC
            if span > 0 {
                let cap = Self.speedCapAtTargetPercent + (100 - Self.speedCapAtTargetPercent) * min(1, over / span)
                integral = min(integral, max(cap, before))
            }
        } else if over < -band {
            let rate = min(Self.holdFallPercentPerSecond, hold.aggressiveness.fallGain * (-over - band))
            integral = max(0, integral - rate * seconds)
        }
        // Over the target the speed is never less than the straight line from the target (nothing) to the maximum (full
        // speed): 74 °C on a 65 to 90 hold is a third of the range, whatever the load took to get there. The rate above
        // only decides how much more than that it takes to bring the chip back, so a quick burst cannot run the chip
        // far past the target on a slow gain. The line sets the integral too, so the speed does not fall back through it.
        var line = 0.0
        if over > band, fullSpeedC > hold.targetC + band {
            line = min(100, (temperature - (hold.targetC + band)) / (fullSpeedC - (hold.targetC + band)) * 100)
        }
        var wanted = max(integral, line)
        if over < -Self.holdStopMarginC {
            if coolSince == nil { coolSince = now }
        } else {
            coolSince = nil
        }
        if wanted < 1 {
            let coolLongEnough = coolSince.map { now.timeIntervalSince($0) >= Self.holdStopAfterSeconds } ?? false
            if holding ? !coolLongEnough : over > band { wanted = 1 } else { wanted = 0 }
        }
        holding = wanted > 0
        return wanted
    }
}

/// How often the hold looks, and how long a lease it asks the helper for. The hotter the chip, the faster the speed
/// changes, so the more often it is looked at: every 5 seconds while it is cool (the hold is meant to cost almost
/// nothing there), quicker and quicker from 15 degrees under the target, down to once a second 10 over it. A quick climb is looked at every 2 seconds at the latest.
public enum FanCurveCadence {
    public static let cool: TimeInterval = 5
    /// The quickest look.
    public static let hottest: TimeInterval = 1
    /// A climb of this much between two looks is a reason to look at least this often.
    public static let warm: TimeInterval = 2
    public static let risingC: Double = 2
    /// The quickening starts this many degrees under the target: a stopped fan on a chip that heats fast is the one case
    /// where a slow look matters.
    public static let warmBelowOnByC: Double = 15

    /// The wait before the next look: `cool` until 15 degrees under the target, then a straight line down to once a
    /// second 10 over it, and no more than `warm` while the temperature is climbing. `cool` when there is no reading.
    public static func interval(selectedC: Double?, previousC: Double?, hold: FanHold) -> TimeInterval {
        interval(selectedC: selectedC, previousC: previousC, startC: hold.targetC - warmBelowOnByC, endC: hold.targetC + 10)
    }

    /// `cool` up to `startC`, a straight line down to `hottest` at `endC`, and no more than `warm` while climbing.
    public static func interval(selectedC: Double?, previousC: Double?, startC start: Double, endC end: Double) -> TimeInterval {
        guard let t = selectedC, t.isFinite else { return cool }
        let heat = min(1, max(0, (t - start) / (end - start)))
        var seconds = cool + (hottest - cool) * heat
        if let p = previousC, p.isFinite, t - p >= risingC { seconds = min(seconds, warm) }
        return seconds
    }

    /// How long the helper may go without hearing from Anode before it hands the fans back: three looks, and never
    /// under 10 s, so one late look is not a release and a frozen Anode does not hold the fans for long.
    public static func lease(for interval: TimeInterval) -> TimeInterval { max(10, 3 * interval) }
}
