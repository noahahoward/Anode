import XCTest
@testable import PowerKit

final class TaskbarWindowFitTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1800, height: 1169)   // barTop = 1121 for a 48 pt bar

    func testAWindowUnderTheBarIsShortenedToEndAtItsTop() {
        let w = CGRect(x: 100, y: 38, width: 800, height: 1131)
        XCTAssertEqual(TaskbarWindowFit.fitted(w, screen: screen, barHeight: 48), CGRect(x: 100, y: 38, width: 800, height: 1083))
    }

    func testAMaximisedWindowKeepsItsPlaceAndWidth() {
        let w = CGRect(x: 0, y: 38, width: 1800, height: 1131)
        let f = TaskbarWindowFit.fitted(w, screen: screen, barHeight: 48)
        XCTAssertEqual(f?.minX, 0); XCTAssertEqual(f?.width, 1800); XCTAssertEqual(f?.maxY, 1121)
    }

    func testAWindowAlreadyAboveTheBarIsLeftAlone() {
        XCTAssertNil(TaskbarWindowFit.fitted(CGRect(x: 0, y: 38, width: 800, height: 1083), screen: screen, barHeight: 48))
        XCTAssertNil(TaskbarWindowFit.fitted(CGRect(x: 0, y: 38, width: 800, height: 500), screen: screen, barHeight: 48))
    }

    func testAWindowMostlyUnderTheBarWasPutThereOnPurposeAndIsLeftAlone() {
        XCTAssertNil(TaskbarWindowFit.fitted(CGRect(x: 0, y: 1000, width: 800, height: 400), screen: screen, barHeight: 48))
        XCTAssertNil(TaskbarWindowFit.fitted(CGRect(x: 0, y: 1130, width: 800, height: 300), screen: screen, barHeight: 48))
    }

    func testAWindowOnAnotherDisplayIsLeftAlone() {
        XCTAssertNil(TaskbarWindowFit.fitted(CGRect(x: 1900, y: 38, width: 800, height: 1131), screen: screen, barHeight: 48))
        XCTAssertNil(TaskbarWindowFit.fitted(CGRect(x: -1000, y: 38, width: 800, height: 1131), screen: screen, barHeight: 48))
        XCTAssertNil(TaskbarWindowFit.fitted(CGRect(x: 100, y: 1300, width: 800, height: 600), screen: screen, barHeight: 48))
    }

    func testAWindowTouchingTheBarsTopExactlyNeedsNothing() {
        XCTAssertNil(TaskbarWindowFit.fitted(CGRect(x: 0, y: 100, width: 800, height: 1021), screen: screen, barHeight: 48))
    }

    func testABiggerBarShortensMore() {
        let w = CGRect(x: 0, y: 38, width: 800, height: 1131)
        XCTAssertEqual(TaskbarWindowFit.fitted(w, screen: screen, barHeight: 84)?.maxY, 1085)
    }

    func testALeftStripMovesTheWindowsLeftEdgeAndKeepsItsRight() {
        let f = TaskbarWindowFit.fitted(CGRect(x: 0, y: 38, width: 900, height: 600), screen: screen, reserved: ScreenInsets(left: 80))
        XCTAssertEqual(f, CGRect(x: 80, y: 38, width: 820, height: 600))
    }

    func testARightStripNarrowsTheWindowFromItsRightEdge() {
        let f = TaskbarWindowFit.fitted(CGRect(x: 1000, y: 38, width: 800, height: 600), screen: screen, reserved: ScreenInsets(right: 80))
        XCTAssertEqual(f, CGRect(x: 1000, y: 38, width: 720, height: 600))
    }

    func testNothingReservedMovesNothing() {
        XCTAssertNil(TaskbarWindowFit.fitted(CGRect(x: 0, y: 38, width: 1800, height: 1131), screen: screen, reserved: .zero))
    }

    func testAWindowMostlyInsideASideStripIsLeftAlone() {
        XCTAssertNil(TaskbarWindowFit.fitted(CGRect(x: 0, y: 38, width: 100, height: 600), screen: screen, reserved: ScreenInsets(left: 80)))
    }

    func testBottomAndSideStripsApplyTogether() {
        let f = TaskbarWindowFit.fitted(CGRect(x: 0, y: 38, width: 1800, height: 1131), screen: screen, reserved: ScreenInsets(left: 80, bottom: 48))
        XCTAssertEqual(f, CGRect(x: 80, y: 38, width: 1720, height: 1083))
    }
}
