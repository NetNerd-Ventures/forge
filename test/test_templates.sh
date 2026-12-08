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
assert_contains "$(jq -c '.enabledPlugins' "$T/.claude/settings.json")" "forge@netnerd-forge" "project settings enable forge"
assert_eq "NetNerd-Ventures/forge" "$(jq -r '.extraKnownMarketplaces["netnerd-forge"].source.repo // empty' "$T/.claude/settings.json")" "project settings add the netnerd-forge marketplace from NetNerd-Ventures/forge"
assert_eq "" "$(grep -rIl andybass "$T" forge/skills/project-brain/templates || true)" "no project template names the andybass account or marketplace"
assert_contains "$(cat "$T/.codex/config.toml")" 'source_type = "git"' "Codex config declares a git marketplace"
assert_contains "$(sed -n '1,8p' "$T/.cursor/rules/context.mdc")" "alwaysApply: true" "Cursor rule always applies"
assert_contains "$(cat "$T/docs/plans/_template.md")" "**Gate:**" "plan template has a Gate section"
assert_contains "$(cat "$T/docs/plans/_template.md")" "Post-merge verification" "plan template has post-merge section"
assert_eq "0" "$(jq empty "$T/.claude/settings.json" >/dev/null 2>&1; echo $?)" "project settings.json is valid json"
assert_contains "$(sed -n '1,10p' "$T/.claude/rules/supabase.md")" "paths:" "rules files use paths globs"

# Parallel-work template files: env carry-over into worktrees, and worktrees ignored
assert_eq "1" "$([ -f "$T/.worktreeinclude" ] && echo 1 || echo 0)" "template .worktreeinclude exists"
assert_contains "$(cat "$T/.worktreeinclude")" ".env.local" ".worktreeinclude carries .env.local"
assert_eq "0" "$(grep -vE '^#|^$' "$T/.worktreeinclude" | grep -ciE 'prod|preview|backup' || true)" ".worktreeinclude never names a production, preview or backup env file"
assert_contains "$(cat "$T/.gitignore.append")" ".claude/worktrees/" "gitignore.append ignores .claude/worktrees/"
assert_contains "$(cat "$T/.worktreeinclude")" ".forge/local.json" ".worktreeinclude carries the vault pointer so /wrap works in a worktree"

# Generated AGENTS.md must not tell agents to refuse repos owned by other organizations
for f in forge/templates/repo/AGENTS.md forge/skills/project-brain/templates/AGENTS.md; do
  # shellcheck disable=SC2016  # backticks are literal Markdown, not expansion
  assert_eq "0" "$(grep -c 'Outside the org\|Outside `NetNerd-Ventures`\|owned by \*\*NetNerd-Ventures\*\*' "$f")" "$f: no NetNerd-only refusal"
  assert_contains "$(cat "$f")" "personal account" "$f: only personal-account private repos need a transfer"
done

# Generated projects name no one: no person, no personal wiki or reporter.
for f in forge/templates/repo/AGENTS.md forge/skills/project-brain/templates/AGENTS.md forge/skills/project-brain/templates/STATE.md; do
  assert_eq "0" "$(grep -c -E 'Andy|LLM Wiki|portfolio reporter' "$f" || true)" "$f names no person, personal wiki or reporter"
done
assert_contains "$(cat forge/templates/repo/AGENTS.md)" "never merge unless a maintainer approved the merge" "template: merge needs a maintainer's approval"
