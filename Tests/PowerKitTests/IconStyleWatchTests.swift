import XCTest
@testable import PowerKit

final class IconStyleWatchTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000_000)

    func testTheFirstLookOnlyRemembersTheStyle() {
        var watch = IconStyleWatch()
        XCTAssertFalse(watch.changed(now: t0) { "default" })
    }

    func testAChangedStyleIsReportedOnceAndTheSameStyleNever() {
        var watch = IconStyleWatch()
        _ = watch.changed(now: t0) { "default" }
        XCTAssertFalse(watch.changed(now: t0.addingTimeInterval(2)) { "default" })
        XCTAssertTrue(watch.changed(now: t0.addingTimeInterval(4)) { "tinted" })
        XCTAssertFalse(watch.changed(now: t0.addingTimeInterval(6)) { "tinted" })
    }

    func testItLooksAtMostOnceASecond() {
        var watch = IconStyleWatch()
        _ = watch.changed(now: t0) { "default" }
        var reads = 0
        XCTAssertFalse(watch.changed(now: t0.addingTimeInterval(0.4)) { reads += 1; return "tinted" })
        XCTAssertEqual(reads, 0)
        XCTAssertTrue(watch.changed(now: t0.addingTimeInterval(1.1)) { reads += 1; return "tinted" })
        XCTAssertEqual(reads, 1)
    }

    func testTheCurrentTokenNamesTheThemeAndTheTint() {
        let token = IconStyleWatch.currentToken()
        XCTAssertTrue(token.contains("AppleIconAppearanceTheme="))
        XCTAssertTrue(token.contains("AppleIconAppearanceTintColor="))
    }
}
