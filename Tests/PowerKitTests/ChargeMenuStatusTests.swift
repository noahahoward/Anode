import XCTest
@testable import AnodeApp
@testable import PowerKit

/// The Battery menu's line under the charge limit: what Charge Control is doing now, in a few words, and when Ready By
/// starts charging. The sentences are written out whole, so a change of wording is a visible change of a test.
final class ChargeMenuStatusTests: XCTestCase {

    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private var by: Date { start.addingTimeInterval(3600) }
    /// Times as "T+minutes" from `start`, so the tests do not depend on the Mac's zone or format.
    private func time(_ d: Date) -> String { "T+\(Int(d.timeIntervalSince(start) / 60))" }

    private func line(_ d: ChargeDecision, percent: Int? = 70, cable: Bool = true, draining: Int? = nil,
                      next: ChargeControlFeature.PendingStart? = nil, hardDrain: Bool = false) -> String? {
        var f = ChargeControlFeature.Facts(percent: percent, cablePresent: cable, dischargeInForce: draining)
        f.readyByNext = next
        return ChargeControlFeature.menuStatusText(.active(d), f, hardDrain: hardDrain, time: time)
    }

    private func readyBy(_ level: Int, raiseAt: Date?, to limit: Int = 100, measuring: Bool = false) -> ChargeDecision {
        ChargeDecision(osLimit: raiseAt == nil ? limit : level, dischargeTo: nil, reason: .readyBy,
                       readyBy: ReadyByState(by: by, raiseAt: raiseAt, raiseTo: limit, measuring: measuring))
    }

    func testOffSaysNothing() {
        XCTAssertNil(ChargeControlFeature.menuStatusText(.off, .init(percent: 70), time: time))
    }

    func testReadyBySaysWhatItHoldsAndWhenItCharges() {
        XCTAssertEqual(line(readyBy(80, raiseAt: start), percent: 80), "Holding at 80% \u{00B7} charging at T+0")
        XCTAssertEqual(line(readyBy(80, raiseAt: start), percent: 95), "Draining to 80% \u{00B7} charging at T+0")
        XCTAssertEqual(line(readyBy(80, raiseAt: start), percent: 60), "Charging to 80% \u{00B7} charging at T+0")
        XCTAssertEqual(line(readyBy(80, raiseAt: nil), percent: 85), "Charging to 100% by T+60")
        XCTAssertEqual(line(readyBy(80, raiseAt: nil, measuring: true)), "Measuring the charger\u{2026}")
    }

    func testTheHardLimitSaysWhereItIsAndTheStartStillToCome() {
        let atLimit = ChargeDecision(osLimit: 80, dischargeTo: nil, reason: .limit)
        XCTAssertEqual(line(atLimit, percent: 80), "At 80%")
        XCTAssertEqual(line(atLimit, percent: 50), "Charging to 80%")
        XCTAssertEqual(line(atLimit, percent: 80, next: .init(start: start, limit: 100, by: by)),
                       "At 80% \u{00B7} to 100% at T+0")
        XCTAssertEqual(line(atLimit, percent: 80, next: .init(start: start, limit: 70, by: by)), "At 80%",
                       "a lower limit to come is not a charge")
    }

    func testDrainsHeatAndUnplugged() {
        let atLimit = ChargeDecision(osLimit: 80, dischargeTo: nil, reason: .limit)
        XCTAssertEqual(line(atLimit, draining: 80), "Draining to 80%")
        XCTAssertEqual(line(ChargeDecision(osLimit: 80, dischargeTo: 80, reason: .draining)), "Starting to drain\u{2026}")
        XCTAssertEqual(line(atLimit, hardDrain: true), "Hard Drain: running the battery down")
        XCTAssertEqual(line(ChargeDecision(osLimit: 64, dischargeTo: nil, reason: .heat), percent: 64),
                       "Paused for heat at 64%")
        XCTAssertEqual(line(atLimit, cable: false), "On battery \u{00B7} charging stops at 80%")
    }
}
