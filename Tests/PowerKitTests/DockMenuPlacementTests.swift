import XCTest
@testable import PowerKit

final class DockMenuPlacementTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
    private let topLimit: CGFloat = 982 - 38

    func testABottomDocksMenuSitsWhollyAboveTheShelf() {
        let shelf = CGRect(x: 400, y: 0, width: 700, height: 100)
        let size = CGSize(width: 220, height: 300)
        let p = DockMenuPlacement.topLeft(size: size, pointer: CGPoint(x: 600, y: 50), shelf: shelf, edge: .bottom,
                                          screen: screen, topLimit: topLimit)
        XCTAssertEqual(p.x, 600)
        XCTAssertEqual(p.y - size.height, shelf.maxY, "the menu's bottom is on the shelf's top, so nothing is cut short")
    }

    func testAMenuNearTheRightEdgeIsPulledBackOnScreen() {
        let shelf = CGRect(x: 400, y: 0, width: 700, height: 100)
        let p = DockMenuPlacement.topLeft(size: CGSize(width: 220, height: 300), pointer: CGPoint(x: 1500, y: 50), shelf: shelf,
                                          edge: .bottom, screen: screen, topLimit: topLimit)
        XCTAssertEqual(p.x, 1512 - 220)
    }

    func testATallMenuStopsAtTheMenuBar() {
        let shelf = CGRect(x: 400, y: 0, width: 700, height: 100)
        let p = DockMenuPlacement.topLeft(size: CGSize(width: 220, height: 2000), pointer: CGPoint(x: 600, y: 50), shelf: shelf,
                                          edge: .bottom, screen: screen, topLimit: topLimit)
        XCTAssertEqual(p.y, topLimit)
    }

    func testALeftDocksMenuOpensBesideItLevelWithThePointer() {
        let shelf = CGRect(x: 0, y: 100, width: 80, height: 600)
        let p = DockMenuPlacement.topLeft(size: CGSize(width: 220, height: 300), pointer: CGPoint(x: 30, y: 500), shelf: shelf,
                                          edge: .left, screen: screen, topLimit: topLimit)
        XCTAssertEqual(p, CGPoint(x: 80, y: 500))
    }

    func testASideMenuNearTheBottomSlidesUpToFit() {
        let shelf = CGRect(x: 0, y: 100, width: 80, height: 600)
        let p = DockMenuPlacement.topLeft(size: CGSize(width: 220, height: 300), pointer: CGPoint(x: 30, y: 120), shelf: shelf,
                                          edge: .left, screen: screen, topLimit: topLimit)
        XCTAssertEqual(p.y, 300, "the bottom of the menu is on the screen's bottom edge")
    }

    func testARightDocksMenuOpensToItsLeft() {
        let shelf = CGRect(x: 1432, y: 100, width: 80, height: 600)
        let p = DockMenuPlacement.topLeft(size: CGSize(width: 220, height: 300), pointer: CGPoint(x: 1470, y: 500), shelf: shelf,
                                          edge: .right, screen: screen, topLimit: topLimit)
        XCTAssertEqual(p, CGPoint(x: 1212, y: 500))
    }
}
