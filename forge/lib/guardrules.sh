#!/usr/bin/env bash
# Pure guard-rail matching. No I/O, no git, no filesystem — so every rule and every
# near-miss is unit-testable in milliseconds.
#
# forge_guard_check <tool_name> <payload> <prod_ref> <branch>
#   payload is the Bash command string, or the file path for Read/Write/Edit.
#   Prints a reason and returns 1 when the action must be blocked.
#   Prints nothing and returns 0 otherwise.
#
# Design note: these rules match on WORD BOUNDARIES, not substrings. The permission
# globs in .claude/settings.json are prefix matches and miss `git push origin main
# --force` entirely; this is the layer that actually inspects the command. Equally,
# a guard that blocks `pnpm verify` gets switched off within a day and then protects
# nothing — the near-miss tests matter as much as the blocking ones.

# Matches a real `git … push` invocation: git, optional flags or -C <path>, then push.
# `git commit -m "do not force push"` must NOT match — commit is not a flag, so the
# token after the flags is not `push`.
_forge_is_git_subcommand() {
  printf '%s' "$1" | grep -qE \
    "(^|[;&|[:space:]])git([[:space:]]+-C[[:space:]]+[^[:space:]]+)?([[:space:]]+-[^[:space:]]+)*[[:space:]]+$2([[:space:]]|$)"
}

_forge_has_force_flag() {
  printf '%s' "$1" | grep -qE "(^|[[:space:]])(--force|--force-with-lease|--mirror|-f)([[:space:]]|=|$)"
}

# _forge_is_protected <branch> <comma-separated list>
_forge_is_protected() {
  local branch="$1" list="$2" item
  local IFS=','
  for item in $list; do
    [ "$branch" = "$item" ] && return 0
  done
  return 1
}

_forge_is_env_path() {
  local base="${1##*/}"
  case "$base" in
    .env.example | .env.sample | .env.template) return 1 ;;
    .env | .env.*) return 0 ;;
    *) return 1 ;;
  esac
}

forge_guard_check() {
  local tool="$1" payload="$2" prod="$3" branch="$4"
  # Branch model comes from .forge/config.json, not from a hardcoded pair. An adopted
  # repo may be trunk-based (main only) or use develop; telling someone to open a PR
  # into a branch that does not exist is worse than saying nothing.
  local protected="${5:-main,staging}" integration="${6:-staging}"

  # CI is where production migrations legitimately run, behind the GitHub
  # environment approval. Nothing below applies there.
  [ -n "${CI:-}" ] && return 0

  case "$tool" in
    Bash)
      # 1. Anything naming the production Supabase ref.
      #    Guarded on non-empty: an unset ref would otherwise match every command.
      if [ -n "$prod" ] && printf '%s' "$payload" | grep -qF -- "$prod"; then
        echo "This command names the production Supabase project ($prod). Migrations reach production through CI, behind the GitHub 'production' environment approval — see docs/runbooks/promote-to-production.md."
        return 1
      fi

      # 2. Force / mirror push, in any argument order.
      if _forge_is_git_subcommand "$payload" push && _forge_has_force_flag "$payload"; then
        echo "Force-pushing rewrites history others may have pulled. If you genuinely need it, do it yourself outside this session."
        return 1
      fi

      # 3. Committing directly to a protected branch.
      if _forge_is_protected "$branch" "$protected" \
        && _forge_is_git_subcommand "$payload" commit; then
        echo "You are on '$branch', which is protected. Cut a feature branch and open a PR into ${integration}."
        return 1
      fi

      # 4. Reading a .env through a shell tool, which the Read deny rules never see.
      if printf '%s' "$payload" | grep -qE "(^|[;&|[:space:]])(cat|less|more|head|tail|bat|xxd|od|grep|sed|awk|strings|nl)([[:space:]]|$)" \
        && printf '%s' "$payload" | grep -qE "\.env(\.[a-zA-Z0-9_-]+)?([^a-zA-Z0-9._-]|$)" \
        && ! printf '%s' "$payload" | grep -qE "\.env\.(example|sample|template)"; then
        echo "That reads a .env file. Secrets never enter this session — .env.example documents the shape."
        return 1
      fi
      ;;

    Read | Write | Edit)
      if _forge_is_env_path "$payload"; then
        echo "That is a .env file. Secrets never enter this session — .env.example documents the shape."
        return 1
      fi
      ;;
  esac

  return 0
}
