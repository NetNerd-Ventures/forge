# shellcheck shell=bash
# shellcheck source=forge/lib/project.sh
. forge/lib/project.sh

# Normalised: forge_root resolves symlinks via cd/pwd, and on macOS mktemp -d
# hands back /var/... which is a symlink to /private/var/...
FIX="$(cd "$(mktemp -d)" && pwd)"
mkdir -p "$FIX/.forge" "$FIX/docs/specs" "$FIX/docs/plans" "$FIX/src"
echo '{"project":"fixture"}' > "$FIX/.forge/config.json"
git -C "$FIX" init -q -b main
# Commit the config, otherwise the "clean tree" assertion below sees it as untracked.
git -C "$FIX" add -A
git -C "$FIX" -c user.email=t@t -c user.name=t commit -q -m init

assert_eq "$FIX" "$(forge_root "$FIX/src")" "forge_root walks up to .forge/config.json"
assert_eq "1" "$(forge_root /tmp >/dev/null 2>&1; echo $?)" "forge_root fails outside a forge project"

assert_eq "main" "$(forge_git_state "$FIX" | cut -f1)" "reads the branch"
assert_eq "0"    "$(forge_git_state "$FIX" | cut -f2)" "clean tree is 0 dirty"
echo "x" > "$FIX/src/a.ts"
assert_eq "1"    "$(forge_git_state "$FIX" | cut -f2)" "one untracked file is 1 dirty"

assert_eq "0" "$(forge_has_spec "$FIX")" "no spec files means 0"
touch "$FIX/docs/specs/2026-01-01-x.md"
assert_eq "1" "$(forge_has_spec "$FIX")" "a spec file means 1"

printf -- '- [x] a\n- [x] b\n- [ ] c\n' > "$FIX/docs/plans/2026-01-01-feature-auth.md"
assert_eq "$FIX/docs/plans/2026-01-01-feature-auth.md" \
  "$(forge_plan_for "$FIX" feature/auth)" "matches a plan by branch slug"
assert_eq "2" "$(forge_plan_progress "$FIX/docs/plans/2026-01-01-feature-auth.md" | cut -f1)" "counts ticked boxes"
assert_eq "3" "$(forge_plan_progress "$FIX/docs/plans/2026-01-01-feature-auth.md" | cut -f2)" "counts total boxes"
assert_eq "0" "$(forge_plan_progress "$FIX/docs/plans/nope.md" | cut -f2)" "missing plan is 0 total"

assert_eq "0" "$(forge_gates_fresh "$FIX")" "no stamp means gates are stale"
touch "$FIX/.forge/last-verify"
assert_eq "1" "$(forge_gates_fresh "$FIX")" "stamp newer than sources means fresh"
sleep 1; touch "$FIX/src/a.ts"
assert_eq "0" "$(forge_gates_fresh "$FIX")" "source newer than stamp means stale"

rm -rf "$FIX"
