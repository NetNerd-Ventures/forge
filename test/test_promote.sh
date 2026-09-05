# shellcheck shell=bash
P=forge/scripts/promote-preflight.sh
FIX="$(cd "$(mktemp -d)" && pwd)"; mkdir -p "$FIX/.forge" "$FIX/docs/plans" "$FIX/src"
jq -n '{project:"acme",branches:{integration:"staging",production:"main"}}' > "$FIX/.forge/config.json"
# Real forge projects gitignore the verify stamp (it is in .gitignore.append). Without
# this the fixture's own stamp makes the tree dirty and the green case can never pass.
printf '.forge/last-verify\n.forge/local.json\n' > "$FIX/.gitignore"
git -C "$FIX" init -q -b feature/x
git -C "$FIX" add -A
git -C "$FIX" -c user.email=t@t -c user.name=t commit -q -m init

OUT="$(FORGE_SKIP_CI=1 bash "$P" "$FIX" 2>&1)"; RC=$?
assert_eq "1" "$RC" "fails when not on staging"
assert_contains "$OUT" "FAIL: branch" "says which check failed"

git -C "$FIX" checkout -q -b staging
printf -- '- [ ] unfinished\n' > "$FIX/docs/plans/2026-01-01-x.md"
git -C "$FIX" add -A; git -C "$FIX" -c user.email=t@t -c user.name=t commit -q -m plan
OUT2="$(FORGE_SKIP_CI=1 bash "$P" "$FIX" 2>&1)"
assert_contains "$OUT2" "FAIL: plan" "fails on an unfinished plan"

printf -- '- [x] finished\n' > "$FIX/docs/plans/2026-01-01-x.md"
git -C "$FIX" add -A; git -C "$FIX" -c user.email=t@t -c user.name=t commit -q -m "done"
touch "$FIX/.forge/last-verify"
OUT3="$(FORGE_SKIP_CI=1 bash "$P" "$FIX" 2>&1)"; RC3=$?
assert_eq "0" "$RC3" "passes when every precondition holds"
assert_eq "0" "$(printf '%s' "$OUT3" | grep -c 'FAIL:' || true)" "reports no failures when green"

echo "x" > "$FIX/src/dirty.ts"
OUT4="$(FORGE_SKIP_CI=1 bash "$P" "$FIX" 2>&1)"
assert_contains "$OUT4" "FAIL: working tree" "fails on a dirty tree"

# Every check must run, so one invocation lists everything that is wrong
git -C "$FIX" checkout -q -b feature/y
printf -- '- [ ] again unfinished\n' > "$FIX/docs/plans/2026-01-02-y.md"
OUT5="$(FORGE_SKIP_CI=1 bash "$P" "$FIX" 2>&1)"
assert_eq "1" "$(printf '%s' "$OUT5" | grep -c 'FAIL: branch' || true)" "reports the branch failure"
assert_eq "1" "$(printf '%s' "$OUT5" | grep -c 'FAIL: working tree' || true)" "reports the dirty-tree failure in the same run"
assert_eq "1" "$(printf '%s' "$OUT5" | grep -c 'FAIL: plan' || true)" "reports the plan failure in the same run"

# Read-only
assert_eq "1" "$([ -f "$FIX/.forge/last-verify" ] && echo 1 || echo 0)" "preflight does not remove the verify stamp"
assert_eq "1" "$(bash "$P" /nonexistent >/dev/null 2>&1; echo $?)" "refuses a non-forge directory"

rm -rf "$FIX"
