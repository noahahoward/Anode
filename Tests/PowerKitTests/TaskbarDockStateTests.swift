import XCTest
@testable import PowerKit

final class TaskbarDockStateTests: XCTestCase {

    private final class Log { var lines: [String] = [] }

    private final class FakeSettings: DockSettingsStore {
        let log: Log
        var autohide: Bool?, autohideDelay: Double?
        var restarts = 0
        var ignoresWrites = false   // a managed profile that holds the Dock's settings
        init(log: Log, autohide: Bool? = false, autohideDelay: Double? = nil) {
            self.log = log; self.autohide = autohide; self.autohideDelay = autohideDelay
        }
        func apply(autohide: Bool?, autohideDelay: Double?) {
            if !ignoresWrites { self.autohide = autohide; self.autohideDelay = autohideDelay }
            log.lines.append("apply")
        }
        func restartDock() { restarts += 1; log.lines.append("restart") }
    }

    private final class FakeRecords: TaskbarRecordStore {
        let log: Log
        var record: TaskbarDockRecord?
        init(log: Log) { self.log = log }
        func load() -> TaskbarDockRecord? { record }
        func save(_ record: TaskbarDockRecord?) { self.record = record; log.lines.append(record == nil ? "record=nil" : "record=saved") }
    }

    private func make(_ settings: (Log) -> FakeSettings = { FakeSettings(log: $0) }) -> (TaskbarDockState, FakeSettings, FakeRecords, Log) {
        let log = Log()
        let s = settings(log), r = FakeRecords(log: log)
        return (TaskbarDockState(settings: s, records: r), s, r, log)
    }

    func testEnableSavesTheRecordBeforeChangingAnything() {
        let (state, s, _, log) = make()
        state.enable()
        XCTAssertEqual(log.lines, ["record=saved", "apply", "restart"])
        XCTAssertEqual(s.autohide, true)
        XCTAssertEqual(s.autohideDelay, TaskbarDockState.hiddenDelay)
    }

    func testTheHiddenDelayIsLongEnoughToNeverShowTheDock() {
        XCTAssertGreaterThanOrEqual(TaskbarDockState.hiddenDelay, 1000)
    }

    func testAnAlreadyHiddenDockIsNotRecordedAsTheOnesOwnDelay() {
        let (state, _, r, _) = make { FakeSettings(log: $0, autohide: true, autohideDelay: TaskbarDockState.hiddenDelay) }
        state.enable()
        XCTAssertNil(r.record?.autohideDelay, "Anode's own long delay must never be what the person's Dock is put back to")
    }

    func testARecordThatHoldsAnodesOwnDelayIsHealedAndRestoresWithNoDelay() {
        let (state, s, r, _) = make { FakeSettings(log: $0, autohide: true, autohideDelay: TaskbarDockState.hiddenDelay) }
        r.record = TaskbarDockRecord(autohide: true, autohideDelay: TaskbarDockState.hiddenDelay)
        state.enable()
        XCTAssertNil(r.record?.autohideDelay)
        state.disable()
        XCTAssertNil(s.autohideDelay)
    }

    func testEnableRecordsAbsentKeysAsAbsent() {
        let (state, _, records, _) = make { FakeSettings(log: $0, autohide: nil, autohideDelay: nil) }
        state.enable()
        XCTAssertEqual(records.record, TaskbarDockRecord(autohide: nil, autohideDelay: nil))
    }

    func testEnableTwiceRestartsOnceAndKeepsTheFirstRecord() {
        let (state, s, records, _) = make()
        state.enable()
        state.enable()
        XCTAssertEqual(s.restarts, 1)
        XCTAssertEqual(records.record, TaskbarDockRecord(autohide: false, autohideDelay: nil))
    }

    func testEnableWithARecordButMissingValuesAppliesAgain() {
        let (state, s, records, _) = make()
        records.record = TaskbarDockRecord(autohide: false, autohideDelay: 0.5)
        state.enable()
        XCTAssertEqual(s.autohide, true)
        XCTAssertEqual(records.record?.autohideDelay, 0.5)
    }

    func testEnableWhenTheDockIsAlreadyHiddenDoesNotRestartIt() {
        let (state, s, records, _) = make { FakeSettings(log: $0, autohide: true, autohideDelay: TaskbarDockState.hiddenDelay) }
        state.enable()
        XCTAssertEqual(s.restarts, 0)
        XCTAssertNotNil(records.record)
    }

    func testAnAutoHideTheUserAlreadyHadIsRestoredWithItsOwnDelay() {
        let (state, s, _, _) = make { FakeSettings(log: $0, autohide: true, autohideDelay: 0.2) }
        state.enable()
        XCTAssertEqual(s.autohideDelay, TaskbarDockState.hiddenDelay)
        state.disable()
        XCTAssertEqual(s.autohide, true)
        XCTAssertEqual(s.autohideDelay, 0.2)
    }

    func testDisableRestoresValuesAndAbsentStaysAbsent() {
        let (state, s, _, _) = make { FakeSettings(log: $0, autohide: nil, autohideDelay: nil) }
        state.enable()
        state.disable()
        XCTAssertNil(s.autohide)
        XCTAssertNil(s.autohideDelay)
    }

    func testDisableClearsTheRecordLastAndRestartsOnce() {
        let (state, s, records, log) = make()
        state.enable()
        log.lines.removeAll(); s.restarts = 0
        state.disable()
        XCTAssertEqual(log.lines, ["apply", "restart", "record=nil"])
        XCTAssertNil(records.record)
        XCTAssertEqual(s.restarts, 1)
    }

    func testDisableWithoutARecordDoesNothing() {
        let (state, s, _, _) = make()
        state.disable()
        XCTAssertEqual(s.restarts, 0)
        XCTAssertEqual(s.autohide, false)
    }

    func testRecoverWithRecordAndSettingOffRestores() {
        let (state, s, records, _) = make()
        state.enable()
        state.recover(settingIsOn: false)
        XCTAssertEqual(s.autohide, false)
        XCTAssertNil(records.record)
    }

    func testRecoverWithSettingOnLeavesItAlone() {
        let (state, s, records, _) = make()
        state.enable()
        s.restarts = 0
        state.recover(settingIsOn: true)
        XCTAssertNotNil(records.record)
        XCTAssertEqual(s.restarts, 0)
    }

    func testShutdownForUpdateKeepsTheRecordAndDock() {
        let (state, s, records, _) = make()
        state.enable()
        s.restarts = 0
        state.shutdown(forUpdate: true)
        XCTAssertNotNil(records.record)
        XCTAssertEqual(s.autohide, true)
        XCTAssertEqual(s.restarts, 0)
    }

    func testShutdownOtherwiseRestores() {
        let (state, s, records, _) = make()
        state.enable()
        state.shutdown(forUpdate: false)
        XCTAssertNil(records.record)
        XCTAssertEqual(s.autohide, false)
    }

    func testRecordRoundTripsThroughJSONAndGarbageLoadsNil() {
        let r = TaskbarDockRecord(autohide: nil, autohideDelay: 0.2)
        XCTAssertEqual(TaskbarDockRecord.decode(r.encoded()!), r)
        XCTAssertNil(TaskbarDockRecord.decode(Data("junk".utf8)))
    }

    // ── The person changes auto-hide while the taskbar is on ────────────────

    func testPersonTurningAutoHideOffIsTheirNewChoiceAndTheDockIsHiddenAgain() {
        let (state, s, records, _) = make { FakeSettings(log: $0, autohide: true) }
        state.enable()
        s.autohide = false            // Command-Option-D: auto-hide off; the long delay is still Anode's
        XCTAssertTrue(state.reconcile())
        XCTAssertEqual(records.record?.autohide, false)
        XCTAssertEqual(s.autohide, true)
        XCTAssertEqual(s.autohideDelay, TaskbarDockState.hiddenDelay)
        state.disable()
        XCTAssertEqual(s.autohide, false, "quitting puts back the latest choice")
    }

    func testPersonSettingADelayIsKeptAndAnodesOwnValuesAreNotAChange() {
        let (state, s, records, _) = make { FakeSettings(log: $0, autohide: true, autohideDelay: nil) }
        state.enable()
        XCTAssertFalse(state.reconcile(), "Anode's own values are no change")
        s.autohideDelay = 0.4
        XCTAssertTrue(state.reconcile())
        XCTAssertEqual(records.record?.autohideDelay, 0.4)
        XCTAssertEqual(records.record?.autohide, true)
        XCTAssertEqual(s.autohideDelay, TaskbarDockState.hiddenDelay)
    }

    func testReconcileWithNoRecordDoesNothing() {
        let (state, s, _, log) = make { FakeSettings(log: $0, autohide: false) }
        XCTAssertFalse(state.reconcile())
        XCTAssertEqual(s.restarts, 0)
        XCTAssertTrue(log.lines.isEmpty)
    }

    /// A write that never sticks (the Dock's settings are managed) must not restart the Dock every few seconds for good.
    func testReconcileGivesUpWhenItsWriteDoesNotStick() {
        let (state, s, _, _) = make { FakeSettings(log: $0, autohide: true) }
        state.enable()
        s.ignoresWrites = true
        s.autohide = false
        var acted = 0
        for _ in 0..<20 where state.reconcile() { acted += 1 }
        XCTAssertLessThanOrEqual(acted, 3)
        XCTAssertLessThanOrEqual(s.restarts, 4)
        // Once the values hold again, the person's next change is handled as usual.
        s.ignoresWrites = false
        s.apply(autohide: true, autohideDelay: TaskbarDockState.hiddenDelay)
        XCTAssertFalse(state.reconcile())
        s.autohide = false
        XCTAssertTrue(state.reconcile())
    }
}
