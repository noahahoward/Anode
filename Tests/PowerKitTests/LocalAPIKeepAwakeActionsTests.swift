import XCTest
@testable import AnodeApp
@testable import PowerKit

/// What a program may do to Keep Awake: Never Sleep on and off, never Always Stay Awake, and never anything to what the
/// person chose for the icon's own button, a relaunch included.
final class LocalAPIKeepAwakeActionsTests: XCTestCase {

    private var defaults: UserDefaults!
    private var suiteName: String!
    private var settings: Settings!
    private var lid: KeepAwakeTests.FakeLid!
    private var assertions: KeepAwakeTests.FakeAssertions!

    override func setUpWithError() throws {
        (defaults, suiteName) = try TestDefaults.make(owner: "LocalAPIKeepAwake", test: name)
        settings = Settings(defaults: defaults)
        settings.keepAwakeEnabled = true
        lid = KeepAwakeTests.FakeLid()
        assertions = KeepAwakeTests.FakeAssertions()
    }

    override func tearDownWithError() throws {
        TestDefaults.destroy(defaults, suiteName)
    }

    private func controller() -> KeepAwakeController {
        let core = KeepAwake(assertions: assertions, lid: lid, defaults: defaults)
        let dimmer = LidDimmer(lid: LidDimmerTests.FakeLidState(), backlight: LidDimmerTests.FakeBacklight(), defaults: defaults)
        let c = KeepAwakeController(settings: settings, defaults: defaults, core: core, dimmer: dimmer)
        c.log = { _ in }
        return c
    }

    private func code(_ o: LocalAPIOutcome) -> String? {
        if case .refused(let code, _) = o { return code }
        return nil
    }

    func testNeverSleepForAnHourStartsAndEndsInAnHour() throws {
        let c = controller()
        XCTAssertEqual(c.apiStartNeverSleep(minutes: 60), .done)
        XCTAssertEqual(c.core.session?.mode, .neverSleep)
        let ends = try XCTUnwrap(c.core.session?.endsAt)
        XCTAssertEqual(ends.timeIntervalSinceNow, 3600, accuracy: 5)
        XCTAssertTrue(assertions.held)
        XCTAssertEqual(c.apiState.mode, "never-sleep")
        XCTAssertTrue(c.apiState.startedByProgram)
    }

    func testStopEndsItAndStoppingWhenNothingRunsIsDone() {
        let c = controller()
        XCTAssertEqual(c.apiStop(), .done)
        XCTAssertEqual(c.apiStartNeverSleep(minutes: nil), .done)
        XCTAssertEqual(c.apiStop(), .done)
        XCTAssertNil(c.core.session)
        XCTAssertFalse(assertions.held)
    }

    func testAskingForTheStateItIsAlreadyInChangesNothing() {
        let c = controller()
        XCTAssertEqual(c.apiStartNeverSleep(minutes: nil), .done)
        let started = c.core.session?.started
        XCTAssertEqual(c.apiStartNeverSleep(minutes: nil), .done)
        XCTAssertEqual(c.core.session?.started, started)
    }

    func testTheModeAndDurationTheIconRemembersAreNotTouched() {
        let c = controller()
        c.mode = .alwaysAwake
        c.duration = .fourHours
        XCTAssertEqual(c.apiStartNeverSleep(minutes: 15), .done)
        XCTAssertEqual(c.mode, .alwaysAwake)
        XCTAssertEqual(c.duration, .fourHours)
    }

    func testAnAlwaysStayAwakeSessionIsNeitherChangedNorEnded() {
        let c = controller()
        c.begin(.alwaysAwake)
        XCTAssertEqual(c.core.session?.mode, .alwaysAwake)
        XCTAssertEqual(code(c.apiStartNeverSleep(minutes: 60)), "always_awake_running")
        XCTAssertEqual(code(c.apiStop()), "always_awake_running")
        XCTAssertEqual(c.core.session?.mode, .alwaysAwake)
        XCTAssertTrue(lid.disabled, "the lid setting is exactly as the person left it")
        XCTAssertEqual(c.apiState.mode, "always-awake")
        XCTAssertFalse(c.apiState.startedByProgram)
    }

    /// Putting the Mac's sleep setting back runs `sudo -n pmset`: not something a program may cause.
    func testALeftoverSleepSettingMeansNeitherStartNorStopRunsAnything() {
        let c = controller()
        XCTAssertEqual(c.apiStartNeverSleep(minutes: nil), .done)
        defaults.set(true, forKey: "keepAwake.weSetSleepDisabled")
        XCTAssertEqual(code(c.apiStop()), "always_awake_running")
        XCTAssertEqual(code(c.apiStartNeverSleep(minutes: 60)), "always_awake_running")
        XCTAssertEqual(c.core.session?.mode, .neverSleep, "still as it was")
        XCTAssertFalse(lid.disabled)
    }

    func testWithKeepAwakeOffInSettingsStartIsRefusedButStopIsDone() {
        settings.keepAwakeEnabled = false
        let c = controller()
        XCTAssertEqual(code(c.apiStartNeverSleep(minutes: 60)), "keep_awake_off")
        XCTAssertNil(c.core.session)
        XCTAssertEqual(c.apiStop(), .done)
    }

    func testAnAssertionThatMacOSRefusesIsReportedAndNothingChanges() {
        assertions.failNext = true
        let c = controller()
        XCTAssertEqual(code(c.apiStartNeverSleep(minutes: 60)), "keep_awake_failed")
        XCTAssertNil(c.core.session)
        XCTAssertFalse(c.apiState.startedByProgram)
    }

    /// The bug a review found: a saved session was resumed by writing its mode over the one the icon remembers.
    func testASessionAProgramStartedSurvivesARelaunchWithoutChangingWhatTheIconRemembers() {
        let first = controller()
        first.mode = .alwaysAwake
        XCTAssertEqual(first.apiStartNeverSleep(minutes: nil), .done)
        XCTAssertEqual(defaults.dictionary(forKey: KeepAwakeController.savedKey)?["origin"] as? String, "api")

        // The app quits and starts again over the same stored state.
        let second = controller()
        XCTAssertEqual(second.core.session?.mode, .neverSleep, "carried on")
        XCTAssertEqual(second.mode, .alwaysAwake, "the icon still remembers what the person chose")
        XCTAssertTrue(second.apiState.startedByProgram)
    }

    func testAMenuStartedSessionIsNotMarkedAsAPrograms() {
        let c = controller()
        c.begin(.neverSleep)
        XCTAssertFalse(c.apiState.startedByProgram)
        XCTAssertNil(defaults.dictionary(forKey: KeepAwakeController.savedKey)?["origin"])
    }
}
