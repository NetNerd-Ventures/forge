#!/usr/bin/env bash
# adopt-audit.sh <repo-root>
#
# Reports which forge layers a repo already has. STRICTLY READ-ONLY — it never
# creates a directory, never writes a file, never touches git. /forge-adopt shows this
# to a human before proposing anything.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FORGE_ROOT="$(cd "$HERE/.." && pwd)"
# shellcheck disable=SC1091  # path is resolved at runtime from BASH_SOURCE
. "$FORGE_ROOT/lib/config.sh"
# shellcheck disable=SC1091  # path is resolved at runtime from BASH_SOURCE
. "$FORGE_ROOT/lib/pipeline.sh"

ROOT="${1:-}"
if [ -z "$ROOT" ] || [ ! -d "$ROOT" ]; then
  echo "no such directory: ${ROOT:-<none>}" >&2
  exit 1
fi
ROOT="$(cd "$ROOT" && pwd)"

present=0
missing=0
proposed=0

check() {  # check <label> <test-expression-result>
  if [ "$2" = "1" ]; then
    echo "present: $1"
    present=$((present + 1))
  else
    echo "missing: $1"
    missing=$((missing + 1))
  fi
}

has_file() { [ -f "$ROOT/$1" ] && echo 1 || echo 0; }
has_dir()  { [ -d "$ROOT/$1" ] && echo 1 || echo 0; }

# ── the knowledge layer ──────────────────────────────────────────────────────
# The entry point may be AGENTS.md (canonical) or CLAUDE.md. Reporting a repo
# with an AGENTS.md as "missing: CLAUDE.md" reads as "no entry point at all",
# and acting on that creates a second, competing entry point beside one another
# tool may already manage. Prefer AGENTS.md when both exist.
if [ -f "$ROOT/AGENTS.md" ]; then
  echo "present: entry point (AGENTS.md)"
  present=$((present + 1))
elif [ -f "$ROOT/CLAUDE.md" ]; then
  echo "present: entry point (CLAUDE.md)"
  present=$((present + 1))
else
  echo "missing: entry point (CLAUDE.md or AGENTS.md)"
  missing=$((missing + 1))
fi
check ".claude/rules"          "$(has_dir .claude/rules)"
check ".claude/settings.json"  "$(has_file .claude/settings.json)"
check "brain/CONTEXT.md"       "$(has_file brain/CONTEXT.md)"
check "brain/STATE.md"         "$(has_file brain/STATE.md)"
check "brain/Decisions"        "$(has_dir brain/Decisions)"
check "brain/Technical"        "$(has_dir brain/Technical)"

# ── the process layer ────────────────────────────────────────────────────────
check "docs/specs"             "$(has_dir docs/specs)"
check "docs/plans"             "$(has_dir docs/plans)"
check "docs/plans/_template.md" "$(has_file docs/plans/_template.md)"
check "docs/runbooks"          "$(has_dir docs/runbooks)"

# ── the forge layer ──────────────────────────────────────────────────────────
check ".forge/config.json"     "$(has_file .forge/config.json)"
check ".forge/local.json"      "$(has_file .forge/local.json)"

# ── the parallel-work layer ─────────────────────────────────────────────────
# Parallel agents each work in their own worktree. .worktreeinclude carries local env
# files into every worktree Claude Code creates, so the gates can run there; ignoring
# .claude/worktrees/ keeps those checkouts out of `git status` and out of an agent's
# `git add -A`; the deny baseline is all a cloud session or routine gets, because
# neither reads ~/.claude. merge-settings.sh adds a missing baseline without
# replacing the file.
check ".worktreeinclude"       "$(has_file .worktreeinclude)"
if [ -f "$ROOT/.gitignore" ] && grep -qE '^/?\.claude/(worktrees/?)?$' "$ROOT/.gitignore"; then
  check "gitignore: .claude/worktrees/" 1
else
  check "gitignore: .claude/worktrees/" 0
fi
if [ -f "$ROOT/.claude/settings.json" ] && jq -e '(.permissions.deny // []) | any(. == "Read(**/.env)")' "$ROOT/.claude/settings.json" >/dev/null 2>&1; then
  check "permissions: deny baseline in .claude/settings.json" 1
else
  check "permissions: deny baseline in .claude/settings.json" 0
fi

# ── the delivery layer ───────────────────────────────────────────────────────
check "supabase/"              "$(has_dir supabase)"
check ".github/workflows"      "$(has_dir .github/workflows)"

# ── the pipeline layer ───────────────────────────────────────────────────────
# forge-ci: whether the repo already carries the pipeline config block, the caller
# workflows render-callers.sh would write, the PR template and the mode's runbook.
# .forge/config.json may not exist at all here — every accessor below degrades to
# an empty string / the single-tier default rather than erroring.
if [ -f "$ROOT/.forge/config.json" ] && jq -e '.pipeline and (.pipeline != null)' "$ROOT/.forge/config.json" >/dev/null 2>&1; then
  echo "present: pipeline: .forge/config.json pipeline block"
  present=$((present + 1))
else
  echo "missing: pipeline: .forge/config.json pipeline block"
  missing=$((missing + 1))
fi

MODE="$(forge_pipeline_mode "$ROOT")"
INTEGRATION="$(forge_config_get "$ROOT" '.branches.integration')"
PRODUCTION="$(forge_config_get "$ROOT" '.branches.production')"; [ -n "$PRODUCTION" ] || PRODUCTION=main
[ -n "$INTEGRATION" ] || INTEGRATION="$PRODUCTION"
echo "pipeline: mode = $MODE (branches.integration=$INTEGRATION, branches.production=$PRODUCTION)"

SUPABASE_PROD="$(forge_config_get "$ROOT" '.supabase.prod')"
VERCEL_TEAM="$(forge_config_get "$ROOT" '.pipeline.vercel.teamId')"
HAS_MIGRATIONS="$(forge_pipeline_get "$ROOT" hasMigrations)"; [ "$HAS_MIGRATIONS" = "false" ] || HAS_MIGRATIONS=true

WANTED_CALLERS="gates.yml open-pr.yml cross-model-review.yml"
[ -n "$SUPABASE_PROD" ] && [ "$HAS_MIGRATIONS" = "true" ] && WANTED_CALLERS="$WANTED_CALLERS migrate.yml"
[ -n "$VERCEL_TEAM" ] && WANTED_CALLERS="$WANTED_CALLERS deploy-status.yml"
[ "$MODE" = "two-tier" ] && WANTED_CALLERS="$WANTED_CALLERS promote.yml"

# A file with a caller's name that does not reference forge-ci is the consumer's
# own workflow, not the caller — render-callers.sh will land the real one beside it
# as .forge-proposed, and a human has to reconcile the two.
FORGE_CI_MARKER="NetNerd-Ventures/forge-ci/"
for f in $WANTED_CALLERS; do
  path="$ROOT/.github/workflows/$f"
  if [ -f "$path" ] && grep -qF "$FORGE_CI_MARKER" "$path"; then
    echo "present: pipeline: caller .github/workflows/$f"
    present=$((present + 1))
  elif [ -f "$path" ]; then
    echo "present: pipeline: caller .github/workflows/$f (not a forge-ci caller)"
    present=$((present + 1))
  elif [ -f "$path.forge-proposed" ]; then
    echo "proposed: pipeline: caller .github/workflows/$f"
    proposed=$((proposed + 1))
  else
    echo "missing: pipeline: caller .github/workflows/$f"
    missing=$((missing + 1))
  fi
done

# Pre-pipeline forge 1.1.0 workflows. They duplicate what the callers do (and
# deploy-*.yml would race migrate.yml on the same database). /forge-adopt proposes
# deleting them; the audit only names them.
for f in ci.yml deploy-staging.yml deploy-production.yml; do
  if [ -f "$ROOT/.github/workflows/$f" ]; then
    echo "legacy: .github/workflows/$f (pre-pipeline workflow — propose deleting once the callers are live)"
  fi
done

check "pipeline: pull_request_template.md" "$(has_file .github/pull_request_template.md)"
check "pipeline: docs/runbooks/developer-workflow.md" "$(has_file docs/runbooks/developer-workflow.md)"

if [ -f "$ROOT/package.json" ]; then
  for s in typecheck lint test test:db test:e2e verify; do
    if jq -e --arg s "$s" '.scripts | has($s)' "$ROOT/package.json" >/dev/null 2>&1; then
      echo "present: package.json script '$s'"
      present=$((present + 1))
    else
      echo "missing: package.json script '$s'"
      missing=$((missing + 1))
    fi
  done
else
  echo "note: no package.json — this may not be a Node project"
fi

echo
echo "summary=${present} present, ${missing} missing, ${proposed} proposed"
exit 0
