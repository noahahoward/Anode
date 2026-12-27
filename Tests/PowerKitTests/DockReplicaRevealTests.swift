import XCTest
@testable import PowerKit

final class DockReplicaRevealTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1000)
    private func at(_ s: Double) -> Date { t0.addingTimeInterval(s) }

    func testWithAutoHideOffTheShelfIsAlwaysShown() {
        var plan = DockReplicaRevealPlan(autohide: false, delay: 0, now: t0)
        plan.update(pointerAtEdge: false, pointerOnShelf: false, held: false, now: at(5))
        XCTAssertTrue(plan.isShown)
        XCTAssertEqual(plan.fraction(now: at(5)), 1, accuracy: 1e-9)
    }

    func testThePointerAtTheEdgeRevealsItAfterTheWait() {
        var plan = DockReplicaRevealPlan(autohide: true, delay: 0, now: t0)
        XCTAssertEqual(plan.fraction(now: t0), 0, accuracy: 1e-9)
        plan.update(pointerAtEdge: true, pointerOnShelf: false, held: false, now: at(1))
        plan.update(pointerAtEdge: true, pointerOnShelf: false, held: false, now: at(1.05))
        XCTAssertFalse(plan.isShown)
        plan.update(pointerAtEdge: true, pointerOnShelf: false, held: false, now: at(1 + DockReplicaRevealPlan.baseLatency + 0.01))
        XCTAssertTrue(plan.isShown)
    }

    func testThePersonsOwnDelayIsAddedToTheWait() {
        var plan = DockReplicaRevealPlan(autohide: true, delay: 0.5, now: t0)
        plan.update(pointerAtEdge: true, pointerOnShelf: false, held: false, now: at(1))
        plan.update(pointerAtEdge: true, pointerOnShelf: false, held: false, now: at(1.4))
        XCTAssertFalse(plan.isShown)
        XCTAssertEqual(plan.nextCheck()?.timeIntervalSince(at(1)) ?? 0, 0.5 + DockReplicaRevealPlan.baseLatency, accuracy: 1e-6)  // a Date near 1e9 s holds about 1e-7 s
        plan.update(pointerAtEdge: true, pointerOnShelf: false, held: false, now: at(1.5 + DockReplicaRevealPlan.baseLatency + 0.01))
        XCTAssertTrue(plan.isShown)
    }

    func testLeavingTheEdgeBeforeTheWaitEndsStartsItOver() {
        var plan = DockReplicaRevealPlan(autohide: true, delay: 0.5, now: t0)
        plan.update(pointerAtEdge: true, pointerOnShelf: false, held: false, now: at(1))
        plan.update(pointerAtEdge: false, pointerOnShelf: false, held: false, now: at(1.3))
        plan.update(pointerAtEdge: true, pointerOnShelf: false, held: false, now: at(1.4))
        plan.update(pointerAtEdge: true, pointerOnShelf: false, held: false, now: at(1.9))
        XCTAssertFalse(plan.isShown)
    }

    func testItHidesAtOnceWhenThePointerLeaves() {
        var plan = DockReplicaRevealPlan(autohide: true, delay: 0, now: t0)
        plan.update(pointerAtEdge: true, pointerOnShelf: false, held: false, now: at(1))
        plan.update(pointerAtEdge: true, pointerOnShelf: false, held: false, now: at(1.2))
        XCTAssertTrue(plan.isShown)
        plan.update(pointerAtEdge: false, pointerOnShelf: true, held: false, now: at(3))
        XCTAssertTrue(plan.isShown, "the pointer is still on the shelf")
        plan.update(pointerAtEdge: false, pointerOnShelf: false, held: false, now: at(4))
        XCTAssertFalse(plan.isShown)
    }

    func testAMenuAPreviewOrADragHoldsItUp() {
        var plan = DockReplicaRevealPlan(autohide: true, delay: 0, now: t0)
        plan.update(pointerAtEdge: true, pointerOnShelf: false, held: false, now: at(1))
        plan.update(pointerAtEdge: true, pointerOnShelf: false, held: false, now: at(1.2))
        plan.update(pointerAtEdge: false, pointerOnShelf: false, held: true, now: at(5))
        XCTAssertTrue(plan.isShown)
        plan.update(pointerAtEdge: false, pointerOnShelf: false, held: false, now: at(6))
        XCTAssertFalse(plan.isShown)
    }

    func testTheSlideTakesTheMeasuredTimeAndEasesInAndOut() {
        var plan = DockReplicaRevealPlan(autohide: true, delay: 0, now: t0)
        plan.update(pointerAtEdge: true, pointerOnShelf: false, held: false, now: at(1))
        plan.update(pointerAtEdge: true, pointerOnShelf: false, held: false, now: at(1.2))
        let begin = at(1.2)
        XCTAssertEqual(plan.fraction(now: begin), 0, accuracy: 1e-9)
        // The real Dock's slide, averaged over runs: about 0.1 a fifth of the way in, half at half the time, 0.9 four fifths in.
        let d = DockReplicaRevealPlan.slideDuration
        XCTAssertEqual(plan.fraction(now: begin.addingTimeInterval(d * 0.5)), 0.5, accuracy: 1e-6)
        XCTAssertLessThan(plan.fraction(now: begin.addingTimeInterval(d * 0.2)), 0.15, "it starts slowly")
        XCTAssertGreaterThan(plan.fraction(now: begin.addingTimeInterval(d * 0.8)), 0.85, "and is nearly there before the end")
        XCTAssertEqual(plan.fraction(now: begin.addingTimeInterval(DockReplicaRevealPlan.slideDuration)), 1, accuracy: 1e-9)
        XCTAssertFalse(plan.isSliding(now: begin.addingTimeInterval(0.3)))
    }

    func testReversingMidSlideContinuesFromWhereItIs() {
        var plan = DockReplicaRevealPlan(autohide: true, delay: 0, now: t0)
        plan.update(pointerAtEdge: true, pointerOnShelf: false, held: false, now: at(1))
        plan.update(pointerAtEdge: true, pointerOnShelf: false, held: false, now: at(1.2))
        let mid = at(1.2).addingTimeInterval(0.1)
        let before = plan.fraction(now: mid)
        plan.update(pointerAtEdge: false, pointerOnShelf: false, held: false, now: mid)
        XCTAssertEqual(plan.fraction(now: mid), before, accuracy: 1e-9)
        XCTAssertLessThan(plan.fraction(now: mid.addingTimeInterval(0.05)), before)
    }

    func testTurningAutoHideOffBringsTheShelfBack() {
        var plan = DockReplicaRevealPlan(autohide: true, delay: 0, now: t0)
        plan.configure(autohide: false, delay: 0, now: at(1))
        XCTAssertTrue(plan.isShown)
        XCTAssertEqual(plan.fraction(now: at(2)), 1, accuracy: 1e-9)
    }

    /// Moving from the screen's edge straight up to a tile crosses the gap between the edge and the shelf: that gap is the Dock too.
    func testTheGapBetweenTheEdgeAndTheShelfIsStillTheDock() {
        let screen = CGRect(x: 0, y: 0, width: 1800, height: 1169)
        let shelf = CGRect(x: 100, y: 5, width: 1600, height: 108)
        let area = DockReplicaRevealPlan.dockArea(shelf: shelf, screen: screen, edge: .bottom)
        for y in stride(from: 0.0, through: 112.0, by: 0.5) { XCTAssertTrue(area.contains(CGPoint(x: 900, y: y)), "y=\(y)") }
        XCTAssertFalse(area.contains(CGPoint(x: 900, y: 140)))
        XCTAssertFalse(area.contains(CGPoint(x: 50, y: 2)), "beside the shelf is not the Dock")
        let side = DockReplicaRevealPlan.dockArea(shelf: CGRect(x: 1687, y: 100, width: 108, height: 900), screen: screen, edge: .right)
        for x in stride(from: 1687.0, through: 1799.5, by: 0.5) { XCTAssertTrue(side.contains(CGPoint(x: x, y: 500)), "x=\(x)") }
    }
}

final class DockReplicaRevealHoldTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1000)

    private func shownPlan() -> DockReplicaRevealPlan {
        var plan = DockReplicaRevealPlan(autohide: true, delay: 0, now: t0)
        plan.update(pointerAtEdge: true, pointerOnShelf: false, held: false, now: t0.addingTimeInterval(1))
        plan.update(pointerAtEdge: true, pointerOnShelf: false, held: false, now: t0.addingTimeInterval(1.3))
        return plan
    }

    func testAHeldShelfIsLookedAtAgainSoonSoAHoldThatEndsWithTheShelfStillIsNoticed() {
        var plan = shownPlan()
        XCTAssertTrue(plan.isShown)
        let now = t0.addingTimeInterval(2)
        XCTAssertEqual(plan.recheck(held: true, now: now)?.timeIntervalSince(now) ?? -1, DockReplicaRevealPlan.heldRecheck, accuracy: 1e-6)
        // The hold ends with the pointer away: the next look hides it.
        plan.update(pointerAtEdge: false, pointerOnShelf: false, held: false, now: now.addingTimeInterval(0.1))
        XCTAssertFalse(plan.isShown)
    }

    func testAShelfThatIsUpIsLookedAtEvenWithNoPointerEvent() {
        let plan = shownPlan()
        let now = t0.addingTimeInterval(2)
        XCTAssertEqual(plan.recheck(held: false, now: now)?.timeIntervalSince(now) ?? -1, DockReplicaRevealPlan.shownRecheck, accuracy: 1e-6,
                       "a pointer moved by another program sends no event")
    }

    func testAHiddenShelfOrOneThatNeverHidesNeedsNoRecheck() {
        let hidden = DockReplicaRevealPlan(autohide: true, delay: 0, now: t0)
        XCTAssertNil(hidden.recheck(held: true, now: t0))
        XCTAssertNil(hidden.recheck(held: false, now: t0))
        let always = DockReplicaRevealPlan(autohide: false, delay: 0, now: t0)
        XCTAssertNil(always.recheck(held: true, now: t0))
    }
}
