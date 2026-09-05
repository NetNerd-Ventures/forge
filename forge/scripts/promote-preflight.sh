#!/usr/bin/env bash
# promote-preflight.sh <project-root>
#
# Six preconditions for promoting staging to production. Runs EVERY check before
# returning, so one invocation tells you everything that is wrong rather than the
# first thing — a preflight you have to run six times to learn six problems is a
# preflight people stop running.
#
# Read-only. Returns 0 only when every check passes.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
. "$HERE/../lib/config.sh"
# shellcheck disable=SC1091
. "$HERE/../lib/project.sh"

ROOT="${1:-}"
if [ -z "$ROOT" ] || [ ! -f "$ROOT/.forge/config.json" ]; then
  echo "not a forge project: ${ROOT:-<none>}" >&2
  exit 1
fi
ROOT="$(cd "$ROOT" && pwd)"

INTEGRATION="$(forge_config_get "$ROOT" '.branches.integration')"
[ -n "$INTEGRATION" ] || INTEGRATION=staging

failed=0
ok()   { printf 'ok:   %s\n' "$1"; }
fail() { printf 'FAIL: %s\n' "$1"; failed=1; }

# 1. on the integration branch
branch="$(git -C "$ROOT" symbolic-ref --quiet --short HEAD 2>/dev/null || echo detached)"
if [ "$branch" = "$INTEGRATION" ]; then
  ok "branch is $INTEGRATION"
else
  fail "branch is '$branch', expected '$INTEGRATION'"
fi

# 2. clean working tree
dirty="$(git -C "$ROOT" status --porcelain 2>/dev/null | grep -c '^' || true)"
if [ "${dirty:-0}" -eq 0 ]; then
  ok "working tree is clean"
else
  fail "working tree has ${dirty} uncommitted change(s)"
fi

# 3. not behind the remote
if git -C "$ROOT" rev-parse "origin/$INTEGRATION" >/dev/null 2>&1; then
  behind="$(git -C "$ROOT" rev-list --count "HEAD..origin/$INTEGRATION" 2>/dev/null || echo 0)"
  if [ "${behind:-0}" -eq 0 ]; then
    ok "up to date with origin/$INTEGRATION"
  else
    fail "behind origin/$INTEGRATION by ${behind} commit(s) — pull first"
  fi
else
  ok "no origin/$INTEGRATION to compare against (local only)"
fi

# 4. gates fresh
if [ "$(forge_gates_fresh "$ROOT")" = "1" ]; then
  ok "gates are fresh (.forge/last-verify newer than sources)"
else
  fail "gates are stale — run pnpm verify"
fi

# 5. CI green on the branch head
if [ -n "${FORGE_SKIP_CI:-}" ]; then
  ok "CI check skipped (FORGE_SKIP_CI)"
elif ! command -v gh >/dev/null 2>&1; then
  fail "gh not available — cannot confirm CI is green"
else
  concl="$(gh run list --branch "$INTEGRATION" --limit 1 --json conclusion -q '.[0].conclusion' 2>/dev/null || echo "")"
  case "$concl" in
    success) ok "CI is green on $INTEGRATION" ;;
    "") fail "could not read CI status for $INTEGRATION" ;;
    *) fail "CI on $INTEGRATION concluded '$concl'" ;;
  esac
fi

# 6. no plan left with unticked boxes
openplans=""
for f in "$ROOT"/docs/plans/*.md; do
  [ -f "$f" ] || continue
  case "${f##*/}" in _template.md | README.md) continue ;; esac
  if grep -q '^- \[ \]' "$f" 2>/dev/null; then
    openplans="${openplans} ${f##*/}"
  fi
done
if [ -z "$openplans" ]; then
  ok "no plan has unticked tasks"
else
  fail "plan(s) still open:${openplans}"
fi

echo
if [ "$failed" -eq 0 ]; then
  echo "preflight passed — safe to open the promotion PR"
else
  echo "preflight FAILED — do not promote"
fi
exit "$failed"
