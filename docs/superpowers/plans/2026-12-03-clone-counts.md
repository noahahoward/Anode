# Clone counts Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans. Steps use checkbox (`- [ ]`) syntax.

**Goal:** Save GitHub's daily clone numbers for the repo into a file that outlives GitHub's 14 days.

**Architecture:** One bash script merges `gh api .../traffic/clones` into `docs/clone-counts.csv` by date. A shell suite
with a stand-in `gh` proves the merge. Nothing is sent from anyone's Mac.

**Tech Stack:** bash 3.2 (macOS), `gh`, awk, `date -j`.

**Spec:** `docs/superpowers/specs/2026-12-03-clone-counts-design.md`

## Global Constraints

- `install.sh`, the app, `VERSION`, `CHANGELOG.md`, `UPDATE-NOTE.md` are not touched in the build steps (release files are done at push time by the release steps in CLAUDE.md).
- No test is run until the owner says push (CLAUDE.md). `bash -n` is not a test and is fine.
- No names of testers in anything written.
- Uses `ANODE_CLONE_COUNTS` (the file) and `ANODE_STATS_REPO` (`owner/name`, default from `origin`).

## Review Focus

- `gh` fails or is missing: the file is untouched, exit non-zero, a message that says what to do.
- `gh` answers with something that is not rows (an error page, empty): the file is untouched.
- No clones at all in 14 days (empty list): the file is kept, the run succeeds.
- A day fetched part-way is later replaced by the full day; a second run changes nothing.
- A run after more than 14 days since the last: a warning names the lost days.

---

### Task 1: `clone-stats.sh`, its data file and its test

**Files:**
- Create: `clone-stats.sh`, `docs/clone-counts.csv`, `Tests/clone-stats-tests.sh`
- Modify: `test.sh` (the suite loop, line 145), `README.md` (Build section)

**Interfaces:**
- `clone-stats.sh` takes no arguments. It asks `gh api repos/$REPO/traffic/clones --jq '…'` and expects lines: first
  `window,<clones>,<uniques>` (GitHub's 14-day totals), then one `YYYY-MM-DD,<clones>,<uniques>` per day.
- Exit 0 and file rewritten, or exit 1 and file unchanged.

- [ ] **Step 1: Write `Tests/clone-stats-tests.sh`** (a stand-in `gh` on PATH, answering as `gh api --jq` would, from a file the scenario names; `ANODE_CLONE_COUNTS` and `ANODE_STATS_REPO` in a temp folder). Scenarios, each printing `    ok`/`    FAIL` lines and ending with `N passed, M failed`: first run creates the file with header and sorted rows; second identical run changes nothing; a later answer replaces a partial day and adds the new one; `gh` exiting 1 leaves a seeded file byte-identical and exits non-zero; garbage output does the same; empty day list keeps the file and exits 0; a gap longer than 14 days prints a warning naming the days; no `gh` on PATH exits non-zero with a message.
- [ ] **Step 2: Write `clone-stats.sh`** as in the design: validate repo, fetch, validate rows, merge by date with later rows winning, write through a temp file and `mv`, print the summary and the "clones are not people" line.
- [ ] **Step 3: Seed `docs/clone-counts.csv`** with the days in hand (2026-11-18 from the first reading, 2026-11-19 to 2026-12-02 from the saved copy), then run `clone-stats.sh` once for real to add what GitHub has now (a read of the owner's own repo's stats; not a test).
- [ ] **Step 4: Wire it in**: add `clone-stats-tests` to the suite loop in `test.sh`; one README line under Build.
- [ ] **Step 5: `bash -n` on the two scripts.** The suite itself runs at push time with `./test.sh --full`.

## Self-review

Spec coverage: script, CSV, test, README, test.sh wiring, no change to install.sh or the app: each has a step. The
per-day-uniques caveat is printed by the script. Version and release files are left to the push steps.
