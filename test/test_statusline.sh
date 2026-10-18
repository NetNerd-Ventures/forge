# shellcheck shell=bash
SL=forge/statusline/forge-statusline.sh
FIX=/tmp/forge-fixture
rm -rf "$FIX"; mkdir -p "$FIX/.forge" "$FIX/docs/plans" "$FIX/docs/specs"
echo '{"project":"fixture"}' > "$FIX/.forge/config.json"
git -C "$FIX" init -q -b feature/auth
git -C "$FIX" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
touch "$FIX/docs/specs/2026-01-01-x.md"
printf -- '- [x] a\n- [ ] b\n' > "$FIX/docs/plans/2026-01-01-feature-auth.md"

run_sl() { rm -f "${TMPDIR:-/tmp}/forge-status-v2-test-session-0001.cache"; bash "$SL" < test/fixtures/statusline-input.json; }

# A fresh cache must be readable on both GNU and BSD stat implementations.
CACHE="${TMPDIR:-/tmp}/forge-status-v2-test-session-0001.cache"
printf 'cached-project\tfeature/cache\t0\tBUILD\t32\t/verify\t1\tno\n' > "$CACHE"
CACHED="$(bash "$SL" < test/fixtures/statusline-input.json)"
assert_contains "$CACHED" "cached-project" "fresh status cache is used"
rm -f "$CACHE"

OUT="$(run_sl)"
assert_eq "2" "$(printf '%s\n' "$OUT" | wc -l | tr -d ' ')" "forge project renders two rows"
assert_contains "$OUT" "fixture"      "row 1 names the project"
assert_contains "$OUT" "feature/auth" "row 1 shows the branch"
assert_contains "$OUT" "41%"          "row 1 shows context percentage"
assert_contains "$OUT" "2.14"         "row 1 shows cost"
assert_contains "$OUT" "BUILD 1/2"    "row 2 shows the stage with progress"
assert_contains "$OUT" "/plan-execute" "row 2 shows the nudge"

# Stale-gate overlay: no .forge/last-verify exists, so gates are stale
assert_contains "$OUT" "pnpm verify" "stale gates add the verify overlay"

# Exit code must always be 0
run_sl >/dev/null 2>&1; assert_eq "0" "$?" "status line always exits 0"

# Non-forge directory degrades to one row and still exits 0
rm -f "$FIX/.forge/config.json"
OUT2="$(run_sl)"
assert_eq "1" "$(printf '%s\n' "$OUT2" | wc -l | tr -d ' ')" "non-forge project renders one row"
assert_contains "$OUT2" "Opus" "minimal row names the model"

# Garbage on stdin must not crash it
BAD="$(printf 'not json' | bash "$SL"; echo "exit=$?")"
assert_contains "$BAD" "exit=0" "invalid stdin still exits 0"

# --- CCSM waiting count (reads a file CCSM's server publishes; never the network) ---
SUM="${TMPDIR:-/tmp}/ccsm-summary-test.json"
now="$(date +%s)"

# fresh, waiting: 2 -> shown on the minimal (non-forge) row
jq --argjson t "$now" '.written_at=$t' test/fixtures/ccsm-summary-waiting.json > "$SUM"
OUT3="$(CCSM_SUMMARY_FILE="$SUM" run_sl)"
assert_contains "$OUT3" "⚠ 2 waiting" "fresh summary with waiting=2 shows the count"

# stale (60s old) -> absent: a dead server must not show a frozen count
jq --argjson t "$((now - 60))" '.written_at=$t' test/fixtures/ccsm-summary-waiting.json > "$SUM"
OUT4="$(CCSM_SUMMARY_FILE="$SUM" run_sl)"
case "$OUT4" in *waiting*) assert_eq "absent" "present" "stale summary shows nothing" ;; *) assert_eq "absent" "absent" "stale summary shows nothing" ;; esac

# fresh, waiting: 0 -> absent
jq --argjson t "$now" '.written_at=$t | .waiting=0' test/fixtures/ccsm-summary-waiting.json > "$SUM"
OUT5="$(CCSM_SUMMARY_FILE="$SUM" run_sl)"
case "$OUT5" in *waiting*) assert_eq "absent" "present" "waiting=0 shows nothing" ;; *) assert_eq "absent" "absent" "waiting=0 shows nothing" ;; esac

# malformed -> absent, exit 0, no stderr
printf 'not json' > "$SUM"
OUT6="$(CCSM_SUMMARY_FILE="$SUM" bash "$SL" < test/fixtures/statusline-input.json 2>/tmp/ccsm-err; echo "exit=$?")"
assert_contains "$OUT6" "exit=0" "malformed summary still exits 0"
assert_eq "0" "$(wc -c < /tmp/ccsm-err | tr -d ' ')" "malformed summary writes no stderr"

# absent file -> absent
rm -f "$SUM"
OUT7="$(CCSM_SUMMARY_FILE="$SUM" run_sl)"
case "$OUT7" in *waiting*) assert_eq "absent" "present" "missing summary shows nothing" ;; *) assert_eq "absent" "absent" "missing summary shows nothing" ;; esac

# fresh, waiting: 2, in a FORGE project -> on row 1 alongside the stage row
echo '{"project":"fixture"}' > "$FIX/.forge/config.json"
jq --argjson t "$now" '.written_at=$t' test/fixtures/ccsm-summary-waiting.json > "$SUM"
OUT8="$(CCSM_SUMMARY_FILE="$SUM" run_sl)"
assert_contains "$(printf '%s\n' "$OUT8" | sed -n 1p)" "⚠ 2 waiting" "forge row 1 carries the count"
assert_eq "2" "$(printf '%s\n' "$OUT8" | wc -l | tr -d ' ')" "forge project still renders exactly two rows"
rm -f "$SUM" /tmp/ccsm-err

rm -rf "$FIX"
