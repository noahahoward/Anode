#!/bin/bash
# clone-stats.sh, tried with a stand-in `gh` that answers as `gh api … --jq` would (a line `window,clones,uniques`, then a
# line `date,clones,uniques` a day). Nothing here reaches GitHub, and the script's own docs/clone-counts.csv is never
# touched: every run is given a file in this test's own folder (ANODE_CLONE_COUNTS).
#
#   Tests/clone-stats-tests.sh        run by test.sh, beside the other shell suites
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT

ok()  { printf '    ok    %s\n' "$1"; }
bad() { printf '    FAIL  %s\n' "$1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/          | /'; }
check() { local what="$1"; shift; if "$@"; then ok "$what"; else bad "$what" "${OUT:-}"; fi; }

# The stand-in: logs how it was asked, then fails (STUB_FAIL set) or prints the file STUB_ANSWER names.
mkdir -p "$T/bin"
cat > "$T/bin/gh" <<'GH'
#!/bin/sh
echo "$@" >> "$STUB_LOG"
if [ -n "${STUB_FAIL:-}" ]; then echo "gh: not signed in" >&2; exit 1; fi
cat "$STUB_ANSWER"
GH
chmod +x "$T/bin/gh"

# run ANSWER_FILE: the script, against file $F, with the stand-in first on the PATH. Sets OUT (everything it printed) and STATUS.
run() {
  OUT="$(PATH="$T/bin:$PATH" ANODE_CLONE_COUNTS="$F" ANODE_STATS_REPO="${REPO:-owner/name}" STUB_ANSWER="$1" STUB_LOG="$T/gh.log" \
        "$ROOT/clone-stats.sh" 2>&1)"
  STATUS=$?
}
answer() { local f="$T/answer-$1"; shift; printf '%s\n' "$@" > "$f"; echo "$f"; }
has()   { printf '%s\n' "$OUT" | grep -qF -- "$1"; }
file_is() { printf '%s\n' "$@" | cmp -s - "$F"; }       # the file holds exactly these lines
same_as_before() { cmp -s "$F" "$T/before"; }
HEAD_ROW="date,clones,unique_cloners"

scenarios() {
echo "1. First run: the file is made"
F="$T/c1.csv"; : > "$T/gh.log"
run "$(answer 1 'window,12,5' '2026-11-02,7,4' '2026-11-01,5,2')"
check "exits cleanly"                                          [ "$STATUS" = 0 ]
check "the file has the header and the days, oldest first"    file_is "$HEAD_ROW" "2026-11-01,5,2" "2026-11-02,7,4"
check "it asked for this repository's clone traffic"         grep -qF "api repos/owner/name/traffic/clones" "$T/gh.log"
check "it says how many days and clones"                      has "2 day(s) recorded, 2026-11-01 to 2026-11-02: 12 clones in all."
check "it gives GitHub's own 14-day unique figure"            has "12 clones from 5 unique cloners"
check "it says a clone is not a person"                       has "A clone is not a person"

echo "2. The same answer again changes nothing"
cp "$F" "$T/before"
run "$T/answer-1"
check "exits cleanly"                                          [ "$STATUS" = 0 ]
check "the file is the same"                                  same_as_before

echo "3. A later answer replaces a day read part-way and adds a new one"
run "$(answer 3 'window,20,7' '2026-11-02,9,4' '2026-11-03,3,1')"
check "exits cleanly"                                          [ "$STATUS" = 0 ]
check "the day GitHub no longer shows is kept"                file_is "$HEAD_ROW" "2026-11-01,5,2" "2026-11-02,9,4" "2026-11-03,3,1"

echo "4. gh fails: the file is left as it was"
cp "$F" "$T/before"
OUT="$(PATH="$T/bin:$PATH" ANODE_CLONE_COUNTS="$F" ANODE_STATS_REPO=owner/name STUB_FAIL=1 STUB_ANSWER=/dev/null STUB_LOG="$T/gh.log" "$ROOT/clone-stats.sh" 2>&1)"; STATUS=$?
check "exits with an error"                                    [ "$STATUS" != 0 ]
check "says what to do"                                        has "gh could not read the clone numbers"
check "the file is the same"                                  same_as_before

echo "5. gh answers with something that is not the numbers: the file is left as it was"
run "$(answer 5a '<html>Not Found</html>')"
check "an error page: exits with an error"                     [ "$STATUS" != 0 ]
check "an error page: nothing was saved"                       has "nothing was saved"
check "an error page: the file is the same"                   same_as_before
run "$(answer 5b 'window,1,1' 'not a day')"
check "a bad line: exits with an error"                        [ "$STATUS" != 0 ]
check "a bad line: the file is the same"                      same_as_before

echo "6. No clones at all in 14 days: the file is kept"
run "$(answer 6 'window,0,0')"
check "exits cleanly"                                          [ "$STATUS" = 0 ]
check "the file is the same"                                  same_as_before

echo "7. More than 14 days since the last run: the lost days are named"
F="$T/c7.csv"; printf '%s\n' "$HEAD_ROW" "2026-11-03,3,1" > "$F"
run "$(answer 7 'window,4,2' '2026-11-20,4,2')"
check "exits cleanly"                                          [ "$STATUS" = 0 ]
check "warns, naming how many days and between which"         has "16 day(s) between 2026-11-03 and 2026-11-20"
check "both days are in the file"                              file_is "$HEAD_ROW" "2026-11-03,3,1" "2026-11-20,4,2"
F="$T/c7b.csv"; printf '%s\n' "$HEAD_ROW" "2026-11-03,3,1" > "$F"
run "$(answer 7b 'window,4,2' '2026-11-04,4,2')"
check "the next day after the last saved is no gap"           [ "$(printf '%s\n' "$OUT" | grep -c 'lost')" = 0 ]

echo "8. No gh installed"
mkdir -p "$T/nogh"; ln -sf "$(command -v dirname)" "$T/nogh/dirname"
F="$T/c8.csv"
OUT="$(PATH="$T/nogh" ANODE_CLONE_COUNTS="$F" ANODE_STATS_REPO=owner/name "$ROOT/clone-stats.sh" 2>&1)"; STATUS=$?
check "exits with an error"                                    [ "$STATUS" != 0 ]
check "says gh is not installed"                               has "GitHub CLI (gh) is not installed"
check "makes no file"                                          [ ! -e "$F" ]

echo "9. Which repository: from origin, or ANODE_STATS_REPO, or it stops"
for url in "https://github.com/c/d.git" "git@github.com:c/d.git"; do
  rm -rf "$T/checkout"; mkdir -p "$T/checkout"; cp "$ROOT/clone-stats.sh" "$T/checkout/"
  git -C "$T/checkout" init -q && git -C "$T/checkout" remote add origin "$url"
  : > "$T/gh.log"; F="$T/c9.csv"; rm -f "$F"
  OUT="$(PATH="$T/bin:$PATH" ANODE_CLONE_COUNTS="$F" STUB_ANSWER="$T/answer-1" STUB_LOG="$T/gh.log" "$T/checkout/clone-stats.sh" 2>&1)"; STATUS=$?
  check "$url: asks about c/d"                                 grep -qF "repos/c/d/traffic/clones" "$T/gh.log"
done
REPO="nonsense"; F="$T/c9b.csv"
run "$T/answer-1"
check "a repository name that is not owner/name stops it"     [ "$STATUS" != 0 ]
check "and says to set ANODE_STATS_REPO"                       has "ANODE_STATS_REPO"
unset REPO

}

# The lines go to a file so they can be counted, the way test.sh reads them: "N passed, M failed".
scenarios > "$T/result" 2>&1
cat "$T/result"
PASS="$(grep -c '^    ok ' "$T/result")"
FAIL="$(grep -c '^    FAIL ' "$T/result")"
echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
