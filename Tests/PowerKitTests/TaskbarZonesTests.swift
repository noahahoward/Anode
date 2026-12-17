import XCTest
@testable import PowerKit

final class TaskbarZonesTests: XCTestCase {

    private func app(_ i: Int, _ id: String?) -> TaskbarItem { TaskbarItem(index: i, kind: .app, title: id ?? "?", bundleID: id) }

    func testSubroleMapping() {
        XCTAssertEqual(TaskbarItemKind.kind(forSubrole: "AXApplicationDockItem"), .app)
        XCTAssertEqual(TaskbarItemKind.kind(forSubrole: "AXSeparatorDockItem"), .separator)
        XCTAssertEqual(TaskbarItemKind.kind(forSubrole: "AXTrashDockItem"), .trash)
        XCTAssertEqual(TaskbarItemKind.kind(forSubrole: "AXMinimizedWindowDockItem"), .minimizedWindow)
        XCTAssertEqual(TaskbarItemKind.kind(forSubrole: "AXFolderDockItem"), .folder)
        XCTAssertEqual(TaskbarItemKind.kind(forSubrole: "AXSomethingNew"), .other)
        XCTAssertEqual(TaskbarItemKind.kind(forSubrole: nil), .other)
    }

    func testParseFromAttributesWithSparseValues() {
        let none = TaskbarItem.parse(index: 3, subrole: nil, title: nil, url: nil, bundleID: nil, isRunning: nil, badge: nil)
        XCTAssertEqual(none, TaskbarItem(index: 3, kind: .other))
        let empty = TaskbarItem.parse(index: 4, subrole: "AXApplicationDockItem", title: "Mail", url: nil, bundleID: "m",
                                  isRunning: true, badge: "")
        XCTAssertNil(empty.badge)
        XCTAssertTrue(empty.isRunning)
    }

    func testHiddenAppLeavesTheBarWhenNotFrontmost() {
        let z = TaskbarZoneBuilder.zones(items: [app(0, "a"), app(1, "b")], hiddenIDs: ["b"], frontmostID: "a", revealed: false)
        XCTAssertEqual(z.apps.map(\.bundleID), ["a"])
        XCTAssertEqual(z.hiddenApps.map(\.bundleID), ["b"])
    }

    func testHiddenFrontmostAppStays() {
        let z = TaskbarZoneBuilder.zones(items: [app(0, "a"), app(1, "b")], hiddenIDs: ["b"], frontmostID: "b", revealed: false)
        XCTAssertEqual(z.apps.map(\.bundleID), ["a", "b"])
        XCTAssertEqual(z.hiddenApps, [])
    }

    func testRevealedShowsHiddenAppsInPlace() {
        let z = TaskbarZoneBuilder.zones(items: [app(0, "a"), app(1, "b"), app(2, "c")], hiddenIDs: ["b"], frontmostID: nil, revealed: true)
        XCTAssertEqual(z.apps.map(\.bundleID), ["a", "b", "c"])
        XCTAssertEqual(z.hiddenApps, [])
    }

    func testMinimizedWindowsGoOppositeBeforeOtherItems() {
        let items = [app(0, "a"), TaskbarItem(index: 1, kind: .folder, title: "Downloads"), TaskbarItem(index: 2, kind: .minimizedWindow, title: "doc")]
        let z = TaskbarZoneBuilder.zones(items: items, hiddenIDs: [], frontmostID: nil, revealed: false)
        XCTAssertEqual(z.opposite.map(\.title), ["doc", "Downloads"])
    }

    func testTrashIsSeparateAndSeparatorsAreDropped() {
        let items = [app(0, "a"), TaskbarItem(index: 1, kind: .separator), TaskbarItem(index: 2, kind: .trash, title: "Trash")]
        let z = TaskbarZoneBuilder.zones(items: items, hiddenIDs: [], frontmostID: nil, revealed: false)
        XCTAssertEqual(z.trash?.title, "Trash")
        XCTAssertEqual(z.apps.count, 1)
        XCTAssertEqual(z.opposite, [])
    }

    func testAnItemWithNoBundleIDIsNeverHidden() {
        let z = TaskbarZoneBuilder.zones(items: [app(0, nil)], hiddenIDs: [""], frontmostID: nil, revealed: false)
        XCTAssertEqual(z.apps.count, 1)
    }

    func testAHandoffTileIsOnTheFarSideWithoutABadge() {
        let tile = TaskbarItem.parse(index: 3, subrole: "AXHandoffDockItem", title: "Messages", url: nil, bundleID: nil,
                                     isRunning: nil, badge: "com.apple.iphone-16-pro-max-1")
        XCTAssertEqual(tile.kind, .handoff)
        XCTAssertNil(tile.badge)
        let window = TaskbarItem(index: 4, kind: .minimizedWindow, title: "w")
        let z = TaskbarZoneBuilder.zones(items: [window, tile], hiddenIDs: [], frontmostID: nil, revealed: false)
        XCTAssertEqual(z.opposite.map(\.kind), [.handoff, .minimizedWindow])
    }

    func testAnUnnamedUnknownItemIsNotDrawn() {
        let z = TaskbarZoneBuilder.zones(items: [TaskbarItem(index: 0, kind: .other), TaskbarItem(index: 1, kind: .other, title: "Thing")],
                                         hiddenIDs: [], frontmostID: nil, revealed: false)
        XCTAssertEqual(z.opposite.map(\.title), ["Thing"])
    }

    func testEmptyListGivesEmptyZones() {
        XCTAssertEqual(TaskbarZoneBuilder.zones(items: [], hiddenIDs: ["x"], frontmostID: nil, revealed: false), TaskbarZones())
    }
}

final class TaskbarSparseParseTests: XCTestCase {
    func testParseFromAttributesWithSparseValues() {
        let item = TaskbarItem.parse(index: 3, subrole: nil, title: nil, url: nil, bundleID: nil, isRunning: nil, badge: "")
        XCTAssertEqual(item.kind, .other)
        XCTAssertEqual(item.title, "")
        XCTAssertNil(item.url)
        XCTAssertNil(item.badge)
        XCTAssertFalse(item.isRunning)
        XCTAssertEqual(item.index, 3)
    }
}
