# Dock Replica Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A second look for the Taskbar ("Dock"), a recreation of the real macOS Dock that behaves exactly like it, built on the Bar's existing Dock-AX plumbing.

**Architecture:** One new setting `taskbarStyle` (`bar` default, `dock`). The surface (`TaskbarLiveSurface`) keeps its item list, hover, menu, preview, bounce, drag and eye code and drives either the existing bar view/panel or a new Dock view/panel through a small shared protocol. Pure layout, preferences, reserved-strip and magnification rules live in `PowerKit` and are tested without a screen. The real Dock stays hidden by the existing record/watchdog.

**Tech Stack:** Swift, AppKit, ApplicationServices (AX), XCTest (`Tests/PowerKitTests`).

**Spec:** `docs/superpowers/specs/2026-12-17-dock-replica-design.md` (approved by the owner 2026-12-17: "everything exactly the same"). Builds on `docs/superpowers/specs/2026-12-16-taskbar-design.md` (code committed as 9fe6814 and f9130f5).

## Global Constraints

- Behave exactly like the real Dock; invent nothing. The only additions are the eye button and the right-click "Hide from the Dock" entry. No Spotlight button, no widgets.
- Read the person's settings from `com.apple.dock` (`tilesize`, `largesize`, `magnification`, `orientation`, `show-recents`, `mineffect`); the person's own `autohide`/`autohide-delay` come from Anode's record (Anode forces the real Dock's auto-hide on). Never write those keys except through `TaskbarDockState`.
- Auto-hide on: floats over windows. Off: reserves its strip; Anode's snapping and `TaskbarWindowKeeper` keep windows clear.
- Beta Features only; default style stays `bar`; updates keep existing settings; no sudo.
- Stored setting name frozen: `anode.taskbarStyle` with values `bar`, `dock`.
- Phases are a build order only; the Dock style is not released as finished until phases 1-3 are done.
- CLAUDE.md: building is fine; do NOT run tests or push until the owner says push. Per task, `swift build --build-tests` must pass; tests are run once, together, when the owner allows. Subagents only edit.
- No tester names in commits, comments or tests. Version for the release is chosen at push time (the Taskbar itself is 1.39.0).

## Review Focus

- Auto-hide toggled by the person (Command-Option-D or System Settings) while the Dock style runs: the record must follow it and the real Dock must stay hidden, and quitting must restore the latest value.
- `orientation` left or right, a `tilesize` of 16 or 128, and a screen with a notch or a second display: nothing overlaps the screen edge or the menu bar, and the reserved strip is the right edge and size.
- Magnification on with a crowded Dock (more tiles than fit): the shelf shrinks tiles as the real Dock does and never runs off the screen.
- Drag-out of a running app's tile removes only the Dock entry (the app keeps running and keeps a tile until it quits); dragging a file onto an app opens it with that app.
- Full-screen windows, screen sleep, Dock process restart and a display being unplugged while the replica is up: it stands aside or moves, and never leaves a stray panel or a reserved strip behind.

---

## File Structure

New (PowerKit, pure, tested): `DockPreferences.swift`, `DockReplicaMetrics.swift`, `DockReplicaLayout.swift`, `DockMagnification.swift`, `TaskbarReservedInsets.swift`.
New (AnodeApp): `DockReplicaView.swift`, `DockReplicaPanel.swift`, `DockReplicaReveal.swift` (edge reveal and slide), `TaskbarDisplay.swift` (the protocol both looks implement).
Modified: `Settings.swift` (+`taskbarStyle`), `TaskbarFeature.swift` (Style popup), `TaskbarSurface.swift` (picks the look), `TaskbarRuntime.swift`/`WindowSnapping.swift`/`TaskbarWindowKeeper.swift`/`TaskbarWindowFit.swift` (reserved insets on any edge), `TaskbarDockState.swift` (person-changed auto-hide), `TaskbarActions.swift`/`DockAX.swift` (remove and pin).
Measurements (Task 0): `docs/dock-replica-metrics.md`.

### Task 0: Measure the real Dock

**Files:** Create `docs/dock-replica-metrics.md`.

**Interfaces:** Produces the constants Tasks 2 and 4 hard-code (shelf height/padding at a tile size, icon pitch, corner radius, running-dot size and offset, separator width, label font/padding/offset, magnification curve, auto-hide slide duration and reveal delay, badge size).

- [ ] **Step 1:** With the Taskbar off, set the Dock visible at the owner's settings (record them first with `defaults export com.apple.dock`), then read the Dock's AX list frames and capture only the Dock's window (`screencapture -l<id>`, owner Dock, never the whole screen). Measure at `tilesize` 32, 64, 88, 128, with `orientation` bottom and left.
- [ ] **Step 2:** Turn `magnification` on with `largesize` 128; hover each tile position and read the AX frames to fit the magnification curve (peak scale and falloff width).
- [ ] **Step 3:** Time the auto-hide slide and the reveal delay with `autohide` on (frame polling), and read the label and badge look from captures.
- [ ] **Step 4:** Restore the Dock settings from the export (diff to the export must be empty) and write the numbers, with how each was measured, to `docs/dock-replica-metrics.md`.

### Task 1: `taskbarStyle` setting and Style choice

**Files:** Modify `Sources/PowerKit/Settings.swift`, `Sources/AnodeApp/TaskbarFeature.swift`; Test `Tests/PowerKitTests/TaskbarSettingsTests.swift`, `TaskbarFeatureTests.swift`.

**Interfaces:** Produces `public enum TaskbarStyle: String { case bar, dock }` (in `TaskbarAlignment.swift`'s neighbour `TaskbarStyle.swift`) and `Settings.taskbarStyle: TaskbarStyle` (default `.bar`, unknown stored value reads `.bar`, notifies `Key.taskbarStyle`, in every plumbing point `taskbarAppsAlignment` has). The Taskbar section gets a "Style" pop-up (Bar, Dock) above the alignment pop-up; the alignment, size and keep-windows controls are for Bar only and are disabled for Dock.

- [ ] **Step 1:** Tests: default `.bar`; `"diagonal"` reads `.bar`; storage name frozen as `anode.taskbarStyle` = `"dock"`; picking Dock in the pop-up stores it; alignment controls disabled for Dock.
- [ ] **Step 2:** Implement following the `taskbarAppsAlignment` pattern exactly (Key, Default, snapshot field, reader, setter with `notify`, change diff, init).
- [ ] **Step 3:** `swift build --build-tests` passes.

### Task 2: Dock preferences and the person's auto-hide

**Files:** Create `Sources/PowerKit/DockPreferences.swift`; Modify `Sources/PowerKit/TaskbarDockState.swift`, `Sources/AnodeApp/TaskbarLive.swift`; Test `Tests/PowerKitTests/DockPreferencesTests.swift`, `TaskbarDockStateTests.swift`.

**Interfaces:** Produces `public struct DockPreferences: Equatable { tileSize: Int; largeSize: Int; magnification: Bool; orientation: DockOrientation (.bottom/.left/.right); showRecents: Bool; minimizeEffect: String; autohide: Bool; autohideDelay: Double }` and `static func read(from: DockPreferenceSource, record: TaskbarDockRecord?) -> DockPreferences` where `DockPreferenceSource` is a protocol (`func value(forKey:) -> Any?`) so tests fake `com.apple.dock`; defaults when a key is absent are the real Dock's (tilesize 64, largesize 128 magnification off, bottom, recents on, autohide false, delay 0.5 s; the person's `autohide`/delay come from the record when it exists, else from the source). `TaskbarDockState.personChangedAutohide(to: Bool)`: while the record exists, updates `record.autohide` and re-forces the real Dock hidden; the live store reports changes via the Dock's `com.apple.dock.prefchanged` distributed notification (debounced 0.3 s) and ignores the change Anode itself caused.

- [ ] **Step 1:** Tests: absent keys give the real Dock's defaults; the record overrides auto-hide and delay; `personChangedAutohide(true)` then `disable()` restores `true`; Anode's own forcing does not rewrite the record.
- [ ] **Step 2:** Implement; wire the notification in `LiveDockSettings`.
- [ ] **Step 3:** Build passes.

### Task 3: Shelf metrics and layout (pure)

**Files:** Create `Sources/PowerKit/DockReplicaMetrics.swift`, `DockReplicaLayout.swift`, `TaskbarReservedInsets.swift`; Test `DockReplicaLayoutTests.swift`, `TaskbarReservedInsetsTests.swift`.

**Interfaces:** `DockReplicaMetrics` holds the Task 0 constants and `shelfThickness(tile:)`, `iconPitch(tile:)`, `cornerRadius(tile:)`. `DockReplicaLayout.layout(items: [DockReplicaEntry], tile: CGFloat, orientation:, screen: CGRect (AppKit coordinates), visibleInsets: EdgeInsets) -> DockReplicaLayoutResult { shelf: CGRect; slots: [Slot(entry, rect, iconRect)]; effectiveTile: CGFloat }`: items laid along the bottom (or left/right) edge centred on the screen, separators and the Trash placed as the real Dock does, `effectiveTile` shrunk when the row would overflow the available length (as the real Dock does). `TaskbarReservedInsets.insets(style:, prefs:, shelfThickness:) -> EdgeInsets`: all zero for Dock style with `autohide`, else the shelf's thickness on its edge; for Bar style the bar height at the bottom as today.

- [ ] **Step 1:** Tests with numbers from Task 0: shelf size at tile 32/64/88/128; row centred; overflow shrinks the tile and keeps the row inside the screen minus the safe margins; left/right orientation swaps axes; insets are zero with auto-hide, thickness without, and equal the current `reservedBottomHeight` for Bar.
- [ ] **Step 2:** Implement; no AppKit imports.
- [ ] **Step 3:** Build passes.

### Task 4: Reserved insets on every edge

**Files:** Modify `Sources/AnodeApp/TaskbarRuntime.swift`, `Sources/AnodeApp/WindowSnapping.swift`, `Sources/PowerKit/TaskbarWindowFit.swift`, `Sources/AnodeApp/TaskbarWindowKeeper.swift`; Test `TaskbarWindowFitTests.swift`, `TaskbarSnappingTests.swift`.

**Interfaces:** `TaskbarRuntime.reservedInsets: EdgeInsets` (replaces `reservedBottomHeight`, kept as a computed alias until nothing uses it); `WindowGeometry.usableArea(..., reserved: EdgeInsets)`; `TaskbarWindowFit.fitted(_ window: CGRect, screen: CGRect, reserved: EdgeInsets) -> CGRect?` shortens or narrows a window that ends inside a reserved strip (rules as today for the bottom, mirrored for left/right, same minimum-size and mostly-under-the-strip skips).

- [ ] **Step 1:** Tests: bottom behaviour unchanged (existing cases pass with the new signature); left and right strips narrow a window and move its origin when it starts inside the strip; zero insets return nil; a window mostly inside the strip is left alone.
- [ ] **Step 2:** Implement; keeper reads `TaskbarRuntime.reservedInsets` and skips fitting while insets are zero (auto-hide on).
- [ ] **Step 3:** Build passes.

### Task 5: The shared display protocol

**Files:** Create `Sources/AnodeApp/TaskbarDisplay.swift`; Modify `Sources/AnodeApp/TaskbarPanel.swift`, `TaskbarView.swift`, `TaskbarSurface.swift`.

**Interfaces:** `protocol TaskbarDisplay: AnyObject` with the view callbacks the surface wires today (`onActivate`, `onSecondary`, `onSearch`, `onEye`, `onHover`, `onDrop`, `onReorder`, `onHideDrop`, `iconProvider`, `hiddenIconPaths`, `iconFrameOnScreen(of:)`), `func update(zones: TaskbarZones, alignment:)`, `func refresh(height: CGFloat, hidden: Bool)`, `var isVisible: Bool`, `var frame: NSRect?`, `func hide()`, `func close()`. The existing `TaskbarPanel` conforms (no behaviour change); the surface holds `display: TaskbarDisplay` chosen from `settings.taskbarStyle` and swaps it (closing the old one) when the setting changes.

- [ ] **Step 1:** Extract the protocol and conform `TaskbarPanel`; `TaskbarFeatureTests` still build.
- [ ] **Step 2:** Surface swaps displays on a `taskbarStyle` change without restarting the Dock.
- [ ] **Step 3:** Build passes.

### Task 6 (phase 1): Dock view and panel, bottom, no magnification

**Files:** Create `Sources/AnodeApp/DockReplicaView.swift`, `DockReplicaPanel.swift`; Test `Tests/PowerKitTests/DockReplicaViewTests.swift`.

**Interfaces:** `DockReplicaPanel: TaskbarDisplay` places a borderless `.nonactivatingPanel` at `NSWindow.Level.dock`, `.canJoinAllSpaces`, on `NSScreen.screens.first`, sized by `DockReplicaLayout`; `DockReplicaView` draws the shelf (translucent material and the Task 0 corner radius), each tile's icon (`DockAX`'s icon source as the bar), running dot, badge (`TaskbarBadge.text`), the separator, minimized windows, the Trash (empty/full), and the eye after the Trash; hover shows the real Dock's name label above the tile and reports `onHover(item, rectInWindowServer)` for previews; click, right-click, drops and reorder reuse the bar view's handlers (move the shared hit-testing helpers out of `TaskbarView` if needed). Stands aside for full-screen windows exactly as `TaskbarPanel` does (`ScreenState`, plus the keeper's `onFullScreenChange`). Launch bounce uses `TaskbarBounce` unchanged.

- [ ] **Step 1:** Tests on the pure parts: hit-test returns the tile under a point, the eye after the Trash, label text/position from a slot.
- [ ] **Step 2:** Implement view and panel; surface renders either look from the same `TaskbarZones`.
- [ ] **Step 3:** Build passes; run `./build-app.sh` and capture only the Dock window by id to compare with the real Dock capture from Task 0 (tile size, dots, label, radius).

### Task 7 (phase 1): Auto-hide with the real delay and slide

**Files:** Create `Sources/AnodeApp/DockReplicaReveal.swift`; Test `Tests/PowerKitTests/DockReplicaRevealTests.swift` (pure state machine in `Sources/PowerKit/DockReplicaRevealPlan.swift`).

**Interfaces:** `DockReplicaRevealPlan` (pure): inputs pointer position, shelf/edge rects, `autohide`, delay, current state (`hidden/revealing/shown/hiding`), time; outputs the next state and the slide fraction (0...1) using the Task 0 duration. `DockReplicaReveal` feeds it from a global `NSEvent` mouse-moved monitor (listen only; torn down when the style or the runtime stops) and slides the panel; with auto-hide off the shelf is always shown. A menu, a preview or a drag in progress keeps it shown, as the real Dock does.

- [ ] **Step 1:** Tests: pointer at the bottom edge for the delay reveals; leaving hides after the real Dock's hide delay; menu open holds it; auto-hide off never hides.
- [ ] **Step 2:** Implement and wire to the panel; the reserved insets (Task 4) are zero while auto-hide is on.
- [ ] **Step 3:** Build passes; on hardware, the slide duration matches Task 0 within one frame.

### Task 8 (phase 2): Magnification

**Files:** Create `Sources/PowerKit/DockMagnification.swift`; Modify `DockReplicaView.swift`, `DockReplicaLayout.swift`; Test `DockMagnificationTests.swift`.

**Interfaces:** `DockMagnification.scale(distance: CGFloat, tile: CGFloat, large: CGFloat) -> CGFloat` (the Task 0 curve; 1 at far, `large/tile` at the pointer), and the layout spreads neighbours as the real Dock does. Off when `magnification` is false.

- [ ] **Step 1:** Tests: scale is 1 beyond the falloff, peak at distance 0, monotonic, never below 1; layout width grows by the summed extra and stays inside the screen.
- [ ] **Step 2:** Implement; animate with a short ease like the real Dock; hit-testing uses the magnified rects.
- [ ] **Step 3:** Build passes.

### Task 9 (phase 2): Left and right Dock

**Files:** Modify `DockReplicaLayout.swift`, `DockReplicaView.swift`, `DockReplicaPanel.swift`, `DockReplicaReveal.swift`; Test `DockReplicaLayoutTests.swift`.

**Interfaces:** Orientation from `DockPreferences`; the shelf, labels, magnification, reveal edge and reserved strip all follow the edge; the full-screen and menu-bar rules keep the shelf below the menu bar on a side Dock.

- [ ] **Step 1:** Tests: left/right slot rects, label side, reserved strip width, side Dock clipped under the menu bar.
- [ ] **Step 2:** Implement; the keeper and snapping use the side insets (Task 4).
- [ ] **Step 3:** Build passes.

### Task 10 (phase 2): Follow the pointer to another display

**Files:** Modify `DockReplicaPanel.swift`, `DockReplicaReveal.swift`, `TaskbarRuntime.swift`; Test `DockReplicaLayoutTests.swift` (pure target-display choice in `DockReplicaRevealPlan`).

**Interfaces:** The shelf moves to the display where the pointer rests at the Dock's edge for the reveal delay (as the real Dock does with separate Spaces off or on per the person's setting; read `NSScreen.screensHaveSeparateSpaces`); the reserved strip and keeper follow the shelf's display; unplugging that display returns it to the main display.

- [ ] **Step 1:** Tests for the pure choice (which display, when the pointer rests, when a display disappears).
- [ ] **Step 2:** Implement; the main-display-only restriction applies to the Bar only.
- [ ] **Step 3:** Build passes.

### Task 11 (phase 2): Remove by dragging off, and pin by dropping on

**Files:** Modify `Sources/AnodeApp/TaskbarActions.swift`, `DockAX.swift`, `DockReplicaView.swift`; Test `TaskbarActionsTests.swift`.

**Interfaces:** Dropping a tile outside the shelf plays `NSAnimationEffect.poof` and removes the app from the Dock by pressing the real menu's "Remove from Dock" through `DockAX.choose` (the app keeps running and keeps its tile until it quits); holding it outside first shows the "Remove" label. Dropping an app bundle (or a file onto an app) follows the Bar's existing drop code; dropping an app onto the shelf pins it through `TaskbarReorder`'s `persistent-apps` write and Dock restart. "Hide from the Dock" (the eye's list) is only the menu entry and the eye.

- [ ] **Step 1:** Tests: drop outside = remove action for an app and a folder; removing a running app leaves it in the list until it quits; drop of an app bundle = pin write.
- [ ] **Step 2:** Implement.
- [ ] **Step 3:** Build passes.

### Task 12 (phase 3): Folder stacks, recents, minimized windows

**Files:** Create `Sources/AnodeApp/DockReplicaStack.swift`; Modify `DockAX.swift` (stack contents), `DockReplicaView.swift`; Test `DockReplicaStackTests.swift` (pure layout of fan/grid/list in `Sources/PowerKit/DockStackLayout.swift`).

**Interfaces:** Clicking a folder tile opens a fan (bottom), grid or list per the folder's own Dock display setting (read through the Dock's AX menu entries "Display as", "View content as"), contents from the folder URL (sorted by the folder's sort setting). Recents appear after the separator when `show-recents` is on (from the Dock's AX list, which already includes them). Minimized windows sit in their own place after the second separator, each a window thumbnail tile, as the real Dock.

- [ ] **Step 1:** Tests for the pure fan/grid/list geometry (counts, limits, "N more in Finder" tile).
- [ ] **Step 2:** Implement; open-from-stack uses `NSWorkspace.open`.
- [ ] **Step 3:** Build passes.

### Task 13: Whole-branch review and release prep

- [ ] **Step 1:** One fresh read-only most-capable reviewer on the whole branch against this plan's Review Focus (no builds or tests by the reviewer); re-grade, fix Critical and Important findings.
- [ ] **Step 2:** When the owner says push: one `./test.sh --full` run; `git pull --rebase` onto origin/main; version, `CHANGELOG.md`, `UPDATE-NOTE.md` (Dock style is part of the same entry as the Taskbar when released together), `./clone-stats.sh`, annotated tag, GitHub release. State in the note that a window minimizing does not fly into the Dock's tile.
