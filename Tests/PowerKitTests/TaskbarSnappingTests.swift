import XCTest
import AppKit
@testable import AnodeApp
@testable import PowerKit

/// With the bar on the real Dock is hidden (auto-hide), so Anode's own snapping stops above the bar by subtracting the bar's
/// height itself; other window managers are kept above it by `TaskbarWindowFit`.
final class TaskbarSnappingTests: XCTestCase {
    func testAnodeSnappingStopsAboveTheBarOnTheMainScreen() {
        let screen = CGRect(x: 0, y: 0, width: 1800, height: 1169)
        let visible = CGRect(x: 0, y: 0, width: 1800, height: 1169 - 38)
        let area = WindowGeometry.usableArea(screenFrame: screen, visibleFrame: visible, userAutoHidesDock: true,
                                             primaryHeight: 1169, reserved: ScreenInsets(bottom: 48))
        XCTAssertEqual(area.maxY, 1169 - 48, "the bottom edge of the area is the top of the bar, in the window server's coordinates")
        XCTAssertEqual(area.minY, 38)
    }

    func testNothingIsReservedWhenTheBarIsOff() {
        let screen = CGRect(x: 0, y: 0, width: 1800, height: 1169)
        let visible = CGRect(x: 0, y: 0, width: 1800, height: 1169 - 38)
        let area = WindowGeometry.usableArea(screenFrame: screen, visibleFrame: visible, userAutoHidesDock: true, primaryHeight: 1169)
        XCTAssertEqual(area.maxY, 1169)
    }

    func testAPinnedDockIsNotAnAutoHidingDock() {
        XCTAssertFalse(DockIntent.userAutoHidesDock(isEnabled: false, heldByAnode: false))
    }

    func testHoldDoesNothingWhenAutoHideIsOff() throws {
        let (suite, suiteName) = try TestDefaults.make(owner: "TaskbarSnapping", test: name)
        defer { TestDefaults.destroy(suite, suiteName) }
        var calls: [Bool] = []
        let hold = DockHold(defaults: suite, isEnabled: { false }, setEnabled: { calls.append($0); return true }, isDockClear: { true })
        hold.hold()
        XCTAssertTrue(calls.isEmpty)
        XCTAssertFalse(hold.isHolding)
        XCTAssertNil(suite.object(forKey: DockHold.recordKey))
    }
}
