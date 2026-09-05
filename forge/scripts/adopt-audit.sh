#!/usr/bin/env bash
# adopt-audit.sh <repo-root>
#
# Reports which forge layers a repo already has. STRICTLY READ-ONLY — it never
# creates a directory, never writes a file, never touches git. /forge-adopt shows this
# to a human before proposing anything.
set -uo pipefail

ROOT="${1:-}"
if [ -z "$ROOT" ] || [ ! -d "$ROOT" ]; then
  echo "no such directory: ${ROOT:-<none>}" >&2
  exit 1
fi
ROOT="$(cd "$ROOT" && pwd)"

present=0
missing=0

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
# The entry point may be CLAUDE.md or AGENTS.md. Reporting a repo with an AGENTS.md
# as "missing: CLAUDE.md" reads as "no entry point at all", and acting on that creates
# a second, competing entry point beside one another tool may already manage.
if [ -f "$ROOT/CLAUDE.md" ]; then
  echo "present: entry point (CLAUDE.md)"
  present=$((present + 1))
elif [ -f "$ROOT/AGENTS.md" ]; then
  echo "present: entry point (AGENTS.md)"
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

# ── the delivery layer ───────────────────────────────────────────────────────
check "supabase/"              "$(has_dir supabase)"
check ".github/workflows"      "$(has_dir .github/workflows)"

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
echo "summary=${present} present, ${missing} missing"
exit 0
