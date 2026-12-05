# shellcheck shell=bash
MS=forge/scripts/merge-settings.sh
TPLS=forge/templates/repo/.claude/settings.json
NTPL="$(jq '.permissions.deny | length' "$TPLS")"
NBASE=$((NTPL - 1))   # off the pipeline: no Bash(gh pr create*); on it: no blanket merge deny

# An existing settings file gains the missing deny rules and loses nothing
MSF="$(cd "$(mktemp -d)" && pwd)"
mkdir -p "$MSF/.claude"
jq -n '{model:"opus", permissions:{allow:["Read"], deny:["Read(**/.env)","Bash(custom *)"]}, enabledPlugins:{"x@y":true}}' > "$MSF/.claude/settings.json"
BEFORE="$(md5 -q "$MSF/.claude/settings.json")"
DRY="$(bash "$MS" "$MSF")"
assert_contains "$DRY" "add: permissions.deny Bash(gh pr merge*--admin*)" "dry run lists a missing template rule"
assert_eq "0" "$(printf '%s' "$DRY" | grep -c 'add: permissions.deny Read(\*\*/.env)$' || true)" "dry run does not list a rule the repo already has"
assert_eq "$BEFORE" "$(md5 -q "$MSF/.claude/settings.json")" "dry run never modifies the file"
bash "$MS" "$MSF" --apply >/dev/null
assert_eq "opus" "$(jq -r '.model' "$MSF/.claude/settings.json")" "apply keeps unrelated keys"
assert_eq "true" "$(jq -r '.enabledPlugins["x@y"]' "$MSF/.claude/settings.json")" "apply keeps enabledPlugins"
assert_eq '["Read"]' "$(jq -c '.permissions.allow' "$MSF/.claude/settings.json")" "apply keeps allow rules"
assert_eq '["Read(**/.env)","Bash(custom *)"]' "$(jq -c '.permissions.deny[0:2]' "$MSF/.claude/settings.json")" "apply keeps existing deny rules first, in order"
assert_eq "$((NBASE + 1))" "$(jq '.permissions.deny | length' "$MSF/.claude/settings.json")" "apply adds each missing baseline rule exactly once"
assert_eq "0" "$(jq '[.permissions.deny[] | select(. == "Bash(gh pr create*)")] | length' "$MSF/.claude/settings.json")" "a repo off the pipeline keeps gh pr create available for draft PRs"
assert_contains "$(bash "$MS" "$MSF")" "nothing to add" "a second run has nothing to add"
rm -rf "$MSF"

# No settings file: the template is written only with --apply
MSN="$(cd "$(mktemp -d)" && pwd)"
assert_contains "$(bash "$MS" "$MSN")" "create: .claude/settings.json" "a repo without settings is offered the template"
assert_eq "0" "$([ -f "$MSN/.claude/settings.json" ] && echo 1 || echo 0)" "dry run creates nothing"
bash "$MS" "$MSN" --apply >/dev/null
assert_eq "$NBASE" "$(jq '.permissions.deny | length' "$MSN/.claude/settings.json")" "apply writes the baseline for a repo off the pipeline"
assert_eq "1" "$(jq '[.permissions.deny[] | select(. == "Bash(gh pr merge*)")] | length' "$MSN/.claude/settings.json")" "a repo off the pipeline keeps the blanket merge deny"
rm -rf "$MSN"

# Invalid JSON is refused and left alone
MSB="$(cd "$(mktemp -d)" && pwd)"
mkdir -p "$MSB/.claude"; printf '{bad' > "$MSB/.claude/settings.json"
assert_eq "1" "$(bash "$MS" "$MSB" --apply >/dev/null 2>&1; echo $?)" "invalid json exits 1"
assert_eq "{bad" "$(cat "$MSB/.claude/settings.json")" "invalid json is never rewritten"
rm -rf "$MSB"

# A repo on the forge-ci pipeline gets the full template, gh pr create included
MSP="$(cd "$(mktemp -d)" && pwd)"
mkdir -p "$MSP/.forge"
jq -n '{pipeline:{mode:"single-tier"}}' > "$MSP/.forge/config.json"
bash "$MS" "$MSP" --apply >/dev/null
assert_eq "$NBASE" "$(jq '.permissions.deny | length' "$MSP/.claude/settings.json")" "a pipeline repo gets every template rule but the blanket merge deny"
assert_eq "0" "$(jq '[.permissions.deny[] | select(. == "Bash(gh pr merge*)")] | length' "$MSP/.claude/settings.json")" "a pipeline repo leaves merges to the guard so /factory can merge"
assert_eq "1" "$(jq '[.permissions.deny[] | select(. == "Bash(gh pr create*)")] | length' "$MSP/.claude/settings.json")" "a pipeline repo denies gh pr create (open-pr.yml opens the PR)"
rm -rf "$MSP"
MSO="$(cd "$(mktemp -d)" && pwd)"
mkdir -p "$MSO/.github/workflows"; touch "$MSO/.github/workflows/open-pr.yml"
assert_contains "$(bash "$MS" "$MSO")" "create: .claude/settings.json" "an open-pr.yml repo is offered the template"
bash "$MS" "$MSO" --apply >/dev/null
assert_eq "1" "$(jq '[.permissions.deny[] | select(. == "Bash(gh pr create*)")] | length' "$MSO/.claude/settings.json")" "an open-pr.yml caller alone counts as the pipeline"
assert_eq "1" "$(jq '[.permissions.deny[] | select(. == "Bash(gh pr merge*)")] | length' "$MSO/.claude/settings.json")" "without .forge/config.json the guard hook is off, so the blanket merge deny stays"
rm -rf "$MSO"

# The /factory approver merges factory/* PRs on pipeline repos, and a deny rule beats every
# allow and hook exception. So a pipeline repo gets only the --admin/--auto merge denies
# (guard rule 6 refuses other hand merges there); a repo off the pipeline keeps the blanket.
assert_eq "3" "$(jq '[.permissions.deny[] | select(. == "Bash(gh pr merge*)" or . == "Bash(gh pr merge*--admin*)" or . == "Bash(gh pr merge*--auto*)")] | length' "$TPLS")" "template carries the blanket, --admin and --auto merge denies"
MSX="$(cd "$(mktemp -d)" && pwd)"
mkdir -p "$MSX/.claude" "$MSX/.forge"
jq -n '{pipeline:{mode:"single-tier"}}' > "$MSX/.forge/config.json"
jq -n '{permissions:{deny:["Bash(custom *)","Bash(gh pr merge*)"]}}' > "$MSX/.claude/settings.json"
assert_contains "$(bash "$MS" "$MSX")" "remove: permissions.deny Bash(gh pr merge*)" "dry run lists the blanket merge deny on a pipeline repo"
assert_eq "1" "$(jq '[.permissions.deny[] | select(. == "Bash(gh pr merge*)")] | length' "$MSX/.claude/settings.json")" "dry run leaves the rule in place"
bash "$MS" "$MSX" --apply >/dev/null
assert_eq "0" "$(jq '[.permissions.deny[] | select(. == "Bash(gh pr merge*)")] | length' "$MSX/.claude/settings.json")" "apply removes the blanket merge deny on a pipeline repo"
assert_eq "Bash(custom *)" "$(jq -r '.permissions.deny[0]' "$MSX/.claude/settings.json")" "apply keeps other existing rules first"
assert_contains "$(bash "$MS" "$MSX")" "nothing to add" "after removal a second run has nothing to do"
rm -rf "$MSX"
MSY="$(cd "$(mktemp -d)" && pwd)"
mkdir -p "$MSY/.claude"
jq -n '{permissions:{deny:["Bash(gh pr merge*)"]}}' > "$MSY/.claude/settings.json"
assert_eq "0" "$(bash "$MS" "$MSY" | grep -c '^remove:' || true)" "a repo off the pipeline is never offered the removal"
bash "$MS" "$MSY" --apply >/dev/null
assert_eq "1" "$(jq '[.permissions.deny[] | select(. == "Bash(gh pr merge*)")] | length' "$MSY/.claude/settings.json")" "a repo off the pipeline keeps the blanket merge deny on apply"
rm -rf "$MSY"
