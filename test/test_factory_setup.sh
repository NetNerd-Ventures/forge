# shellcheck shell=bash
# factory-machine-setup.sh on a machine without Andy's autonomy guard or global CLAUDE.md,
# and with a settings.json that has none of the keys it edits.
FS="$(cd "$(mktemp -d)" && pwd)"
echo '{}' > "$FS/settings.json"
out="$(FACTORY_SETTINGS="$FS/settings.json" FACTORY_GUARD="$FS/none/guard.py" FACTORY_CLAUDEMD="$FS/none/CLAUDE.md" \
  bash docs/runbooks/factory-machine-setup.sh 2>&1)"; rc=$?
assert_eq "0" "$rc" "setup succeeds without the guard or CLAUDE.md"
assert_contains "$out" "autonomy guard not found" "setup says it skipped the guard"
assert_contains "$out" "CLAUDE.md not found" "setup says it skipped CLAUDE.md"
# Fail closed: without the guard's pinned-merge check, merge/ready are not pre-allowed.
assert_eq "0" "$(jq '[.permissions.allow[] | select(. == "Bash(gh pr merge factory/*)" or . == "Bash(gh pr ready factory/*)")] | length' "$FS/settings.json")" "no merge/ready allow without the guard"
assert_eq "1" "$(jq '[.permissions.allow[] | select(. == "Bash(gh issue create *)")] | length' "$FS/settings.json")" "factory issue commands allowed"
assert_eq "1" "$(jq '[.permissions.deny[] | select(. == "Bash(gh pr merge*--admin*)")] | length' "$FS/settings.json")" "admin merge denied"
assert_eq "0" "$([ -e "$FS/none" ] && echo 1 || echo 0)" "no guard or CLAUDE.md created"

# Without the guard, existing blanket denies stay and earlier factory allows are removed.
jq -n '{permissions:{deny:["Bash(gh pr merge*)","Bash(gh pr ready*)"],allow:["Bash(gh pr merge factory/*)","Bash(ls)"]}}' > "$FS/settings.json"
FACTORY_SETTINGS="$FS/settings.json" FACTORY_GUARD="$FS/none/guard.py" FACTORY_CLAUDEMD="$FS/none/CLAUDE.md" \
  bash docs/runbooks/factory-machine-setup.sh >/dev/null 2>&1
assert_eq "2" "$(jq '[.permissions.deny[] | select(. == "Bash(gh pr merge*)" or . == "Bash(gh pr ready*)")] | length' "$FS/settings.json")" "blanket merge/ready denies kept without the guard"
assert_eq '["Bash(ls)"]' "$(jq -c '[.permissions.allow[] | select(startswith("Bash(gh") | not)]' "$FS/settings.json")" "unrelated allows kept"
assert_eq "0" "$(jq '[.permissions.allow[] | select(. == "Bash(gh pr merge factory/*)")] | length' "$FS/settings.json")" "earlier factory merge allow removed without the guard"

# The .git/worktrees sandbox grant an earlier version wrote does nothing: it is removed, never added.
jq -n '{sandbox:{filesystem:{allowWrite:["~/.npm","~/Development/**/.git/worktrees"]}}}' > "$FS/settings.json"
FACTORY_SETTINGS="$FS/settings.json" FACTORY_GUARD="$FS/none/guard.py" FACTORY_CLAUDEMD="$FS/none/CLAUDE.md" \
  bash docs/runbooks/factory-machine-setup.sh >/dev/null 2>&1
assert_eq '["~/.npm"]' "$(jq -c '.sandbox.filesystem.allowWrite' "$FS/settings.json")" "stale .git/worktrees sandbox grant removed, other grants kept"
echo '{}' > "$FS/settings.json"
FACTORY_SETTINGS="$FS/settings.json" FACTORY_GUARD="$FS/none/guard.py" FACTORY_CLAUDEMD="$FS/none/CLAUDE.md" \
  bash docs/runbooks/factory-machine-setup.sh >/dev/null 2>&1
assert_eq "null" "$(jq -c '.sandbox' "$FS/settings.json")" "setup adds no sandbox settings"
rm -rf "$FS"
