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
# A commit is judged by the branch it lands on, which for `git -C <worktree>` or
# `cd <worktree> && git commit` is not the session's branch. forge_commit_dir prints
# nothing when unsure, which keeps the session branch.
if [ "$tool" = "Bash" ] && _forge_is_git_subcommand "$payload" commit; then
  cwd="$(forge_hook_field '.cwd')"
  [ -n "$cwd" ] || cwd="$PWD"
  target_dir="$(forge_commit_dir "$payload" "$cwd")"
  if [ -n "$target_dir" ]; then
    target_branch="$(git -C "$target_dir" branch --show-current 2>/dev/null)"
    [ -n "$target_branch" ] && branch="$target_branch"
  fi
fi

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

if reason="$(forge_guard_check "$tool" "$payload" "$prod" "$branch" "$protected" "$integration" "$pipeline" 2>&1)"; then
  exit 0
fi

jq -n --arg r "$reason" '{
  hookSpecificOutput: {
    hookEventName: "PreToolUse",
    permissionDecision: "deny",
    permissionDecisionReason: $r
  }
}' 2>/dev/null || exit 0

exit 0
