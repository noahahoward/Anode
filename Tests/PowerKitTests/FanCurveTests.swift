import XCTest
@testable import PowerKit

/// The curve: how it reads, and the rules that keep it from ever leaving the fans low on a hot chip.
final class FanCurveTests: XCTestCase {

    private let limit = 90.0

    private func p(_ t: Double, _ pct: Double) -> FanCurvePoint { FanCurvePoint(temperatureC: t, percent: pct) }

    // MARK: Reading

    func testInterpolationOnTheStandardCurve() {
        let c = FanCurve.standard
        XCTAssertEqual(c.percent(at: 60), (10.0 / 15.0) * 35, accuracy: 0.0001)       // 23.33
        XCTAssertEqual(c.percent(at: 40), 0, accuracy: 0.0001)                        // below the first point: the speed it switches on at
        XCTAssertEqual(c.percent(at: 55), (5.0 / 15.0) * 35, accuracy: 0.0001)
        XCTAssertEqual(c.percent(at: 88), 100, accuracy: 0.0001)
        XCTAssertEqual(c.percent(at: 120), 100, accuracy: 0.0001)                     // above the last
    }

    // The scale: 0 is off, 1 is the fans' reported minimum, 100 their maximum, and nothing between off and the minimum.
    func testZeroIsOffAndOneIsTheMinimumAndNothingSitsBetween() {
        let l = FanPolicy.Limits(minRPM: 2317, maxRPM: 7826)
        XCTAssertEqual(FanCurve.rpm(forPercent: 0, limits: l), 0, "off is stopped")
        XCTAssertEqual(FanCurve.rpm(forPercent: -3, limits: l), 0)
        XCTAssertEqual(FanCurve.rpm(forPercent: .nan, limits: l), 7826, "not a number is full speed: when unsure, cool")
        XCTAssertEqual(FanCurve.rpm(forPercent: 0.01, limits: l), 2317, "anything above off is at least the minimum")
        XCTAssertEqual(FanCurve.rpm(forPercent: 0.9, limits: l), 2317)
        XCTAssertEqual(FanCurve.rpm(forPercent: 1, limits: l), 2317)
        XCTAssertEqual(FanCurve.rpm(forPercent: 100, limits: l), 7826)
        XCTAssertEqual(FanCurve.rpm(forPercent: 150, limits: l), 7826)
        XCTAssertEqual(FanCurve.rpm(forPercent: 50.5, limits: l), 2317 + (49.5 / 99) * (7826 - 2317), accuracy: 0.001)
    }

    func testAPointBetweenOffAndTheMinimumIsMadeOneOrTheOther() {
        XCTAssertEqual(FanCurve.snapped(0), 0)
        XCTAssertEqual(FanCurve.snapped(0.49), 0)
        XCTAssertEqual(FanCurve.snapped(0.5), 1)
        XCTAssertEqual(FanCurve.snapped(0.99), 1)
        XCTAssertEqual(FanCurve.snapped(1), 1)
        XCTAssertEqual(FanCurve.snapped(37.5), 37.5)
        let c = FanCurve(points: [p(50, 0.3), p(60, 0.8), p(85, 100)]).conformed(limitC: limit)
        XCTAssertEqual(c.points.map(\.percent), [0, 1, 100])
    }

    // Owner's rule: fans on at least at the minimum by 65 °C. An off point further up is brought back to just under it.
    func testNothingIsOffFromSixtyFiveDegrees() {
        XCTAssertEqual(FanCurve.onByC, 65)
        let c = FanCurve(points: [p(69, 0), p(70, 48), p(88, 100)]).conformed(limitC: limit)
        XCTAssertEqual(c.points[0], p(64, 0))
        XCTAssertGreaterThan(c.percent(at: 65), 0)
        XCTAssertGreaterThan(c.percent(at: 80), 0)
        // Dragging a point to 0% above 64 leaves it at the minimum, and so does adding one there.
        let moved = FanCurve.standard.moving(1, to: p(70, 0), limitC: limit)
        XCTAssertGreaterThanOrEqual(moved.points[1].percent, 1)
        let added = FanCurve.standard.inserting(p(70, 0), limitC: limit)
        XCTAssertTrue(added.points.filter { $0.temperatureC > 64 }.allSatisfy { $0.percent >= 1 })
        // Off is fine below it.
        XCTAssertEqual(FanCurve.standard.moving(0, to: p(60, 0), limitC: limit).points[0], p(60, 0))
    }

    func testTheStandardCurveIsOffUpToItsFirstPoint() {
        XCTAssertEqual(FanCurve.standard.points[0], p(50, 0))
        XCTAssertEqual(FanCurve.standard.percent(at: 30), 0)
        XCTAssertGreaterThan(FanCurve.standard.percent(at: 50.5), 0)
    }

    func testATemperatureThatIsNotANumberReadsAsFullSpeed() {
        XCTAssertEqual(FanCurve.standard.percent(at: .nan), 100)
        XCTAssertEqual(FanCurve.standard.percent(at: .infinity), 100)
    }

    func testTemperatureForPercent() {
        let c = FanCurve.standard
        XCTAssertEqual(c.temperature(forPercent: 50)!, 65 + (15.0 / 35.0) * 13, accuracy: 0.0001)  // 70.57
        XCTAssertEqual(c.temperature(forPercent: 10)!, 50 + (10.0 / 35.0) * 15, accuracy: 0.0001)
        XCTAssertEqual(c.temperature(forPercent: 0)!, 50, accuracy: 0.0001)
        XCTAssertEqual(c.temperature(forPercent: 100)!, 88, accuracy: 0.0001)
        XCTAssertNil(c.temperature(forPercent: 101))
    }

    // MARK: Rules

    func testTheStandardCurveHasNoProblemsAtNinety() {
        XCTAssertEqual(FanCurve.standard.problems(limitC: limit), [])
        XCTAssertEqual(FanCurve.standard.conformed(limitC: limit), FanCurve.standard)
    }

    func testAnUnsafeLastPointIsReported() {
        let c = FanCurve(points: [p(60, 20), p(95, 100)])
        XCTAssertEqual(c.problems(limitC: limit), [.lastPointTooHot])
        let low = FanCurve(points: [p(60, 20), p(80, 60)])
        XCTAssertEqual(low.problems(limitC: limit), [.lastPointNotFull])
    }

    // Review Focus 4: every kind of garbage becomes a curve that is safe to run.
    func testConformedMakesEveryKindOfGarbageSafe() {
        let garbage: [FanCurve] = [
            FanCurve(points: [p(.nan, 50), p(70, 80), p(85, 100)]),
            FanCurve(points: [p(60, 50)]),
            FanCurve(points: []),
            FanCurve(points: [p(80, 80), p(50, 20), p(65, 40)]),
            FanCurve(points: (0..<9).map { p(40 + Double($0) * 5, Double($0) * 10) }),
            FanCurve(points: [p(50, 30), p(70, 60)]),
            FanCurve(points: [p(50, 30), p(95, 100)]),
            FanCurve(points: [p(50, 120), p(70, -5), p(85, 100)]),
            FanCurve(points: [p(92, 50), p(95, 100)]),
            FanCurve(points: [p(60, 50), p(60, 80), p(85, 100)]),
            FanCurve(points: [p(10, 20), p(200, 100)]),
        ]
        for c in garbage {
            let fixed = c.conformed(limitC: limit)
            XCTAssertEqual(fixed.problems(limitC: limit), [], "\(c) -> \(fixed)")
            XCTAssertEqual(fixed.points.last?.percent, 100)
            XCTAssertLessThanOrEqual(fixed.points.last!.temperatureC, limit)
        }
    }

    func testTheLastPointIsPulledBackToTheLimitAtFullSpeed() {
        let fixed = FanCurve(points: [p(50, 30), p(95, 60)]).conformed(limitC: limit)
        XCTAssertEqual(fixed.points.last, p(90, 100))
    }

    func testAChipWithAStricterLimitPullsTheCurveIn() {
        let fixed = FanCurve.standard.conformed(limitC: 80)
        XCTAssertEqual(fixed.problems(limitC: 80), [])
        XCTAssertEqual(fixed.points.last, p(80, 100))
    }

    func testPercentNeverFallsAsItGetsHotter() {
        let fixed = FanCurve(points: [p(50, 60), p(60, 30), p(85, 100)]).conformed(limitC: limit)
        XCTAssertEqual(fixed.points.map(\.percent), [60, 60, 100])
    }

    // MARK: Editing

    func testMovingCannotCrossANeighbourOrDropBelowTheLeftOne() {
        let c = FanCurve.standard
        let crossed = c.moving(1, to: p(95, 10), limitC: limit)
        XCTAssertLessThan(crossed.points[1].temperatureC, crossed.points[2].temperatureC)
        XCTAssertGreaterThanOrEqual(crossed.points[1].percent, crossed.points[0].percent)
        XCTAssertEqual(crossed.problems(limitC: limit), [])
    }

    func testTheLastPointOnlySlidesAlongFullSpeed() {
        let moved = FanCurve.standard.moving(3, to: p(99, 10), limitC: limit)
        XCTAssertEqual(moved.points.last, p(90, 100))
    }

    func testInsertingAddsAPointBetweenTwoOthers() {
        let c = FanCurve.standard.inserting(p(62, 50), limitC: limit)
        XCTAssertEqual(c.points.count, 5)
        XCTAssertEqual(c.points[1].temperatureC, 62)
        XCTAssertEqual(c.problems(limitC: limit), [])
    }

    func testInsertingPastTheLastPointOrOnAnotherDoesNothing() {
        XCTAssertEqual(FanCurve.standard.inserting(p(89, 100), limitC: limit), FanCurve.standard)
        XCTAssertEqual(FanCurve.standard.inserting(p(78.5, 80), limitC: limit), FanCurve.standard)
    }

    func testInsertingStopsAtEightPoints() {
        var c = FanCurve.standard
        for t in [35.0, 45, 58, 63, 75, 84] { c = c.inserting(p(t, c.percent(at: t)), limitC: limit) }
        XCTAssertLessThanOrEqual(c.points.count, FanCurve.maxPoints)
        XCTAssertEqual(c.inserting(p(33, 40), limitC: limit), c)
    }

    func testRemovingKeepsTwoPointsAndTheLastOne() {
        let two = FanCurve(points: [p(60, 40), p(85, 100)])
        XCTAssertEqual(two.removing(0, limitC: limit), two)
        XCTAssertEqual(FanCurve.standard.removing(3, limitC: limit), FanCurve.standard)
        XCTAssertEqual(FanCurve.standard.removing(1, limitC: limit).points.count, 3)
    }

    func testEveryEditResultIsSafe() {
        var c = FanCurve.standard
        let ops: [(FanCurve) -> FanCurve] = [
            { $0.moving(0, to: self.p(20, 100), limitC: self.limit) },
            { $0.moving(2, to: self.p(120, 0), limitC: self.limit) },
            { $0.inserting(self.p(33, 5), limitC: self.limit) },
            { $0.inserting(self.p(75, 95), limitC: self.limit) },
            { $0.removing(1, limitC: self.limit) },
            { $0.moving(1, to: self.p(.nan, .nan), limitC: self.limit) },
        ]
        for op in ops {
            c = op(c)
            XCTAssertEqual(c.problems(limitC: limit), [], "\(c)")
        }
    }
}
