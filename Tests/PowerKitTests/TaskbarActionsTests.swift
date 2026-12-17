import XCTest
@testable import AnodeApp
@testable import PowerKit

final class TaskbarActionsTests: XCTestCase {
    private final class FakeSearch: SearchOpener { var opened = 0; func open() { opened += 1 } }
    private final class FakeTrash: TrashRecycler { var got: [[URL]] = []; func recycle(_ urls: [URL]) -> Bool { got.append(urls); return true } }

    private func make(opened: @escaping ([URL], URL) -> Void = { _, _ in }) -> (TaskbarActions, FakeSearch, FakeTrash) {
        let s = FakeSearch(), t = FakeTrash()
        return (TaskbarActions(search: s, trash: t, openWith: opened), s, t)
    }

    func testTheSearchButtonCallsTheOpenerOnce() {
        let (actions, search, _) = make()
        actions.searchPressed()
        XCTAssertEqual(search.opened, 1)
    }

    func testDroppingTwoFilesOnTheTrashRecyclesBoth() {
        let (actions, _, trash) = make()
        let files = [URL(fileURLWithPath: "/tmp/a"), URL(fileURLWithPath: "/tmp/b")]
        XCTAssertTrue(actions.drop(files, on: TaskbarItem(index: 9, kind: .trash)))
        XCTAssertEqual(trash.got, [files])
    }

    func testDroppingAFileOnAnAppOpensItWithThatApp() {
        var got: ([URL], URL)?
        let (actions, _, trash) = make(opened: { got = ($0, $1) })
        let app = URL(fileURLWithPath: "/Applications/TextEdit.app")
        let file = URL(fileURLWithPath: "/tmp/a.txt")
        XCTAssertTrue(actions.drop([file], on: TaskbarItem(index: 1, kind: .app, title: "TextEdit", url: app)))
        XCTAssertEqual(got?.0, [file])
        XCTAssertEqual(got?.1, app)
        XCTAssertTrue(trash.got.isEmpty)
    }

    func testDroppingOnNothingOrAMinimizedWindowIsNotTaken() {
        let (actions, _, trash) = make()
        let file = URL(fileURLWithPath: "/tmp/a")
        XCTAssertFalse(actions.drop([file], on: nil))
        XCTAssertFalse(actions.drop([file], on: TaskbarItem(index: 2, kind: .minimizedWindow, title: "w")))
        XCTAssertFalse(actions.drop([], on: TaskbarItem(index: 3, kind: .trash)))
        XCTAssertTrue(trash.got.isEmpty)
    }
}
