# Dock replica (a second look for the Taskbar) — design

Status: draft for the owner's approval. Builds on `2026-12-16-taskbar-design.md` (committed as 9fe6814, unreleased).

## Intent

The real Dock cannot hide an app's icon. The Taskbar already hides the real Dock and draws a Windows-style bar from the
Dock's own accessibility (AX) items, with an eye button that reveals hidden apps behind Touch ID or a password. The owner
also wants the macOS look: the Taskbar gets a **style** setting, Bar or Dock, and the Dock style is a recreation of the real
Dock that behaves **exactly like the real Dock**. "Only do what the real Dock does": nothing is invented, and the bar's
widgets (clock, battery, Anode functions, queued separately) never appear on the Dock style.

## Goals

- Same look as the real Dock: rounded translucent shelf, tile-sized icons, running dots, badges, hover names, bounce on
  launch, a separator before the Trash and the minimized windows, the Trash that shows empty or full.
- Takes its settings from the person's own Dock preferences, read from `com.apple.dock` (untouched by Anode): `tilesize`,
  `largesize` with `magnification`, `orientation` (bottom, left, right), `show-recents`, `mineffect` (for the minimize
  gap below), and the person's *original* `autohide` and `autohide-delay` (kept in Anode's record, since Anode itself turns the
  real Dock's auto-hide on to hide it). No size or position settings of its own.
- Auto-hide on: the replica floats over windows, hides itself at the screen edge and comes up when the pointer reaches the
  edge, with the person's delay. Auto-hide off: it sits at the edge and windows stay clear of it, like a real Mac.
- Everything the Bar style already does carries over unchanged: clicks and menus through the real Dock, hover previews,
  drag to reorder or hide, drops onto apps, the eye for hidden apps, the Spotlight button is not on the Dock style (the real
  Dock has none).

## Non-goals and anti-goals

- No new Dock features, no Dock settings UI of its own beyond the style choice.
- Not a way to change the real Dock's look: the real Dock stays hidden and untouched apart from the existing auto-hide record.
- Anti-goal: a replica that looks right but misplaces windows, keeps the real Dock's labels showing behind it, or
  leaves the real Dock changed after a quit or crash (the existing record and watchdog already cover this and must keep
  doing so).

## Approaches considered

- **A. Reuse the Bar's machinery (chosen by the owner's "your choice"; recommended).** The real Dock stays hidden. Anode's
  own snapping subtracts the replica's reserved strip (bottom, left or right), and `TaskbarWindowKeeper` shortens windows
  that other window managers or the zoom button leave under it. Already built and tested for the bottom strip; it needs
  to learn the left and right edges. Cost: a zoom or window-manager move can overshoot for about 50 ms before it is
  corrected (measured on the bar; cannot be removed from outside the app that animates the window).
- B. Leave the real Dock visible underneath at the same size and draw the replica over it, so macOS reserves the space
  natively. Rejected: with hidden apps removed the replica's icons do not line up with the real tiles, so the real Dock's
  hover labels and menus show over the wrong icons, which is why the real Dock is hidden at all.
- C. Draw the replica but never keep windows clear. Rejected: breaks "auto-hide off coexists below the windows".

## Decisions

- Style is one setting under Taskbar (Bar or Dock); the Dock is built as a new view and layout over the same item list,
  hover, menu, preview, bounce and drag code. Default stays Bar.
- Geometry follows the real Dock's own rules (tile size, the shelf's padding and corner radius, magnification curve)
  measured from the real Dock's AX frames and a window capture on this Mac, not guessed.
- Phases, each shippable: (1) the shelf at the person's size, with auto-hide on or off as the person has it (the owner's
  own Dock auto-hides, so phase 1 must handle it), dots, badges, bounce, labels, Trash, eye; a left or right Dock is drawn
  at the bottom until phase 2 (interim only); (2) magnification and left and right; (3) folder stacks (fan, grid, list), recents,
  minimized windows in the Dock's own place.
- All in Beta Features; no sudo (CLAUDE.md rule); updates keep existing settings (the style defaults to Bar).

## Calls made while writing (owner can overrule)

- **Who owns auto-hide while the replica runs:** the person keeps using the real controls (Command-Option-D, System
  Settings). Anode watches `com.apple.dock`; a change of `autohide` there is taken as the person's new choice, written to
  the record, and the real Dock is forced hidden again. Quitting restores the latest recorded value.
- **Displays:** the owner's rule is "everything exactly the same", so the replica follows the pointer to another display's
  edge the way the real Dock does (the Bar stays on the main display). Built in phase 2, with a window-keeper and reserved
  strip for the display it is on.
- **Dragging an icon off the replica** does what the real Dock does: the icon goes with the poof and the app is removed from
  the Dock (a running app keeps its icon until it quits); holding it outside first shows "Remove". Hiding an app is only
  the right-click "Hide from the Dock" entry and the eye. Dragging an app onto the Dock pins it.
- **Phases are only a build order.** Left and right, magnification, auto-hide and display following all belong to the
  finished feature; nothing is released as "done" while one of them is missing (a phase may ship behind Beta Features).
- **Strictness of "windows stay clear":** approach A's 50 ms overshoot is accepted on the Dock style too.

## Known gap to state in the release note

The minimize genie or scale animation aims at the real Dock's hidden icon, so a window minimizing does not fly into the
replica's tile. The minimized window still appears in the replica afterwards. This applies to the Bar too and cannot be
fixed without private API.

## Left to the builder

Exact shelf metrics and the magnification curve (measure), how the edge-reveal trigger is detected, stack rendering, the
order of phases 2 and 3 if one proves harder, test layout.
