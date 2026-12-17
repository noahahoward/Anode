import XCTest
@testable import PowerKit

final class TaskbarDockStateTests: XCTestCase {

    private final class Log { var lines: [String] = [] }

    private final class FakeSettings: DockSettingsStore {
        let log: Log
        var autohide: Bool?, autohideDelay: Double?
        var restarts = 0
        init(log: Log, autohide: Bool? = false, autohideDelay: Double? = nil) {
            self.log = log; self.autohide = autohide; self.autohideDelay = autohideDelay
        }
        func apply(autohide: Bool?, autohideDelay: Double?) {
            self.autohide = autohide; self.autohideDelay = autohideDelay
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
}
