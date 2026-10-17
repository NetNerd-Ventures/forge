#!/usr/bin/env bash
# forge's protected-branch pre-commit hook, and its installer.
#
# The PreToolUse guard used to decide whether a commit hit a protected branch by
# reading the session's branch, which is wrong whenever the commit lands in another
# worktree (git -C <wt>, cd <wt> && ...). Working out the real target from the shell
# text is a parser race that review after review kept winning. Git already knows:
# a pre-commit hook runs inside the worktree the commit lands in, so it reads the
# branch with no guessing. guard.sh now passes commit_hook=1 once this is installed,
# rule 3 stands down, and rule 3b denies the ways around the hook.
#
# The hook only acts for agent sessions (CLAUDECODE=1, set by Claude Code in every
# shell it runs). A human committing on main is not this hook's business.

FORGE_COMMIT_HOOK_MARKER="# forge-managed: protected-branch pre-commit"

# forge_commit_hook_path <dir> — the pre-commit path git will run for <dir>. Honors
# core.hooksPath and resolves to the shared hooks dir, so one install covers every
# linked worktree.
forge_commit_hook_path() {
  local hooks
  hooks="$(git -C "$1" rev-parse --path-format=absolute --git-path hooks 2>/dev/null)" || return 1
  [ -n "$hooks" ] || return 1
  printf '%s/pre-commit\n' "$hooks"
}

# forge_commit_hook_installed <dir> — true when forge's hook is the active pre-commit.
forge_commit_hook_installed() {
  local hook
  hook="$(forge_commit_hook_path "$1")" || return 1
  [ -x "$hook" ] && grep -qF "$FORGE_COMMIT_HOOK_MARKER" "$hook" 2>/dev/null
}

# forge_install_commit_hook <dir> — writes the hook unless a different pre-commit is
# already there (that one is the project's, and forge does not overwrite it; the
# guard then keeps its older session-branch rule). Idempotent; prints nothing.
forge_install_commit_hook() {
  local hook
  hook="$(forge_commit_hook_path "$1")" || return 1
  if [ -e "$hook" ] && ! grep -qF "$FORGE_COMMIT_HOOK_MARKER" "$hook" 2>/dev/null; then
    return 1
  fi
  mkdir -p "$(dirname "$hook")" || return 1
  cat > "$hook" <<'HOOK' || return 1
#!/usr/bin/env bash
# forge-managed: protected-branch pre-commit
# Installed by the forge plugin (lib/githook.sh) and rewritten on session start.
# Rejects a commit an agent session (CLAUDECODE=1) makes on a protected branch.
# Git runs this in the worktree the commit lands in, so the branch is exact.
[ "${CLAUDECODE:-}" = "1" ] || exit 0
branch="$(git branch --show-current 2>/dev/null)"
[ -n "$branch" ] || exit 0
production=main
integration=staging
config="$(git rev-parse --show-toplevel 2>/dev/null)/.forge/config.json"
if [ -f "$config" ] && command -v jq >/dev/null 2>&1; then
  production="$(jq -r '.branches.production // "main"' "$config" 2>/dev/null || echo main)"
  integration="$(jq -r '.branches.integration // "staging"' "$config" 2>/dev/null || echo staging)"
fi
if [ "$branch" = "$production" ] || [ "$branch" = "$integration" ]; then
  echo "forge: '$branch' is protected. Commit on a feature branch and open a PR into $integration." >&2
  exit 1
fi
exit 0
HOOK
  chmod +x "$hook"
}
