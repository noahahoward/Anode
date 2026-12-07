import XCTest
@testable import PowerKit

/// The words under the Fans tab's curve: each state says one plain thing, and none talks about administrator tools.
final class FanCurveStateTests: XCTestCase {

    private let all: [FanCurveState] = [
        .off, .starting, .running(percent: 61.6), .running(percent: 0), .running(percent: 1),
        .waiting(.noSensor), .waiting(.settling), .waiting(.helperUnreachable),
        .unavailable(.helperMissing), .unavailable(.helperTooOld), .unavailable(.fanControlOff),
        .unavailable(.noFans), .unavailable(.fanless),
    ]

    func testEveryStateHasWordsAndNoneMentionsSudoOrRoot() {
        for s in all {
            XCTAssertFalse(s.words.isEmpty, "\(s)")
            XCTAssertFalse(s.words.lowercased().contains("sudo"), "\(s)")
            XCTAssertFalse(s.words.lowercased().contains("root"), "\(s)")
        }
    }

    func testRunningRoundsThePercent() {
        XCTAssertEqual(FanCurveState.running(percent: 61.6).words, "Curve is running: fans at 62% of their range.")
    }

    func testZeroPercentSaysTheFansAreStopped() {
        XCTAssertTrue(FanCurveState.running(percent: 0).words.contains("stopped"))
        XCTAssertTrue(FanCurveState.running(percent: 1).words.contains("minimum"))
    }

    func testOnlyRunningIsHolding() {
        for s in all { XCTAssertEqual(s.isHolding, { if case .running = s { return true } else { return false } }(), "\(s)") }
    }
}
