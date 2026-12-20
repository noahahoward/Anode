import Foundation

/// The stretches a charger was on the cable, from the history store's charger columns (`HistoryStore.chargerSeries`),
/// each said in one line: when, what the charger announced and what it gave, where the battery went, and how long the
/// lid was shut. Pure, so it can be pinned by tests; the Charger History window draws it.
public enum ChargerSessions {

    public struct Session: Equatable {
        public var start: Date
        public var end: Date
        /// The rating the charger announced most of the time (the USB-PD contract), nil when none was recorded.
        public var ratedW: Double?
        /// The mean of what came in, over the time it was measured.
        public var inputW: Double?
        /// The mean the Mac used, over the time it was measured.
        public var systemW: Double?
        public var socStart: Double?
        public var socEnd: Double?
        /// Seconds the lid was shut, from the share recorded with each bucket.
        public var lidClosedSeconds: Double
        /// Seconds the battery was losing charge with the charger on (more than 1 W out of the pack).
        public var losingSeconds: Double
        /// True while the charger was still on the cable at the last bucket.
        public var ongoing: Bool
    }

    /// A gap longer than this between buckets ends a session: the Mac was asleep or off, or nothing was recorded.
    public static let gap: TimeInterval = 15 * 60
    /// Out of the pack by more than this with the charger on is losing charge, not gauge noise.
    public static let losingWatts = 1.0

    public static func sessions(_ points: [HistoryStore.ChargerPoint], now: Date = Date()) -> [Session] {
        var out: [Session] = []
        var current: [HistoryStore.ChargerPoint] = []
        func close(ongoing: Bool) {
            guard let first = current.first, let last = current.last else { return }
            var ratedTime: [Double: Double] = [:]
            var inSum = 0.0, inTime = 0.0, sysSum = 0.0, sysTime = 0.0, lid = 0.0, losing = 0.0
            for p in current {
                if let r = p.ratedW { ratedTime[r.rounded(), default: 0] += p.seconds }
                if let w = p.inputW { inSum += w * p.seconds; inTime += p.seconds }
                if let w = p.systemW { sysSum += w * p.seconds; sysTime += p.seconds }
                if let l = p.lidClosed { lid += l * p.seconds }
                if let b = p.batteryW, b < -losingWatts { losing += p.seconds }
            }
            out.append(Session(start: first.time, end: last.time.addingTimeInterval(last.seconds),
                               ratedW: ratedTime.max { $0.value < $1.value }?.key,
                               inputW: inTime > 0 ? inSum / inTime : nil,
                               systemW: sysTime > 0 ? sysSum / sysTime : nil,
                               socStart: current.lazy.compactMap(\.socPercent).first,
                               socEnd: current.reversed().lazy.compactMap(\.socPercent).first,
                               lidClosedSeconds: lid, losingSeconds: losing, ongoing: ongoing))
            current = []
        }
        for p in points {
            if p.onBattery {
                close(ongoing: false)
                continue
            }
            if let last = current.last, p.time.timeIntervalSince(last.time.addingTimeInterval(last.seconds)) > gap {
                close(ongoing: false)
            }
            current.append(p)
        }
        if let last = current.last {
            close(ongoing: now.timeIntervalSince(last.time.addingTimeInterval(last.seconds)) <= gap)
        }
        return out
    }

    /// One line for a session: "1:57 PM – 8:13 PM (6 h 16 min) · rated 18 W, gave 17.0 W, the Mac used 19.2 W ·
    /// 23% → 10% · losing charge 5 h 10 min · lid shut 5 h 47 min".
    public static func line(_ s: Session, time: (Date) -> String) -> String {
        var parts = ["\(time(s.start)) – \(s.ongoing ? "now" : time(s.end)) (\(duration(s.end.timeIntervalSince(s.start))))"]
        var charger: [String] = []
        if let r = s.ratedW { charger.append("rated \(Int(r)) W") }
        if let w = s.inputW { charger.append(String(format: "gave %.1f W", w)) }
        if let w = s.systemW { charger.append(String(format: "the Mac used %.1f W", w)) }
        parts.append(charger.isEmpty ? "charger not recorded" : charger.joined(separator: ", "))
        if let a = s.socStart, let b = s.socEnd { parts.append("\(Int(a.rounded()))% → \(Int(b.rounded()))%") }
        if s.losingSeconds >= 60 { parts.append("losing charge \(duration(s.losingSeconds))") }
        if s.lidClosedSeconds >= 60 { parts.append("lid shut \(duration(s.lidClosedSeconds))") }
        return parts.joined(separator: " · ")
    }

    /// "6 h 16 min", "42 min", "under a minute".
    public static func duration(_ seconds: TimeInterval) -> String {
        let m = Int((seconds / 60).rounded())
        if m < 1 { return "under a minute" }
        if m < 60 { return "\(m) min" }
        return m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min"
    }
}
