import XCTest
@testable import PowerKit

final class DockDisplayChoiceTests: XCTestCase {
    private let frames = [CGRect(x: 0, y: 0, width: 1800, height: 1169), CGRect(x: 1800, y: 0, width: 1920, height: 1080)]

    func testStaysWhereItIsUntilThePointerRestsOnAnotherDisplaysEdge() {
        XCTAssertEqual(DockDisplayChoice.target(frames: frames, current: 0, restingAt: nil, separateSpaces: true), 0)
        XCTAssertEqual(DockDisplayChoice.target(frames: frames, current: 0, restingAt: 1, separateSpaces: true), 1)
        XCTAssertEqual(DockDisplayChoice.target(frames: frames, current: 1, restingAt: nil, separateSpaces: true), 1)
    }

    func testReturnsToTheMainDisplayWhenItsDisplayIsUnplugged() {
        XCTAssertEqual(DockDisplayChoice.target(frames: [frames[0]], current: 1, restingAt: nil, separateSpaces: true), 0)
        XCTAssertEqual(DockDisplayChoice.target(frames: frames, current: nil, restingAt: nil, separateSpaces: true), 0)
    }

    func testNeverLeavesTheMainDisplayWithoutSeparateSpaces() {
        XCTAssertEqual(DockDisplayChoice.target(frames: frames, current: 1, restingAt: 1, separateSpaces: false), 0)
    }

    func testNoDisplaysMeansNoTarget() {
        XCTAssertNil(DockDisplayChoice.target(frames: [], current: nil, restingAt: nil, separateSpaces: true))
    }

    func testEdgeDisplayFollowsTheDocksEdge() {
        XCTAssertEqual(DockDisplayChoice.edgeDisplay(at: CGPoint(x: 2000, y: 0.5), frames: frames, orientation: .bottom), 1)
        XCTAssertNil(DockDisplayChoice.edgeDisplay(at: CGPoint(x: 2000, y: 300), frames: frames, orientation: .bottom))
        XCTAssertEqual(DockDisplayChoice.edgeDisplay(at: CGPoint(x: 3719.5, y: 500), frames: frames, orientation: .right), 1)
        XCTAssertEqual(DockDisplayChoice.edgeDisplay(at: CGPoint(x: 0.5, y: 500), frames: frames, orientation: .left), 0)
    }
}
