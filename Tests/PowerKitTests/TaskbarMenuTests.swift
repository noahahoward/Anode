import XCTest
import AppKit
@testable import AnodeApp
@testable import PowerKit

final class TaskbarMenuTests: XCTestCase {
    private func tree() -> DockMenuNode {
        DockMenuNode(title: "Safari", children: [
            DockMenuNode(title: "Options", children: [
                DockMenuNode(title: "Keep in Dock"),
                DockMenuNode(title: "Open at Login", isEnabled: false),
            ]),
            DockMenuNode(title: "", isEnabled: false),
            DockMenuNode(title: "Quit"),
        ])
    }

    private func menu(extra: [TaskbarMenuExtra] = [], pick: @escaping ([Int]) -> Void = { _ in },
                      extraPick: @escaping (TaskbarMenuExtra) -> Void = { _ in }) -> NSMenu {
        TaskbarMenuBuilder.menu(from: tree(), extra: extra, pick: pick, extraPick: extraPick)
    }

    func testTitlesAndEnabledStateMirrorTheTreeIncludingSubmenusAndSeparators() {
        let m = menu()
        XCTAssertEqual(m.items.map(\.title), ["Options", "", "Quit"])
        XCTAssertTrue(m.items[1].isSeparatorItem)
        let sub = m.items[0].submenu
        XCTAssertEqual(sub?.items.map(\.title), ["Keep in Dock", "Open at Login"])
        XCTAssertEqual(sub?.items.map(\.isEnabled), [true, false])
    }

    func testPickReceivesThePathOfTheChosenEntry() {
        var got: [[Int]] = []
        let m = menu(pick: { got.append($0) })
        let deep = m.items[0].submenu!.items[0]
        _ = deep.target?.perform(deep.action!)
        let quit = m.items[2]
        _ = quit.target?.perform(quit.action!)
        XCTAssertEqual(got, [[0, 0], [2]])
    }

    func testExtrasComeAfterASeparator() {
        let m = menu(extra: [.hideFromBar(bundleID: "a.b")])
        XCTAssertEqual(m.items.last?.title, "Hide from the bar")
        XCTAssertTrue(m.items[m.items.count - 2].isSeparatorItem)
    }

    func testExtraPickReportsTheExtra() {
        var got: TaskbarMenuExtra?
        let m = menu(extra: [.showInBar(bundleID: "a.b")], extraPick: { got = $0 })
        let item = m.items.last!
        _ = item.target?.perform(item.action!)
        XCTAssertEqual(got, .showInBar(bundleID: "a.b"))
    }

    func testHideOnlyForAppsAndShowOnlyForAHiddenApp() {
        let app = TaskbarItem(index: 0, kind: .app, title: "A", bundleID: "a.b")
        XCTAssertEqual(TaskbarMenuBuilder.extras(for: app, hiddenIDs: []), [.hideFromBar(bundleID: "a.b")])
        XCTAssertEqual(TaskbarMenuBuilder.extras(for: app, hiddenIDs: ["a.b"]), [.showInBar(bundleID: "a.b")])
        XCTAssertTrue(TaskbarMenuBuilder.extras(for: TaskbarItem(index: 1, kind: .trash), hiddenIDs: []).isEmpty)
        XCTAssertTrue(TaskbarMenuBuilder.extras(for: TaskbarItem(index: 2, kind: .minimizedWindow, title: "w"), hiddenIDs: []).isEmpty)
        XCTAssertTrue(TaskbarMenuBuilder.extras(for: TaskbarItem(index: 3, kind: .app, title: "no id"), hiddenIDs: []).isEmpty)
    }

    func testASecondRightClickWhileAMenuIsOpenIsIgnored() {
        let session = TaskbarMenuSession()
        XCTAssertTrue(session.begin())
        XCTAssertFalse(session.begin())
        session.end()
        XCTAssertTrue(session.begin())
    }
}
