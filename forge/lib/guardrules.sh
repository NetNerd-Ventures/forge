#!/usr/bin/env bash
# Pure guard-rail matching. No I/O, no git, no filesystem — so every rule and every
# near-miss is unit-testable in milliseconds.
#
# forge_guard_check <tool_name> <payload> <prod_ref> <branch> [protected] [integration] [pipeline]
#   payload is the Bash command string, or the file path for Read/Write/Edit.
#   pipeline is 1 when the repo is on the forge-ci pipeline (rules 5-6 apply) and
#   0 (the default) otherwise — an un-adopted project still uses gh pr by hand.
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
    "(^|[;&|[:space:]])git(([[:space:]]+-[Cc][[:space:]]+[^[:space:]]+)|([[:space:]]+-[^[:space:]]+))*[[:space:]]+$2([[:space:]]|$)"
}

_forge_has_force_flag() {
  printf '%s' "$1" | grep -qE "(^|[[:space:]])(--force|--force-with-lease|--mirror|-f)([[:space:]]|=|$)"
}

# forge_commit_dir <payload> <cwd> — the directory a `git commit` in this command
# acts on: the top-level `cd <dir>` steps before it, then its `-C <dir>`. The
# protected-branch rule reads the branch there, not in the session's cwd: a session
# in the main checkout (on main) that commits inside a worktree (on a feature
# branch) is not committing to main.
#
# This only ever RELAXES the rule, so it answers only when it is sure and prints
# nothing otherwise, which leaves the caller on the session branch (the old,
# stricter behaviour). Unsure means: more than one commit; a subshell, grouping or
# command substitution; a cd that is piped, backgrounded, ||-guarded, flagged, or
# takes a quoted or $-expanded path; more than one -C; or anything that redirects
# the repository (--git-dir, --work-tree, GIT_DIR, GIT_WORK_TREE, -c, pushd/popd).
#
# The checks below run on the quote-stripped command, so first make sure stripping
# hides nothing the shell would act on: no substitution, heredoc or backslash
# anywhere (even inside the message), quotes only as -m/--message values, no
# unquoted $, no eval/exec/command/env/sh/bash/source, every git a bare `git` word,
# and every git call other than the one commit read-only.
forge_commit_dir() {
  local s raw="$1" dir="$2" commit_re pre lines line last cdir n gits subs
  # shellcheck disable=SC2016  # literal $( and backtick, deliberately unexpanded
  case "$raw" in *'$('* | *'`'* | *'<<'* | *\\*) return 0 ;; esac
  printf '%s' "$raw" \
    | sed -E "s/(^|[[:space:]])(-[a-zA-Z]*m|--message)([[:space:]]+|=)('[^']*'|\"[^\"]*\")/\\1/g" \
    | grep -q "[\"']" && return 0
  s="$(_forge_strip_quotes "$raw")"
  printf '%s' "$s" | grep -qE '[()`{}$]|GIT_DIR|GIT_WORK_TREE|--git-dir|--work-tree|(^|[[:space:]])(pushd|popd|eval|exec|command|builtin|env|xargs|sh|bash|zsh|source|\.)([[:space:]]|$)' && return 0

  gits="$(printf '%s' "$s" | grep -oE '(^|[;&|[:space:]])[^;&|[:space:]]*git([[:space:]]|$)' | wc -l | tr -d ' ')"
  subs="$(printf '%s' "$s" | grep -oE '(^|[;&|[:space:]])git(([[:space:]]+-[Cc][[:space:]]+[^[:space:]]+)|([[:space:]]+-[^[:space:]]+))*[[:space:]]+[a-z][a-z-]*' | awk '{print $NF}')"
  [ "$gits" = "$(printf '%s' "$subs" | grep -c .)" ] || return 0
  [ "$(printf '%s\n' "$subs" | grep -c '^commit$')" = "1" ] || return 0
  printf '%s\n' "$subs" | grep -qvE '^(commit|add|status|log|diff|show|rev-parse)$' && return 0

  # Flags between git and commit may only be -C <dir> or bare flags; `-c k=v` and
  # anything else that takes a value fails to match, and so falls back.
  commit_re='(^|[;&|[:space:]])git(([[:space:]]+-C[[:space:]]+[^-[:space:]][^[:space:]]*)|([[:space:]]+-[^C[:space:]][^[:space:]]*))*[[:space:]]+commit([[:space:]]|$)'
  n="$(printf '%s' "$s" | grep -oE "$commit_re" | wc -l | tr -d ' ')"
  [ "$n" = "1" ] || return 0

  # Top-level steps before the commit, split on && ; and newlines. Every step that
  # mentions cd must be exactly `cd <plain path>`; the step holding the commit must
  # not mention cd at all, and must not put the commit behind a pipe or &.
  pre="$(printf '%s' "$s" | sed -E "s/${commit_re}.*/\\1/")"
  lines="${pre//&&/$'\n'}"
  lines="${lines//;/$'\n'}"
  last="$(printf '%s\n' "$lines" | tail -n 1)"
  printf '%s' "$last" | grep -qE '(^|[[:space:]])cd([[:space:]]|$)|[|&]' && return 0
  while IFS= read -r line; do
    line="$(printf '%s' "$line" | sed -E 's/^[[:space:]]+|[[:space:]]+$//g')"
    printf '%s' "$line" | grep -qE '(^|[[:space:]])cd([[:space:]]|$)' || continue
    cdir="$(printf '%s' "$line" | sed -nE 's/^cd[[:space:]]+([^-$&|<>[:space:]][^$&|<>[:space:]]*)$/\1/p')"
    [ -n "$cdir" ] || return 0
    dir="$(_forge_resolve_dir "$dir" "$cdir")"
  done <<EOF
$(printf '%s\n' "$lines" | sed '$d')
EOF

  # At most one -C, with a plain path.
  cdir="$(printf '%s' "$s" | grep -oE "$commit_re" | grep -oE -- '-C[[:space:]]+[^[:space:]]+' | awk '{print $2}')"
  n="$(printf '%s' "$cdir" | grep -c . | tr -d ' ')"
  [ "$n" -le 1 ] || return 0
  if [ -n "$cdir" ]; then
    case "$cdir" in *'$'*) return 0 ;; esac
    dir="$(_forge_resolve_dir "$dir" "$cdir")"
  fi
  printf '%s\n' "$dir"
}

_forge_resolve_dir() {
  local from="$1" to="$2"
  # shellcheck disable=SC2088  # matching a literal, unexpanded ~ from the payload
  case "$to" in
    "~") printf '%s\n' "$HOME" ;;
    "~/"*) printf '%s\n' "$HOME/${to#\~/}" ;;
    /*) printf '%s\n' "$to" ;;
    *) printf '%s\n' "$from/$to" ;;
  esac
}

# _forge_strip_quotes <payload> — removes single- and double-quoted substrings, so a
# verb or phrase mentioned inside a commit message, grep pattern, or echoed string
# never matches a guard rule (`git commit -m "gh pr create is banned"`,
# `grep -n "supabase db push" docs/x.md`).
#
# This is a rail, not a security boundary: `bash -c "supabase db push"` evades every
# rule below, because stripping the quoted string removes the entire command,
# leaving nothing outside the quotes to match against. That is an accepted,
# documented gap — the same class as the pre-existing force-push rule, which a
# command built from a shell variable also evades. The guard exists to catch
# commands typed by hand, not to be adversarial-proof; see
# `known limitation: shell wrapper evades the rail` in test/test_guard.sh.
_forge_strip_quotes() {
  printf '%s' "$1" | sed -E "s/'[^']*'//g; s/\"[^\"]*\"//g"
}

# _forge_is_gh_pr_verb <payload> <verb> — matches a real `gh pr <verb>` invocation
# against the quote-stripped payload.
_forge_is_gh_pr_verb() {
  _forge_strip_quotes "$1" | grep -qE "(^|[;&|[:space:]])gh[[:space:]]+pr[[:space:]]+$2([[:space:]]|$)"
}

# _forge_has_word <payload> <regex> — word-boundary containment check. The boundary
# is "not an identifier character" rather than whitespace-only, so it still matches
# a path like `scripts/migrate.sh production` (preceded by `/`) or a flag glued to
# a path suffix like `rulesets/42` (followed by `/`).
_forge_has_word() {
  printf '%s' "$1" | grep -qE "(^|[^a-zA-Z0-9_])$2([^a-zA-Z0-9_]|$)"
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
  local protected="${5:-main,staging}" integration="${6:-staging}" pipeline="${7:-0}"
  local stripped=""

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

      # 5. Opening a PR by hand. The pipeline opens PRs on push (open-pr.yml).
      #    Only on a pipeline repo — before adoption there is nothing else to open it.
      if [ "$pipeline" = "1" ] && _forge_is_gh_pr_verb "$payload" create; then
        echo "The pipeline opens the PR when you push the branch (open-pr.yml). Do not gh pr create."
        return 1
      fi

      # 6. Merging by hand. Humans merge in the GitHub UI after checks and approval.
      if [ "$pipeline" = "1" ] && _forge_is_gh_pr_verb "$payload" merge; then
        echo "Merging happens in the GitHub UI after the required checks and approval. Do not gh pr merge."
        return 1
      fi

      # Rules 7-9 match against the quote-stripped payload, so a phrase inside a
      # commit message or grep pattern never trips them (see _forge_strip_quotes).
      stripped="$(_forge_strip_quotes "$payload")"

      # 7. supabase db push — migrations reach every remote database through
      #    migrate.yml on merge, never from a session, regardless of ref.
      if _forge_has_word "$stripped" "supabase[[:space:]]+db[[:space:]]+push"; then
        echo "Migrations reach every remote database through migrate.yml on merge. supabase db push is never run from a session."
        return 1
      fi

      # 8. migrate.sh production — allowed only when --dry-run is in the SAME
      #    command segment. The payload is split on ; && || | so a later segment's
      #    --dry-run cannot excuse an earlier, unqualified production run, e.g.
      #    `migrate.sh production --yes; echo --dry-run` still blocks.
      while IFS= read -r seg; do
        if _forge_has_word "$seg" "migrate\.sh[[:space:]]+production" \
          && ! _forge_has_word "$seg" "--dry-run"; then
          echo "migrate.sh production applies to production. Only CI runs it; use --dry-run here."
          return 1
        fi
      done < <(printf '%s\n' "$stripped" | sed -E 's/(;|&&|\|\||\|)/\n/g')

      # 9. Deleting a GitHub ruleset removes the merge gate. -X/DELETE are matched
      #    case-insensitively — curl-style flags and verbs are often lowercased.
      if printf '%s' "$stripped" | grep -qiE "(^|[^a-zA-Z0-9_])gh[[:space:]]+api.*-x[[:space:]]+delete.*rulesets([^a-zA-Z0-9_]|$)"; then
        echo "Rulesets are managed by forge (scripts/rulesets.sh). Deleting one removes the merge gate."
        return 1
      fi
      ;;

    mcp__*Supabase__apply_migration | mcp__*Supabase__execute_sql)
      if [ -n "$prod" ] && printf '%s' "$payload" | grep -qF -- "$prod"; then
        echo "This command names the production Supabase project ($prod). Migrations reach production through CI, behind the GitHub 'production' environment approval — see docs/runbooks/promote-to-production.md."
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
