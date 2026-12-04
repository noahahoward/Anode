#!/bin/bash
# Save GitHub's clone numbers for this repository, so they outlive the 14 days GitHub keeps.
#
#   ./clone-stats.sh
#
# install.sh makes a full clone of the repo, and GitHub counts full clones (not fetches, so an update does not add to
# it) in the repository's traffic data. That is the only count of installs there is: nothing is sent from anyone's Mac.
# GitHub shows the last 14 days only, so run this at least every two weeks. Each run merges what GitHub has into
# docs/clone-counts.csv, by date: a day seen again is replaced by the newer reading (a day read part-way through is
# completed by the next run), so running it twice does no harm. The file goes into the repo with the owner's own pushes.
#
# It needs the GitHub CLI (`gh`), signed in as someone who can push to the repository (GitHub only shows traffic to
# them). Overrides, for tests: ANODE_CLONE_COUNTS (the file), ANODE_STATS_REPO (owner/name; default: the origin remote).
#
# WHAT THE NUMBERS ARE NOT. A clone is not a person: they include bots, this Mac's own checkouts and a person who
# installs twice. The unique count is per day, so adding the days up counts someone once for each day they cloned: use
# GitHub's own 14-day unique figure (printed below) for people, and the clones column for the running total.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd -P)"
FILE="${ANODE_CLONE_COUNTS:-$ROOT/docs/clone-counts.csv}"
HEADER="date,clones,unique_cloners"
ROW='^[0-9]{4}-[0-9]{2}-[0-9]{2},[0-9]+,[0-9]+$'

die() { printf '✗ %s\n' "$1" >&2; exit 1; }

command -v gh >/dev/null 2>&1 || die "The GitHub CLI (gh) is not installed or not on the PATH. Install it (brew install gh) and sign in (gh auth login)."

REPO="${ANODE_STATS_REPO:-}"
if [ -z "$REPO" ]; then
  REPO="$(git -C "$ROOT" remote get-url origin 2>/dev/null | sed -E 's#^(https://github\.com/|git@github\.com:)##; s#\.git$##' || true)"
fi
printf '%s' "$REPO" | grep -qE '^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$' \
  || die "Cannot tell which GitHub repository this is (got '$REPO'). Set ANODE_STATS_REPO=owner/name."

# What GitHub knows now. Nothing is written until this has been read and checked.
JQ='"window,\(.count),\(.uniques)", (.clones[] | "\(.timestamp[0:10]),\(.count),\(.uniques)")'
ANSWER="$(gh api "repos/$REPO/traffic/clones" --jq "$JQ")" \
  || die "gh could not read the clone numbers for $REPO. Is it signed in (gh auth status) as someone who can push to it?"
WINDOW="$(printf '%s\n' "$ANSWER" | sed -n '1p')"
FRESH="$(printf '%s\n' "$ANSWER" | sed '1d' | grep -v '^$' || true)"
printf '%s\n' "$WINDOW" | grep -qE '^window,[0-9]+,[0-9]+$' || die "GitHub's answer was not the clone numbers, so nothing was saved."
if [ -n "$FRESH" ] && [ -n "$(printf '%s\n' "$FRESH" | grep -vE "$ROW" || true)" ]; then
  die "GitHub's answer had a line that is not a day's numbers, so nothing was saved."
fi

OLD=""
[ -f "$FILE" ] && OLD="$(grep -E "$ROW" "$FILE" || true)"

# Later lines win: the fresh reading of a day replaces the saved one.
MERGED="$( { printf '%s\n' "$OLD"; printf '%s\n' "$FRESH"; } \
  | awk -F, 'NF == 3 { row[$1] = $0 } END { for (d in row) print row[d] }' | LC_ALL=C sort )"

# A day that GitHub no longer has and the file never got is gone for good: say so.
# Noon UTC, not "now": date -j fills in what it is not given from the clock.
day_number() { echo $(( $(date -j -u -f "%Y-%m-%d %H:%M:%S" "$1 12:00:00" +%s) / 86400 )); }
if [ -n "$OLD" ] && [ -n "$FRESH" ]; then
  LAST_SAVED="$(printf '%s\n' "$OLD" | cut -d, -f1 | LC_ALL=C sort | tail -1)"
  FIRST_FRESH="$(printf '%s\n' "$FRESH" | cut -d, -f1 | LC_ALL=C sort | sed -n '1p')"
  LOST=$(( $(day_number "$FIRST_FRESH") - $(day_number "$LAST_SAVED") - 1 ))
  if [ "$LOST" -gt 0 ]; then
    printf '! %d day(s) between %s and %s are in neither the file nor GitHub any more, so they are lost. Run this at least every 14 days.\n' \
      "$LOST" "$LAST_SAVED" "$FIRST_FRESH" >&2
  fi
fi

mkdir -p "$(dirname "$FILE")"
TMP="$FILE.tmp.$$"
trap 'rm -f "$TMP"' EXIT
{ echo "$HEADER"; [ -n "$MERGED" ] && printf '%s\n' "$MERGED"; true; } > "$TMP"
mv "$TMP" "$FILE"

DAYS="$(grep -cE "$ROW" "$FILE" || true)"
TOTAL="$(grep -E "$ROW" "$FILE" | awk -F, '{ s += $2 } END { print s + 0 }')"
FIRST_DAY="$(grep -E "$ROW" "$FILE" | sed -n '1p' | cut -d, -f1)"
LAST_DAY="$(grep -E "$ROW" "$FILE" | tail -1 | cut -d, -f1)"
W_CLONES="$(printf '%s' "$WINDOW" | cut -d, -f2)"
W_UNIQUE="$(printf '%s' "$WINDOW" | cut -d, -f3)"

echo "Saved to ${FILE#"$ROOT"/}"
echo "  ${DAYS} day(s) recorded${FIRST_DAY:+, $FIRST_DAY to $LAST_DAY}: ${TOTAL} clones in all."
echo "  GitHub's last 14 days: ${W_CLONES} clones from ${W_UNIQUE} unique cloners."
echo "  A clone is not a person (bots, this Mac's own checkouts and re-installs are in it); the daily unique counts"
echo "  cannot be added up into people."
