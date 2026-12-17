import XCTest
@testable import PowerKit

final class DockMagnificationTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1800, height: 1169)
    private func items(_ n: Int) -> [TaskbarItem] { (0..<n).map { TaskbarItem(index: $0, kind: .app, title: "a\($0)", bundleID: "a\($0)") } }

    func testTheScaleIsThePeakAtThePointerAndOneFarAway() {
        XCTAssertEqual(DockMagnification.scale(distance: 0, tile: 64, large: 128), 2, accuracy: 1e-9)
        XCTAssertEqual(DockMagnification.scale(distance: 400, tile: 64, large: 128), 1, accuracy: 1e-9)
        XCTAssertEqual(DockMagnification.scale(distance: -400, tile: 64, large: 128), 1, accuracy: 1e-9)
    }

    func testTheScaleFollowsTheMeasuredCurve() {
        // tile 64, pitch 68: measured shares 0.90 at 120 pt, 0.50 at 240 pt, 0.07 at 325 pt
        XCTAssertEqual(DockMagnification.scale(distance: 120, tile: 64, large: 128) - 1, 0.90, accuracy: 0.02)
        XCTAssertEqual(DockMagnification.scale(distance: 240, tile: 64, large: 128) - 1, 0.50, accuracy: 0.02)
        XCTAssertEqual(DockMagnification.scale(distance: 325, tile: 64, large: 128) - 1, 0.07, accuracy: 0.02)
    }

    func testTheScaleNeverRisesWithDistanceOrDropsBelowOne() {
        var last: CGFloat = .infinity
        for d in stride(from: CGFloat(0), through: 500, by: 5) {
            let s = DockMagnification.scale(distance: d, tile: 64, large: 128)
            XCTAssertLessThanOrEqual(s, last + 1e-9)
            XCTAssertGreaterThanOrEqual(s, 1)
            last = s
        }
    }

    func testALargeSizeBelowTheTileMagnifiesNothing() {
        XCTAssertEqual(DockMagnification.scale(distance: 0, tile: 64, large: 48), 1, accuracy: 1e-9)
    }

    private func base(_ n: Int, orientation: DockOrientation = .bottom) -> DockReplicaLayoutResult {
        DockReplicaLayout.layout(items: items(n), hasEye: true, tile: 64, orientation: orientation, screen: screen, menuBarInset: 39)
    }

    func testTheRowSpreadsByTheSummedGrowthAndStaysOnScreen() {
        let b = base(10)
        let p = b.slots[4].rect.midX
        let m = DockMagnification.apply(to: b, orientation: .bottom, pointerAlong: p, large: 128, screen: screen)
        let extra = zip(b.slots, m.layout.slots).reduce(CGFloat(0)) { $0 + ($1.1.rect.width - $1.0.rect.width) }
        XCTAssertGreaterThan(extra, 0)
        XCTAssertEqual(m.layout.shelf.width, b.shelf.width + extra, accuracy: 1e-6)
        XCTAssertGreaterThanOrEqual(m.layout.shelf.minX, 0)
        XCTAssertLessThanOrEqual(m.layout.shelf.maxX, 1800)
        XCTAssertEqual(m.layout.shelf.height, b.shelf.height, "the shelf itself keeps its height")
        XCTAssertEqual(m.layout.shelf.minY, b.shelf.minY)
    }

    func testTheTileUnderThePointerIsLargestAndRisesAboveTheShelf() {
        let b = base(10)
        let m = DockMagnification.apply(to: b, orientation: .bottom, pointerAlong: b.slots[4].rect.midX, large: 128, screen: screen)
        XCTAssertEqual(m.layout.slots[4].iconRect.width, 128, accuracy: 1)
        XCTAssertGreaterThan(m.layout.slots[4].iconRect.width, m.layout.slots[3].iconRect.width)
        XCTAssertGreaterThan(m.layout.slots[3].iconRect.width, m.layout.slots[0].iconRect.width)
        XCTAssertGreaterThan(m.layout.slots[4].iconRect.maxY, m.layout.shelf.maxY, "icons rise above the shelf")
        XCTAssertGreaterThan(m.bounds.maxY, m.layout.shelf.maxY)
        XCTAssertEqual(m.layout.slots[4].iconRect.minY, b.slots[4].iconRect.minY, "their bottoms stay where they were")
    }

    func testAmountZeroIsTheUnmagnifiedLayout() {
        let b = base(10)
        let m = DockMagnification.apply(to: b, orientation: .bottom, pointerAlong: b.slots[2].rect.midX, large: 128, amount: 0, screen: screen)
        XCTAssertEqual(m.layout.shelf, b.shelf)
        XCTAssertEqual(m.layout.slots.map(\.iconRect), b.slots.map(\.iconRect))
    }

    func testSeparatorsAndTheEyeDoNotGrow() {
        let list = items(3) + [TaskbarItem(index: 3, kind: .separator), TaskbarItem(index: 4, kind: .trash, title: "Trash")]
        let b = DockReplicaLayout.layout(items: list, hasEye: true, tile: 64, orientation: .bottom, screen: screen)
        let m = DockMagnification.apply(to: b, orientation: .bottom, pointerAlong: b.slots[2].rect.midX, large: 128, screen: screen)
        XCTAssertEqual(m.layout.slots[3].rect.width, b.slots[3].rect.width, accuracy: 1e-9)
        XCTAssertEqual(m.layout.slots[5].rect.width, b.slots[5].rect.width, accuracy: 1e-9)
    }

    func testACrowdedDockNeverRunsOffTheScreen() {
        let b = base(30)
        let m = DockMagnification.apply(to: b, orientation: .bottom, pointerAlong: b.shelf.minX + 5, large: 128, screen: screen)
        XCTAssertGreaterThanOrEqual(m.layout.shelf.minX, 0)
        XCTAssertLessThanOrEqual(m.layout.shelf.maxX, 1800)
    }

    func testASideDockMagnifiesAlongItsEdgeAndRisesAwayFromIt() {
        let b = base(8, orientation: .left)
        let m = DockMagnification.apply(to: b, orientation: .left, pointerAlong: b.slots[3].rect.midY, large: 128, screen: screen, menuBarInset: 39)
        XCTAssertGreaterThan(m.layout.slots[3].iconRect.maxX, m.layout.shelf.maxX, "icons rise to the right of a left Dock")
        XCTAssertEqual(m.layout.slots[3].iconRect.minX, b.slots[3].iconRect.minX, accuracy: 1e-6)
        XCTAssertLessThanOrEqual(m.layout.shelf.maxY, 1169 - 39)
        let r = DockMagnification.apply(to: base(8, orientation: .right), orientation: .right, pointerAlong: b.slots[3].rect.midY, large: 128, screen: screen, menuBarInset: 39)
        XCTAssertLessThan(r.layout.slots[3].iconRect.minX, r.layout.shelf.minX, "icons rise to the left of a right Dock")
    }
}
