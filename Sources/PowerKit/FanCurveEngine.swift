import Foundation

/// macOS's own thermal pressure, as the curve needs it. Built from `ProcessInfo.ThermalState` by the controller, so
/// this file stays free of anything that needs a running system.
public enum FanThermalPressure: Int, Comparable {
    case nominal = 0, fair, serious, critical

    public static func < (a: FanThermalPressure, b: FanThermalPressure) -> Bool { a.rawValue < b.rawValue }
}

/// One look at the machine, handed to the engine.
public struct FanCurveInput: Equatable {
    /// The figure the person chose to follow (hottest die, CPU average or GPU average); nil when unreadable.
    public var selectedC: Double?
    /// The hottest die whatever was chosen: the engine's ceiling always looks at the hot spot.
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

/// Why the fans are with macOS and not the curve.
public enum FanCurveWait: Equatable {
    /// No usable temperature (missing, stale, or not a plausible number).
    case noSensor
    /// The temperature is back and has to stay good for a few seconds before the curve takes the fans again.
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

/// What the curve wants, step by step. A value type with no clock and no hardware: time comes in as `now`.
///
/// Cooling comes first. The speed moves toward what the curve asks smoothly, so the fans do not step up and down with
/// every reading: a rise eases in (about two seconds to cover most of the gap) and is never faster than 20 points of
/// the range a second, however fast the temperature climbs, and a fall waits for a margin below the point and then goes
/// no faster than 2 points a second. The temperature itself is not averaged (a rise delayed by averaging is a chip
/// getting hotter with the fans late). Only the 95 degree ceiling and serious thermal pressure skip the limit: those
/// are full speed at once.
///
/// 0% is stopped; anything above 0% is at least the fans' reported minimum, and from `FanCurve.onByC` up (or under any
/// thermal pressure) the fans are never stopped.
///
/// Anything that could leave the fans low on a hot chip gives them back to macOS (`release`), never keeps the last
/// value: a missing, stale or implausible reading is `noSensor`. The exceptions run the other way and need no
/// reading: macOS reporting serious or critical thermal pressure, or the hottest die at the ceiling, is full speed at
/// once, with no settling wait.
public struct FanCurveEngine {

    /// At or above this on the hottest die the answer is 100%, whatever the curve or the chip table says.
    public static let ceilingC: Double = 95
    /// A reading older than this is not a reading.
    public static let staleAfter: TimeInterval = 8
    /// After a lost sensor, readings must stay good this long before the curve takes the fans again.
    public static let settleAfterLoss: TimeInterval = 10
    /// The speed only starts to fall once the temperature is this far below the point that set it.
    public static let fallMarginC: Double = 3
    /// And it falls no faster than this many percentage points per second.
    public static let fallPercentPerSecond: Double = 2
    /// A rise covers 63% of the gap to the curve in this many seconds (then 86% in twice that, and so on).
    public static let riseEaseSeconds: Double = 2
    /// And a rise is never faster than this many percentage points per second, whatever the gap or the temperature.
    public static let risePercentPerSecond: Double = 20
    /// Closer than this to the curve, the speed is simply the curve's.
    public static let easeSnapPercent: Double = 0.25
    /// Readings outside this are dead slots and decode errors, not temperatures (see `DieTemperatureFilter`).
    public static let plausible: ClosedRange<Double> = DieTemperatureFilter.dieFloor...DieTemperatureFilter.dieCeiling

    public private(set) var curve: FanCurve
    public let limitC: Double

    private var current: Double?
    private var lastAt: Date?
    private var lostSensor = false
    private var goodSince: Date?

    /// `curve` is made safe for this chip's `limitC` here, so a saved curve that breaks the rules never runs as saved.
    public init(curve: FanCurve, limitC: Double) {
        self.limitC = limitC
        self.curve = curve.conformed(limitC: limitC)
    }

    /// The person edited the curve while it runs: follow the new one from the next reading, keeping what the engine
    /// knows about the sensor and the speed it holds (so the fall limiter still applies).
    public mutating func setCurve(_ new: FanCurve) {
        curve = new.conformed(limitC: limitC)
    }

    /// Forget everything: the next reading is the first one again.
    public mutating func reset() {
        current = nil
        lastAt = nil
        lostSensor = false
        goodSince = nil
    }

    public mutating func step(_ input: FanCurveInput, now: Date) -> FanCurveDecision {
        let selected = input.selectedC.flatMap { Self.plausible.contains($0) ? $0 : nil }
        let peak = input.peakDieC.flatMap { Self.plausible.contains($0) ? $0 : nil }
        let good = selected != nil && input.age >= 0 && input.age <= Self.staleAfter
        let emergency = input.pressure >= .serious
            || (peak.map { $0 >= Self.ceilingC } ?? false)
            || (good && (selected.map { $0 >= Self.ceilingC } ?? false))

        if good {
            if goodSince == nil { goodSince = now }
        } else {
            goodSince = nil
        }

        if emergency {
            current = 100
            lastAt = now
            // A good reading during an emergency is the sensor being back: there is nothing left to settle.
            if good { lostSensor = false } else { lostSensor = true }
            return .hold(percent: 100)
        }

        guard good, let temperature = selected else {
            lostSensor = true
            current = nil
            return .release(.noSensor)
        }

        if lostSensor {
            // At or past the chip's limit the curve is at full speed anyway: waiting would hand a hot chip to macOS.
            let hot = temperature >= limitC
            guard hot || (goodSince.map { now.timeIntervalSince($0) >= Self.settleAfterLoss } ?? false) else {
                return .release(.settling)
            }
            lostSensor = false
        }

        // Never stopped at or above `FanCurve.onByC` (on either the chosen sensor or the hottest die), nor while macOS
        // reports any thermal pressure: the curve's own rules already say so, and this holds even if they were wrong.
        let tooHotToStop = temperature >= FanCurve.onByC || (peak ?? 0) >= FanCurve.onByC || input.pressure >= .fair
        let target = max(curve.percent(at: temperature), tooHotToStop ? 1 : 0)
        let elapsed = lastAt.map { max(0, now.timeIntervalSince($0)) } ?? 0
        var next: Double
        if let held = current, target < held {
            let fallTarget = max(curve.percent(at: temperature + Self.fallMarginC), tooHotToStop ? 1 : 0)
            next = min(held, max(fallTarget, held - Self.fallPercentPerSecond * elapsed))
        } else if let held = current, target > held {
            // Eased: a share of the gap that grows with the time since the last look, so the same rise made of many
            // short looks or a few long ones comes to the same place, and never a jump of the whole gap at once. At the
            // chip's limit there is no ease, only the rate limit: as fast as is allowed.
            let gap = target - held
            let wanted = temperature >= limitC ? gap : gap * (1 - exp(-elapsed / Self.riseEaseSeconds))
            let step = min(wanted, Self.risePercentPerSecond * elapsed)
            next = gap - step < Self.easeSnapPercent ? target : held + step
        } else {
            next = target
        }
        // The easing can land between 0 and 1 where the fans must be on: on is on.
        if tooHotToStop { next = max(next, 1) }
        current = next
        lastAt = now
        // 0 is stopped. Anything above 0 is at least the fans' minimum, so coming back on is a jump, and a fan coming
        // down from a higher speed falls to the minimum at its own pace first and only then stops.
        return .hold(percent: next)
    }
}

/// How often the curve looks, and how long a lease it asks the helper for. The hotter the chip, the faster the speed
/// changes, so the more often it is looked at: every 5 seconds while it is cool (the curve is meant to cost almost
/// nothing there), quicker and quicker from 15 degrees under the point where the fans can no longer be stopped, down
/// to once a second at the curve's full-speed point. A quick climb is looked at every 2 seconds at the latest.
public enum FanCurveCadence {
    public static let cool: TimeInterval = 5
    /// The quickest look: at and above the curve's full-speed point.
    public static let hottest: TimeInterval = 1
    /// A climb of this much between two looks is a reason to look at least this often.
    public static let warm: TimeInterval = 2
    public static let risingC: Double = 2
    /// The quickening starts this many degrees under the point where the fans can no longer be stopped: a stopped fan on
    /// a chip that heats fast is the one case where a slow look matters.
    public static let warmBelowOnByC: Double = 15

    /// The wait before the next look: `cool` up to the start of the quickening, then a straight line down to `hottest`
    /// at the curve's last point, and no more than `warm` while the temperature is climbing. `cool` when there is no
    /// reading.
    public static func interval(selectedC: Double?, previousC: Double?, curve: FanCurve) -> TimeInterval {
        guard let t = selectedC, t.isFinite else { return cool }
        let start = FanCurve.onByC - warmBelowOnByC
        let end = max(start + 10, curve.points.last?.temperatureC ?? 88)
        let heat = min(1, max(0, (t - start) / (end - start)))
        var seconds = cool + (hottest - cool) * heat
        if let p = previousC, p.isFinite, t - p >= risingC { seconds = min(seconds, warm) }
        return seconds
    }

    /// How long the helper may go without hearing from Anode before it hands the fans back: three looks, and never
    /// under 10 s, so one late look is not a release and a frozen Anode does not hold the fans for long.
    public static func lease(for interval: TimeInterval) -> TimeInterval { max(10, 3 * interval) }
}
