# Real Dock measurements (macOS 27.3, 1800 x 1169 pt screen, bottom Dock)

Measured 2026-12-17 for the Dock replica (`docs/superpowers/plans/2026-12-17-dock-replica.md`, Task 0). Method: Taskbar off (Anode quit,
Dock restored), Dock visible, tile size changed by `defaults write com.apple.dock tilesize` + `killall Dock`; geometry from the Dock's
AX list (`AXList` and its items), look from `screencapture -l<id>` of the Dock's own window (owner Dock, layer 20, full screen, transparent
outside the shelf), alpha channel for the shelf outline. The person's Dock settings were exported first and re-imported afterwards (diff empty).
The owner's Dock: tilesize 88, largesize 87, magnification off, bottom, auto-hide on, no `autohide-delay` key.

## Shelf and tiles (pt)

| tilesize | item width | shelf height | separator width | side padding |
|---|---|---|---|---|
| 16 | 18 | 30 | 8.1 | 5.95 |
| 24 | 26 | 38 | 11.7 | 6.15 |
| 32 | 34 | 46 | 15.3 | 3.35 |
| 48 | 52 | 68 | 23.4 | 8.3 |
| 64 | 68 | 84 | 30.6 | 7.7 |
| 80 | 84 | 100 | 37.8 | 8.1 |
| 88 | 92 | 108 | 42.2 | 8.3 |

- Item width = tile + 2 for tile <= 32, tile + 4 for tile >= 48 (the 33-47 range was not measured: interpolate). Shelf height = tile + 14 for tile <= 32,
  tile + 20 for tile >= 48. Separator width = 0.48 x tile. Side padding about 8 pt (3 to 6 at tile <= 32).
- The shelf is the AX list's frame, centred on the screen, its bottom edge **5 pt above the screen's bottom edge**. The item's frame is the shelf's full height; the icon
  (square, tile x tile) is centred vertically in it (10 pt above and below at tile 64) and horizontally in the item. App artwork is about 0.8 of the icon frame.
- Row = padding + apps/folders (item width each) + separator + minimized windows + separator + Trash (item width) + padding. With the owner's 16 apps + Trash at tile 88 the shelf is 1622.5 pt wide.
- **Length limit (corrected 2026-12-26):** not a fixed share of the width. The shelf is at most the screen's width less twice (its thickness less 30.5): 1642.5 at thickness 109.16 (tile 89.16, 16 apps) and 1660.1 at thickness 100.5 (tile 80.5, 18 apps) both fit, on an 1800 pt screen. Past it the tile shrinks so the row fits. The first slot's left edge is the shelf's edge plus the 8 pt side padding, which is where the Dock's own list puts it (checked: dot centres of six running apps within 0.75 pt of the Dock list's slot centres). Other screen widths are not measured; the 30.5 is assumed not to depend on the width.
- Corner: continuous (squircle) shape; horizontal reach of the corner curve is about 0.31 x shelf height up to a limit of about 28 pt (shelf 30 -> 11, 38 -> 10.5, 46 -> 14, 68 -> 22.5, 84 and up -> 28). Outline: dark shelf, 1 px lighter edge.
- Running dot: 4 pt circle, centred on the item, its bottom 4 pt above the shelf's bottom edge (tile 88 and 64; assume 3 pt at tile <= 32, not measured). Badge (measured 2026-12-24 from the Dock window's pixels, a probe app with a badge of "3"): a flat red (236, 54, 44) circle 29 pt across for 58 pt of visible art (half the art, 0.4 of the icon frame), its centre 0.25 of its width in from the art's right edge and 0.2 down from its top, a white digit 10 pt tall (font about 0.49 of the circle).
- Separator: a thin vertical hairline, the item's full width is blank space either side of it.

## Hover label

Dark capsule, white text 14 pt light (SF), height 26 pt, a lighter 1 px edge; a small downward arrow 21 pt wide at its base, 7 pt tall, centred on the tile, its tip 2 pt above the shelf's top edge (tile 64: capsule 1045-1071, arrow to 1078, shelf top 1080).
Width (measured 2026-12-26 against the real Dock, five names): the text's ink plus 27.5 pt, so the layout width of the text plus 25.5 (12.75 each side); 66, 46, 132, 148 and 61 pt for "Finder", "Siri", "iPhone Mirroring", "Visual Studio Code" and "Trash".
Timing: it appears in the same frame as the pointer reaches the tile (no fade in), and moving to the next tile swaps it at once. When the pointer leaves it fades out in a straight line over 0.225 s, starting 0.05 s after the pointer moves away. The replica's own fade does the same (the system's default 0.18 s ease-out was replaced).
Colour (measured 2026-12-26, the flat middle of the capsule over grey backdrops of 0, 30, 81, 146, 202, 255): the real label reads 41, 68, 105, 145, 173, 191; the replica's glass (face matrix black 0.125, white 1.04, max luma 0.675, saturation 1.2) reads within 3 of each. Rim and edge (measured the same way, over black, 163 gray and white): the top and bottom edges carry a light that adds +12 at the outer pixel, +35 at the next, then +9, +6, +5, +4, +3 ... levels (replica: 80/105/77/73 over black against the real 80/103/77/74, 169/190/167/164 over gray against 183/190/168/167); the two round ends carry a 1 px dark outline that reads 58 levels under the face (real 6, 99 and 139 over black, gray and white; replica 0, 102 and 152). The replica draws the light as a plus-lighter ring stack and the outline as a plus-darker ring, each faded out toward the other's side (`DockGlassRim(adds:)`, `DockLabelEdge`).

## Magnification (largesize 128, tile 64, item pitch 68)

Peak scale = largesize / tile (2.0) at the pointer; the items' width becomes `tile x scale + 4` and their height `tile x scale + 20`, growing upward (the shelf stays 84 pt high; the icons rise above it).
Falloff by distance from the pointer to an item's centre (scale - 1) / (peak - 1): 0 pt 1.0, 120 pt 0.90, 135 pt 0.83, 240 pt 0.5, 325 pt 0.07, from about 345 pt 0
(= 5.3 tiles; assumed to scale with the tile, not verified at other sizes). The row spreads: the shelf grew from 1202 to 1358 pt wide with the pointer near the left, to 1450 with it mid-row.

## Auto-hide (autohide on, no delay key)

Pointer to the bottom edge: the shelf starts moving about **0.17 s** later and is fully shown about 0.23 s after that. Pointer away: it starts at once (about 0.01 s) and is gone after about 0.23 s.
The slide is **ease in and out** (smoothstep, 3t^2 - 2t^3: slow, fast, slow), not an ease-out. Measured 2026-12-24 by sampling the Dock list's accessibility frame every 2 ms around a pointer move, averaged over six runs, as the share of the way at 20 ms steps from the pointer event: show 0.03 at 180 ms, 0.17 at 220, 0.40 at 260, 0.64 at 300, 0.87 at 340, 0.98 at 380; hide 0.13 at 60 ms, 0.32 at 100, 0.61 at 140, 0.83 at 180, 0.97 at 220.
(The replica's window position measured the same way matches within about 0.03 at every step.)
With `autohide-delay` set the start waits that long (not measured separately).

## Not measured

Tile sizes 33-47; left and right Docks (Task 9 measures them with the same tools); stack (folder) fan, grid and list; minimized-window tiles; the Dock's own bounce curve (the Bar's `TaskbarBounce` is reused).

# Second measuring session (2026-12-17)

Same method as above, plus the Dock's own AX tree (an open stack exposes its items with frames) and `screencapture -l<Dock window>`.
The owner's Dock was exported first and re-imported afterwards (diff empty). Test folders held dummy files only.

## Side Docks (1800 x 1169 screen, menu bar 39 pt, tile 51.84 after shrinking)

- Left: shelf x 5 to 77 (gap 5 from the screen's edge, thickness 72 = tile + 20), y 81 to 1127 (length 1046): the shelf is centred below the menu bar with 42 pt
  left at each end (the bottom Dock leaves 78.75 each side, 0.04375 of the width: the side margin was measured only here, so a fixed 42 pt is used). Items run top to bottom, item pitch = tile + 4, first item 7.8 pt below the shelf's top.
- Right: the mirror (shelf x 1723 to 1795). Reserved strip 78 pt (visible frame 78 to 1800 / 0 to 1722), as the bottom Dock's strip.
- Running dot: on the side toward the screen's edge, centred on the tile along the shelf, its outer edge 4 pt in from the shelf's edge (the bottom Dock's dot rule, turned).
- Hover label: a plain capsule (no arrow), 26 pt high, vertically centred on the tile, 5.5 pt from the shelf's inner edge (to the right of a left Dock, to the left of a right Dock).

## Running in the background (macOS 27)

- An app that was quit and keeps running has `AXIsApplicationRunning` true with no process. Its dot is dimmer (about the colour of white at 30 to 35 %) than a running app's.
- Hover label: two lines in a rounded capsule 35 pt high: the name (white, 13 pt) and under it "Running in Background" (white at 60 %, 12 pt); the same arrow.
- Its Control-click menu holds "Stop Running in Background" (the real menu carries it already).

## Press and hover

- Hover: nothing on the tile; only the label appears (about at once). Pressed (mouse down on the tile): the icon darkens, about 40 % black over the artwork; released on the same tile it opens.

## The divider (AXSeparatorDockItem)

- Its `AXValue` is the Dock's size slider, (tilesize - 16) / 112 (0.643 at 88), settable: setting it writes the real tile size live (0.5 gave 72, restored to 88).
- Its menu: Turn Hiding On/Off, Turn Magnification On/Off, Position on Screen (Left, Bottom, Right, tick on the current), Minimize Using (Genie Effect, Scale Effect), a line, Dock Settings….

## Folder stacks (the tile at the divider's right; a folder tile is shown by `displayas` 0 = stack, 1 = folder; `showas` 1 fan, 2 grid, 3 list, 0 automatic; `arrangement` 1 name ...)

- Fan (tile 80.5 pt, item 84.5 x 100.5): exposed as an `AXList` of `AXImage` under the folder item. First icon 65 pt, bottom 3 pt above the shelf's top, centred on the tile; the next icons rise by 0.803 x tile (64.6) each, grow by about 1.18 pt each (0.0147 x tile) and
  curve away from the screen's edge: centre offset from the first = 0.685 i² + 2.06 i (0.0085 i² + 0.0256 i in tile units). Icons and their labels turn by atan(slope) (about 14 degrees at the 12th).
  A label is a dark capsule left of its icon, turned with it. At most 12 slots: with 11 files or fewer, the files then "Open in Finder"; with more, 11 files then "N More in Finder" (N = the rest). The last slot is a round dark tile.
  While open, the folder's own tile shows a chevron (a dark rounded square with a down arrow).
- Grid (opened through a popover in the Dock process): 1058 x 822 pt at (712, 241) for 61 files, its bottom at the tile's top; inner scroll area 1024 x 768 (17 pt inset), title (the folder's name, 13 pt, centred) 7 pt from the top, rows 128 pt apart and columns 128 pt apart (8 columns), icons about 66 x 88 with the name under each. Dark panel (about #202020), 16 pt corner, a 1 px lighter rim.
- List: the system's own NSMenu (items 24 pt high, 152 wide, 178 wide menu), subfolders as submenus; the replica uses an NSMenu too.
- Not measured: recents, stack contents' sort by date, the grid's size for few files, drag onto a stack.

## Glass (measured 2026-12-17, macOS 27.3, dark appearance, tile 88)

Method: a borderless window at the floating level covering the bottom 240 pt in solid magenta, black, white, an 8 pt checkerboard or a gray ramp; `screencapture -R` of the bottom 200 pt with the pointer parked at the screen's bottom edge (real Dock: Anode quit; replica: Anode running).

- The real shelf does **not blur** the backdrop (checker squares stay crisp). Interior over black reads 13, over white 190, over magenta (241,89,249) reads (245,76,254).
- Gray ramp, backdrop -> shelf: 40->49, 65->69, 89->87, 112->103, 132->118, 152->131, 172->144, 191->155, 209->166, 220->172, 243->183. A soft top, not a straight line. Saturation about 1.12-1.2.
- The rim is a white overlay, the same over black and white: 52 % at the first pixel (0.5 pt), 33 %, 11.5 %, 9 %, 7 %, 6 %, 4.5 %, 4 %, 2.8 %, 2 %, 2 %, 1.2 %, 0.5 %, 0.5 %. Top and bottom edges alike. About 12 px (6 pt) of lensed backdrop inside it.
- `NSGlassEffectView` (`.regular`) is the same layer stack the Dock uses (a `CABackdropLayer` with the `glassBackground` filter; its inputs are readable with `CAFilter.inputKeys`), but its defaults blur by 5 and read 26 over black / 158 over white. Setting `inputBlurRadius` 0, `inputFaceColorMatrixBlack` 0.055, `White` 0.88, `MaxLuma` and `MaxLumaSDR` 0.765, `Saturation` 1.2 gives 16 / 189 and the gray ramp within about 4 levels (`DockGlass.swift`). The system resets those inputs when it rebuilds the layers, so they are checked every 0.5 s.
- `NSGlassEffectView.style = .clear` and the private `_variant` values do not match (no lensing, or far too bright); `tintColor`'s alpha is ignored.
- Not measured: the light appearance (the replica keeps the system glass there), a Dock over a bright wallpaper, the exact refraction (the system's defaults are used; the replica shows a faint horizontal fold about 15 pt below the top edge that the real Dock does not).
- The eye button no longer counts toward the 0.9125 length cap (it made the tiles shrink: shelf 102 pt instead of 108).

## Opening and quitting an app

A new tile is in the list about 0.09 s after the app starts, and the other tiles settle into their new places over about **0.34 s**, fastest in the middle (ease in and out). Measured 2026-12-24 by sampling the Finder and Trash tiles' x every 3 ms while a probe app opened. The replica glides its tiles the same way (`DockReplicaGlide`); a new tile's icon grows in on its place.

## Launch bounce (measured 2026-12-26 with a magenta probe app whose launch blocks for 4 s)

- The icon hops **20 pt** (a 72 pt tile frame holding 58 pt of art: 0.28 of the frame) every **0.70 s**: a pure parabola, up 0.35 s and down 0.35 s, landing straight into the next hop with no rest.
- It hops until the app has finished starting, then completes the hop it is in. An app that is up before the first hop ends (Notes, pinned) still gets exactly one hop (0.68 s).
- It bounces for any launch (a click, Spotlight, `open`), not only a click on the tile. The new tile grows in as the first hop begins.
- The replica (`TaskbarBounce`) matches: 20 pt, 0.70 s, no rest, one-hop minimum, and the launch watcher in `TaskbarSurface` starts it from the process's first listing, once the new tile has finished growing in. Checked by recording the bounce panel's own window: peak 40 px (20 pt) and a 0.70-0.71 s period.
- Not done: a shelf that is hidden when the app starts (the real Dock comes up to bounce the icon; the replica does not bounce unseen), and the bounce for an app asking for attention (the Dock list exposes no such state).

## Minimized windows (measured 2026-12-26)

The real tile is the window's own picture (its shape, with its title bar and traffic lights) in a rounded rectangle, with the app's icon over its bottom-right corner. On a 73 pt tile (slot 77) with a 586 x 488 window: picture 68.8 x 57.3 pt (0.94 of the tile along its longest side, centred, corner about 4 pt), badge 22 pt, its right edge 1.5 pt inside the picture's and 3.4 pt below the picture's bottom. A window that has no picture yet (the Dock was restarted) shows the app's icon, dimmed to about 0.87, as the replica does with no picture.

The Dock restarts drop its minimized tiles (a window minimized before a restart has none until it is minimized again), and a minimized tile can be a fraction of a second late. Measure with the Dock shown by turning auto-hide off through System Events (no restart), not by changing the delay.

The replica (`DockMinimizedThumbnail`, `MinimizeSnapshot`) draws the same from `WindowPreviews`' last picture of the window. A minimized window cannot be captured, so the picture is taken as the window is being minimized: when the pointer goes down on a window's top-left corner, and on any click in a window at most every 5 s (Command-M is a key event, which would need Input Monitoring). Without Screen Recording there is no picture and the tile is the app's icon.
