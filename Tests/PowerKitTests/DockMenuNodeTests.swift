import XCTest
@testable import PowerKit

final class DockMenuNodeTests: XCTestCase {

    private let tree = DockMenuNode(title: "", children: [
        DockMenuNode(title: "Options", children: [DockMenuNode(title: "Keep in Dock"), DockMenuNode(title: "Show in Finder")]),
        DockMenuNode(title: "", isEnabled: false),
        DockMenuNode(title: "Quit"),
    ])

    func testPathFindsANestedEntry() {
        XCTAssertEqual(tree.node(at: [0, 1])?.title, "Show in Finder")
        XCTAssertEqual(tree.node(at: [2])?.title, "Quit")
        XCTAssertEqual(tree.node(at: [])?.children.count, 3)
    }

    func testBadPathIsNil() {
        XCTAssertNil(tree.node(at: [5]))
        XCTAssertNil(tree.node(at: [0, 7]))
        XCTAssertNil(tree.node(at: [2, 0]))
        XCTAssertNil(tree.node(at: [-1]))
    }

    func testSeparatorIsAnEmptyDisabledTitle() {
        XCTAssertTrue(tree.children[1].isSeparator)
        XCTAssertFalse(tree.children[0].isSeparator)
        XCTAssertFalse(DockMenuNode(title: "", isEnabled: true).isSeparator)
    }

    func testASubmenuHasChildren() {
        XCTAssertEqual(tree.children[0].children.map(\.title), ["Keep in Dock", "Show in Finder"])
    }

    func testRemovalIsRemoveFromDockOrTheTickedKeepInDockAndNeverAnUntickedOne() {
        let remove = DockMenuNode(title: "app", children: [DockMenuNode(title: "Options", children: [
            DockMenuNode(title: "Remove from Dock")])])
        XCTAssertEqual(remove.removalPath(), [0, 0])
        let running = DockMenuNode(title: "app", children: [DockMenuNode(title: "Options", children: [
            DockMenuNode(title: "Keep in Dock", isChecked: true)])])
        XCTAssertEqual(running.removalPath(), [0, 0])
        let unpinned = DockMenuNode(title: "app", children: [DockMenuNode(title: "Options", children: [
            DockMenuNode(title: "Keep in Dock", isChecked: false)])])
        XCTAssertNil(unpinned.removalPath(), "choosing an unticked Keep in Dock would pin the app")
    }
}
