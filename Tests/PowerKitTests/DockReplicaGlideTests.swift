import XCTest
@testable import PowerKit

final class DockReplicaGlideTests: XCTestCase {
    private func app(_ name: String) -> TaskbarItem {
        TaskbarItem(index: 0, kind: .app, title: name, url: URL(fileURLWithPath: "/Applications/\(name).app"), bundleID: "x.\(name)")
    }
    private let separator = TaskbarItem(index: 0, kind: .separator)

    private func layout(_ items: [TaskbarItem], tile: CGFloat = 64) -> DockReplicaLayoutResult {
        DockReplicaLayout.layout(items: items, hasEye: false, tile: tile, orientation: .bottom,
                                 screen: CGRect(x: 0, y: 0, width: 1800, height: 1169))
    }

    func testTheEndsOfTheGlideAreTheTwoLayouts() {
        let old = layout([app("A"), app("B")]), new = layout([app("A"), app("B"), app("C")])
        let start = DockReplicaGlide.between(from: old, to: new, progress: 0)
        let end = DockReplicaGlide.between(from: old, to: new, progress: 1)
        XCTAssertEqual(start.slots[0].rect, old.slots[0].rect, "a tile that was there starts where it was")
        XCTAssertEqual(start.shelf, old.shelf)
        XCTAssertEqual(end.slots.map(\.rect), new.slots.map(\.rect))
        XCTAssertEqual(end.slots.map(\.iconRect), new.slots.map(\.iconRect))
        XCTAssertEqual(end.shelf, new.shelf)
    }

    func testATileThatMovesIsHalfWayAtHalfTheTime() {
        let old = layout([app("A"), app("B")]), new = layout([app("A"), app("B"), app("C")])
        let mid = DockReplicaGlide.between(from: old, to: new, progress: 0.5)
        XCTAssertEqual(mid.slots[0].rect.minX, (old.slots[0].rect.minX + new.slots[0].rect.minX) / 2, accuracy: 1e-6)
    }

    func testANewTilesIconGrowsInInItsFinalPlace() {
        let old = layout([app("A")]), new = layout([app("A"), app("B")])
        let start = DockReplicaGlide.between(from: old, to: new, progress: 0).slots[1]
        XCTAssertEqual(start.rect, new.slots[1].rect, "it is where it will stay")
        XCTAssertEqual(start.iconRect.width, new.slots[1].iconRect.width * 0.3, accuracy: 1e-6)
        XCTAssertEqual(start.iconRect.midX, new.slots[1].iconRect.midX, accuracy: 1e-6)
    }

    func testOnlyAChangeOfTilesGlides() {
        let a = layout([app("A"), app("B")])
        XCTAssertFalse(DockReplicaGlide.changesTiles(from: a, to: layout([app("A"), app("B")], tile: 48)), "a size change just resizes")
        XCTAssertTrue(DockReplicaGlide.changesTiles(from: a, to: layout([app("A")])))
        XCTAssertTrue(DockReplicaGlide.changesTiles(from: a, to: layout([app("B"), app("A")])))
    }

    func testSeparatorsAreToldApartByTheirOrder() {
        let keys = DockReplicaGlide.keys(layout([app("A"), separator, app("B"), separator]))
        XCTAssertEqual(Set(keys).count, keys.count)
    }

    func testTheEasingStartsAndEndsSlowlyAndIsHalfAtHalf() {
        XCTAssertEqual(DockReplicaGlide.eased(0), 0)
        XCTAssertEqual(DockReplicaGlide.eased(1), 1)
        XCTAssertEqual(DockReplicaGlide.eased(0.5), 0.5, accuracy: 1e-9)
        XCTAssertLessThan(DockReplicaGlide.eased(0.1), 0.05)
    }
}
