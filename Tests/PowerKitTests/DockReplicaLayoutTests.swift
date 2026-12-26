import XCTest
@testable import PowerKit

final class DockReplicaLayoutTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1800, height: 1169)

    /// The owner's Dock: 16 apps, a separator, the Trash.
    private func items(apps: Int = 16) -> [TaskbarItem] {
        (0..<apps).map { TaskbarItem(index: $0, kind: .app, title: "A\($0)") }
            + [TaskbarItem(index: apps, kind: .separator), TaskbarItem(index: apps + 1, kind: .trash, title: "Trash")]
    }

    func testMeasuredShelvesAtTheTileSizesOfTheRealDock() {
        // docs/dock-replica-metrics.md: shelf width 1202.5 at 64, 1622.5 at 88; heights 84 and 108; 5 pt from the edge.
        let r64 = DockReplicaLayout.layout(items: items(), hasEye: false, tile: 64, orientation: .bottom, screen: screen)
        XCTAssertEqual(r64.shelf.width, 1202.5, accuracy: 1)
        XCTAssertEqual(r64.shelf.height, 84, accuracy: 0.01)
        XCTAssertEqual(r64.shelf.minY, 5, accuracy: 0.01)
        XCTAssertEqual(r64.shelf.midX, 900, accuracy: 0.01)
        let r88 = DockReplicaLayout.layout(items: items(), hasEye: false, tile: 88, orientation: .bottom, screen: screen)
        XCTAssertEqual(r88.shelf.width, 1622.5, accuracy: 1)
        XCTAssertEqual(r88.shelf.height, 108, accuracy: 0.01)
        XCTAssertEqual(r88.tile, 88)
    }

    func testSlotsRunLeftToRightWithTheIconCentredInEachAndTheSeparatorNarrow() {
        let r = DockReplicaLayout.layout(items: items(), hasEye: false, tile: 64, orientation: .bottom, screen: screen)
        XCTAssertEqual(r.slots[0].rect.width, 68, accuracy: 0.01)
        XCTAssertEqual(r.slots[1].rect.minX, r.slots[0].rect.maxX, accuracy: 0.01)
        XCTAssertEqual(r.slots[0].iconRect.size, CGSize(width: 64, height: 64))
        XCTAssertEqual(r.slots[0].iconRect.midX, r.slots[0].rect.midX, accuracy: 0.01)
        XCTAssertEqual(r.slots[0].iconRect.midY, r.shelf.midY, accuracy: 0.01)
        XCTAssertEqual(r.slots[16].rect.width, 30.72, accuracy: 0.1)
        XCTAssertEqual(r.slots.last!.rect.maxX, r.shelf.maxX - 8, accuracy: 0.01)
    }

    /// The eye is Anode's own: a row that fits the real Dock's limit keeps its tile size even though the eye makes the shelf longer.
    func testTheEyeNeverMakesTheTilesShrink() {
        let without = DockReplicaLayout.layout(items: items(), hasEye: false, tile: 64, orientation: .bottom, screen: screen)
        let narrow = CGRect(x: 0, y: 0, width: without.shelf.width + 4 + 2 * (without.shelf.height - DockReplicaMetrics.sideMarginLess), height: 900)
        let fits = DockReplicaLayout.layout(items: items(), hasEye: false, tile: 64, orientation: .bottom, screen: narrow)
        let withEye = DockReplicaLayout.layout(items: items(), hasEye: true, tile: 64, orientation: .bottom, screen: narrow)
        XCTAssertEqual(fits.tile, 64, accuracy: 0.01)
        XCTAssertEqual(withEye.tile, fits.tile, accuracy: 0.01)
        XCTAssertGreaterThan(withEye.shelf.width, fits.shelf.width)
    }

    func testARowTooLongForTheScreenShrinksTheTileToTheRealDocksLimit() {
        // The real Dock at tile 128 with 16 apps: a shelf of 1642.5 pt and each tile slot 93.16 pt.
        let r = DockReplicaLayout.layout(items: items(), hasEye: false, tile: 128, orientation: .bottom, screen: screen)
        XCTAssertEqual(r.shelf.width, 1642.5, accuracy: 0.5)
        XCTAssertEqual(r.slots[0].rect.width, 93.16, accuracy: 0.3)
        XCTAssertLessThan(r.tile, 128)
        XCTAssertGreaterThanOrEqual(r.shelf.minX, 0)
        XCTAssertLessThanOrEqual(r.shelf.maxX, screen.maxX)
    }

    /// Measured on the real Dock (tile 128 asked for, 18 apps, a separator, the Trash, 1800 pt wide): tiles of 80.5 in slots of
    /// 84.5, a shelf of 1660 pt, its first slot starting 78 pt from the screen's edge.
    func testTheRealDocksLimitAt18AppsPutsTheFirstSlotAt78() {
        let r = DockReplicaLayout.layout(items: items(apps: 18), hasEye: false, tile: 128, orientation: .bottom, screen: screen)
        XCTAssertEqual(r.tile, 80.5, accuracy: 0.2)
        XCTAssertEqual(r.shelf.width, 1660, accuracy: 1)
        XCTAssertEqual(r.slots[0].rect.width, 84.5, accuracy: 0.2)
        XCTAssertEqual(r.slots[0].rect.minX, 78, accuracy: 0.5)
        XCTAssertEqual(r.slots[18].rect.width, 38.6, accuracy: 0.3, "the separator")
        XCTAssertEqual(r.slots[19].rect.minX, 1637, accuracy: 1, "the Trash")
    }

    func testTheEyeIsTheLastSlotAndKeepsItsPlaceInsideTheShelf() {
        let r = DockReplicaLayout.layout(items: items(), hasEye: true, tile: 64, orientation: .bottom, screen: screen)
        XCTAssertEqual(r.slots.last?.target, .eye)
        XCTAssertEqual(r.slots.last!.rect.width, 68 * DockReplicaLayout.eyeShare, accuracy: 0.01)
        XCTAssertLessThanOrEqual(r.slots.last!.rect.maxX, r.shelf.maxX)
    }

    func testLeftAndRightDocksRunTopToBottomBelowTheMenuBar() {
        let left = DockReplicaLayout.layout(items: items(apps: 6), hasEye: false, tile: 64, orientation: .left, screen: screen, menuBarInset: 39)
        XCTAssertEqual(left.shelf.minX, 5, accuracy: 0.01)
        XCTAssertEqual(left.shelf.width, 84, accuracy: 0.01)
        XCTAssertEqual(left.slots[0].rect.maxY, left.shelf.maxY - 8, accuracy: 0.01)
        XCTAssertGreaterThan(left.slots[0].rect.minY, left.slots[1].rect.minY)
        XCTAssertLessThanOrEqual(left.shelf.maxY, screen.maxY - 39)
        let right = DockReplicaLayout.layout(items: items(apps: 6), hasEye: false, tile: 64, orientation: .right, screen: screen, menuBarInset: 39)
        XCTAssertEqual(right.shelf.maxX, screen.maxX - 5, accuracy: 0.01)
    }

    func testASideDockWithTooManyItemsShrinksToFitBelowTheMenuBar() {
        let r = DockReplicaLayout.layout(items: items(apps: 40), hasEye: false, tile: 64, orientation: .left, screen: screen, menuBarInset: 39)
        XCTAssertLessThan(r.tile, 64)
        // A side Dock's limit is the usable edge less `sideEndMargin` at each end (measured on a real left Dock: 1046 pt on a
        // 1130 pt edge). `maxLengthShare` is the bottom Dock's limit, along the width.
        XCTAssertLessThanOrEqual(r.shelf.height, screen.height - 39 - 2 * DockReplicaMetrics.sideEndMargin + 0.5)
    }

    func testMetricsMatchTheMeasuredTable() {
        for (tile, item, thickness) in [(16, 18, 30), (24, 26, 38), (32, 34, 46), (48, 52, 68), (64, 68, 84), (80, 84, 100)] {
            XCTAssertEqual(DockReplicaMetrics.itemLength(tile: CGFloat(tile)), CGFloat(item), accuracy: 0.01, "tile \(tile)")
            XCTAssertEqual(DockReplicaMetrics.shelfThickness(tile: CGFloat(tile)), CGFloat(thickness), accuracy: 0.01, "tile \(tile)")
        }
        XCTAssertEqual(DockReplicaMetrics.cornerReach(thickness: 84), 26.04, accuracy: 0.1)
        XCTAssertEqual(DockReplicaMetrics.cornerReach(thickness: 108), 28)
    }

    func testThePanelReachesTheScreensEdgeTheDockLivesOn() {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let shelf = CGRect(x: 100, y: 5, width: 200, height: 60)
        XCTAssertEqual(DockReplicaLayout.panelBounds(shelf, orientation: .bottom, screen: screen), CGRect(x: 100, y: 0, width: 200, height: 65))
        let left = CGRect(x: 5, y: 100, width: 60, height: 200)
        XCTAssertEqual(DockReplicaLayout.panelBounds(left, orientation: .left, screen: screen), CGRect(x: 0, y: 100, width: 65, height: 200))
        let right = CGRect(x: 935, y: 100, width: 60, height: 200)
        XCTAssertEqual(DockReplicaLayout.panelBounds(right, orientation: .right, screen: screen), CGRect(x: 935, y: 100, width: 65, height: 200))
    }

    func testAPointInTheEdgeStripPointsAtTheTileAboveIt() {
        let slot = DockReplicaSlot(target: .eye, rect: CGRect(x: 10, y: 5, width: 50, height: 60), iconRect: CGRect(x: 15, y: 10, width: 40, height: 40))
        let strip = CGRect(x: 0, y: 0, width: 200, height: 5)
        XCTAssertEqual(DockReplicaLayout.pointOnShelf(CGPoint(x: 30, y: 1), slots: [slot], strip: strip, orientation: .bottom), CGPoint(x: 30, y: 35))
        // Anywhere else the point is left alone.
        XCTAssertEqual(DockReplicaLayout.pointOnShelf(CGPoint(x: 30, y: 20), slots: [slot], strip: strip, orientation: .bottom), CGPoint(x: 30, y: 20))
    }
}

final class DockDividerDragTests: XCTestCase {
    func testAClickThatDoesNotMoveChangesNothing() {
        var drag = DockDividerDrag(distance: 40, tile: 88)
        XCTAssertNil(drag.tile(atDistance: 40))
        XCTAssertNil(drag.tile(atDistance: 42))
    }

    func testTheShelfFollowsTheMovementNotThePointersHeight() {
        // The press is mid-shelf of an 88 tile; the first move must not jump the size to the pointer's distance.
        var drag = DockDividerDrag(distance: 60, tile: 88)
        let t = drag.tile(atDistance: 64)
        XCTAssertNotNil(t)
        XCTAssertEqual(Double(t!), 92, accuracy: 3)
    }

    func testDraggingTowardTheEdgeShrinksAndOnceMovedStaysLive() {
        var drag = DockDividerDrag(distance: 100, tile: 88)
        XCTAssertNotNil(drag.tile(atDistance: 90))
        XCTAssertEqual(Double(drag.tile(atDistance: 100)!), 88, accuracy: 1)   // back where it began, past the slop once
        XCTAssertLessThan(drag.tile(atDistance: 60)!, 88)
    }
}
