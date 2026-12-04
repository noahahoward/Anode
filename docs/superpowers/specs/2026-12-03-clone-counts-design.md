# Install counter: save GitHub's clone numbers

Approved by the owner on 2026-12-03 ("yes opt 1"). Small change, short design.

## Intent
The owner wants to see how many people have run the install command, as a read on how many users Anode has.
`install.sh` clones the repo, and GitHub counts full clones (not fetches, so updates do not add to it) in the
repository's traffic data. GitHub keeps only the last 14 days, so the numbers are saved before they roll off.

## Goals
- A running record of clones per day that outlives GitHub's 14 days.
- Nothing is sent from anyone's Mac. `install.sh` and the app are not touched.

## Non-goals / anti-goals
- No ping from `install.sh`, no check-in from the app (both would change what runs on other people's Macs; owner's
  own yes needed, and not given).
- No CI job and no commit to `main` by automation (only the owner changes `main`).
- No claim that the numbers are people: clones include bots, the owner's own machines and re-installs, and summing
  the daily unique counts counts a person once for each day they cloned. The record shows clones and per-day uniques,
  and the script says so when it prints.

## Approaches considered
1. **Hand-run script that merges GitHub's numbers into a CSV in the repo** (chosen). The owner's `gh` login already
   reaches the traffic data (it needs push access). The file reaches `main` only in the owner's own pushes.
2. A GitHub Action on a schedule: the default token cannot read traffic, it needs a stored personal token, and
   committing the result to `main` runs into main protection.
3. A launchd job on the Mac: a background item on the owner's Mac for something run a few times a month.

## Design
- `clone-stats.sh` (repo root, beside the other scripts): `gh api repos/<owner>/<repo>/traffic/clones`, merged by date
  into `docs/clone-counts.csv` (`date,clones,unique_cloners`). A later fetch of a day replaces the earlier one (a day
  fetched part-way through is completed by the next run). The file is replaced only after a good fetch and merge, so a
  failed `gh` leaves it as it was.
- It prints the days covered, total clones recorded, and the unique cloners of the last 14 days, and warns when there
  is a gap (days GitHub no longer has and the file never got).
- Overrides, for tests: `ANODE_CLONE_COUNTS` (the file), `ANODE_STATS_REPO` (default: from `origin`).
- `docs/clone-counts.csv`: seeded with the days already in hand (Nov 18 to Dec 3).
- `Tests/clone-stats-tests.sh` with a stand-in `gh`, run beside the other shell suites by `test.sh`.
- README: one line under Build, how to run it and why.
- Version: no new capability for the person using the app, so the last number: 1.30.3. CHANGELOG entry and UPDATE-NOTE
  say so in plain words, and the owner decides when to push.
