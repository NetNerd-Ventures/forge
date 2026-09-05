# shellcheck shell=bash
SL=forge/statusline/forge-statusline.sh
FIX=/tmp/forge-fixture
rm -rf "$FIX"; mkdir -p "$FIX/.forge" "$FIX/docs/plans" "$FIX/docs/specs"
echo '{"project":"fixture"}' > "$FIX/.forge/config.json"
git -C "$FIX" init -q -b feature/auth
git -C "$FIX" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
touch "$FIX/docs/specs/2026-01-01-x.md"
printf -- '- [x] a\n- [ ] b\n' > "$FIX/docs/plans/2026-01-01-feature-auth.md"

run_sl() { rm -f "${TMPDIR:-/tmp}/forge-status-test-session-0001.cache"; bash "$SL" < test/fixtures/statusline-input.json; }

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

rm -rf "$FIX"
