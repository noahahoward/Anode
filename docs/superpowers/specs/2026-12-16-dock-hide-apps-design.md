# Hide apps from the Dock (Beta Features)

> **WITHDRAWN 2026-12-16.** The design rests on `static-only` showing only pinned apps. It shows only RUNNING apps (the
> opposite), so it cannot hide an open app. See the plan's "Measured" section. Kept for the record.

## Intent and why

The owner wants to make an open app's Dock icon go away "as if it didn't exist / was dragged off the Dock", to
declutter the Dock, keep apps out of sight, and save Dock space. A small button near the Dock brings the icon back.

## What is and is not possible (measured 2026-12-16, scratchpad probe, nothing in the repo)

- Another process's Dock presence cannot be changed. `TransformProcessType` on a foreign pid returns -600; the private
  `_LSSetApplicationInformationItem` (ApplicationType = UIElement / BackgroundOnly) returns 0 but changes nothing
  (type stays "Foreground", the Dock still lists the app). Editing other apps' Info.plist breaks their signatures;
  injection is blocked and base Anode may not need sudo.
- So a per-app switch that removes a *running, unpinned* app's icon does not exist. The Dock's own
  `com.apple.dock static-only` setting ("show only pinned apps") removes every unpinned running app from the Dock and
  frees the space. It is not set on this Mac today (16 pinned apps, show-recents off).

## Approaches considered

1. **static-only + Anode list (chosen).** Dock shows only pinned apps; every other open app is hidden for real.
   A pinned app is hidden by unpinning it (Anode remembers its tile and slot). One Anode button lists hidden running
   apps. Only approach that frees space. Cost: visibility is "pinned = shown", so showing an unpinned app means pinning it.
2. Cover the icon with an Anode window. Per-app, but leaves a gap (saves no space) and must chase Dock reflow,
   magnification and auto-hide. Rejected.
3. Hide the app's windows (like ⌘H) and keep the icon. Reliable, but no declutter or space. Rejected.

## Design

- **Beta Features section "Hide apps from the Dock"**, off by default (updates keep existing settings; no sudo).
- **On:** Anode records the current `static-only` value and the pinned list, sets `static-only` = true, restarts the Dock
  (same family as DockHold: record first in dev.anode.app, `recover()` at launch, kill -9 tested).
  **Off:** put `static-only` and every unpinned tile back, restart the Dock. **Uninstall** must also restore them.
- **Hide a pinned app:** remove its tile from `persistent-apps`, store the full tile dictionary and its index in
  dev.anode.app. **Unhide:** insert it back at the remembered index (clamped). Dock restart for each change.
- **The button:** a small borderless panel sitting just past the end of the Dock along the Dock's edge (uses the
  existing Dock edge + AX Dock list frame from DockPreviews). It follows the Dock: when the Dock auto-hides, the button
  hides with it. Click opens a list in two parts: **Hidden** (running apps not in the Dock, click = bring forward;
  hidden-by-Anode ones also get "Unhide") and **In the Dock** (pinned apps, "Hide" action).
- **Keep in Dock:** a hidden app has no icon to right-click, so the list also offers "Keep in Dock", which pins it
  (the only way to make one unpinned app visible while the feature is on).
- **Quit and launch:** quitting Anode puts the Dock back; the next launch applies it again when the setting is on
  (a Dock restart each time; if that irritates, the owner can choose to leave it applied across quits instead).
- Hidden apps stay reachable by ⌘Tab and Anode's own switcher, so "out of sight" never means "lost".
- If the Dock restarts or the setting is changed outside Anode, Anode notices (Dock health check already exists)
  and re-applies or shows that the feature is off.

## Goals / non-goals / anti-goals

- Goals: hidden apps take no Dock space; one click brings any hidden app back; safe to turn off or uninstall.
- Non-goals: hiding an unpinned app while other unpinned apps stay visible (not possible); hiding apps' windows;
  hiding Anode's own icon specially.
- Anti-goals: leaving the Dock changed after quit, crash or uninstall; losing the user's pinned order.

## Constraints

No sudo; beta, off by default; existing settings untouched on update; no tester names anywhere; Dock restarts must be
rare and brief (the owner's screen is not to be interrupted during development: ask before testing live).

## Left to the builder

First step is a live check on this Mac (with the owner's OK for a one-second Dock flicker): does `static-only` apply
after `killall Dock` on macOS 27, and is there a live private call that avoids the restart? If it does not behave, stop
and report. Also: tile-dictionary round trip, exact button placement per Dock edge, list styling (match the Sound/Battery menus).
