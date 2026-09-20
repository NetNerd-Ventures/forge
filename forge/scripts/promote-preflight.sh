#!/usr/bin/env bash
# promote-preflight.sh <project-root>
#
# In single-tier mode there is nothing to preflight: the PR into production IS
# the approval, so this refuses outright.
#
# In two-tier mode, seven preconditions for promoting staging to production.
# Runs EVERY check before returning, so one invocation tells you everything
# that is wrong rather than the first thing — a preflight you have to run
# seven times to learn seven problems is a preflight people stop running.
#
# Read-only. Never writes, never opens a PR. Returns 0 only when every check
# passes.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
. "$HERE/../lib/config.sh"
# shellcheck disable=SC1091
. "$HERE/../lib/project.sh"
# shellcheck disable=SC1091
. "$HERE/../lib/pipeline.sh"
# shellcheck disable=SC1091
. "$HERE/../lib/forgeci-cache.sh"

ROOT="${1:-}"
if [ -z "$ROOT" ] || [ ! -f "$ROOT/.forge/config.json" ]; then
  echo "not a forge project: ${ROOT:-<none>}" >&2
  exit 1
fi
ROOT="$(cd "$ROOT" && pwd)"

PRODUCTION="$(forge_config_get "$ROOT" '.branches.production')"
[ -n "$PRODUCTION" ] || PRODUCTION=main
INTEGRATION="$(forge_config_get "$ROOT" '.branches.integration')"
[ -n "$INTEGRATION" ] || INTEGRATION="$PRODUCTION"

MODE="$(forge_pipeline_mode "$ROOT")"
if [ "$MODE" = single-tier ]; then
  echo "promote is not a step in single-tier mode: the PR into $PRODUCTION is the approval"
  exit 2
fi

OWNER="$(forge_config_get "$ROOT" '.github.owner')"
REPO="$(forge_config_get "$ROOT" '.github.repo')"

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

# 4. gates green on origin/<integration>'s tip
if [ -n "${FORGE_SKIP_CI:-}" ]; then
  ok "gate check skipped (FORGE_SKIP_CI)"
elif ! command -v gh >/dev/null 2>&1; then
  fail "gh not available — cannot confirm the gates"
else
  sha="$(git -C "$ROOT" rev-parse "origin/$INTEGRATION" 2>/dev/null || echo "")"
  if [ -z "$OWNER" ] || [ -z "$REPO" ]; then
    fail "missing github.owner/github.repo in .forge/config.json — cannot confirm the gates"
  elif [ -z "$sha" ]; then
    fail "could not resolve origin/$INTEGRATION — cannot confirm the gates"
  else
    # A re-run leaves both the stale and the fresh check-run under the same
    # name, in no documented order — so sort by id (ascending) and, per name,
    # keep the LAST (highest-id) conclusion. An in-progress run's conclusion
    # is null; `// ""` turns that into an empty field, which reads the same
    # as "has not reported".
    runs="$(gh api --paginate "repos/$OWNER/$REPO/commits/$sha/check-runs" \
      -q '.check_runs[] | [.name, (.conclusion // ""), .id] | @tsv' 2>/dev/null | sort -t$'\t' -k3,3n)"
    gate_bad=0
    while IFS= read -r ctx; do
      [ -n "$ctx" ] || continue
      concl="$(printf '%s\n' "$runs" | awk -F'\t' -v n="$ctx" '$1 == n {c=$2} END{print c}')"
      if [ -z "$concl" ]; then
        fail "gate '$ctx' has not reported"
        gate_bad=1
      elif [ "$concl" != "success" ]; then
        fail "gate '$ctx' concluded $concl"
        gate_bad=1
      fi
    done < <(forge_pipeline_contexts "$ROOT")
    [ "$gate_bad" -eq 0 ] && ok "all gates green on origin/$INTEGRATION"
  fi
fi

# 5. rulesets match forge-ci
if [ -n "${FORGE_SKIP_CI:-}" ]; then
  ok "ruleset check skipped (FORGE_SKIP_CI)"
else
  rs_out="$(bash "$HERE/rulesets.sh" "$ROOT" --check 2>&1)"; rs_rc=$?
  case "$rs_rc" in
    0) ok "rulesets match forge-ci" ;;
    2) fail "could not verify rulesets" ;;
    *)
      fail "rulesets have drifted from forge-ci — run: bash \"\${CLAUDE_PLUGIN_ROOT}/scripts/rulesets.sh\" $ROOT"
      printf '%s\n' "$rs_out" | sed 's/^/      /'
      ;;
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

# 7. the standing promote PR exists, with auto-merge off
if [ -n "${FORGE_SKIP_CI:-}" ]; then
  ok "promote PR check skipped (FORGE_SKIP_CI)"
elif ! command -v gh >/dev/null 2>&1; then
  fail "gh not available — cannot confirm the promote PR"
elif [ -z "$OWNER" ] || [ -z "$REPO" ]; then
  fail "missing github.owner/github.repo in .forge/config.json — cannot confirm the promote PR"
else
  prjson="$(gh pr list -R "$OWNER/$REPO" --head "$INTEGRATION" --base "$PRODUCTION" --state open \
    --json number,url,autoMergeRequest 2>/dev/null)"
  count="$(jq 'length' <<<"$prjson" 2>/dev/null)"; [ -n "$count" ] || count=0
  if [ "${count:-0}" -eq 0 ]; then
    fail "no open promote PR"
  else
    prurl="$(jq -r '.[0].url' <<<"$prjson")"
    amr="$(jq -r '.[0].autoMergeRequest' <<<"$prjson")"
    if [ -n "$amr" ] && [ "$amr" != "null" ]; then
      fail "auto-merge is enabled on the promote PR"
    else
      ok "promote PR: $prurl"
    fi
  fi
fi

echo
if [ "$failed" -eq 0 ]; then
  echo "preflight passed — safe to promote"
else
  echo "preflight FAILED — do not promote"
fi
exit "$failed"
