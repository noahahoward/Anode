import XCTest
@testable import PowerKit

/// The curve's narrow die read: which keys count, and the three figures made from them, with no averaging in time.
final class DieSummaryTests: XCTestCase {

    private let t0 = Date(timeIntervalSince1970: 4_000_000)

    func testOnlyTheChipsDieKeysCount() {
        for key in ["Tp01", "Te04", "Tg0f"] { XCTAssertTrue(Sensors.isDieKey(key), key) }
        for key in ["TB0T", "Ts0P", "F0Ac", "TC0P", ""] { XCTAssertFalse(Sensors.isDieKey(key), key) }
    }

    func testPeakCpuMeanAndGpuMean() {
        var s = DieSummary()
        let r = s.update([("Tp01", 60), ("Tp02", 80), ("Te01", 40), ("Tg01", 70), ("Tg02", 74)], now: t0)
        XCTAssertEqual(r.peak, 80)
        XCTAssertEqual(r.cpuMean!, 60, accuracy: 0.0001)
        XCTAssertEqual(r.gpuMean!, 72, accuracy: 0.0001)
    }

    func testADeadSlotAndADecodeErrorAreIgnored() {
        var s = DieSummary()
        let r = s.update([("Tp01", 8.4), ("Tp02", 200), ("Tp03", .nan), ("Tp04", 55)], now: t0)
        XCTAssertEqual(r.peak, 55)
        XCTAssertEqual(r.cpuMean, 55)
    }

    func testAVanishedKeyIsHeldForTwelveSecondsAndThenDropped() {
        var s = DieSummary()
        _ = s.update([("Tp01", 90), ("Tp02", 50)], now: t0)
        XCTAssertEqual(s.update([("Tp02", 50)], now: t0.addingTimeInterval(10)).peak, 90)
        XCTAssertEqual(s.update([("Tp02", 50)], now: t0.addingTimeInterval(13)).peak, 50)
    }

    func testThereIsNoAveragingInTime() {
        var s = DieSummary()
        _ = s.update([("Tp01", 50)], now: t0)
        XCTAssertEqual(s.update([("Tp01", 90)], now: t0.addingTimeInterval(1)).peak, 90, "a rise must show at once")
    }

    func testNothingReadableIsAllNil() {
        var s = DieSummary()
        let r = s.update([], now: t0)
        XCTAssertNil(r.peak); XCTAssertNil(r.cpuMean); XCTAssertNil(r.gpuMean)
    }
}
