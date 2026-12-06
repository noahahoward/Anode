import XCTest
@testable import PowerKit

/// Many callers cost one sample, and a sample that never reports back does not wedge the API.
final class FreshSampleGateTests: XCTestCase {

    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    func testTheFirstRequestSamples() {
        XCTAssertEqual(FreshSampleGate().decide(now: t0), .sampleNow)
    }

    func testWhileOneIsRunningOthersWait() {
        let g = FreshSampleGate()
        g.began(at: t0)
        XCTAssertEqual(g.decide(now: t0.addingTimeInterval(0.5)), .waitForRunning)
    }

    func testJustAfterOneFinishedItIsUsedAndTwoSecondsLaterANewOneIsTaken() {
        let g = FreshSampleGate()
        g.began(at: t0)
        g.finished(at: t0.addingTimeInterval(1))
        XCTAssertEqual(g.decide(now: t0.addingTimeInterval(2)), .useLatest)
        XCTAssertEqual(g.decide(now: t0.addingTimeInterval(3.1)), .sampleNow)
    }

    func testFinishedWithoutBeganIsHarmless() {
        let g = FreshSampleGate()
        g.finished(at: t0)
        XCTAssertEqual(g.decide(now: t0.addingTimeInterval(0.1)), .useLatest)
        XCTAssertEqual(g.decide(now: t0.addingTimeInterval(5)), .sampleNow)
    }

    func testTwoBeganInARowDoNotWedgeIt() {
        let g = FreshSampleGate()
        g.began(at: t0)
        g.began(at: t0.addingTimeInterval(1))
        g.finished(at: t0.addingTimeInterval(2))
        XCTAssertEqual(g.decide(now: t0.addingTimeInterval(10)), .sampleNow)
    }

    func testASampleThatNeverFinishesIsGivenUpOn() {
        let g = FreshSampleGate(minSpacing: 2, giveUpAfter: 30)
        g.began(at: t0)
        XCTAssertEqual(g.decide(now: t0.addingTimeInterval(29)), .waitForRunning)
        XCTAssertEqual(g.decide(now: t0.addingTimeInterval(31)), .sampleNow)
    }
}
