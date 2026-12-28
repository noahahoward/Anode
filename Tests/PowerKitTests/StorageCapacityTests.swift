import XCTest
@testable import PowerKit

final class StorageCapacityTests: XCTestCase {
    func testADiskIsCountedInThousandsAsMacOSCountsIt() {
        XCTAssertEqual(MetricUnit.capacity(4_002_222_325_760), "4.00 TB")
        XCTAssertEqual(MetricUnit.capacity(13_836_230_656), "13.8 GB")
        XCTAssertEqual(MetricUnit.capacity(-1), "0 B")
    }
}
