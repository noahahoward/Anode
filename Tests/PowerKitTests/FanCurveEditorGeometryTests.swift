import XCTest
@testable import PowerKit

final class FanCurveEditorGeometryTests: XCTestCase {

    private let g = FanCurveEditorGeometry(size: CGSize(width: 400, height: 200))

    func testThePlotCornersAre30DegreesOffAndHundredDegreesFullSpeed() {
        let bottomLeft = g.viewPoint(for: FanCurvePoint(temperatureC: 30, percent: 0))
        let topRight = g.viewPoint(for: FanCurvePoint(temperatureC: 100, percent: 100))
        XCTAssertEqual(bottomLeft.x, g.plot.minX, accuracy: 0.001)
        XCTAssertEqual(bottomLeft.y, g.plot.maxY, accuracy: 0.001)
        XCTAssertEqual(topRight.x, g.plot.maxX, accuracy: 0.001)
        XCTAssertEqual(topRight.y, g.plot.minY, accuracy: 0.001)
    }

    // Nothing sits between off and the minimum: a drag that ends in that gap lands on one or the other.
    func testADragNearTheBottomIsOffOrTheMinimumNeverInBetween() {
        let h = g.plot.height
        func percent(atPercent p: Double) -> Double {
            g.curvePoint(for: CGPoint(x: g.plot.midX, y: g.plot.maxY - CGFloat(p / 100) * h)).percent
        }
        XCTAssertEqual(percent(atPercent: 0), 0)
        XCTAssertEqual(percent(atPercent: 0.3), 0)
        XCTAssertEqual(percent(atPercent: 0.7), 1)
        XCTAssertEqual(percent(atPercent: 1), 1, accuracy: 0.001)
    }

    func testPointsRoundTripThroughTheView() {
        for p in [FanCurvePoint(temperatureC: 55, percent: 40), FanCurvePoint(temperatureC: 88, percent: 100)] {
            let back = g.curvePoint(for: g.viewPoint(for: p))
            XCTAssertEqual(back.temperatureC, p.temperatureC, accuracy: 0.001)
            XCTAssertEqual(back.percent, p.percent, accuracy: 0.001)
        }
    }

    func testASpotOutsideThePlotIsClamped() {
        let p = g.curvePoint(for: CGPoint(x: -50, y: 9999))
        XCTAssertEqual(p.temperatureC, 30)
        XCTAssertEqual(p.percent, 0)
    }

    func testHitTestTakesTheNearestPointWithinTheRadius() {
        let c = FanCurve.standard
        let at = g.viewPoint(for: c.points[1])
        XCTAssertEqual(g.hitTest(CGPoint(x: at.x + 4, y: at.y - 3), in: c), 1)
        XCTAssertNil(g.hitTest(CGPoint(x: at.x + 30, y: at.y), in: c))
    }

    func testClickingTheLineBetweenPointsIsNotAPointAndAClickOnAPointIsNotTheLine() {
        let c = FanCurve.standard
        let a = g.viewPoint(for: c.points[1]), b = g.viewPoint(for: c.points[2])
        XCTAssertTrue(g.isNearLine(CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), curve: c))
        XCTAssertFalse(g.isNearLine(a, curve: c))
        XCTAssertFalse(g.isNearLine(CGPoint(x: (a.x + b.x) / 2, y: 0), curve: c))
    }
}
