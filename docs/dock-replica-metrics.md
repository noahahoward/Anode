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
- **Length limit:** the shelf is at most **0.9125 x screen width** (1642.5 pt of 1800). Past that the tile shrinks so the row fits (tile 96, 112 and 128 all came out at item width 93.16, height 109.16, shelf 1642.5 pt wide).
- Corner: continuous (squircle) shape; horizontal reach of the corner curve is about 0.31 x shelf height up to a limit of about 28 pt (shelf 30 -> 11, 38 -> 10.5, 46 -> 14, 68 -> 22.5, 84 and up -> 28). Outline: dark shelf, 1 px lighter edge.
- Running dot: 4 pt circle, centred on the item, its bottom 4 pt above the shelf's bottom edge (tile 88 and 64; assume 3 pt at tile <= 32, not measured). Badge: red circle at the icon's top-right.
- Separator: a thin vertical hairline, the item's full width is blank space either side of it.

## Hover label

Dark capsule, white text about 13 pt (SF), height 26 pt, width = text + about 24; a lighter 1 px edge; a small downward arrow 21 pt wide at its base, 7 pt tall,
centred on the tile, its tip 2 pt above the shelf's top edge (tile 64: capsule 1045-1071, arrow to 1078, shelf top 1080).

## Magnification (largesize 128, tile 64, item pitch 68)

Peak scale = largesize / tile (2.0) at the pointer; the items' width becomes `tile x scale + 4` and their height `tile x scale + 20`, growing upward (the shelf stays 84 pt high; the icons rise above it).
Falloff by distance from the pointer to an item's centre (scale - 1) / (peak - 1): 0 pt 1.0, 120 pt 0.90, 135 pt 0.83, 240 pt 0.5, 325 pt 0.07, from about 345 pt 0
(= 5.3 tiles; assumed to scale with the tile, not verified at other sizes). The row spreads: the shelf grew from 1202 to 1358 pt wide with the pointer near the left, to 1450 with it mid-row.

## Auto-hide (autohide on, no delay key)

Pointer to the bottom edge: the shelf starts moving about 0.15 s later (event latency included) and is fully shown after about 0.23 s of ease-out slide. Pointer away: it starts at once and is gone after about 0.23 s.
With `autohide-delay` set the start waits that long (not measured separately).

## Not measured

Tile sizes 33-47; left and right Docks (Task 9 measures them with the same tools); stack (folder) fan, grid and list; minimized-window tiles; the Dock's own bounce curve (the Bar's `TaskbarBounce` is reused).
