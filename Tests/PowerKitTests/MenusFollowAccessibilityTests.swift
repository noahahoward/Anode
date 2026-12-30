import XCTest
@testable import PowerKit
@testable import AnodeApp

/// The Sound and Battery menus follow Reduce Transparency (no glass, a solid panel), as macOS's own panels do.
final class MenusFollowAccessibilityTests: XCTestCase {

    override func tearDown() { DisplayAccessibility.override = nil; super.tearDown() }

    private var battery: BatteryMenuModel {
        BatteryMenuModel(powerSource: "Battery", modes: [.init(id: "automatic", title: "Automatic", isSelected: true)], energyApps: [])
    }

    private var sound: SoundMenuModel {
        SoundMenuModel.merge(outputs: [OutputDevice(id: "a", name: "Speakers", kind: .speakers)], defaultID: "a", volume: 0.5, muted: false,
                             batteries: [], apple: nil, expanded: nil)
    }

    func testTheBatteryMenuIsGlassByDefault_SolidUnderReduceTransparency() {
        let view = BatteryMenuContentView()
        DisplayAccessibility.override = DisplayAccessibility()
        view.apply(battery)
        XCTAssertFalse(view.isSolid)
        DisplayAccessibility.override = DisplayAccessibility(reduceTransparency: true)
        view.apply(battery)   // the same model: the change of setting is what draws it again
        XCTAssertTrue(view.isSolid)
        DisplayAccessibility.override = DisplayAccessibility()
        view.apply(battery)
        XCTAssertFalse(view.isSolid, "and back when it is turned off")
    }

    func testTheSoundMenuIsGlassByDefault_SolidUnderReduceTransparency() {
        let view = SoundMenuContentView()
        DisplayAccessibility.override = DisplayAccessibility()
        view.apply(sound)
        XCTAssertFalse(view.isSolid)
        DisplayAccessibility.override = DisplayAccessibility(reduceTransparency: true)
        view.apply(sound)
        XCTAssertTrue(view.isSolid)
        DisplayAccessibility.override = DisplayAccessibility()
        view.apply(sound)
        XCTAssertFalse(view.isSolid)
    }

    func testTheOtherTwoSettingsDoNotMakeThePanelSolid() {
        let view = BatteryMenuContentView()
        DisplayAccessibility.override = DisplayAccessibility(increaseContrast: true, reduceMotion: true)
        view.apply(battery)
        XCTAssertFalse(view.isSolid)
    }

    // ── Pressing an app of the energy list ──────────────────────────────────

    private func descendants(of view: NSView) -> [NSView] { view.subviews + view.subviews.flatMap { descendants(of: $0) } }

    /// The true charge stands beside the title, smaller and on its baseline, and follows the battery while the menu is open.
    func testTheTrueChargeStandsBesideTheTitleAndFollowsTheBattery() throws {
        let view = BatteryMenuContentView()
        func labels() -> [NSTextField] { descendants(of: view).compactMap { $0 as? NSTextField } }
        func trueCharge() -> NSTextField? { labels().first { $0.stringValue.hasSuffix("True Batt") } }
        var model = battery
        model.trueCharge = nil
        view.apply(model)
        XCTAssertNil(trueCharge(), "nothing is shown when the gauge does not say")
        model.trueCharge = 97
        view.apply(model)
        let label = try XCTUnwrap(trueCharge())
        XCTAssertEqual(label.stringValue, "97% True Batt")
        let title = try XCTUnwrap(labels().first { $0.stringValue == "Battery" })
        XCTAssertLessThan(try XCTUnwrap(label.font).pointSize, try XCTUnwrap(title.font).pointSize)
        XCTAssertEqual(label.frame.minY + label.firstBaselineOffsetFromTop, title.frame.minY + title.firstBaselineOffsetFromTop, accuracy: 0.01)
        XCTAssertGreaterThan(label.frame.minX, title.frame.minX + title.intrinsicContentSize.width)
        XCTAssertNotEqual(label.textColor, title.textColor)
        model.trueCharge = 96
        view.apply(model)
        XCTAssertEqual(trueCharge()?.stringValue, "96% True Batt")
    }

    /// The row's press (a click, or VoiceOver's) reaches the controller with the app's name.
    func testPressingAnEnergyAppRowOpensTheLedgerOnThatApp() throws {
        let (defaults, suite) = try TestDefaults.make(owner: "BatteryMenuView", test: name)
        defer { TestDefaults.destroy(defaults, suite) }
        var opened: [String] = []
        let controller = BatteryMenuController(settings: Settings(defaults: defaults), driver: SoundMenuControllerTests.FakeDriver(),
                                               accessibility: { true }, presenter: BatteryMenuControllerTests.FakePresenter(),
                                               native: SoundMenuControllerTests.FakeNative(), pollInterval: 0, followUpDelay: 0,
                                               openLedger: { opened.append($0) })
        let view = BatteryMenuContentView()
        view.controller = controller
        var model = battery
        model.energyApps = [.init(name: "Safari", stats: nil), .init(name: "Mail", stats: nil)]
        view.apply(model)
        let rows = descendants(of: view).compactMap { $0 as? EnergyAppRow }
        XCTAssertEqual(rows.count, 2)
        XCTAssertTrue(rows[1].accessibilityPerformPress())
        XCTAssertEqual(opened, ["Mail"])
    }
}
