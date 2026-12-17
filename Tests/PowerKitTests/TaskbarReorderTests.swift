import XCTest
@testable import PowerKit

final class TaskbarReorderTests: XCTestCase {

    private func entry(_ path: String?) -> [String: Any] {
        guard let path else { return ["tile-type": "spacer-tile"] }
        return ["tile-type": "file-tile",
                "tile-data": ["file-data": ["_CFURLString": URL(fileURLWithPath: path, isDirectory: true).absoluteString,
                                            "_CFURLStringType": 15]]]
    }

    private final class FakeStore: DockPinnedStore {
        var apps: [[String: Any]]?
        var saved: [[String: Any]]?, backups: [[[String: Any]]] = [], restarts = 0
        var events: [String] = []
        init(_ apps: [[String: Any]]?) { self.apps = apps }
        func pinnedApps() -> [[String: Any]]? { apps }
        func savePinnedApps(_ apps: [[String: Any]]) { saved = apps; events.append("save") }
        func backUp(_ apps: [[String: Any]]) { backups.append(apps); events.append("backup") }
        func restartDock() { restarts += 1; events.append("restart") }
    }

    private let a = "/Applications/A.app", b = "/Applications/B.app", c = "/Applications/C.app", d = "/Applications/D.app"

    func testPathReadsTheDocksUrlString() {
        XCTAssertEqual(TaskbarReorder.path(of: entry(a)), a)
        XCTAssertEqual(TaskbarReorder.path(of: entry("/Applications/With Space.app")), "/Applications/With Space.app")
        XCTAssertNil(TaskbarReorder.path(of: entry(nil)))
        XCTAssertNil(TaskbarReorder.path(of: [:]))
    }

    func testMovingForwardAndBackward() {
        XCTAssertEqual(TaskbarReorder.moved([1, 2, 3, 4], from: 0, to: 3), [2, 3, 1, 4], "before the fourth")
        XCTAssertEqual(TaskbarReorder.moved([1, 2, 3, 4], from: 3, to: 1), [1, 4, 2, 3])
        XCTAssertEqual(TaskbarReorder.moved([1, 2, 3, 4], from: 1, to: 4), [1, 3, 4, 2], "to the end")
        XCTAssertEqual(TaskbarReorder.moved([1, 2, 3, 4], from: 2, to: 0), [3, 1, 2, 4], "to the front")
    }

    func testPlacementIsNilWhenNothingWouldChange() {
        let paths: [String?] = [a, b, c]
        XCTAssertNil(TaskbarReorder.placement(paths: paths, moving: b, before: b), "onto itself")
        XCTAssertNil(TaskbarReorder.placement(paths: paths, moving: b, before: c), "already just before it")
        XCTAssertNil(TaskbarReorder.placement(paths: paths, moving: c, before: nil), "already last")
        XCTAssertNil(TaskbarReorder.placement(paths: paths, moving: d, before: a), "not pinned")
    }

    func testBeforeTheFinderIsTheFrontOfTheList() {
        let place = TaskbarReorder.placement(paths: [a, b, c], moving: c, before: "/System/Library/CoreServices/Finder.app")
        XCTAssertEqual(place?.from, 2)
        XCTAssertEqual(place?.to, 0)
    }

    func testBeforeAnAppThatIsNotPinnedGoesToTheEnd() {
        let place = TaskbarReorder.placement(paths: [a, b, c], moving: a, before: d)
        XCTAssertEqual(place?.to, 3)
    }

    func testMoveWritesTheNewOrderAfterABackupAndThenRestartsTheDock() {
        let store = FakeStore([entry(a), entry(b), entry(c)])
        XCTAssertTrue(TaskbarReorder.move(app: URL(fileURLWithPath: c), before: URL(fileURLWithPath: a), in: store))
        XCTAssertEqual(store.events, ["backup", "save", "restart"])
        XCTAssertEqual(store.saved?.map(TaskbarReorder.path(of:)), [c, a, b])
        XCTAssertEqual(store.backups.first?.map(TaskbarReorder.path(of:)), [a, b, c], "the backup is the list as it was")
    }

    func testEntriesAreOnlyMovedNeverLostOrChanged() {
        let store = FakeStore([entry(a), entry(nil), entry(b), entry(c)])
        _ = TaskbarReorder.move(app: URL(fileURLWithPath: a), before: nil, in: store)
        XCTAssertEqual(store.saved?.count, 4, "a spacer and every app are still there")
        XCTAssertEqual(store.saved?.map(TaskbarReorder.path(of:)), [nil, b, c, a])
    }

    func testNothingToDoTouchesNothing() {
        let store = FakeStore([entry(a), entry(b)])
        XCTAssertFalse(TaskbarReorder.move(app: URL(fileURLWithPath: a), before: URL(fileURLWithPath: b), in: store))
        XCTAssertFalse(TaskbarReorder.move(app: URL(fileURLWithPath: d), before: nil, in: store))
        XCTAssertEqual(store.events, [])
    }

    func testAnUnreadableListTouchesNothing() {
        let store = FakeStore(nil)
        XCTAssertFalse(TaskbarReorder.move(app: URL(fileURLWithPath: a), before: nil, in: store))
        XCTAssertEqual(store.events, [])
    }

    func testTheBarShowsTheNewOrderAtOnce() {
        let urls: [URL?] = [URL(fileURLWithPath: a), URL(fileURLWithPath: b), nil, URL(fileURLWithPath: c)]
        let names = ["A", "B", "gap", "C"]
        let out = TaskbarReorder.reordered(names, urls: urls, moving: URL(fileURLWithPath: c), before: URL(fileURLWithPath: a))
        XCTAssertEqual(out, ["C", "A", "B", "gap"])
    }
}
