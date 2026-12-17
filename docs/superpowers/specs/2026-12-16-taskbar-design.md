# Taskbar: a thin Windows-style bar over the Dock (Beta Features)

## Intent and why

The owner finds the macOS Dock takes too much screen and keeps it on auto-hide. They want a thin, always-visible,
full-width bar along the bottom, like the Windows taskbar: small, with apps left or centered, a search button that opens
Spotlight, minimized windows on the opposite side from the apps, the Trash, and a small button that shows hidden apps
only after Touch ID or the password. Maximized windows stop above it, and window snappers (Anode's own, Rectangle,
Magnet) must respect it. A later, separate project recreates the macOS Dock with all its functions; this bar comes first
and shares its core.

Why a replacement at all: macOS cannot remove one running app's Dock icon from outside (measured: changing another
process's type is refused; the Dock's `static-only` shows only RUNNING apps, the opposite of what an earlier design
assumed; see `2026-12-16-dock-hide-apps-design.md`, withdrawn). Hiding an app therefore means not drawing it.

## Measured (macOS 27, this Mac, 2026-12-16; probes in the session scratchpad)

- Real Dock pinned (auto-hide off), bottom, `tilesize` 16: usable area shrinks by exactly 36 pt at the bottom; the Dock's
  icon strip is 344 x 30 pt, centered, items 18 pt wide. Apps and window snappers that read the usable area stop above it.
- The Dock's accessibility list gives, per item: subrole (`AXApplicationDockItem`, `AXSeparatorDockItem`,
  `AXTrashDockItem`), title, URL, running state, badge (`AXStatusLabel`), and the actions `AXPress`, `AXShowMenu`,
  `AXShowExpose`. It is readable while the Dock auto-hides.
- `AXShowMenu` opens the real menu (process "DockHelper", layer 101) at the REAL icon's position, but the whole menu
  tree, including the app's own entries (Gemini: "Open Mini Chat", "New Chat"), is readable through accessibility, and
  `AXCancel` on the `AXMenu` element closes it cleanly.
- Not yet measured: pressing a menu item through accessibility, minimized-window items, bounce, the Trash's full or empty
  state, submenu contents (Options), how the Dock behaves on a second display, and Rectangle's sizing with the pinned Dock.

## Approaches

1. **Cover and mirror (chosen).** The real Dock stays pinned at its smallest size under the bar, which covers it. The bar
   is drawn from the real Dock's accessibility items; clicks and menus are passed back to the real Dock. The reserved space is
   real macOS state, so every window snapper works with no special support. Cost: a Dock restart when the bar turns on or
   off, and the real Dock's settings are changed while it is on (recorded and restored).
2. Standalone bar built from macOS's own app list, with its own menus. More predictable but loses badges, apps' own menu
   entries and pin order, and still needs the pinned Dock underneath for the space. Kept as the fallback for any single
   part of 1 that proves unworkable.
3. Auto-hidden real Dock with the bar over the screen edge. Reserves no space, so maximized windows slide under the bar. Rejected.

## Design

- **Beta Features section "Taskbar"**, off by default; an update never changes the setting. Settings: `taskbarEnabled`
  (false), `taskbarAppsAlignment` (left | center; default left), `taskbarHiddenApps` (bundle ids).
- **Dock state.** On: record the Dock's `autohide`, `tilesize`, `orientation`, `magnification` (absent keys recorded as
  absent) BEFORE changing them; set autohide off, bottom, tilesize 16, magnification off; restart the Dock. Off, quit and
  uninstall put every value back and clear the record; a record found at launch with the setting off is undone (a crash).
  Uninstall reuses the existing restore launch argument (`--restore-charge-settings`), so the script and its tests stay.
  The sandboxed test copy never touches the real Dock. Decided by me, the owner agreed to leave it to me: quitting restores
  the Dock and the next launch applies the bar again, EXCEPT when the quit is the updater relaunching Anode: then the
  record stays, the Dock stays as it is, and the next launch finds the record and carries on (enabling with a record
  already there changes nothing). So an update does not flicker the Dock; a plain quit or a crash never leaves it small for good.
- **The bar.** Borderless non-activating panel above the Dock (the Dock is level 20; Anode's panels use `.popUpMenu`),
  full width of the screen that holds the Dock strip, height equal to the MEASURED bottom inset of that screen (36 pt
  here), never a constant. Hidden whenever the real Dock is hidden (full-screen apps). One display in v1: the one holding
  the Dock.
- **Zones.** Left end: Search button. Then the apps zone, left-aligned (after Search) or centered. Opposite side (right, when
  the apps are left or centered): minimized windows, then the eye button, then the Trash at the far end.
- **Content** mirrors the real Dock's list: pinned and running apps with running dot and badge; items after the separator
  by subrole. Icons from the item URL via `NSWorkspace`.
- **Actions.** Click = `AXPress` on the real item. Right-click: `AXShowMenu`, read the `AXMenu` tree, `AXCancel`, show Anode's
  own `NSMenu` at the pointer (same entries, same enabled state, submenus included), and on a pick run `AXShowMenu` again and
  `AXPress` the matching entry. Dropping a file on an app icon opens it with that app; dropping a file on the Trash moves it
  to the Trash. Search opens Spotlight.
- **Hiding (owner's wording, 2026-12-16).** A hidden app works like normal in every other way; only its bar icon is
  affected. While a hidden app is the frontmost app its icon shows in the bar (so you can see and use it); the moment it is
  not focused, its icon leaves the bar and it sits in the hidden section. "Hide from the bar" in an app's menu adds it to
  `taskbarHiddenApps`. The eye button opens the hidden section (the hidden apps, in a pop-up list by the button, each click
  brings its app forward) after Touch ID or the password, using the system prompt (LocalAuthentication, no sudo). It locks
  again when the list closes, when the Mac locks or sleeps, or after 5 minutes (my call). Nothing else in Anode, and
  nothing in macOS (Command-Tab, Mission Control, Force Quit), treats a hidden app differently.
- **Window snapping.** Anode's own window actions and drag snapping size from the usable area (stop above the bar) while the
  bar is on. Rectangle and Magnet are checked on hardware at the end.

## Calls made after the builder check (mine, marked so the owner can overrule)

- **Hidden apps and the rest of Anode.** Not affected at all (owner's wording above): switchers, previews, the Processes
  list and Memory Watch treat them like any other app.

- **Dock Previews and the Dock hold.** While the bar is on, hovering a BAR icon opens the same preview panel (the panel
  takes the icon's frame and the Dock edge, which the bar supplies), and `DockHold` does nothing: the Dock is pinned, so
  there is no auto-hide to hold, and the bar's Dock record is the only owner of `autohide`. Anode's snapping reads the usable
  area (not the auto-hide preference) while the bar is on.
- **Live runs.** The owner allowed restarting and changing their Dock for hardware checks ("the computer is yours"); each
  such step is announced, backed up and restored, and is not the test suite. Everything else is unit-tested against an
  injected Dock-state protocol, like the withdrawn design's engine.
- **Looks.** The bar is opaque: a solid fill following the system light or dark appearance, a one-point top border. Any
  translucency would let the covered Dock show through. Its height is the measured inset, so no strip of the Dock can show.
- **The menu flash.** The real menu is open only between `AXShowMenu` and `AXCancel`, a few milliseconds when done in
  one go. The builder measures whether it is visible; if it is, the fix is to read each app's menu ahead of the right-click
  (when the bar draws the icon) and keep it fresh, not to give up the app's own entries.
- **Several displays.** v1 draws the bar on the display that holds the Dock strip and leaves the others alone; this Mac
  has one display. Measure on a second display before promising more.

## Goals / non-goals / anti-goals

- Goals: a bar no taller than the real Dock's smallest inset; every action the Dock offers an icon still reachable;
  hidden apps' icons stay out of the bar unless focused, and the hidden list opens only after Touch ID; snappers stop above the bar.
- Non-goals (v1): the macOS-look Dock replica; drag to reorder or pin (needs Dock preference writes and restarts; later);
  folder stacks' fan/grid/list views; more than one display; a system tray or clock.
- Anti-goals: leaving the Dock changed after quit, crash or uninstall; the real Dock peeking out beside the bar; a bar over
  full-screen apps; the sandboxed test copy touching the real Dock; any sudo.

## Constraints

Beta, off by default; no sudo or helper; an update keeps existing settings; no tester names anywhere; idle cost near zero
(follow the Dock by accessibility notifications, no timer faster than 1 s, nothing while off); the owner's laptop is often on
low battery during development: no heavy test loops.

## Left to the builder

Measure first (cheap probes): pressing a menu entry through accessibility; submenu contents; minimized-window and
folder items; the Trash's full or empty state and its icon; bounce detection; how to open Spotlight (shortcut, app, or
URL); the Dock on a second display. Anything that fails falls back to approach 2 for that feature and is listed for the
owner. Build order: Dock state and recovery, the bar with apps and clicks, menus, hide and reveal, minimized and Trash, snapping.
