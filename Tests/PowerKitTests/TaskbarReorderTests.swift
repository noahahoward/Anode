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

    func testUnpinningWritesTheListWithoutTheAppAndRestartsTheDock() {
        let store = FakeStore([entry(a), entry(b), entry(c)])
        XCTAssertTrue(TaskbarReorder.unpin(app: URL(fileURLWithPath: b), in: store))
        XCTAssertEqual((store.saved ?? []).map(TaskbarReorder.path(of:)), [a, c])
        XCTAssertEqual(store.events, ["backup", "save", "restart"])
    }

    func testUnpinningAnAppThatIsNotPinnedChangesNothing() {
        let store = FakeStore([entry(a), entry(b)])
        XCTAssertFalse(TaskbarReorder.unpin(app: URL(fileURLWithPath: d), in: store))
        XCTAssertTrue(store.events.isEmpty)
    }
}

final class TaskbarPinTests: XCTestCase {
    private func entry(_ path: String) -> [String: Any] { TaskbarReorder.entry(for: URL(fileURLWithPath: path), label: "x", isFolder: false) }

    func testAnAppIsAddedBeforeTheOneNamedOrAtTheEnd() {
        let list = [entry("/Applications/A.app"), entry("/Applications/B.app")]
        let before = TaskbarReorder.pinned(list, adding: URL(fileURLWithPath: "/Applications/C.app"), label: "C", before: URL(fileURLWithPath: "/Applications/B.app"))
        XCTAssertEqual(before.compactMap { TaskbarReorder.path(of: $0) }, ["/Applications/A.app", "/Applications/C.app", "/Applications/B.app"])
        let end = TaskbarReorder.pinned(list, adding: URL(fileURLWithPath: "/Applications/C.app"), label: "C", before: nil)
        XCTAssertEqual(end.compactMap { TaskbarReorder.path(of: $0) }.last, "/Applications/C.app")
    }

    func testAnAppAlreadyPinnedIsNotAddedTwice() {
        let list = [entry("/Applications/A.app")]
        XCTAssertEqual(TaskbarReorder.pinned(list, adding: URL(fileURLWithPath: "/Applications/A.app"), label: "A", before: nil).count, 1)
    }

    func testTheEntryIsTheOneTheDockWritesForAnApp() {
        let e = TaskbarReorder.entry(for: URL(fileURLWithPath: "/Applications/A.app"), label: "A", isFolder: false)
        XCTAssertEqual(e["tile-type"] as? String, "file-tile")
        let tile = e["tile-data"] as? [String: Any]
        XCTAssertEqual(tile?["file-label"] as? String, "A")
        XCTAssertEqual((tile?["file-data"] as? [String: Any])?["_CFURLString"] as? String, "file:///Applications/A.app/")
        XCTAssertEqual(tile?["file-type"] as? Int, 41)
        let folder = TaskbarReorder.entry(for: URL(fileURLWithPath: "/tmp/F"), label: "F", isFolder: true)
        XCTAssertEqual(folder["tile-type"] as? String, "directory-tile")
    }

    func testTheRemoveEntryIsFoundInsideTheOptionsSubmenu() {
        let node = DockMenuNode(title: "", children: [
            DockMenuNode(title: "Options", children: [DockMenuNode(title: "Keep in Dock"), DockMenuNode(title: "Remove from Dock"), DockMenuNode(title: "Open at Login")]),
            DockMenuNode(title: "Quit"),
        ])
        XCTAssertEqual(node.path(titled: "Remove from Dock"), [0, 1])
        XCTAssertNil(node.path(titled: "Nothing"))
        XCTAssertNil(DockMenuNode(title: "", children: [DockMenuNode(title: "Remove from Dock", isEnabled: false)]).path(titled: "Remove from Dock"))
    }
}
