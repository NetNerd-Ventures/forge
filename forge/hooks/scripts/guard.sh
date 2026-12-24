#!/usr/bin/env bash
# PreToolUse hook. Blocks production migrations, force pushes, commits to protected
# branches, and .env access.
#
# Emits the documented deny payload rather than exiting 2, so the reason reaches the
# model as structured text. Any internal failure exits 0 and allows the action — a
# broken guard must not make the tool unusable. Only a matched rule blocks.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091  # resolved at runtime relative to this script
. "$HERE/../../lib/hookenv.sh" 2>/dev/null || exit 0
# shellcheck disable=SC1091
. "$HERE/../../lib/guardrules.sh" 2>/dev/null || exit 0
# shellcheck disable=SC1091
. "$HERE/../../lib/githook.sh" 2>/dev/null || exit 0

forge_hook_read
forge_hook_active || exit 0

root="$(forge_hook_root)" || exit 0
tool="$(forge_hook_field '.tool_name')"

case "$tool" in
  Bash) payload="$(forge_hook_field '.tool_input.command')" ;;
  Read | Write | Edit) payload="$(forge_hook_field '.tool_input.file_path')" ;;
  mcp__*) payload="$(printf '%s' "$FORGE_HOOK_JSON" | jq -c '.tool_input' 2>/dev/null)" ;;
  *) exit 0 ;;
esac

[ -n "$payload" ] || exit 0

prod="$(forge_config_get "$root" '.supabase.prod')"
branch="$(forge_git_state "$root" | cut -f1)"
# Once forge's pre-commit hook is installed, git enforces the protected-branch rule
# in whichever worktree a commit lands, and rule 3 stands down (lib/githook.sh).
commit_hook=0
forge_commit_hook_installed "$root" && commit_hook=1

# The branch model is the repo's, not the template's. An adopted trunk-based repo has
# no staging branch, and advice pointing at one is worse than none.
production="$(forge_config_get "$root" '.branches.production')"
[ -n "$production" ] || production="main"
integration="$(forge_config_get "$root" '.branches.integration')"
[ -n "$integration" ] || integration="staging"

if [ "$production" = "$integration" ]; then
  protected="$production"
else
  protected="${production},${integration}"
fi

# The gh pr create/merge rules only make sense once the repo is on the forge-ci
# pipeline (open-pr.yml opens PRs, the merge queue merges them). A 1.1.0 project
# that has not been re-adopted still opens and merges PRs by hand.
pipeline=0
if [ -n "$(forge_config_get "$root" '.pipeline.mode')" ] || [ -f "$root/.github/workflows/open-pr.yml" ]; then
  pipeline=1
fi

# A maintainer's per-PR merge approval (ADR 2026-12-08-ship-approval-merge): root-owned
# files under /etc/forge/ship, always that directory.
# Looked up only for a payload that is already exactly one pinned `gh pr merge <n>`.
ship=0
origin="$(git -C "$root" remote get-url origin 2>/dev/null)"
if [ "$tool" = "Bash" ] && forge_ship_approved "$payload" "$origin" /etc/forge/ship 0; then
  ship=1
fi

if reason="$(forge_guard_check "$tool" "$payload" "$prod" "$branch" "$protected" "$integration" "$pipeline" "$commit_hook" "$ship" 2>&1)"; then
  exit 0
fi

# Without an approval file, a pinned merge that only the merge rule refuses asks the person
# at the session: the prompt is the approval (ADR 2026-12-24-chat-merge-approval). Modes
# that show no prompt keep the denial.
decision=deny
case "$(forge_hook_field '.permission_mode')" in
  bypassPermissions | dontAsk) ;;
  *)
    if [ "$tool" = "Bash" ] && req="$(forge_ship_request "$payload" "$origin")" \
      && forge_gh_targets_origin "$root" \
      && forge_guard_check "$tool" "$payload" "$prod" "$branch" "$protected" "$integration" "$pipeline" "$commit_hook" 1 >/dev/null 2>&1; then
      read -r owner repo n sha <<< "$req"
      decision=ask
      reason="Merge $owner/$repo#$n at $sha? Approve only if you asked for this PR to ship."
    fi
    ;;
esac

jq -n --arg r "$reason" --arg d "$decision" '{
  hookSpecificOutput: {
    hookEventName: "PreToolUse",
    permissionDecision: $d,
    permissionDecisionReason: $r
  }
}' 2>/dev/null || exit 0

exit 0
