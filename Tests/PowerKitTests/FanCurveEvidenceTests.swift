import XCTest
@testable import PowerKit

final class FanCurveEvidenceTests: XCTestCase {

    func testTheLineNamesTheChipTheHottestDieTheStateAndTheTime() {
        let line = FanCurveEvidence.line(chip: "Apple M5 Pro", peakDieC: 96.46, pressure: .serious,
                                         at: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(line, "1970-01-01T00:00:00Z chip=Apple M5 Pro peakDie=96.5C thermalState=serious")
    }

    func testAMissingReadingAndAnEmptyChipAreSaidPlainly() {
        let line = FanCurveEvidence.line(chip: "", peakDieC: nil, pressure: .fair, at: Date(timeIntervalSince1970: 0))
        XCTAssertTrue(line.contains("peakDie=unknown"))
        XCTAssertTrue(line.contains("unknown chip"))
        XCTAssertFalse(line.contains("\n"))
    }
}
