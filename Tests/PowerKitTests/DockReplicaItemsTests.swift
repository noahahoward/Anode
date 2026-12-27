import XCTest
@testable import PowerKit

final class DockReplicaItemsTests: XCTestCase {
    private func app(_ i: Int, _ id: String) -> TaskbarItem { TaskbarItem(index: i, kind: .app, title: id, bundleID: id, isRunning: true) }
    private func sep(_ i: Int) -> TaskbarItem { TaskbarItem(index: i, kind: .separator) }
    private let trash = TaskbarItem(index: 9, kind: .trash, title: "Trash")

    func testTheDocksOwnOrderAndSeparatorsAreKept() {
        let items = [app(0, "a"), app(1, "b"), sep(2), TaskbarItem(index: 3, kind: .minimizedWindow, title: "w"), sep(4), trash]
        XCTAssertEqual(DockReplicaItems.ordered(items: items, hiddenIDs: [], frontmostID: nil, revealed: false), items)
    }

    func testAHiddenAppIsLeftOutUnlessInFrontOrRevealed() {
        let items = [app(0, "a"), app(1, "b"), trash]
        XCTAssertEqual(DockReplicaItems.ordered(items: items, hiddenIDs: ["b"], frontmostID: nil, revealed: false).map(\.title), ["a", "Trash"])
        XCTAssertEqual(DockReplicaItems.ordered(items: items, hiddenIDs: ["b"], frontmostID: "b", revealed: false).count, 3)
        XCTAssertEqual(DockReplicaItems.ordered(items: items, hiddenIDs: ["b"], frontmostID: nil, revealed: true).count, 3)
    }

    func testSeparatorsNeverLeadTrailOrDouble() {
        let items = [sep(0), app(1, "a"), sep(2), sep(3), trash, sep(4)]
        let out = DockReplicaItems.ordered(items: items, hiddenIDs: [], frontmostID: nil, revealed: false)
        XCTAssertEqual(out.map(\.kind), [.app, .separator, .trash])
    }

    func testAHiddenAppBesideASeparatorLeavesNoDoubleSeparator() {
        let items = [app(0, "a"), sep(1), app(2, "b"), sep(3), trash]
        let out = DockReplicaItems.ordered(items: items, hiddenIDs: ["b"], frontmostID: nil, revealed: false)
        XCTAssertEqual(out.map(\.kind), [.app, .separator, .trash])
    }

    func testAnItemWithNothingToDrawByIsDropped() {
        let items = [app(0, "a"), TaskbarItem(index: 1, kind: .other), trash]
        XCTAssertEqual(DockReplicaItems.ordered(items: items, hiddenIDs: [], frontmostID: nil, revealed: false).count, 2)
    }

    func testTheLabelSitsAboveTheTileWithItsArrowTwoPointsAboveTheShelf() {
        let screen = CGRect(x: 0, y: 0, width: 1800, height: 1169)
        let l = DockReplicaItems.label(textWidth: 60, tile: CGRect(x: 800, y: 15, width: 64, height: 64), shelfTop: 89, screen: screen)
        XCTAssertEqual(l.arrowTip, CGPoint(x: 832, y: 91))
        XCTAssertEqual(l.capsule, CGRect(x: 832 - 42.75, y: 98, width: 85.5, height: 26), "the text plus 25.5 (measured against the real Dock)")
    }

    func testTheLabelStaysOnScreenAtTheEndsButItsArrowKeepsPointing() {
        let screen = CGRect(x: 0, y: 0, width: 1800, height: 1169)
        let l = DockReplicaItems.label(textWidth: 200, tile: CGRect(x: 10, y: 15, width: 64, height: 64), shelfTop: 89, screen: screen)
        XCTAssertEqual(l.capsule.minX, 4)
        XCTAssertEqual(l.arrowTip.x, 42)
    }
}

final class DockDividerTests: XCTestCase {
    func testTheMenuIsTheRealDocksInTheRealDocksOrder() {
        let e = DockDividerMenu.entries(for: DockPreferences(magnification: false, orientation: .bottom, minimizeEffect: "scale", autohide: true))
        XCTAssertEqual(e.count, 6)
        XCTAssertEqual(e[0], .item(title: "Turn Hiding Off", checked: false, action: .setHiding(false)))
        XCTAssertEqual(e[1], .item(title: "Turn Magnification On", checked: false, action: .setMagnification(true)))
        guard case .submenu("Position on Screen", let pos) = e[2], case .submenu("Minimize Using", let mini) = e[3] else { return XCTFail() }
        XCTAssertEqual(pos.map { if case .item(let t, let c, _) = $0 { return "\(t)\(c)" } else { return "" } }, ["Leftfalse", "Bottomtrue", "Rightfalse"])
        XCTAssertEqual(mini.map { if case .item(let t, let c, _) = $0 { return "\(t)\(c)" } else { return "" } }, ["Genie Effectfalse", "Scale Effecttrue"])
        XCTAssertEqual(e[4], .separator)
        XCTAssertEqual(e[5], .item(title: "Dock Settings…", checked: false, action: .openSettings))
    }

    func testTheWordingFollowsThePersonsSettings() {
        let e = DockDividerMenu.entries(for: DockPreferences(magnification: true, autohide: false))
        XCTAssertEqual(e[0], .item(title: "Turn Hiding On", checked: false, action: .setHiding(true)))
        XCTAssertEqual(e[1], .item(title: "Turn Magnification Off", checked: false, action: .setMagnification(false)))
    }

    func testDraggingTheDividerMakesTheShelfFollowThePointer() {
        XCTAssertEqual(DockReplicaMetrics.tile(forThickness: 84), 64)
        XCTAssertEqual(DockReplicaMetrics.tile(forThickness: 108), 88)
        XCTAssertEqual(DockReplicaMetrics.tile(forThickness: 30), 16)
        XCTAssertEqual(DockReplicaMetrics.tile(forThickness: 400), 128)
        XCTAssertEqual(DockReplicaMetrics.sizeFraction(tile: 88), 0.642857142857, accuracy: 1e-5)
        XCTAssertGreaterThanOrEqual(DockReplicaMetrics.sizeFraction(tile: 88) * 112 + 16, 88)
        XCTAssertEqual(DockReplicaMetrics.sizeFraction(tile: 16), 0, accuracy: 1e-5)
        XCTAssertEqual(DockReplicaMetrics.sizeFraction(tile: 200), 1)
    }
}

final class DockReplicaSideTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1800, height: 1169)

    func testASideDockFitsBetweenTheMenuBarAndTheScreensBottomWith42PtLeftAtEachEnd() {
        let items = (0..<17).map { TaskbarItem(index: $0, kind: .app, title: "a\($0)", bundleID: "a\($0)") }
            + [TaskbarItem(index: 17, kind: .separator), TaskbarItem(index: 18, kind: .trash, title: "Trash")]
        let r = DockReplicaLayout.layout(items: items, hasEye: false, tile: 88, orientation: .left, screen: screen, menuBarInset: 39)
        XCTAssertEqual(r.shelf.height, 1130 - 84, accuracy: 0.01)
        XCTAssertEqual(r.shelf.maxY, 1169 - 39 - 42, accuracy: 0.01)
        XCTAssertEqual(r.shelf.minY, 42, accuracy: 0.01)
        XCTAssertEqual(r.shelf.minX, 5)
        XCTAssertEqual(r.shelf.width, DockReplicaMetrics.shelfThickness(tile: r.tile), accuracy: 0.01)
    }

    func testTheSideLabelSitsBesideTheTileWithNoArrow() {
        let shelf = CGRect(x: 5, y: 42, width: 72, height: 1046)
        let tile = CGRect(x: 15, y: 900, width: 52, height: 52)
        let left = DockReplicaItems.sideLabel(textWidth: 20, tile: tile, shelf: shelf, orientation: .left, screen: screen)
        XCTAssertEqual(left.minX, 82.5, accuracy: 0.01)
        XCTAssertEqual(left.midY, tile.midY, accuracy: 0.01)
        XCTAssertEqual(left.height, 26)
        let right = DockReplicaItems.sideLabel(textWidth: 20, tile: tile, shelf: CGRect(x: 1723, y: 42, width: 72, height: 1046),
                                               orientation: .right, screen: screen)
        XCTAssertEqual(right.maxX, 1723 - 5.5, accuracy: 0.01)
    }
}
