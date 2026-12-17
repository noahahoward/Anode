# Hide apps from the Dock Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A Beta Features switch that makes the Dock show only pinned apps (every other open app disappears and frees its space), a Hide action for pinned apps, and a small button beside the Dock that lists hidden apps and brings them back.

**Architecture:** A pure engine in PowerKit (`DockHideEngine`) edits the Dock's `static-only` and `persistent-apps` through two small protocols (`DockPrefsStore`, `DockHideRecordStore`) and records everything it changes BEFORE changing it, so a crash can always be undone. The app side supplies the live stores, a menu model + `NSMenu`, a borderless button panel that follows the Dock strip, the Beta Features section, and the launch / quit / uninstall hooks.

**Tech Stack:** Swift, AppKit, CFPreferences (`com.apple.dock`), Accessibility (existing Dock list reading in `DockPreviews.swift`), XCTest.

**Spec:** `docs/superpowers/specs/2026-12-16-dock-hide-apps-design.md`

## Global Constraints

- Beta Features section, **off by default**; an update never changes a setting the person already has (`dockHideEnabled` default false, stored name frozen: `anode.dockHideEnabled`).
- No sudo and no helper in the base app. Only `com.apple.dock` preferences and a Dock restart (`/usr/bin/killall Dock`).
- Every change to the Dock is recorded (key `anode.dockHideRecord` in `UserDefaults.standard`, the `dev.anode.app` domain, as `DockHideRecord` JSON) BEFORE the Dock is touched, and cleared only AFTER it is put back.
- On quit Anode restores the Dock; at launch it re-applies when the setting is on, and restores when a record exists but the setting is off (crash recovery). Uninstall restores too.
- The sandboxed test copy (`AppSandbox.isOn`) must never read-write the real Dock: the runtime builds nothing there.
- No tester names or words like "friend" in any commit, comment or test.
- **Test rule from CLAUDE.md:** tests are WRITTEN with each task but NOT RUN until the owner says push. "Verify" steps below are `swift build --build-tests` (compiles) only. One `./test.sh --full` at the end.
- Subagents only edit; they never run `swift build`, `swift test` or `./test.sh`. The one combined build is run by the person coordinating, once, after merging.
- Idle cost must be near zero: no timer faster than 1 s, and none at all while the feature is off.

## Review Focus

- Anode killed (kill -9) while on: next launch must leave the pinned list and `static-only` exactly as before (setting off) or leave them applied without double-recording (setting on). Test: engine `recover()` with a record present.
- A pinned tile whose app has since been deleted: restoring must skip it, not put a question-mark icon in the Dock. Test: `disable()` with `exists` returning false.
- `persistent-apps` holds tiles that are not apps (spacers, folders, no `bundle-identifier`): indexes must still round-trip. Test in `DockTilesTests`.
- `static-only` or `persistent-apps` changed by hand while on: the section says so and Anode does not fight it. Test: `engine.drift` reports it.
- Dock on the left or right edge, and a second display: button stays on screen, past the Dock's end. Test: `DockHideButtonPlacement`.
- Auto-hiding Dock: the button hides with the Dock strip (strip off screen => button hidden).

## File Structure

- Create `Sources/PowerKit/DockTiles.swift`: pure tile-dictionary helpers.
- Create `Sources/PowerKit/DockHideRecord.swift`: the Codable record.
- Create `Sources/PowerKit/DockHideEngine.swift`: protocols + engine.
- Modify `Sources/PowerKit/Settings.swift`: `dockHideEnabled` (six places, copy `localAPIWebEnabled`).
- Create `Sources/AnodeApp/DockHideLive.swift`: `LiveDockPrefs`, `DefaultsDockHideRecords`.
- Create `Sources/AnodeApp/DockHideMenu.swift`: `DockHideMenuModel` + `NSMenu` builder.
- Create `Sources/AnodeApp/DockHideButton.swift`: `DockHideButtonPlacement` + panel.
- Create `Sources/AnodeApp/DockHideFeature.swift`: the Beta section. Modify `BetaFeaturesWindow.swift` list.
- Create `Sources/AnodeApp/DockHideRuntime.swift`: owner of engine + button; wired in `main.swift`.
- Modify `Sources/AnodeApp/DockPreviews.swift`: expose the Dock strip frame (refactor of `DockHold.dockStripOnScreen`).
- Modify the file handling `--restore-charge-settings` (find with grep) and `uninstall.sh`: `--restore-dock-settings`.
- Tests in `Tests/PowerKitTests/`: `DockTilesTests`, `DockHideEngineTests`, `DockHideSettingsTests`, `DockHideMenuTests`, `DockHideButtonPlacementTests`, `DockHideFeatureTests`.

---

### Task 1: Live check on this Mac (needs the owner; GO / NO-GO gate)

**Files:** none in the repo. Probe scripts in the scratchpad. Record the results in a "Measured" section appended to this plan.

- [ ] **Step 1: Ask the owner for a one-minute Dock flicker** (system notification, per their standing request). Do not start without a yes.
- [ ] **Step 2: Back up.** `defaults export com.apple.dock <scratchpad>/dock-backup.plist`; keep `defaults read com.apple.dock autohide`.
- [ ] **Step 3: static-only.** `defaults write com.apple.dock static-only -bool true; killall Dock`. Measure: (a) with a throwaway regular app running (scratchpad `target`), is its icon absent from the Dock's accessibility list? (b) does the space shrink (list frame width)? (c) do the 16 pinned icons stay? (d) does ⌘Tab still list the throwaway app?
- [ ] **Step 4: Live reload.** Without `killall Dock`, write `static-only` false and `persistent-apps` (same list minus one) via CFPreferences, wait 2 s, read the Dock list. Record whether the Dock reloaded by itself. Try `CoreDock*` private symbols only if they are exported (`dlsym`), and record which.
- [ ] **Step 5: Pin by hand.** Read one existing `persistent-apps` entry and record its exact dictionary shape (`tile-type`, `tile-data` keys including `file-data._CFURLString`, `_CFURLStringType`, `file-label`, `bundle-identifier`). Build one for the throwaway app, insert it, restart the Dock, confirm the icon appears and survives a restart.
- [ ] **Step 6: Put everything back.** `defaults delete com.apple.dock static-only` (it was absent), restore `persistent-apps` from the backup, `killall Dock`. Confirm `defaults export` matches the backup apart from timestamps and the Dock auto-hide setting is unchanged.
- [ ] **Step 7: Decide.** GO if step 3 passes. NO-GO: stop and tell the owner. If step 4 shows live reload works, add the "Show new apps by default" mode as an offered follow-up (not in this plan).

### Task 2: Setting `dockHideEnabled`

**Files:**
- Modify: `Sources/PowerKit/Settings.swift` (Key, Default, Snapshot field, public property, change notification, snapshot builder; mirror `localAPIWebEnabled` at lines ~133, 323, 463, 1403, 1736, 2002)
- Test: `Tests/PowerKitTests/DockHideSettingsTests.swift`

**Interfaces:**
- Produces: `Settings.Key.dockHideEnabled = "dockHideEnabled"`, `Settings.dockHideEnabled: Bool` (default false, stored as `anode.dockHideEnabled`).

- [ ] **Step 1: Write the tests** (copy the shape of `LocalAPISettingsTests`): `testOffByDefault`, `testRoundTripsAndASecondSettingsReadsIt`, `testStoredNameIsFrozen` (`defaults.object(forKey: "anode.dockHideEnabled") as? Bool == true`), `testAStringOnDiskReadsAsOff`.
- [ ] **Step 2: Implement** the six touch points.
- [ ] **Step 3: Verify it compiles:** `swift build --build-tests` (do not run tests).

### Task 3: Pure tile helpers

**Files:**
- Create: `Sources/PowerKit/DockTiles.swift`
- Test: `Tests/PowerKitTests/DockTilesTests.swift`

**Interfaces:**
- Produces:
  - `DockTiles.bundleID(of tile: [String: Any]) -> String?`
  - `DockTiles.label(of tile: [String: Any]) -> String?`
  - `DockTiles.appURL(of tile: [String: Any]) -> URL?` (from `file-data._CFURLString`)
  - `DockTiles.removing(bundleID: String, from tiles: [[String: Any]]) -> (rest: [[String: Any]], removed: [String: Any], index: Int)?` (nil when absent)
  - `DockTiles.inserting(_ tile: [String: Any], at index: Int, into tiles: [[String: Any]]) -> [[String: Any]]` (index clamped to `0...count`; a tile with the same bundle id already there is not added twice)
  - `DockTiles.makeTile(appURL: URL, bundleID: String, label: String) -> [String: Any]` (shape from Task 1 step 5)

- [ ] **Step 1: Write the tests:** `testRemoveReturnsTileAndItsIndex`, `testRemoveUnknownIdIsNil`, `testSpacerWithoutBundleIdKeepsIndexesStable` (remove a later tile after a spacer, re-insert, original array equal), `testInsertClampsIndex`, `testInsertTwiceDoesNotDuplicate`, `testMakeTileHasTheKeysTask1Found`.
- [ ] **Step 2: Implement** as pure functions over `[String: Any]` (compare with `NSDictionary` equality in tests).
- [ ] **Step 3: Verify it compiles:** `swift build --build-tests`.

### Task 4: Record and engine

**Files:**
- Create: `Sources/PowerKit/DockHideRecord.swift`, `Sources/PowerKit/DockHideEngine.swift`
- Test: `Tests/PowerKitTests/DockHideEngineTests.swift` (with in-test fakes of both protocols that count `restartDock()` calls and log the order of writes)

**Interfaces:**
- Consumes: `DockTiles` from Task 3.
- Produces:
```swift
public struct DockHideRecord: Codable, Equatable {
    public struct HiddenTile: Codable, Equatable { public var bundleID: String; public var label: String; public var index: Int; public var tile: Data }
    public var staticOnlyBefore: Bool?   // nil = the key was absent
    public var hidden: [HiddenTile]
}
public protocol DockPrefsStore: AnyObject {
    var staticOnly: Bool? { get }; func setStaticOnly(_ value: Bool?)   // nil removes the key
    var persistentApps: [[String: Any]] { get }; func setPersistentApps(_ tiles: [[String: Any]])
    func restartDock()
}
public protocol DockHideRecordStore: AnyObject { func load() -> DockHideRecord?; func save(_ record: DockHideRecord?) }
public final class DockHideEngine {
    public init(prefs: DockPrefsStore, records: DockHideRecordStore, appExists: @escaping (URL) -> Bool)
    public var isApplied: Bool { get }            // a record exists
    public var hidden: [DockHideRecord.HiddenTile] { get }
    public var drift: Bool { get }                // applied, but static-only is no longer true
    public func enable()                          // no-op when already applied
    public func disable()                         // restore everything, then clear the record
    public func recover(settingIsOn: Bool)        // record present + setting off => disable(); present + on => nothing; absent => nothing
    public func hide(bundleID: String)            // unknown id: nothing, no restart
    public func unhide(bundleID: String)
    public func keepInDock(appURL: URL, bundleID: String, label: String)   // pins an unpinned app
}
```

- [ ] **Step 1: Write the tests:** `testEnableSavesRecordBeforeTouchingPrefs` (fake logs order), `testEnableRecordsAbsentStaticOnlyAsNil`, `testEnableTwiceKeepsFirstRecord`, `testDisableRestoresStaticOnlyIncludingAbsent`, `testDisableReinsertsHiddenTilesAtTheirIndexesAndRestartsOnce`, `testDisableSkipsTilesWhoseAppIsGone`, `testDisableClearsRecordAfterPrefs`, `testHideRemovesTileAndRecordsIt`, `testHideUnknownIdDoesNothingAndDoesNotRestart`, `testUnhideInsertsAtClampedIndexAndForgetsIt`, `testKeepInDockAppendsTile`, `testRecoverWithRecordAndSettingOffRestores`, `testRecoverWithSettingOnLeavesItAlone`, `testDriftWhenStaticOnlyChangedByHand`.
- [ ] **Step 2: Implement** the record and engine; each public action that changes prefs ends with exactly one `restartDock()`.
- [ ] **Step 3: Verify it compiles:** `swift build --build-tests`.

### Task 5: Live stores

**Files:**
- Create: `Sources/AnodeApp/DockHideLive.swift`
- Modify: `Sources/AnodeApp/DockPreviews.swift` (add `DockHold.dockStripFrame() -> CGRect?`, window-server coordinates, nil when unreadable; `dockStripOnScreen` calls it)

**Interfaces:**
- Consumes: protocols from Task 4.
- Produces: `final class LiveDockPrefs: DockPrefsStore` (CFPreferences with application id `com.apple.dock`, `CFPreferencesAppSynchronize`, `restartDock()` runs `/usr/bin/killall Dock` and logs to `FeatureLog.append("dock-hide.log", …)`); `final class DefaultsDockHideRecords: DockHideRecordStore` (key `anode.dockHideRecord` in the `UserDefaults` it is given, `.standard` by default; `synchronize()` after every save).

- [ ] **Step 1: Write `DockHideFeatureTests.testRecordsRoundTripThroughDefaults`** on a throwaway suite (use `TestDefaults.make`), plus `testGarbageOnDiskLoadsAsNil`.
- [ ] **Step 2: Implement** both stores and the `dockStripFrame` refactor.
- [ ] **Step 3: Verify it compiles:** `swift build --build-tests`.

### Task 6: Menu model and the button

**Files:**
- Create: `Sources/AnodeApp/DockHideMenu.swift`, `Sources/AnodeApp/DockHideButton.swift`
- Test: `Tests/PowerKitTests/DockHideMenuTests.swift`, `Tests/PowerKitTests/DockHideButtonPlacementTests.swift`

**Interfaces:**
- Consumes: `DockTiles` (Task 3), `DockHideEngine` (Task 4), `DockHold.dockStripFrame()` and `DockEdge.current` (Task 5 / existing).
- Produces:
```swift
struct DockHideMenuModel: Equatable {
    struct App: Equatable { var bundleID: String; var name: String; var url: URL?; var pid: pid_t? }
    var hiddenRunning: [App]      // running, not pinned: click brings forward; "Keep in Dock" pins
    var hiddenByAnode: [App]      // unpinned by Anode: "Unhide" restores the slot (running ones also bring forward)
    var pinned: [App]             // "Hide from Dock"
    static func make(running: [App], pinned: [App], hidden: [DockHideRecord.HiddenTile]) -> DockHideMenuModel
}
enum DockHideButtonPlacement {
    static func frame(strip: CGRect, edge: DockEdge, screen: CGRect, size: CGSize, gap: CGFloat) -> CGRect?
}
```
`make` rules: an app pinned or in `hidden` is never in `hiddenRunning`; Anode's own bundle id and `com.apple.dock`/`com.apple.finder` are left out of all three lists; each list is sorted by name, case-insensitively. `frame` returns nil when the strip does not overlap `screen` (auto-hidden Dock); places the button just past the strip's END (right end for bottom, bottom end for left/right) and clamps it inside `screen`.

- [ ] **Step 1: Write the tests:** menu — `testRunningUnpinnedAppGoesToHiddenRunning`, `testPinnedAppIsNotListedAsHiddenRunning`, `testAppUnpinnedByAnodeIsInHiddenByAnodeEvenWhenRunning`, `testOwnAppAndDockAreLeftOut`, `testListsAreSortedByName`; placement — `testBottomDockButtonSitsRightOfTheStrip`, `testLeftDockButtonSitsBelowTheStrip`, `testRightDockButtonSitsBelowTheStrip`, `testHiddenDockStripGivesNil`, `testClampedToTheScreenWhenTheStripFillsIt`.
- [ ] **Step 2: Implement** the pure parts first, then the `NSMenu` builder (sections "Hidden", "Hide from the Dock ▸" submenu, items "Show / Bring forward", "Unhide", "Keep in Dock"; each action calls the engine) and the borderless non-activating `NSPanel` with a small button that pops the menu on click. The panel's move/appear is driven by AX notifications on the Dock list (`AXMoved`, `AXResized`, as `DockPreviews.attach` does) plus the existing 5 s health check; no faster timer. Own file because it is separate from `DockPreviews`.
- [ ] **Step 3: Verify it compiles:** `swift build --build-tests`.

### Task 7: Runtime, Beta section and launch/quit wiring

**Files:**
- Create: `Sources/AnodeApp/DockHideRuntime.swift`, `Sources/AnodeApp/DockHideFeature.swift`
- Modify: `Sources/AnodeApp/BetaFeaturesWindow.swift` (add `DockHideFeature(settings: settings)` after `DockPreviewFeature` in `defaultFeatures`), `Sources/AnodeApp/main.swift` (build the runtime beside `dockPreviews = DockPreviews()`, call its `launch()`; call `shutdown()` in the terminate path)
- Test: `Tests/PowerKitTests/DockHideFeatureTests.swift` (add), and check `BetaLayoutTests` / `BetaColumnHeightTests` for feature counts

**Interfaces:**
- Consumes: Tasks 2, 4, 5, 6.
- Produces: `final class DockHideRuntime { init(settings: Settings, engine: DockHideEngine, button: …); func launch(); func shutdown() }` — `launch()` calls `engine.recover(settingIsOn:)`, then enables when `settings.dockHideEnabled`; observes `Settings.Key.dockHideEnabled` to enable/disable and show/hide the button; `shutdown()` disables (restores the Dock). In `AppSandbox.isOn` the runtime is never built. `DockHideFeature: BetaFeature` with title "Hide apps from the Dock", a checkbox "Hide open apps that are not pinned", a status line (applied / drift: "The Dock's setting was changed outside Anode"), and the plain explanation of the pinning rule and the brief Dock flicker.

- [ ] **Step 1: Write the tests:** `testSectionBuildsOffByDefault`, `testCheckboxWritesTheSettingOnly` (on throwaway settings via `throwawayBetaWindow`), `testNothingIsBuiltInTheSandbox`, and the layout tests updated for one more section.
- [ ] **Step 2: Implement** the runtime and section; section text states, in plain words, that apps you have not pinned disappear while this is on and that the Dock restarts for a second when it is turned on or off.
- [ ] **Step 3: Verify it compiles:** `swift build --build-tests`.

### Task 8: Uninstall restores the Dock

**Files:**
- Modify: the file that handles `--restore-charge-settings` (`grep -rn restore-charge-settings Sources`), `uninstall.sh` (copy the `put_charge_settings_back` pattern at lines ~406–515 into `put_dock_settings_back`), `Sources/PowerKit/Uninstall.swift` (add `"\(support)/dock-hide.log"` to the data list beside `dock-previews.log`, and to the matching list in `uninstall.sh` line ~183)
- Test: `Tests/PowerKitTests/UninstallDataTests.swift` (the log is listed with `removingData`), plus whatever test the existing `--restore-charge-settings` argument has (copy it)

**Interfaces:**
- Produces: `AnodeApp --restore-dock-settings` — builds a `DockHideEngine` on the live stores, calls `recover(settingIsOn: false)`, exits 0 whether or not a record existed; never starts the interface.

- [ ] **Step 1: Write the tests** copying the charge ones: argument recognised, exits without starting the app, no-op without a record.
- [ ] **Step 2: Implement** the argument and the `uninstall.sh` step (runs before the bundle is removed; a failure is said once at the end, like the charge restore; an app too old to take the argument is skipped silently).
- [ ] **Step 3: Verify it compiles:** `swift build --build-tests` and `bash -n uninstall.sh`.

### Task 9: Hardware check (owner present) and release files

- [ ] **Step 1: Merge and build once** (coordinator): `swift build --build-tests`, then `./update.sh`; confirm `BSSourceCommit` equals `git rev-parse --short HEAD`.
- [ ] **Step 2: Live check with the owner's OK:** turn the section on; the Dock loses the unpinned apps and the button appears past the Dock's end; click Hide on one pinned app; Unhide; Keep in Dock on an unpinned one; turn off and confirm `defaults export com.apple.dock` equals the Task 1 backup; kill -9 Anode while on, relaunch, confirm recovery; auto-hide on: button leaves with the Dock; Dock on the left (ask first). Read the CPU of Anode idle with the feature on (should match the Dock-previews baseline).
- [ ] **Step 3: Release files, only after the owner says push.** Version `1.38.0` (new feature): `VERSION` in `build-app.sh`, a top entry in `CHANGELOG.md`, two plain sentences in `UPDATE-NOTE.md`, `./clone-stats.sh` and commit `docs/clone-counts.csv`, then `./test.sh --full` must pass before the push; annotated tag `v1.38.0`; GitHub Release `Anode 1.38.0` (notes = the changelog entry, Latest) per CLAUDE.md.

## Measured

**Task 1 = NO-GO, 2026-12-16 (from sources, before any Dock restart on this Mac).** `defaults write com.apple.dock static-only -bool true`
makes the Dock show only RUNNING apps (pinned apps that are closed disappear; open unpinned apps stay). The design assumed the
opposite ("only pinned apps"). So the mechanism cannot hide an open app, and nothing in this plan achieves the goal. The code from
Tasks 2-8 is written but unused (uncommitted); do not ship it as designed. Sources: macrumors.com/how-to/macos-dock-show-active-apps/,
osxdaily.com "Show Only Currently Active Apps in the Mac OS X Dock". Also reported: on macOS 26.2 an M1 could not revert it with `-bool false`.
