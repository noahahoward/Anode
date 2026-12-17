import XCTest
@testable import PowerKit

final class DockStackTests: XCTestCase {
    func testAFanHoldsElevenItemsThenAMoreTile() {
        let c = DockStackFan.contents(count: 61)
        XCTAssertEqual(c.count, 12)
        XCTAssertEqual(c.last, .more(remaining: 50))
        XCTAssertEqual(c.first, .item(0))
    }

    func testAFewItemsAreFollowedByOpenInFinder() {
        let c = DockStackFan.contents(count: 5)
        XCTAssertEqual(c.count, 6)
        XCTAssertEqual(c.last, .more(remaining: 0))
        XCTAssertEqual(DockStackFan.contents(count: 11).count, 12)
        XCTAssertEqual(DockStackFan.contents(count: 11).last, .more(remaining: 0))
        XCTAssertEqual(DockStackFan.contents(count: 12).last, .more(remaining: 1))
    }

    func testAnEmptyFolderStillOffersOpenInFinder() {
        XCTAssertEqual(DockStackFan.contents(count: 0), [.more(remaining: 0)])
    }

    func testSmallScreensCutTheFanShort() {
        XCTAssertEqual(DockStackFan.contents(count: 61, room: 5).count, 5)
    }

    func testTheFanFollowsTheMeasuredCurve() {
        // tile 80.5, tile centre 1594.7, shelf top 1169 - 1059 = 110 (AppKit): first icon 65 pt, 3 pt above the shelf, the 12th 78 pt.
        let s = DockStackFan.slots(DockStackFan.contents(count: 61), tile: 80.5, tileCenterX: 1594.7, shelfTop: 110, bendsRight: true)
        XCTAssertEqual(s[0].rect.width, 65, accuracy: 0.6)
        XCTAssertEqual(s[0].rect.minY, 113, accuracy: 0.01)
        XCTAssertEqual(s[11].rect.width, 78, accuracy: 0.8)
        XCTAssertEqual(s[1].rect.midY - s[0].rect.midY, 64.05, accuracy: 0.6)
        // measured icon centres: 1596.5 for the first and 1702 for the twelfth
        XCTAssertEqual(s[0].rect.midX, 1596.5, accuracy: 0.8)
        XCTAssertEqual(s[11].rect.midX, 1702, accuracy: 2)
        XCTAssertEqual(s[11].angle, 14.9 * .pi / 180, accuracy: 0.03)
        XCTAssertEqual(s[0].angle, 0.032, accuracy: 0.01)
    }

    func testTheFanBendsTheOtherWayOnTheLeft() {
        let s = DockStackFan.slots(DockStackFan.contents(count: 20), tile: 64, tileCenterX: 300, shelfTop: 100, bendsRight: false)
        XCTAssertLessThan(s[11].rect.midX, s[0].rect.midX)
        XCTAssertLessThan(s[11].angle, 0)
    }

    func testTheGridIsMeasuredFor61Items() {
        let m = DockStackGrid.metrics(count: 61, availableHeight: 1000)
        XCTAssertEqual(m.columns, 8)
        XCTAssertEqual(m.visibleRows, 6)
        XCTAssertEqual(m.rows, 8)
        XCTAssertEqual(m.size, CGSize(width: 1058, height: 822))
    }

    func testAShortScreenShrinksTheGridsRows() {
        XCTAssertEqual(DockStackGrid.metrics(count: 61, availableHeight: 400).visibleRows, 2)
        XCTAssertEqual(DockStackGrid.metrics(count: 3, availableHeight: 1000).columns, 3)
    }

    func testTheGridStaysInsideTheScreen() {
        let screen = CGRect(x: 0, y: 0, width: 1800, height: 1169)
        XCTAssertEqual(DockStackGrid.originX(tileCenterX: 1594, width: 1058, screen: screen), 1800 - 30 - 1058)
        XCTAssertEqual(DockStackGrid.originX(tileCenterX: 100, width: 1058, screen: screen), 30)
        XCTAssertEqual(DockStackGrid.originX(tileCenterX: 900, width: 400, screen: screen), 700)
    }

    func testSettingsAreReadFromTheDocksOwnEntry() {
        let entry = TaskbarReorder.entry(for: URL(fileURLWithPath: "/tmp/Test"), label: "Test", isFolder: true)
        var tile = entry["tile-data"] as! [String: Any]
        tile["showas"] = 2; tile["arrangement"] = 3; tile["displayas"] = 1
        let s = DockStackSettings.read(others: [["tile-data": tile]], folder: URL(fileURLWithPath: "/tmp/Test"))
        XCTAssertEqual(s, DockStackSettings(showAs: 2, displayAsFolder: true, arrangement: 3))
        XCTAssertEqual(DockStackSettings.read(others: [], folder: URL(fileURLWithPath: "/tmp/Test")), DockStackSettings())
    }

    func testAutomaticIsAFanForAFewAndAGridForMany() {
        XCTAssertEqual(DockStackSettings(showAs: 0).style(itemCount: 4), .fan)
        XCTAssertEqual(DockStackSettings(showAs: 0).style(itemCount: 40), .grid)
        XCTAssertEqual(DockStackSettings(showAs: 3).style(itemCount: 4), .list)
    }

    func testSortingByNameDateAndKind() {
        let old = Date(timeIntervalSince1970: 100), new = Date(timeIntervalSince1970: 500)
        let e = [DockStackEntry(name: "b", added: old, kind: "PDF"), DockStackEntry(name: "a", added: new, kind: "Text"), DockStackEntry(name: "c", added: new, kind: "PDF")]
        XCTAssertEqual(DockStackSort.sorted(e, arrangement: 1).map(\.name), ["a", "b", "c"])
        XCTAssertEqual(DockStackSort.sorted(e, arrangement: 2).map(\.name), ["a", "c", "b"])
        XCTAssertEqual(DockStackSort.sorted(e, arrangement: 5).map(\.name), ["b", "c", "a"])
    }
}
