import XCTest
@testable import PowerKit

final class TaskbarSearchTests: XCTestCase {
    private func entry(enabled: Bool, code: Int, mods: Int) -> [String: Any] {
        ["enabled": enabled, "value": ["parameters": [65535, code, mods], "type": "standard"]]
    }

    func testNoTableIsCommandSpace() {
        XCTAssertEqual(SearchHotKey.resolve(nil), .standard)
        XCTAssertEqual(SearchHotKey.resolve(nil)?.keyCode, 49)
    }

    func testNoEntryForSpotlightIsCommandSpace() {
        XCTAssertEqual(SearchHotKey.resolve(["12": [:]]), .standard)
    }

    func testAChangedShortcutIsUsed() {
        let table: [String: Any] = ["64": entry(enabled: true, code: 40, mods: 1_572_864)]
        XCTAssertEqual(SearchHotKey.resolve(table), SearchHotKey(keyCode: 40, modifiers: 1_572_864))
    }

    func testSpotlightOffFallsToTheFinderSearchShortcut() {
        let table: [String: Any] = ["64": entry(enabled: false, code: 49, mods: 1_048_576),
                                    "65": entry(enabled: true, code: 49, mods: 1_572_864)]
        XCTAssertEqual(SearchHotKey.resolve(table)?.modifiers, 1_572_864)
    }

    func testBothOffIsNoKey() {
        let table: [String: Any] = ["64": entry(enabled: false, code: 49, mods: 1_048_576),
                                    "65": entry(enabled: false, code: 49, mods: 1_572_864)]
        XCTAssertNil(SearchHotKey.resolve(table))
    }

    func testAnEntryWithoutParametersIsSkippedNotACrash() {
        let table: [String: Any] = ["64": ["enabled": true], "65": entry(enabled: true, code: 49, mods: 1_572_864)]
        XCTAssertEqual(SearchHotKey.resolve(table)?.modifiers, 1_572_864)
    }

    func testTrashIsFullOnlyAboveTheEmptyDirectorySize() {
        XCTAssertFalse(TaskbarTrash.isFull(directorySize: 64))
        XCTAssertTrue(TaskbarTrash.isFull(directorySize: 96))
        XCTAssertEqual(TaskbarTrash.symbolName(isFull: false), "trash")
        XCTAssertEqual(TaskbarTrash.symbolName(isFull: true), "trash.fill")
    }
}

final class TaskbarBadgeTests: XCTestCase {
    func testSmallCountsAreShownWhole() {
        XCTAssertEqual(TaskbarBadge.text("2"), "2")
        XCTAssertEqual(TaskbarBadge.text("99"), "99")
        XCTAssertEqual(TaskbarBadge.text("999"), "999")
    }

    func testLongCountsAreShortenedNeverCutMidNumber() {
        XCTAssertEqual(TaskbarBadge.text("1,234"), "1.2k")
        XCTAssertEqual(TaskbarBadge.text("2,000"), "2k")
        XCTAssertEqual(TaskbarBadge.text("12,345"), "12k")
        XCTAssertEqual(TaskbarBadge.text("123456"), "99k+")
    }

    func testWordsAndDotsAreKeptShortAndEmptyStaysEmpty() {
        XCTAssertEqual(TaskbarBadge.text("•"), "•")
        XCTAssertEqual(TaskbarBadge.text("Newer"), "New")
        XCTAssertEqual(TaskbarBadge.text(""), "")
    }
}
