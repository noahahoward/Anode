import XCTest
@testable import PowerKit

/// The words under the Fans tab's hold: each state says one plain thing, and none talks about administrator tools.
final class FanCurveStateTests: XCTestCase {

    private let all: [FanCurveState] = [
        .off, .starting, .running(percent: 61.6), .running(percent: 0), .running(percent: 1),
        .waiting(.noSensor), .waiting(.settling), .waiting(.helperUnreachable),
        .unavailable(.helperMissing), .unavailable(.helperTooOld), .unavailable(.fanControlOff),
        .unavailable(.noFans), .unavailable(.fanless),
    ]

    func testEveryStateHasWordsAndNoneMentionsSudoOrRoot() {
        for s in all {
            XCTAssertFalse(s.words(targetC: 65).isEmpty, "\(s)")
            XCTAssertFalse(s.words(targetC: 65).lowercased().contains("sudo"), "\(s)")
            XCTAssertFalse(s.words(targetC: 65).lowercased().contains("root"), "\(s)")
        }
    }

    func testRunningRoundsThePercent() {
        XCTAssertEqual(FanCurveState.running(percent: 61.6).words(targetC: 65), "Holding 65 °C: fans at 62% of their range.")
        XCTAssertEqual(FanCurveState.running(percent: 61.6).words(targetC: 65, chipC: 66.4),
                       "Holding 65 °C (the chip is at 66 °C): fans at 62% of their range.")
    }

    func testZeroPercentSaysTheFansAreStopped() {
        XCTAssertTrue(FanCurveState.running(percent: 0).words(targetC: 65).contains("stopped"))
        XCTAssertTrue(FanCurveState.running(percent: 1).words(targetC: 65).contains("minimum"))
    }

    func testOnlyRunningIsHolding() {
        for s in all { XCTAssertEqual(s.isHolding, { if case .running = s { return true } else { return false } }(), "\(s)") }
    }

    func testTheSafetyRulesSayWhyTheFansAreAtFullSpeed() {
        let hot = FanCurveProtection.hotDie(peakC: 99.2).words
        XCTAssertTrue(hot.contains("99 °C"), hot)
        XCTAssertTrue(hot.contains("95 °C"), hot)
        XCTAssertTrue(hot.contains("full speed"), hot)
        XCTAssertTrue(FanCurveProtection.thermalPressure.words.contains("thermal pressure"))
    }
}
