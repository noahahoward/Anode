import Foundation

/// What the Battery menu shows: what macOS's panel says, and Anode's own additions (each only while its Beta feature is on).
public struct BatteryMenuModel: Equatable {
    public struct EnergyMode: Equatable {
        /// `automatic`, `low` or `high`: the end of macOS's `energy-mode-` identifier.
        public var id: String
        public var title: String
        public var isSelected: Bool
        public init(id: String, title: String, isSelected: Bool) { self.id = id; self.title = title; self.isSelected = isSelected }
    }

    public struct EnergyApp: Equatable {
        public var name: String
        /// Anode's own measurement of the app, shown on the right of its row; nil when Anode has none.
        public var stats: EnergyStats?
        public init(name: String, stats: EnergyStats? = nil) { self.name = name; self.stats = stats }
    }

    /// The word after "Power Source: ": `Battery` or `Power Adapter`.
    public var powerSource: String
    /// The line under it on the charger ("1h 51m until fully charged"); none on battery.
    public var statusLine: String?
    public var modes: [EnergyMode]
    /// The apps listed under "Using Significant Energy"; none leaves the section out.
    public var energyApps: [EnergyApp]

    // ── Anode's additions: each is present only while its own Beta feature is on ──

    /// The charge the battery really holds, in whole percent (`BatteryScale.chargePercent`), beside the title: macOS's own
    /// percentage reads a few points higher, and 100 for a while after an unplug. nil when the gauge does not say.
    public var trueCharge: Int?
    public static func trueChargeText(_ percent: Int) -> String { "\(percent)% True Batt" }
    /// The small gear that opens Beta Features.
    public var showsGear = false
    /// The charge limit row (Charge Control).
    public var chargeLimit: ChargeLimit?

    public struct ChargeLimit: Equatable {
        public var limit: Int
        public var range: ClosedRange<Int>
        public var softDrainRunning: Bool
        public var hardDrainRunning: Bool
        /// Top Up (Charge to Full) is on: pressed, and not pressed again since.
        public var topUpRunning: Bool
        /// Top Up has something to do: the charger is in (a running one can always be cancelled).
        public var canTopUp: Bool
        /// What Charge Control is doing, in a few words, under the row ("Holding at 80% · charging at 5:12 AM"); nil for
        /// no line.
        public var status: String?
        public init(limit: Int, range: ClosedRange<Int>, softDrainRunning: Bool, hardDrainRunning: Bool,
                    topUpRunning: Bool = false, canTopUp: Bool = true, status: String? = nil) {
            self.limit = limit; self.range = range; self.softDrainRunning = softDrainRunning; self.hardDrainRunning = hardDrainRunning
            self.topUpRunning = topUpRunning; self.canTopUp = canTopUp; self.status = status
        }
    }

    public init(powerSource: String, statusLine: String? = nil, modes: [EnergyMode], energyApps: [EnergyApp]) {
        self.powerSource = powerSource; self.statusLine = statusLine; self.modes = modes; self.energyApps = energyApps
    }

    public var selectedModeID: String? { modes.first { $0.isSelected }?.id }
}
