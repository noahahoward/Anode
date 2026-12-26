import XCTest
import AppKit
@testable import AnodeApp
@testable import PowerKit

final class TaskbarFeatureTests: XCTestCase {

    private final class FakeDock: DockSettingsStore {
        var autohide: Bool? = false, autohideDelay: Double?
        var restarts = 0
        func apply(autohide: Bool?, autohideDelay: Double?) {
            self.autohide = autohide; self.autohideDelay = autohideDelay
        }
        func restartDock() { restarts += 1 }
    }

    private final class FakeRecords: TaskbarRecordStore {
        var record: TaskbarDockRecord?
        func load() -> TaskbarDockRecord? { record }
        func save(_ record: TaskbarDockRecord?) { self.record = record }
    }

    private final class FakeSurface: TaskbarSurface {
        var starts = 0, stops = 0, refreshes = 0
        var reservedInsets: ScreenInsets { ScreenInsets(bottom: 48) }
        func start() { starts += 1 }
        func stop() { stops += 1 }
        func refresh() { refreshes += 1 }
    }

    private final class FakeWatchdog: TaskbarWatchdogging {
        var starts = 0, stops = 0
        func start() -> Bool { starts += 1; return true }
        func stop() { stops += 1 }
    }

    private struct Rig {
        let runtime: TaskbarRuntime, dock: FakeDock, records: FakeRecords, surface: FakeSurface, settings: Settings
        var watchdog = FakeWatchdog()
    }

    private func rig(enabled: Bool, accessibility: Bool = true, leftoverRecord: Bool = false) throws -> Rig {
        let settings = try throwawaySettings(owner: "TaskbarFeature")
        settings.taskbarEnabled = enabled
        let dock = FakeDock(), records = FakeRecords(), surface = FakeSurface()
        if leftoverRecord {
            records.record = TaskbarDockRecord(autohide: false, autohideDelay: nil)
            dock.autohide = true; dock.autohideDelay = TaskbarDockState.hiddenDelay
        }
        let watchdog = FakeWatchdog()
        let runtime = TaskbarRuntime(settings: settings, state: TaskbarDockState(settings: dock, records: records),
                                     surface: surface, watchdog: watchdog, accessibility: { accessibility })
        return Rig(runtime: runtime, dock: dock, records: records, surface: surface, settings: settings, watchdog: watchdog)
    }

    override func tearDown() {
        TaskbarRuntime.updateRelaunchInProgress = false
        super.tearDown()
    }

    func testNothingIsBuiltInTheSandbox() throws {
        let settings = try throwawaySettings(owner: "TaskbarFeature")
        XCTAssertNil(TaskbarRuntime.live(settings: settings, sandboxed: true, previews: { nil }))
    }

    func testLaunchWithTheSettingOnAppliesIt() throws {
        let r = try rig(enabled: true)
        r.runtime.launch()
        XCTAssertEqual(r.dock.autohide, true)
        XCTAssertEqual(r.dock.autohideDelay, TaskbarDockState.hiddenDelay)
        XCTAssertNotNil(r.records.record)
        XCTAssertEqual(r.surface.starts, 1)
    }

    func testResizingTheBarDoesNotTouchTheDock() throws {
        let r = try rig(enabled: true)
        r.runtime.launch()
        let refreshes = r.surface.refreshes
        r.settings.taskbarSize = 40
        XCTAssertEqual(r.dock.restarts, 1, "only the first hide restarted the Dock")
        XCTAssertGreaterThan(r.surface.refreshes, refreshes, "the bar follows the size")
    }

    func testTheKeepWindowsAboveSettingRefreshesTheBar() throws {
        let r = try rig(enabled: true)
        r.runtime.launch()
        let refreshes = r.surface.refreshes
        r.settings.taskbarKeepWindowsAbove = false
        XCTAssertGreaterThan(r.surface.refreshes, refreshes)
    }

    func testTheBarReservesItsHeightForAnodeOnlyWhileItRuns() throws {
        let r = try rig(enabled: true)
        TaskbarRuntime.current = r.runtime
        defer { TaskbarRuntime.current = nil }
        XCTAssertEqual(TaskbarRuntime.reservedBottomHeight, 0, "not running yet")
        r.runtime.launch()
        XCTAssertEqual(TaskbarRuntime.reservedBottomHeight, 48)
        r.settings.taskbarEnabled = false
        XCTAssertEqual(TaskbarRuntime.reservedBottomHeight, 0)
    }

    func testLaunchWithTheSettingOffTouchesNothing() throws {
        let r = try rig(enabled: false)
        r.runtime.launch()
        XCTAssertEqual(r.dock.restarts, 0)
        XCTAssertNil(r.records.record)
        XCTAssertEqual(r.surface.starts, 0)
    }

    func testWithoutAccessibilityTheDockIsLeftAlone() throws {
        let r = try rig(enabled: true, accessibility: false)
        r.runtime.launch()
        XCTAssertEqual(r.dock.restarts, 0)
        XCTAssertNil(r.records.record)
        XCTAssertEqual(r.surface.starts, 0)
        r.runtime.shutdown()
    }

    func testLaunchWithALeftoverRecordAndTheSettingOffPutsTheDockBack() throws {
        let r = try rig(enabled: false, leftoverRecord: true)
        r.runtime.launch()
        XCTAssertEqual(r.dock.autohide, false)
        XCTAssertNil(r.dock.autohideDelay)
        XCTAssertNil(r.records.record)
    }

    func testLaunchWithALeftoverRecordAndTheSettingOnCarriesOnWithoutASecondRecord() throws {
        let r = try rig(enabled: true, leftoverRecord: true)
        r.runtime.launch()
        XCTAssertEqual(r.records.record, TaskbarDockRecord(autohide: false, autohideDelay: nil))
        XCTAssertEqual(r.dock.restarts, 0)
        XCTAssertEqual(r.surface.starts, 1)
    }

    func testTurningTheSettingOffPutsTheDockBack() throws {
        let r = try rig(enabled: true)
        r.runtime.launch()
        r.settings.taskbarEnabled = false
        XCTAssertEqual(r.dock.autohide, false)
        XCTAssertNil(r.records.record)
        XCTAssertEqual(r.surface.stops, 1)
    }

    func testShutdownRestoresButAnUpdateRelaunchDoesNot() throws {
        let quit = try rig(enabled: true)
        quit.runtime.launch()
        quit.runtime.shutdown()
        XCTAssertEqual(quit.dock.autohide, false)
        XCTAssertNil(quit.records.record)

        let update = try rig(enabled: true)
        update.runtime.launch()
        TaskbarRuntime.updateRelaunchInProgress = true
        update.runtime.shutdown()
        XCTAssertEqual(update.dock.autohide, true)
        XCTAssertNotNil(update.records.record)
    }

    func testAlignmentAndHiddenAppChangesRefreshTheSurface() throws {
        let r = try rig(enabled: true)
        r.runtime.launch()
        r.settings.taskbarAppsAlignment = .center
        r.settings.taskbarHiddenApps = ["a.b"]
        XCTAssertEqual(r.surface.refreshes, 2)
    }

    func testTheWatchdogRunsOnlyWhileTheDockIsPinned() throws {
        let r = try rig(enabled: true)
        r.runtime.launch()
        XCTAssertEqual(r.watchdog.starts, 1)
        r.settings.taskbarEnabled = false
        XCTAssertEqual(r.watchdog.stops, 1)

        let off = try rig(enabled: false)
        off.runtime.launch()
        XCTAssertEqual(off.watchdog.starts, 0)
        let noAccess = try rig(enabled: true, accessibility: false)
        noAccess.runtime.launch()
        XCTAssertEqual(noAccess.watchdog.starts, 0, "nothing is pinned, so nothing to watch")
        noAccess.runtime.shutdown()
    }

    func testEveryEndOfAnodeItsOwnStopsTheWatchdog() throws {
        let quit = try rig(enabled: true)
        quit.runtime.launch()
        quit.runtime.shutdown()
        XCTAssertEqual(quit.watchdog.stops, 1)

        let update = try rig(enabled: true)
        update.runtime.launch()
        TaskbarRuntime.updateRelaunchInProgress = true
        update.runtime.shutdown()
        XCTAssertEqual(update.watchdog.stops, 1, "an update relaunch leaves the pin, and the watchdog must not undo it")
        XCTAssertNotNil(update.records.record)
    }

    func testWhenAnodeEndedWithoutQuittingTheWatchdogPutsTheDockBack() {
        let dock = FakeDock(), records = FakeRecords()
        records.record = TaskbarDockRecord(autohide: false, autohideDelay: nil)
        dock.autohide = true; dock.autohideDelay = TaskbarDockState.hiddenDelay
        TaskbarWatchdog.afterAnodeEnded(state: TaskbarDockState(settings: dock, records: records))
        XCTAssertEqual(dock.autohide, false)
        XCTAssertNil(dock.autohideDelay)
        XCTAssertNil(records.record)
        XCTAssertEqual(dock.restarts, 1)
    }

    func testTheWatchdogLeavesTheDockToAnAnodeThatStartsWithinTheWait() {
        let dock = FakeDock(), records = FakeRecords()
        records.record = TaskbarDockRecord(autohide: false, autohideDelay: nil)
        dock.autohide = true; dock.autohideDelay = TaskbarDockState.hiddenDelay
        var looks = 0
        let restored = TaskbarWatchdog.afterAnodeEnded(state: TaskbarDockState(settings: dock, records: records),
                                                       successorRunning: { looks += 1; return looks >= 4 },
                                                       wait: 8, look: 0.25, pause: { _ in })
        XCTAssertFalse(restored)
        XCTAssertEqual(dock.restarts, 0, "the next Anode found the record and carries on; the Dock is not put back under it")
        XCTAssertNotNil(records.record)
        XCTAssertEqual(dock.autohideDelay, TaskbarDockState.hiddenDelay)
    }

    func testTheWatchdogPutsTheDockBackWhenNoAnodeFollowsWithinTheWait() {
        let dock = FakeDock(), records = FakeRecords()
        records.record = TaskbarDockRecord(autohide: false, autohideDelay: nil)
        dock.autohide = true; dock.autohideDelay = TaskbarDockState.hiddenDelay
        var paused: TimeInterval = 0
        let restored = TaskbarWatchdog.afterAnodeEnded(state: TaskbarDockState(settings: dock, records: records),
                                                       successorRunning: { false }, wait: 8, look: 0.25, pause: { paused += $0 })
        XCTAssertTrue(restored)
        XCTAssertEqual(paused, 8, accuracy: 0.001)
        XCTAssertEqual(dock.autohide, false)
        XCTAssertNil(records.record)
    }

    func testARunWhoseRecordWasTakenBackHidesTheDockAgain() throws {
        let r = try rig(enabled: true)
        r.runtime.launch()
        // An earlier Anode's watchdog puts the Dock back under this run.
        r.dock.autohide = false; r.dock.autohideDelay = nil
        r.records.record = nil
        let restartsBefore = r.dock.restarts
        r.runtime.keepDockHidden()
        XCTAssertEqual(r.dock.autohide, true)
        XCTAssertEqual(r.dock.autohideDelay, TaskbarDockState.hiddenDelay)
        XCTAssertNotNil(r.records.record)
        XCTAssertEqual(r.dock.restarts, restartsBefore + 1)
    }

    func testWhenAnodeQuitCleanlyTheWatchdogTouchesNothing() {
        let dock = FakeDock(), records = FakeRecords()
        TaskbarWatchdog.afterAnodeEnded(state: TaskbarDockState(settings: dock, records: records))
        XCTAssertEqual(dock.restarts, 0)
        XCTAssertEqual(dock.autohide, false)
    }

    func testTheWatchdogReadsOnlyItsOwnArguments() {
        XCTAssertEqual(TaskbarWatchdog.parse(["Anode", "--taskbar-watchdog", "123"]), 123)
        XCTAssertNil(TaskbarWatchdog.parse(["Anode", "--charge-watchdog", "123"]))
        XCTAssertNil(TaskbarWatchdog.parse(["Anode", "--taskbar-watchdog", "1"]))
        XCTAssertNil(TaskbarWatchdog.parse(["Anode", "--taskbar-watchdog"]))
        XCTAssertEqual(TaskbarWatchdog.arguments(parent: 77), ["--taskbar-watchdog", "77"])
    }

    func testUninstallPutsALeftoverDockBack() {
        let dock = FakeDock(), records = FakeRecords()
        records.record = TaskbarDockRecord(autohide: nil, autohideDelay: nil)
        dock.autohide = true; dock.autohideDelay = TaskbarDockState.hiddenDelay
        TaskbarRuntime.restoreForUninstall(state: TaskbarDockState(settings: dock, records: records))
        XCTAssertNil(dock.autohide)
        XCTAssertNil(dock.autohideDelay)
        XCTAssertNil(records.record)
    }

    func testUninstallWithNoRecordTouchesNothing() {
        let dock = FakeDock(), records = FakeRecords()
        TaskbarRuntime.restoreForUninstall(state: TaskbarDockState(settings: dock, records: records))
        XCTAssertEqual(dock.restarts, 0)
        XCTAssertEqual(dock.autohide, false)
    }

    // ── The section ─────────────────────────────────────────────────────────

    func testSectionBuildsOffByDefault() throws {
        let f = TaskbarFeature(settings: try throwawaySettings(owner: "TaskbarFeature"), accessibilityAllowed: { true })
        _ = f.makeView()
        XCTAssertEqual(f.enableCheckbox.state, .off)
        XCTAssertEqual(f.alignmentPopup.indexOfSelectedItem, 0)
        XCTAssertFalse(f.alignmentPopup.isEnabled)
    }

    func testCheckboxAndPopupWriteTheSettings() throws {
        let s = try throwawaySettings(owner: "TaskbarFeature")
        let f = TaskbarFeature(settings: s, accessibilityAllowed: { true })
        _ = f.makeView()
        f.enableCheckbox.state = .on
        _ = f.enableCheckbox.target?.perform(f.enableCheckbox.action)
        XCTAssertTrue(s.taskbarEnabled)
        f.sizeSlider.doubleValue = 36
        _ = f.sizeSlider.target?.perform(f.sizeSlider.action)
        XCTAssertEqual(s.taskbarSize, 36)
        f.alignmentPopup.selectItem(at: 1)
        _ = f.alignmentPopup.target?.perform(f.alignmentPopup.action)
        XCTAssertEqual(s.taskbarAppsAlignment, .center)
    }

    func testTheSectionListsHiddenAppsAndRemoveTakesOneOff() throws {
        let s = try throwawaySettings(owner: "TaskbarFeature")
        s.taskbarHiddenApps = ["x.one", "x.two"]
        let f = TaskbarFeature(settings: s, accessibilityAllowed: { true })
        _ = f.makeView()
        XCTAssertEqual(f.hiddenStack.arrangedSubviews.count, 2)
        let row = f.hiddenStack.arrangedSubviews[0] as! NSStackView
        let remove = row.arrangedSubviews.compactMap { $0 as? NSButton }.first!
        _ = remove.target?.perform(remove.action, with: remove)
        XCTAssertEqual(s.taskbarHiddenApps, ["x.two"])
    }

    func testTheSectionIsInTheBetaWindow() throws {
        XCTAssertTrue(try throwawayBetaWindow(owner: "TaskbarFeature").features.contains { $0 is TaskbarFeature })
    }

    func testPickingTheDockLookStoresItAndDisablesTheBarOnlyControls() throws {
        let s = try throwawaySettings(owner: "TaskbarFeature")
        let f = TaskbarFeature(settings: s, accessibilityAllowed: { true })
        _ = f.makeView()
        s.taskbarEnabled = true
        XCTAssertEqual(f.stylePopup.indexOfSelectedItem, 0)
        XCTAssertTrue(f.sizeSlider.isEnabled)
        f.stylePopup.selectItem(at: 1)
        _ = f.stylePopup.target?.perform(f.stylePopup.action)
        XCTAssertEqual(s.taskbarStyle, .dock)
        XCTAssertFalse(f.sizeSlider.isEnabled)
        XCTAssertFalse(f.alignmentPopup.isEnabled)
        XCTAssertFalse(f.keepAboveCheckbox.isEnabled)
    }
}
