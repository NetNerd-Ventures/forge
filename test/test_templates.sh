# shellcheck shell=bash
T=forge/templates/repo
for f in AGENTS.md CLAUDE.md .claude/rules/supabase.md .claude/rules/testing.md .claude/settings.json \
         docs/plans/_template.md docs/runbooks/promote-to-production.md .gitignore.append \
         .cursor/rules/context.mdc .codex/config.toml; do
  assert_eq "1" "$([ -f "$T/$f" ] && echo 1 || echo 0)" "template $f exists"
done
assert_eq "1" "$(head -1 "$T/CLAUDE.md" | grep -c '^@AGENTS.md$')" "CLAUDE.md is an @AGENTS.md pointer"
assert_eq "1" "$(grep -c 'pnpm verify' "$T/AGENTS.md")" "AGENTS.md names the verify gate exactly once"
assert_contains "$(cat "$T/AGENTS.md")" "staging" "AGENTS.md states the integration branch"
assert_eq "1" "$(awk 'END{print (NR<=200)?1:0}' "$T/CLAUDE.md")" "CLAUDE.md is under the 200-line ceiling"
assert_eq "1" "$(awk 'END{print (NR<=200)?1:0}' "$T/AGENTS.md")" "AGENTS.md is under the 200-line ceiling"
assert_contains "$(jq -c '.enabledPlugins' "$T/.claude/settings.json")" "forge@andybass-forge" "project settings enable forge"
assert_contains "$(cat "$T/.codex/config.toml")" 'source_type = "git"' "Codex config declares a git marketplace"
assert_contains "$(sed -n '1,8p' "$T/.cursor/rules/context.mdc")" "alwaysApply: true" "Cursor rule always applies"
assert_contains "$(cat "$T/docs/plans/_template.md")" "**Gate:**" "plan template has a Gate section"
assert_contains "$(cat "$T/docs/plans/_template.md")" "Post-merge verification" "plan template has post-merge section"
assert_eq "0" "$(jq empty "$T/.claude/settings.json" >/dev/null 2>&1; echo $?)" "project settings.json is valid json"
assert_contains "$(sed -n '1,10p' "$T/.claude/rules/supabase.md")" "paths:" "rules files use paths globs"
