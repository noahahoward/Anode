import XCTest
@testable import PowerKit

/// The per-chip limit a fan curve must be at full speed by: 90 °C everywhere, and never "no limit".
final class ChipThermalLimitsTests: XCTestCase {

    private let listed = [
        "Apple M1", "Apple M1 Pro", "Apple M1 Max", "Apple M1 Ultra",
        "Apple M2", "Apple M2 Pro", "Apple M2 Max", "Apple M2 Ultra",
        "Apple M3", "Apple M3 Pro", "Apple M3 Max", "Apple M3 Ultra",
        "Apple M4", "Apple M4 Pro", "Apple M4 Max",
        "Apple M5", "Apple M5 Pro", "Apple M5 Max", "Apple M5 Ultra",
        "Apple M6", "Apple A18 Pro",
    ]

    func testEveryListedChipResolvesToNinety() {
        for chip in listed {
            XCTAssertTrue(ChipThermalLimits.knownChips.contains(chip), "\(chip) is not in the table")
            XCTAssertEqual(ChipThermalLimits.fullSpeedByC(chip: chip), 90, "\(chip)")
        }
    }

    func testAnUnlistedOrEmptyChipIsNinety() {
        for chip in ["Apple M6 Max", "Apple M9 Ultra", "", "   ", "Intel(R) Core(TM) i9", "apple m3 max"] {
            XCTAssertEqual(ChipThermalLimits.fullSpeedByC(chip: chip), 90, "'\(chip)'")
        }
    }

    func testTheNameIsTrimmed() {
        XCTAssertEqual(ChipThermalLimits.fullSpeedByC(chip: "  Apple M5 Pro \n"), 90)
    }

    func testNoEntryIsAboveNinety() {
        XCTAssertEqual(ChipThermalLimits.defaultFullSpeedByC, 90)
        for chip in ChipThermalLimits.knownChips {
            XCTAssertLessThanOrEqual(ChipThermalLimits.fullSpeedByC(chip: chip), 90, chip)
        }
    }
}
