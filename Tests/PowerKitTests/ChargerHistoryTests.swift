import XCTest
@testable import PowerKit

/// The charger columns on the history row, and the stretches on the charger read back from them.
final class ChargerHistoryStoreTests: XCTestCase {

    private var dir: URL!
    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("charger-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    func testTheChargerColumnsRoundTrip() throws {
        let s = try XCTUnwrap(HistoryStore(path: dir.appendingPathComponent("h.sqlite")))
        let t0 = Date().addingTimeInterval(-600)
        s.record(apps: [], measured_W: 19, attributed_W: nil, residual_W: nil, onBattery: false, socPercent: 22,
                 charger: .init(inputW: 16.99, ratedW: 18, batteryW: -2.5, lidClosed: true), interval: 2, at: t0)
        let p = try XCTUnwrap(s.chargerSeries(since: t0.addingTimeInterval(-1), until: t0.addingTimeInterval(1)).first)
        XCTAssertEqual(p.inputW!, 16.99, accuracy: 1e-9)
        XCTAssertEqual(p.ratedW!, 18, accuracy: 1e-9)
        XCTAssertEqual(p.batteryW!, -2.5, accuracy: 1e-9)
        XCTAssertEqual(p.lidClosed!, 1, accuracy: 1e-9)
        XCTAssertEqual(p.systemW!, 19, accuracy: 1e-9)
        XCTAssertEqual(p.socPercent!, 22, accuracy: 1e-9)
        XCTAssertFalse(p.onBattery)
    }

    /// A 240 W charger is a real charger, not an implausible reading; past 500 W it is.
    func testA240WChargerIsKeptAndANonsenseOneIsNot() throws {
        let s = try XCTUnwrap(HistoryStore(path: dir.appendingPathComponent("h.sqlite")))
        let t0 = Date().addingTimeInterval(-600)
        s.record(apps: [], measured_W: 20, attributed_W: nil, residual_W: nil, onBattery: false,
                 charger: .init(inputW: 900, ratedW: 240), interval: 2, at: t0)
        let p = try XCTUnwrap(s.chargerSeries(since: t0.addingTimeInterval(-1), until: t0.addingTimeInterval(1)).first)
        XCTAssertEqual(p.ratedW!, 240, accuracy: 1e-9)
        XCTAssertNil(p.inputW)
    }

    /// Rows written without a charger (the default, and every row from before this build) read back as nil.
    func testRowsWithoutTheChargerReadBackAsNil() throws {
        let s = try XCTUnwrap(HistoryStore(path: dir.appendingPathComponent("h.sqlite")))
        let t0 = Date().addingTimeInterval(-600)
        s.record(apps: [], measured_W: 8, attributed_W: nil, residual_W: nil, onBattery: true, socPercent: 50,
                 interval: 2, at: t0)
        let p = try XCTUnwrap(s.chargerSeries(since: t0.addingTimeInterval(-1), until: t0.addingTimeInterval(1)).first)
        XCTAssertNil(p.inputW)
        XCTAssertNil(p.ratedW)
        XCTAssertNil(p.lidClosed)
        XCTAssertTrue(p.onBattery)
    }

    /// From a battery reading: the charger only with the cable in, and a 0 input (not measured yet) is no input.
    func testTheChargerFromABatteryReading() {
        var b = Battery.State(percent: 40, isCharging: true, onAC: true, cycleCount: 100, voltage_mV: 12_000,
                              amperage_mA: 1000, remainingCapacity_mAh: 2000, timeRemaining_min: nil)
        b.adapterPresent = true
        b.adapterInput_mW = 85_900
        b.adapterWatts = 100
        let c = HistoryStore.Charger(b, lidClosed: false)
        XCTAssertEqual(c.inputW!, 85.9, accuracy: 1e-9)
        XCTAssertEqual(c.ratedW, 100)
        XCTAssertEqual(c.batteryW!, 12, accuracy: 1e-9)
        XCTAssertEqual(c.lidClosed, false)
        b.adapterInput_mW = 0
        XCTAssertNil(HistoryStore.Charger(b, lidClosed: nil).inputW)
        let off = Battery.State(percent: 40, isCharging: false, onAC: false, cycleCount: 100, voltage_mV: 12_000,
                                amperage_mA: -1000, remainingCapacity_mAh: 2000, timeRemaining_min: nil)
        XCTAssertNil(HistoryStore.Charger(off, lidClosed: nil).inputW)
        XCTAssertNil(HistoryStore.Charger(off, lidClosed: nil).ratedW)
    }
}

final class ChargerSessionsTests: XCTestCase {

    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func point(_ minute: Double, ac: Bool = true, soc: Double = 50, input: Double? = 17, rated: Double? = 18,
                       battery: Double? = -2, lid: Double? = 1, system: Double? = 19) -> HistoryStore.ChargerPoint {
        HistoryStore.ChargerPoint(time: t0.addingTimeInterval(minute * 60), seconds: 60, onBattery: !ac,
                                  socPercent: soc, inputW: input, ratedW: rated, batteryW: battery,
                                  lidClosed: lid, systemW: system)
    }

    func testOneStretchOnAWeakCharger() throws {
        let points = (0..<60).map { point(Double($0), soc: 22 - Double($0) / 5) }
        let s = try XCTUnwrap(ChargerSessions.sessions(points, now: t0.addingTimeInterval(4 * 3600)).first)
        XCTAssertEqual(s.ratedW, 18)
        XCTAssertEqual(s.inputW!, 17, accuracy: 1e-9)
        XCTAssertEqual(s.socStart!, 22, accuracy: 1e-9)
        XCTAssertEqual(s.socEnd!, 22 - 59.0 / 5, accuracy: 1e-9)
        XCTAssertEqual(s.losingSeconds, 3600, accuracy: 1e-9)
        XCTAssertEqual(s.lidClosedSeconds, 3600, accuracy: 1e-9)
        XCTAssertFalse(s.ongoing)
        let line = ChargerSessions.line(s) { d in "T+\(Int(d.timeIntervalSince(self.t0) / 60))" }
        XCTAssertEqual(line, "T+0 – T+60 (1 h) · rated 18 W, gave 17.0 W, the Mac used 19.0 W · 22% → 10% · "
                       + "losing charge 1 h · lid shut 1 h")
    }

    func testAnUnplugOrAGapEndsAStretch() {
        let points = [point(0), point(1), point(2, ac: false), point(3), point(30)]
        let s = ChargerSessions.sessions(points, now: t0.addingTimeInterval(31 * 60))
        XCTAssertEqual(s.count, 3)
        XCTAssertTrue(s[2].ongoing, "still on the charger at the last bucket")
        XCTAssertFalse(s[0].ongoing)
    }

    func testTheRatingIsTheOneHeldLongest() throws {
        let points = [point(0, rated: 100), point(1, rated: 18), point(2, rated: 18)]
        XCTAssertEqual(try XCTUnwrap(ChargerSessions.sessions(points).first).ratedW, 18)
    }

    func testDurations() {
        XCTAssertEqual(ChargerSessions.duration(20), "under a minute")
        XCTAssertEqual(ChargerSessions.duration(42 * 60), "42 min")
        XCTAssertEqual(ChargerSessions.duration(376 * 60), "6 h 16 min")
        XCTAssertEqual(ChargerSessions.duration(7200), "2 h")
    }
}
