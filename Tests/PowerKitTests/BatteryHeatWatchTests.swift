import XCTest
@testable import PowerKit

final class BatteryHeatWatchTests: XCTestCase {

    func testCrossingTheLineIsOneChangeAndStayingAboveItIsNone() {
        var w = BatteryHeatWatch()
        XCTAssertNil(w.look(temperature: 39.9, threshold: 40))
        XCTAssertEqual(w.look(temperature: 40.0, threshold: 40), .hot(40.0))
        XCTAssertNil(w.look(temperature: 41.5, threshold: 40))
        XCTAssertTrue(w.isHot)
    }

    func testItCoolsOnlyWellUnderTheLineSoAHoveringPackDoesNotChatter() {
        var w = BatteryHeatWatch()
        _ = w.look(temperature: 41, threshold: 40)
        XCTAssertNil(w.look(temperature: 38.5, threshold: 40), "still within the 2 °C band")
        XCTAssertEqual(w.look(temperature: 37.9, threshold: 40), .cooled(37.9))
        XCTAssertFalse(w.isHot)
    }

    func testAnUnreadableTemperatureChangesNothing() {
        var w = BatteryHeatWatch()
        _ = w.look(temperature: 42, threshold: 40)
        XCTAssertNil(w.look(temperature: nil, threshold: 40))
        XCTAssertNil(w.look(temperature: .nan, threshold: 40))
        XCTAssertTrue(w.isHot)
    }

    func testTheWordsSayWhetherAnodeIsHoldingTheCharge() {
        let hot = BatteryHeatWatch.Change.hot(41.2)
        XCTAssertTrue(BatteryHeatWatch.words(hot, threshold: 40, pauseWhenHot: true, onAC: true, percent: 55)
            .contains("Pause When Hot holds the charge now"))
        let off = BatteryHeatWatch.words(hot, threshold: 40, pauseWhenHot: false, onAC: true, percent: 55)
        XCTAssertTrue(off.contains("Pause When Hot is off"))
        XCTAssertTrue(off.contains("41.2 °C at 55%"))
        XCTAssertTrue(BatteryHeatWatch.words(hot, threshold: 40, pauseWhenHot: false, onAC: false, percent: nil)
            .contains("on battery"))
    }

    // macOS's own word (ChargeStateWatch)

    func testAReasonChangeOnTheChargerIsSaidOnceAndOffTheChargerNothingIs() {
        var w = ChargeStateWatch()
        XCTAssertEqual(w.look(onAC: true, reason: 0, thermallyLimited: 0), [])
        XCTAssertEqual(w.look(onAC: true, reason: 128, thermallyLimited: 0).count, 1)
        XCTAssertEqual(w.look(onAC: true, reason: 128, thermallyLimited: 0), [])
        // Unplugged: the reading keeps its old value and must not be read as a change.
        XCTAssertEqual(w.look(onAC: false, reason: 128, thermallyLimited: 0), [])
        // Plugged in again with the stale value: said as the state on arrival, once.
        XCTAssertEqual(w.look(onAC: true, reason: 128, thermallyLimited: 0).count, 1)
        XCTAssertTrue(w.look(onAC: true, reason: 0, thermallyLimited: 0)[0].contains("charging again"))
    }

    func testARisingThermalCounterOnTheChargerIsHeat() {
        var w = ChargeStateWatch()
        XCTAssertEqual(w.look(onAC: true, reason: 0, thermallyLimited: 5), [], "the first look has nothing to compare with")
        XCTAssertEqual(w.look(onAC: true, reason: 0, thermallyLimited: 5), [])
        let said = w.look(onAC: true, reason: 0, thermallyLimited: 9)
        XCTAssertEqual(said.count, 1)
        XCTAssertTrue(said[0].contains("from 5 to 9"))
    }
}
