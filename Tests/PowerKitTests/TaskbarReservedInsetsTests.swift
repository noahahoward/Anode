import XCTest
@testable import PowerKit

final class TaskbarReservedInsetsTests: XCTestCase {
    func testTheBarReservesItsHeightAtTheBottom() {
        XCTAssertEqual(TaskbarReservedInsets.bar(height: 48), ScreenInsets(bottom: 48))
    }

    func testADockThatAutoHidesReservesNothing() {
        let p = DockPreferences(tileSize: 64, autohide: true)
        XCTAssertTrue(TaskbarReservedInsets.dock(prefs: p, shelfThickness: 84).isZero)
    }

    func testADockThatStaysReservesItsShelfTheGapAndOnePointOnItsEdge() {
        // The measured real Dock at tile 16: shelf 30 + gap 5 + 1 = the 36 pt the visible area was cut by.
        XCTAssertEqual(TaskbarReservedInsets.dock(prefs: DockPreferences(tileSize: 16), shelfThickness: 30).bottom, 36)
        XCTAssertEqual(TaskbarReservedInsets.dock(prefs: DockPreferences(orientation: .left), shelfThickness: 84), ScreenInsets(left: 90))
        XCTAssertEqual(TaskbarReservedInsets.dock(prefs: DockPreferences(orientation: .right), shelfThickness: 84), ScreenInsets(right: 90))
    }
}
