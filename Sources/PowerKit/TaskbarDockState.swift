import Foundation

/// The Dock settings the taskbar changes while it is on, as they were before: `nil` means the key was not set at all and goes
/// back to not being set. Written down BEFORE the Dock is touched and cleared only after it is put back, so a crash, a
/// force-quit or an uninstall can always undo it.
public struct TaskbarDockRecord: Codable, Equatable {
    public var autohide: Bool?
    public var autohideDelay: Double?

    public init(autohide: Bool?, autohideDelay: Double?) {
        self.autohide = autohide
        self.autohideDelay = autohideDelay
    }

    public func encoded() -> Data? { try? JSONEncoder().encode(self) }
    public static func decode(_ data: Data) -> TaskbarDockRecord? { try? JSONDecoder().decode(TaskbarDockRecord.self, from: data) }
}

/// The Dock preferences the taskbar changes and the restart that makes the Dock read them. A protocol so the state machine
/// is tested without a Dock.
public protocol DockSettingsStore: AnyObject {
    var autohide: Bool? { get }
    var autohideDelay: Double? { get }
    /// Writes both; a nil removes that key.
    func apply(autohide: Bool?, autohideDelay: Double?)
    func restartDock()
}

public protocol TaskbarRecordStore: AnyObject {
    func load() -> TaskbarDockRecord?
    /// nil clears it.
    func save(_ record: TaskbarDockRecord?)
}

/// Hides the real Dock for good while the taskbar is on, and puts it back. The Dock stays running (the bar reads its items
/// and presses them) but is set to auto-hide with a delay so long that it never comes up, so none of its pop-up labels can
/// show behind the bar. The Dock's size, place and magnification are not touched.
public final class TaskbarDockState {
    /// Seconds the cursor must rest at the screen edge before a hidden Dock slides up. Long enough to never happen.
    public static let hiddenDelay: Double = 1000

    private let settings: DockSettingsStore
    private let records: TaskbarRecordStore

    public init(settings: DockSettingsStore, records: TaskbarRecordStore) {
        self.settings = settings
        self.records = records
    }

    /// Anode has changed the Dock and not yet put it back.
    public var isApplied: Bool { records.load() != nil }

    /// Is the Dock as the taskbar wants it?
    public func valuesApplied() -> Bool {
        settings.autohide == true && settings.autohideDelay == Self.hiddenDelay
    }

    /// Hide the Dock. The first record stands: with one already there (the last run was cut off, or this is the next launch
    /// after an update) only what is missing is done again, with no second record.
    public func enable() {
        if var record = records.load() {
            // Anode's own long delay is never the person's: a record that holds it (the Dock was already hidden when it was
            // taken) would leave the person's Dock with that delay for good.
            if record.autohideDelay == Self.hiddenDelay { record.autohideDelay = nil; records.save(record) }
        } else {
            let delay = settings.autohideDelay == Self.hiddenDelay ? nil : settings.autohideDelay
            records.save(TaskbarDockRecord(autohide: settings.autohide, autohideDelay: delay))
        }
        guard !valuesApplied() else { return }
        settings.apply(autohide: true, autohideDelay: Self.hiddenDelay)
        settings.restartDock()
    }

    /// The person changed the Dock's auto-hide or its delay while the taskbar was on (Command-Option-D, System Settings, a
    /// `defaults` command): what they set is their new choice, so the record is updated to it, and the Dock is hidden again
    /// for the taskbar. Anode's own values (auto-hide on, the long delay) are not a change. Returns true when it did something.
    @discardableResult
    public func reconcile() -> Bool {
        guard var record = records.load() else { return false }
        if valuesApplied() { stuckReconciles = 0; return false }
        // A write that keeps not sticking (the Dock's settings are managed by a profile) is given up on, not retried and the
        // Dock restarted every few seconds for good.
        guard stuckReconciles < Self.maxStuckReconciles else { return false }
        stuckReconciles += 1
        if settings.autohide != true { record.autohide = settings.autohide }
        if settings.autohideDelay != Self.hiddenDelay { record.autohideDelay = settings.autohideDelay }
        records.save(record)
        settings.apply(autohide: true, autohideDelay: Self.hiddenDelay)
        settings.restartDock()
        return true
    }

    private var stuckReconciles = 0
    private static let maxStuckReconciles = 3

    /// The person chose Turn Hiding On or Off in the replica's menu: that is their Dock's setting, so it goes in the record (the
    /// real Dock stays hidden for Anode either way).
    public func setPersonsAutohide(_ value: Bool) {
        guard var record = records.load() else { return }
        record.autohide = value
        records.save(record)
    }

    /// Put every value back (a key that was not set stays not set), restart the Dock once, then forget the record.
    public func disable() {
        guard let record = records.load() else { return }
        settings.apply(autohide: record.autohide, autohideDelay: record.autohideDelay == Self.hiddenDelay ? nil : record.autohideDelay)
        settings.restartDock()
        records.save(nil)
    }

    /// At launch: a record with the setting off is a run that never put the Dock back.
    public func recover(settingIsOn: Bool) {
        if isApplied && !settingIsOn { disable() }
    }

    /// Quitting. When the quit is the updater relaunching Anode the Dock is left as it is: the next launch finds the record
    /// and carries on, so an update does not flicker the Dock twice.
    public func shutdown(forUpdate: Bool) {
        guard !forUpdate else { return }
        disable()
    }
}
