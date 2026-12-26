import XCTest
@testable import AnodeApp
@testable import PowerKit

final class TaskbarDockWatchTests: XCTestCase {
    func testSamePIDAndListAnswersKeepsTheAttachment() {
        XCTAssertFalse(TaskbarDockWatch.shouldReattach(attachedPID: 10, currentPID: 10, listAnswers: true))
    }
    func testDockProcessChangedReattaches() {
        XCTAssertTrue(TaskbarDockWatch.shouldReattach(attachedPID: 10, currentPID: 11, listAnswers: true))
    }
    func testSilentListReattaches() {
        XCTAssertTrue(TaskbarDockWatch.shouldReattach(attachedPID: 10, currentPID: 10, listAnswers: false))
    }
    func testNothingAttachedIsNotARepair() {
        XCTAssertFalse(TaskbarDockWatch.shouldReattach(attachedPID: nil, currentPID: 10, listAnswers: false))
    }
    func testDockGoneReattaches() {
        XCTAssertTrue(TaskbarDockWatch.shouldReattach(attachedPID: 10, currentPID: nil, listAnswers: false))
    }
}

final class TaskbarGeometryTests: XCTestCase {
    // A 1800 x 1169 screen at the origin, primary.
    let screen = CGRect(x: 0, y: 0, width: 1800, height: 1169)

    func testBarHeightIsTheSizeAndTheDocksTwentyPointStrip() {
        XCTAssertEqual(TaskbarGeometry.barHeight(size: 28), 48)
        XCTAssertEqual(TaskbarGeometry.barHeight(size: 16), 36)
        XCTAssertEqual(TaskbarGeometry.barHeight(size: 64), 84)
    }

    func testBarIsFullWidthAtTheBottom() {
        XCTAssertEqual(TaskbarGeometry.barFrame(screenFrame: screen, height: 48), CGRect(x: 0, y: 0, width: 1800, height: 48))
    }

    func testBarFollowsAScreenNotAtTheOrigin() {
        let second = CGRect(x: 1800, y: -200, width: 1920, height: 1080)
        XCTAssertEqual(TaskbarGeometry.barFrame(screenFrame: second, height: 48), CGRect(x: 1800, y: -200, width: 1920, height: 48))
    }

    let bar = CGRect(x: 0, y: 0, width: 1800, height: 36)
    func frames(apps: Int = 5, opposite: Int = 2, trash: Bool = true, _ a: TaskbarAlignment = .left) ->
        (search: CGRect, apps: CGRect, opposite: CGRect, eye: CGRect, trash: CGRect?) {
        TaskbarGeometry.zoneFrames(bar: bar, apps: apps, opposite: opposite, hasTrash: trash, alignment: a, itemWidth: 40, searchWidth: 44)
    }

    func testAppsLeftStartAfterSearch() {
        XCTAssertEqual(frames(.left).apps.minX, frames(.left).search.maxX)
    }

    func testAppsCenteredAreCenteredOnTheBar() {
        XCTAssertEqual(frames(.center).apps.midX, bar.midX, accuracy: 0.5)
    }

    func testWithoutTheEyeItTakesNoRoomAndTheOthersCloseUp() {
        let with = TaskbarGeometry.zoneFrames(bar: bar, apps: 5, opposite: 2, hasTrash: true, alignment: .left, itemWidth: 40, searchWidth: 44)
        let without = TaskbarGeometry.zoneFrames(bar: bar, apps: 5, opposite: 2, hasTrash: true, alignment: .left, itemWidth: 40,
                                                 searchWidth: 44, hasEye: false)
        XCTAssertEqual(without.eye.width, 0)
        XCTAssertEqual(without.opposite.maxX, without.trash?.minX)
        XCTAssertEqual(without.opposite.maxX - with.opposite.maxX, 40)
    }

    func testOppositeZoneEndsBeforeTheEye() {
        let f = frames()
        XCTAssertEqual(f.opposite.maxX, f.eye.minX)
    }

    func testTrashIsTheRightmost() {
        let f = frames()
        XCTAssertEqual(f.trash?.maxX, bar.maxX)
        XCTAssertEqual(f.eye.maxX, f.trash?.minX)
    }

    func testNoTrashPutsTheEyeAtTheEdge() {
        XCTAssertEqual(frames(trash: false).eye.maxX, bar.maxX)
        XCTAssertNil(frames(trash: false).trash)
    }

    func testZonesNeverOverlapWhenCrowded() {
        for alignment in TaskbarAlignment.allCases {
            let f = frames(apps: 200, opposite: 6, alignment)
            XCTAssertLessThanOrEqual(f.search.maxX, f.apps.minX)
            XCTAssertLessThanOrEqual(f.apps.maxX, f.opposite.minX + 0.001)
            XCTAssertGreaterThanOrEqual(f.apps.width, 0)
        }
    }

    func testCenteredAppsPushedOffCentreStayClearOfTheOppositeSide() {
        let f = frames(apps: 30, opposite: 20, .center)
        XCTAssertLessThanOrEqual(f.apps.maxX, f.opposite.minX + 0.001)
        XCTAssertGreaterThanOrEqual(f.apps.minX, f.search.maxX)
    }

    func testEverythingScalesWithTheBarHeightAtFixedRatios() {
        for h: CGFloat in [36, 44, 56, 84] {
            XCTAssertEqual(TaskbarGeometry.iconSize(barHeight: h) / h, TaskbarGeometry.iconRatio, accuracy: 0.02)
            XCTAssertLessThan(TaskbarGeometry.iconSize(barHeight: h), h, "an icon always fits in the bar")
            XCTAssertGreaterThan(TaskbarGeometry.itemWidth(barHeight: h), TaskbarGeometry.iconSize(barHeight: h))
            XCTAssertLessThan(TaskbarGeometry.minItemWidth(barHeight: h), TaskbarGeometry.itemWidth(barHeight: h))
        }
        XCTAssertGreaterThan(TaskbarGeometry.iconSize(barHeight: 44), TaskbarGeometry.iconSize(barHeight: 36))
    }

    /// The owner's reference (the middle Windows bar: 48 pt bar, 24 pt icons, 44 pt apart), then icons 25% larger and the gap
    /// between them 10% wider (30 pt icons, 52 pt apart), then the icons a little larger again with the spacing unchanged:
    /// 33 pt icons, still 52 pt apart, then 20% larger again in the same places: 40 pt icons, still 52 pt apart.
    func testTheReferenceBarHasTheChosenIconSizeAndPitch() {
        XCTAssertEqual(TaskbarGeometry.iconSize(barHeight: 48), 40)
        XCTAssertEqual(TaskbarGeometry.itemWidth(barHeight: 48), 52)
        XCTAssertEqual(TaskbarGeometry.itemWidth(barHeight: 48) - TaskbarGeometry.iconSize(barHeight: 48), 12, "the gap shrinks by what the icons grew; the spacing between centres does not change")
    }

    func testSearchAndTrashAreAQuarterSmallerThanTheOtherSymbols() {
        XCTAssertEqual(TaskbarGeometry.searchTrashScale, 0.75)
    }

    func testCornerRadiusIsTheDisplaysOwnOrTheFallback() {
        XCTAssertEqual(TaskbarGeometry.cornerRadius(reported: nil), TaskbarGeometry.fallbackScreenCornerRadius)
        XCTAssertEqual(TaskbarGeometry.cornerRadius(reported: 0), TaskbarGeometry.fallbackScreenCornerRadius)
        XCTAssertEqual(TaskbarGeometry.cornerRadius(reported: 12), 12)
    }

    func testFittedItemWidthShrinksToTheMinimumThenStops() {
        XCTAssertEqual(TaskbarGeometry.fittedItemWidth(count: 5, room: 1000, itemWidth: 40, minimum: 24), 40)
        XCTAssertEqual(TaskbarGeometry.fittedItemWidth(count: 50, room: 1000, itemWidth: 40, minimum: 24), 24)
        XCTAssertEqual(TaskbarGeometry.fittedItemWidth(count: 30, room: 900, itemWidth: 40, minimum: 24), 30)
        XCTAssertEqual(TaskbarGeometry.fittedItemWidth(count: 0, room: 900, itemWidth: 40, minimum: 24), 40)
    }
}

final class TaskbarRefreshPlanTests: XCTestCase {
    func testTheBurstStartsQuicklyThenSlowsAndEndsWithinAFewSeconds() {
        let d = TaskbarRefreshPlan.burstDelays
        XCTAssertLessThanOrEqual(d.first ?? 99, 0.5)
        XCTAssertLessThanOrEqual(d.last ?? 99, 5)
        XCTAssertEqual(d, d.sorted())
        let gaps = zip(d.dropFirst(), d).map { $0 - $1 }
        XCTAssertEqual(gaps, gaps.sorted(), "the gaps never shrink: it looks often at first and then less often")
    }
}

final class TaskbarCornerTests: XCTestCase {
    func testTheCurveLeavesTheEdgeAtItsDeepestAndEndsOnTheSide() {
        let p = TaskbarCorner.points()
        XCTAssertEqual(p.first?.y, 0)
        XCTAssertEqual(p.last?.x, 0)
        XCTAssertGreaterThan(p.first?.x ?? 0, 10, "it cuts well into the corner at the bottom edge")
    }

    func testTheCutShrinksAndNeverComesBack() {
        let xs = TaskbarCorner.points().map(\.x)
        XCTAssertEqual(xs, xs.sorted(by: >), "the inset only ever gets smaller going up the side: a continuous curve, no bump")
        let ys = TaskbarCorner.points().map(\.y)
        XCTAssertEqual(ys, ys.sorted())
    }

    func testTheCurveIsTangentToBothStraightEdgesAndSmooth() {
        let p = TaskbarCorner.points()
        XCTAssertEqual(p.first?.x ?? 0, TaskbarCorner.depth, accuracy: 0.001, "it reaches the full depth at the straight edge")
        // Near the side the cut shrinks to nothing slowly (no step where the curve ends).
        let lastSteps = zip(p.dropFirst(), p).suffix(5).map { $0.x - $1.x }
        XCTAssertTrue(lastSteps.allSatisfy { abs($0) < 0.05 }, "\(lastSteps)")
        // Near the bottom edge it runs almost flat.
        let rise = (p[1].y - p[0].y) / (p[0].x - p[1].x)
        XCTAssertLessThan(rise, 0.5, "it leaves the bottom edge nearly flat: little height gained for the width crossed")
    }

    func testItMatchesTheMeasuredWindowCornerWithinHalfAPoint() {
        // Rows measured from a captured window (distance from the bottom edge in points, cut-away in points).
        let measured: [(CGFloat, CGFloat)] = [(2.25, 8.11), (4.25, 5.31), (6.25, 3.42), (8.25, 2.19), (12.25, 0.81), (16.25, 0.33)]
        for (y, cut) in measured {
            XCTAssertEqual(TaskbarCorner.inset(atY: y), cut, accuracy: 0.5, "at \(y) pt")
        }
    }

    func testScalingScalesBothWays() {
        let one = TaskbarCorner.points(scale: 1), two = TaskbarCorner.points(scale: 2)
        XCTAssertEqual(two.last?.y ?? 0, (one.last?.y ?? 0) * 2, accuracy: 0.001)
        XCTAssertEqual(two.first?.x ?? 0, (one.first?.x ?? 0) * 2, accuracy: 0.001)
    }
}

final class TaskbarBounceTests: XCTestCase {
    func testAFastAppStillGetsItsOneHop() {
        XCTAssertEqual(TaskbarBounce.endTime(elapsed: 0.1, launched: true) ?? 0, 0.7, accuracy: 0.0001)
        XCTAssertEqual(TaskbarBounce.endTime(elapsed: 0.7, launched: true) ?? 0, 0.7, accuracy: 0.0001, "the hop is just ending")
    }

    func testItKeepsGoingWhileTheAppIsStillStarting() {
        XCTAssertNil(TaskbarBounce.endTime(elapsed: 0.3, launched: false))
        XCTAssertNil(TaskbarBounce.endTime(elapsed: 8, launched: false))
    }

    func testOnceTheAppIsUpItFinishesTheHopItIsIn() {
        XCTAssertEqual(TaskbarBounce.endTime(elapsed: 1.75, launched: true) ?? 0, 2.1, accuracy: 0.0001, "mid third hop: it ends with that hop")
        XCTAssertEqual(TaskbarBounce.endTime(elapsed: 1.4, launched: true) ?? 0, 1.4, accuracy: 0.0001, "2 hops exactly: the end of a hop")
    }

    func testItGivesUpOnAnAppThatNeverStarts() {
        XCTAssertEqual(TaskbarBounce.endTime(elapsed: TaskbarBounce.timeout, launched: false), TaskbarBounce.timeout)
    }
}
