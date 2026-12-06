import XCTest
@testable import PowerKit

/// The local API's two switches: both off until the owner turns them on, stored under the names an update must never
/// change, and read back as off whatever else is found on disk.
final class LocalAPISettingsTests: XCTestCase {

    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUpWithError() throws {
        (defaults, suiteName) = try TestDefaults.make(owner: "LocalAPISettings", test: name)
    }

    override func tearDownWithError() throws { TestDefaults.destroy(defaults, suiteName) }

    func testBothSwitchesAreOffByDefault() {
        let s = Settings(defaults: defaults)
        XCTAssertFalse(s.localAPIChangesAllowed)
        XCTAssertFalse(s.localAPIWebEnabled)
    }

    func testASwitchRoundTripsAndASecondSettingsReadsIt() {
        let s = Settings(defaults: defaults)
        s.localAPIChangesAllowed = true
        s.localAPIWebEnabled = true
        let other = Settings(defaults: defaults)
        XCTAssertTrue(other.localAPIChangesAllowed)
        XCTAssertTrue(other.localAPIWebEnabled)
        s.localAPIChangesAllowed = false
        XCTAssertFalse(Settings(defaults: defaults).localAPIChangesAllowed)
        XCTAssertTrue(Settings(defaults: defaults).localAPIWebEnabled)
    }

    /// The storage names are spelled out: a rename would turn the owner's choice back to the default.
    func testStoredNamesAreFrozen() {
        let s = Settings(defaults: defaults)
        s.localAPIChangesAllowed = true
        s.localAPIWebEnabled = true
        XCTAssertEqual(defaults.object(forKey: "anode.localAPIChangesAllowed") as? Bool, true)
        XCTAssertEqual(defaults.object(forKey: "anode.localAPIWebEnabled") as? Bool, true)
    }

    func testAStringOrNumberOnDiskReadsAsOff() {
        defaults.set("yes", forKey: "anode.localAPIChangesAllowed")
        defaults.set(7, forKey: "anode.localAPIWebEnabled")
        let s = Settings(defaults: defaults)
        XCTAssertFalse(s.localAPIChangesAllowed)
        XCTAssertFalse(s.localAPIWebEnabled)
    }

    func testObserversFireOnceOnARealChangeAndNotOnARepeat() {
        let s = Settings(defaults: defaults)
        var fired = 0
        let token = s.observe(Settings.Key.localAPIChangesAllowed) { fired += 1 }
        s.localAPIChangesAllowed = true
        s.localAPIChangesAllowed = true
        XCTAssertEqual(fired, 1)
        withExtendedLifetime(token) {}
    }

    func testStoredValuesDropsThePrefixAndOtherKeys() {
        defaults.set(5, forKey: "anode.x")
        defaults.set(9, forKey: "somethingElse")
        let stored = Settings(defaults: defaults).storedValues()
        XCTAssertEqual(stored["x"] as? Int, 5)
        XCTAssertNil(stored["somethingElse"])
        XCTAssertNil(stored["anode.x"])
    }
}
