import Foundation

/// The hold's flight recorder: one line for every look it takes while it is on, in `fan-hold.log` in Anode's
/// Application Support folder. It exists so that when the fans do something nobody expected there is a record of what
/// the hold saw and why it answered as it did, including the looks that came late.
///
/// Written only while the hold is on (Anode does not read the dies for anything else at this rate), kept to about the
/// last two to four megabytes, and never read by the app.
public enum FanHoldTrace {

    public static let fileName = "fan-hold.log"
    /// The file is cut back to `keepBytes` when it passes `maxBytes`.
    public static let maxBytes = 4_000_000
    public static let keepBytes = 2_000_000

    /// One look of the hold.
    public struct Look {
        public var at: Date
        /// Seconds since the previous look, and how long the loop had planned to wait (nil for the first).
        public var sinceLast: TimeInterval?
        public var planned: TimeInterval?
        public var sensor: String
        public var selectedC: Double?
        public var peakC: Double?
        public var cpuC: Double?
        public var gpuC: Double?
        /// The hottest few die keys of this read, hottest first.
        public var top: [(key: String, value: Double)]
        public var pressure: FanThermalPressure
        /// "hold 12.5" or "release noSensor".
        public var outcome: String
        public var note: String
        public var wantedPercent: Double
        /// When the next look is due.
        public var next: TimeInterval?

        public init(at: Date, sinceLast: TimeInterval?, planned: TimeInterval?, sensor: String, selectedC: Double?,
                    peakC: Double?, cpuC: Double?, gpuC: Double?, top: [(key: String, value: Double)],
                    pressure: FanThermalPressure, outcome: String, note: String, wantedPercent: Double,
                    next: TimeInterval?) {
            self.at = at; self.sinceLast = sinceLast; self.planned = planned; self.sensor = sensor
            self.selectedC = selectedC; self.peakC = peakC; self.cpuC = cpuC; self.gpuC = gpuC; self.top = top
            self.pressure = pressure; self.outcome = outcome; self.note = note; self.wantedPercent = wantedPercent
            self.next = next
        }
    }

    /// How many seconds past its plan a look came, when that is more than the loop's own slack (a couple of seconds
    /// or half the plan, whichever is more); nil when it was on time.
    public static func lateBy(sinceLast: TimeInterval?, planned: TimeInterval?) -> TimeInterval? {
        guard let sinceLast, let planned, sinceLast.isFinite, planned.isFinite else { return nil }
        let late = sinceLast - planned
        return late > max(2, planned * 0.5) ? late : nil
    }

    public static func timestamp(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds, .withTimeZone]
        f.timeZone = .current
        return f.string(from: date)
    }

    private static func c(_ value: Double?) -> String { value.map { String(format: "%.1f", $0) } ?? "-" }

    public static func line(_ look: Look) -> String {
        var parts = [timestamp(look.at), "look"]
        if let s = look.sinceLast { parts.append(String(format: "dt=%.2f", s)) }
        if let late = lateBy(sinceLast: look.sinceLast, planned: look.planned) {
            parts.append(String(format: "LATE+%.1fs", late))
        }
        parts.append("sensor=\(look.sensor)")
        parts.append("sel=\(c(look.selectedC))")
        parts.append("peak=\(c(look.peakC))")
        parts.append("cpu=\(c(look.cpuC))")
        parts.append("gpu=\(c(look.gpuC))")
        if !look.top.isEmpty {
            parts.append("top=" + look.top.map { "\($0.key):\(c($0.value))" }.joined(separator: ","))
        }
        parts.append("pressure=\(look.pressure.label)")
        parts.append("want=\(String(format: "%.1f", look.wantedPercent))")
        parts.append(look.outcome)
        parts.append("note=\(look.note)")
        if let n = look.next { parts.append(String(format: "next=%.0fs", n)) }
        return parts.joined(separator: " ")
    }

    /// A line about something other than a look: the hold starting or stopping, sleep, wake, a refused send.
    public static func event(_ text: String, at date: Date) -> String {
        "\(timestamp(date)) event \(text)"
    }

    /// The last `keepBytes` of `data`, from the start of a whole line.
    public static func trimmed(_ data: Data) -> Data {
        guard data.count > keepBytes else { return data }
        let tail = data.suffix(keepBytes)
        if let newline = tail.firstIndex(of: 0x0A) { return Data(tail[tail.index(after: newline)...]) }
        return Data(tail)
    }
}
