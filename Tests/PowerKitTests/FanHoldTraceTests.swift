import XCTest
@testable import PowerKit

final class FanHoldTraceTests: XCTestCase {

    private func look(sinceLast: TimeInterval? = 5, planned: TimeInterval? = 5) -> FanHoldTrace.Look {
        FanHoldTrace.Look(at: Date(timeIntervalSince1970: 2_000_000), sinceLast: sinceLast, planned: planned,
                          sensor: "cpuAverage", selectedC: 63.84, peakC: 68.8, cpuC: 63.84, gpuC: nil,
                          top: [(key: "Tp09", value: 68.8), (key: "Tp01", value: 61)], pressure: .fair,
                          outcome: "hold 12.5", note: "hold", wantedPercent: 14.2, next: 5)
    }

    func testALineSaysWhatTheHoldSawAndAnsweredAndWhyAndWhenItLooksNext() {
        let line = FanHoldTrace.line(look())
        for part in ["look", "dt=5.00", "sensor=cpuAverage", "sel=63.8", "peak=68.8", "cpu=63.8", "gpu=-",
                     "top=Tp09:68.8,Tp01:61.0", "pressure=fair", "want=14.2", "hold 12.5", "note=hold", "next=5s"] {
            XCTAssertTrue(line.contains(part), "\(part) in \(line)")
        }
        XCTAssertFalse(line.contains("LATE"))
        XCTAssertFalse(line.contains("\n"))
    }

    func testALateLookIsFlaggedAndAnOnTimeOrSlightlyLateOneIsNot() {
        XCTAssertNil(FanHoldTrace.lateBy(sinceLast: 5, planned: 5))
        XCTAssertNil(FanHoldTrace.lateBy(sinceLast: 6.5, planned: 5), "the loop's own leeway")
        XCTAssertNil(FanHoldTrace.lateBy(sinceLast: nil, planned: 5))
        XCTAssertEqual(FanHoldTrace.lateBy(sinceLast: 40, planned: 5)!, 35, accuracy: 0.001)
        XCTAssertTrue(FanHoldTrace.line(look(sinceLast: 40)).contains("LATE+35.0s"))
    }

    func testEventsCarryTheirWords() {
        let line = FanHoldTrace.event("wake", at: Date(timeIntervalSince1970: 2_000_000))
        XCTAssertTrue(line.hasSuffix(" event wake"), line)
    }

    func testTrimmingKeepsTheNewestWholeLines() {
        let line = String(repeating: "x", count: 99) + "\n"
        let data = Data(String(repeating: line, count: (FanHoldTrace.maxBytes / 100) + 50).utf8)
        let cut = FanHoldTrace.trimmed(data)
        XCTAssertLessThanOrEqual(cut.count, FanHoldTrace.keepBytes)
        XCTAssertGreaterThan(cut.count, FanHoldTrace.keepBytes - 200)
        XCTAssertEqual(cut.first, UInt8(ascii: "x"))
        XCTAssertEqual(cut.count % 100, 0, "whole lines only")
        XCTAssertEqual(FanHoldTrace.trimmed(Data("short\n".utf8)), Data("short\n".utf8))
    }
}
