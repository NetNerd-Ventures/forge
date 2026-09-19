# shellcheck shell=bash
R=README.md
for c in forge-init forge-adopt wrap promote; do
  assert_contains "$(cat "$R")" "/$c" "README documents /$c"
done
for a in spec-interviewer supabase-guardian deploy-verifier vault-librarian; do
  assert_contains "$(cat "$R")" "$a" "README documents the $a agent"
done
assert_contains "$(cat "$R")" "free tier" "README carries the Supabase cost warning"
assert_eq "1.1.0" "$(jq -r '.version' forge/.claude-plugin/plugin.json)" "version is 1.1.0"

# Every skill on disk must be documented
for f in forge/skills/*/SKILL.md; do
  n="$(basename "$(dirname "$f")")"
  assert_contains "$(cat "$R")" "$n" "README documents the $n skill"
done
# Every hook event must be documented
for e in PreToolUse UserPromptSubmit SessionStart PostToolUse Stop; do
  assert_contains "$(cat "$R")" "$e" "README documents the $e hook"
done
# The maintenance runbook must cover the two-level cache that bit us
M=docs/runbooks/forge-maintenance.md
assert_eq "1" "$([ -f "$M" ] && echo 1 || echo 0)" "maintenance runbook exists"
assert_contains "$(cat "$M")" "marketplace" "runbook covers the marketplace clone"
assert_contains "$(cat "$M")" "install.sh" "runbook covers re-running the statusline installer"

# The CLAUDE.md template must reflect the pipeline, not the old direct-deploy flow
CM=forge/templates/repo/CLAUDE.md
assert_eq "0" "$(grep -c 'deploy-production.yml' "$CM")" "CLAUDE.md template no longer mentions deploy-production.yml"
assert_contains "$(cat "$CM")" "developer-workflow.md" "CLAUDE.md template points at the developer-workflow runbook"

# The Database section must be mode-neutral: parameterised, no bare branch names
DB_SECTION="$(awk '/^## Database/{f=1;next} /^## /{f=0} f' "$CM")"
assert_contains "$DB_SECTION" "{{PRODUCTION}}" "CLAUDE.md Database section is parameterised with {{PRODUCTION}}"
assert_eq "0" "$(printf '%s' "$DB_SECTION" | grep -ocE '\bstaging\b|\bmain\b')" "CLAUDE.md Database section has no bare staging/main words"
