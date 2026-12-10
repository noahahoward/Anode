# Swapped memory by app — design

Status: approved and built. Target version: 1.36.0 (a new capability).

## Intent

Anode shows total swap (`vm.swapusage`) and each app's memory footprint, but not which apps
are holding the swapped memory. The owner wants to see it per app (not per browser tab), for
example how much of Brave is swapped out.

The existing Memory column is `ri_phys_footprint`, the number Activity Monitor calls Memory.
It already counts compressed and swapped pages. What is missing is the split of that figure
into "in RAM" and "swapped or compressed".

## Goals

- A "Swapped" column in the Processes table, one figure per app row (the rows already sum an
  app's processes, so Brave's renderers are one row).
- A "Most swapped or compressed" list on the Resources → Memory card: the top 8 apps.
- Zero cost when neither view is showing.

## Non-goals

- Per tab. Brave names tabs only in its own Task Manager; nothing in the process table does.
- History, graphs or alerts for per-app swap. Memory Watch is untouched.
- Root-owned processes (WindowServer and the daemons). They cannot be read, as with the other
  per-process columns.
- A Settings switch. There is no setting, so nothing changes for existing installs.

## Anti-goals (a failure even if it works)

- The figure claims to be exactly "in the swap file". macOS does not split compressed from
  swapped per process, so it must be labeled "swapped or compressed". An app column can sum
  to more than the real swap total (measured: 9.1 GB across apps against 3.4 GB in the swap file).
- Any battery cost while no RAM view is open.

## Constraints

- No sudo in the base app. The data source must work for the owner's own processes with no
  privileges.
- Measured on this Mac: `proc_pidinfo(PROC_PIDREGIONINFO)` reports `pri_pages_swapped_out`
  per memory region for same-uid processes. A full sweep of 574 processes took 0.72 s; Brave's
  biggest process alone has 21,000 regions (16 ms). Far too heavy for the every-tick sampler.
- Footprint minus resident is not a substitute: Brave's largest renderer has resident above footprint.
- A "—" in the table means "not measured", never zero (the table's own rule).

## Approaches considered

1. **Column plus card (chosen).** Column in the Processes table and a list on the Resources
   Memory card. Same data feeds both.
2. Resources card only. Smaller, but the answer is two clicks away from the table.
3. Always-on tracking, so Memory Watch could warn about an app quietly swapping. Rejected by
   the owner for battery: sample only while a RAM view is open.

## Design

**When it runs.** One gate: the bottom ledger's subject is Memory (`bottomContext == .memory`).
That is true when the Processes table is sorted by Memory or Swapped, or when the Memory card
is selected in Resources. The Anode window must also be visible. The gate opening starts a
sweep at once and then one every ~20 s. The gate closing stops it and clears the results, so
the column shows "—" rather than stale numbers.

**The sweep.** A new sampler in PowerKit, run on a background queue, never the main thread.
For each readable same-uid process whose footprint is at least 32 MB, walk its regions and sum
`pri_pages_swapped_out` times the page size. Results are keyed by `ProcessKey` (pid plus
start time) so a reused pid is never credited with another process's pages. The region
reader is injected so the summing, floor and key logic are testable without a real process.
Processes under the floor are not walked; an app whose processes are all under the floor shows "—".
A partly measured app is a lower bound, short by at most the floor per skipped process.

**Table.** New column `swapped`, titled "Swapped". The app row's value is the sum over its
processes. Sorting by it keeps the bottom on Memory (`BottomContext.forSortKey` maps it to
`.memory`), so sorting does not turn the sweep off. Tooltip says plainly: swapped out or
compressed, counted at the uncompressed size, same basis as Memory; the swap file itself is smaller.

**Resources → Memory.** A "Most swapped or compressed" block of the top 8 apps (name, bytes), with
"Measuring…" until the first sweep lands. A footnote row gives the real swap-file figure
("In swap file: X of Y; the rest is compressed in RAM") so the two numbers are never read as one.

## My calls (not discussed; the owner can overturn)

- 20 s cadence and a 32 MB floor; the builder retunes both after measuring (target well under
  0.3 s CPU per sweep).
- Top 8 rows on the Memory card.
- Reword the existing Memory column tooltip, "Resident footprint", to say it is the Activity
  Monitor Memory figure including compressed and swapped. The old wording is inaccurate.
- Results are cleared when the gate closes, rather than kept with an age.

## Left to the builder

Exact wiring of the gate into the existing refresh loop; column width and number format;
where the sampler's last result lives; test file layout.

## Process notes

- Tests: pure PowerKit tests for the sampler (summing, floor, pid reuse, gate on and off),
  and a `BottomContext` test for the new sort key. No tests are run until the owner says push.
- The working tree has another session's uncommitted fan-curve edits (including `Settings.swift`).
  This feature touches none of those files and should not be committed together with them.
- At push: bump to 1.36.0; CHANGELOG, UPDATE-NOTE, tag, GitHub Release and the clone-stats refresh, as CLAUDE.md says.
