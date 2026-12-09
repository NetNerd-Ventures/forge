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
assert_eq "1" "$(jq '[.permissions.allow[] | select(. == "Bash(gh pr merge factory/*)")] | length' "$FS/settings.json")" "factory merge allowed"
assert_eq "1" "$(jq '[.permissions.deny[] | select(. == "Bash(gh pr merge*--admin*)")] | length' "$FS/settings.json")" "admin merge denied"
assert_eq "0" "$([ -e "$FS/none" ] && echo 1 || echo 0)" "no guard or CLAUDE.md created"
rm -rf "$FS"
