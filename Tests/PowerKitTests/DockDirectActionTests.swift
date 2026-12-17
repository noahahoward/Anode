import XCTest
@testable import PowerKit

final class DockDirectActionTests: XCTestCase {
    /// The menu the real Dock showed for a running browser (read from the real Dock).
    private func menu() -> DockMenuNode {
        DockMenuNode(title: "Brave Browser", children: [
            DockMenuNode(title: "Portainer"),                                                      // 0
            DockMenuNode(title: "", isEnabled: false),                                             // 1
            DockMenuNode(title: "New Window"),                                                     // 2
            DockMenuNode(title: "Options", children: [                                             // 3
                DockMenuNode(title: "Keep in Dock"),
                DockMenuNode(title: "Open at Login"),
                DockMenuNode(title: "Show in Finder"),
            ]),
            DockMenuNode(title: "Show All Windows"),                                               // 4
            DockMenuNode(title: "Hide"),                                                           // 5
            DockMenuNode(title: "Hide Others"),                                                    // 6
            DockMenuNode(title: "Quit"),                                                           // 7
            DockMenuNode(title: "Force Quit"),                                                     // 8
        ])
    }

    func testTheStandardEntriesAreCarriedOutDirectly() {
        XCTAssertEqual(DockDirectAction.resolve(menu: menu(), path: [5]), .hide)
        XCTAssertEqual(DockDirectAction.resolve(menu: menu(), path: [6]), .hideOthers)
        XCTAssertEqual(DockDirectAction.resolve(menu: menu(), path: [7]), .quit)
        XCTAssertEqual(DockDirectAction.resolve(menu: menu(), path: [8]), .forceQuit)
        XCTAssertEqual(DockDirectAction.resolve(menu: menu(), path: [3, 2]), .showInFinder)
    }

    func testAnAppsOwnEntriesStillGoThroughTheRealMenu() {
        XCTAssertNil(DockDirectAction.resolve(menu: menu(), path: [2]))      // the app's own New Window
        XCTAssertNil(DockDirectAction.resolve(menu: menu(), path: [3, 1]))   // Open at Login
        XCTAssertNil(DockDirectAction.resolve(menu: menu(), path: [4]))      // Show All Windows
    }

    func testAnEntryWithTheRightNameInTheWrongPlaceIsNotDirect() {
        var m = menu()
        // An app's own "Quit" inside a submenu, or a "Show in Finder" outside Options, is that app's, not the Dock's.
        m.children[3].children.append(DockMenuNode(title: "Quit"))
        XCTAssertNil(DockDirectAction.resolve(menu: m, path: [3, 3]))
        m.children.append(DockMenuNode(title: "Show in Finder"))
        XCTAssertNil(DockDirectAction.resolve(menu: m, path: [9]))
    }

    func testADisabledEntryOrAPathOutsideTheMenuIsNotDirect() {
        var m = menu()
        m.children[7].isEnabled = false
        XCTAssertNil(DockDirectAction.resolve(menu: m, path: [7]))
        XCTAssertNil(DockDirectAction.resolve(menu: m, path: [40]))
        XCTAssertNil(DockDirectAction.resolve(menu: m, path: []))
    }

    func testKeepAndRemoveFromDockChangeThePinnedList() {
        var m = menu()
        XCTAssertEqual(DockDirectAction.resolve(menu: m, path: [3, 0]), .pin)      // not ticked: keeping it pins it
        m.children[3].children[0].isChecked = true
        XCTAssertEqual(DockDirectAction.resolve(menu: m, path: [3, 0]), .unpin)    // ticked: choosing it un-pins
        m.children[3].children[0] = DockMenuNode(title: "Remove from Dock")
        XCTAssertEqual(DockDirectAction.resolve(menu: m, path: [3, 0]), .unpin)
    }

    func testAWindowAboveTheFirstSeparatorIsRaisedDirectlyButNothingBelowIt() {
        XCTAssertEqual(DockDirectAction.resolve(menu: menu(), path: [0]), .raiseWindow(title: "Portainer"))
        XCTAssertNil(DockDirectAction.resolve(menu: menu(), path: [4]))   // Show All Windows is below the separator
    }

    func testOpenOnAnAppThatIsNotRunningIsDirect() {
        let m = DockMenuNode(title: "Calculator", children: [
            DockMenuNode(title: "Open"), DockMenuNode(title: "Options", children: [DockMenuNode(title: "Keep in Dock", isChecked: true)]),
        ])
        XCTAssertEqual(DockDirectAction.resolve(menu: m, path: [0]), .open)
    }
}
