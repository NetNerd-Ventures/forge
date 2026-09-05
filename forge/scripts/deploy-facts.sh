#!/usr/bin/env bash
# deploy-facts.sh <project-root> <staging|production>
#
# Emits observable facts about a deployment as `key=value` lines. deploy-verifier
# reports these values verbatim — the point is that a human reads "health_status=200",
# not "health looks good".
#
# STRICTLY READ-ONLY. Never deploys, never promotes, never writes.
# FORGE_FAKE_CLI=1 stubs every external call so the suite needs no network or credentials.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
. "$HERE/../lib/config.sh"

ROOT="${1:-}"
ENVNAME="${2:-}"
FAKE="${FORGE_FAKE_CLI:-}"

if [ -z "$ROOT" ] || [ ! -f "$ROOT/.forge/config.json" ]; then
  echo "not a forge project: ${ROOT:-<none>}" >&2
  exit 1
fi
ROOT="$(cd "$ROOT" && pwd)"

case "$ENVNAME" in
  staging) key=staging; branch=staging ;;
  production) key=prod; branch=main ;;
  *)
    echo "unknown environment: '${ENVNAME}' (expected staging or production)" >&2
    exit 1
    ;;
esac

ref="$(forge_config_get "$ROOT" ".supabase.${key}")"
project="$(forge_config_get "$ROOT" '.vercel.project')"

echo "environment=$ENVNAME"
echo "branch=$branch"
echo "vercel_project=${project:-not_provisioned}"

if [ -z "$ref" ]; then
  echo "supabase_ref=not_provisioned"
else
  echo "supabase_ref=$ref"
fi

# ── git: what SHOULD be deployed ─────────────────────────────────────────────
head_sha="$(git -C "$ROOT" rev-parse --short "origin/$branch" 2>/dev/null \
  || git -C "$ROOT" rev-parse --short "$branch" 2>/dev/null || echo unknown)"
echo "branch_head=$head_sha"

if [ -n "$FAKE" ]; then
  echo "deployment_state=READY"
  echo "deployment_url=https://${project:-app}-${ENVNAME}.vercel.app"
  echo "deployed_sha=$head_sha"
  echo "health_status=200"
  echo "root_status=200"
  [ -n "$ref" ] && echo "applied_migrations=3"
  echo "note=FORGE_FAKE_CLI stubbed every external call"
  exit 0
fi

# ── vercel ───────────────────────────────────────────────────────────────────
dep="$(cd "$ROOT" && vercel ls --json 2>/dev/null | jq -r --arg b "$branch" \
  'first(.[]? | select(.meta.githubCommitRef == $b)) | "\(.state)\t\(.url)\t\(.meta.githubCommitSha[0:7])"' 2>/dev/null)"
if [ -n "$dep" ] && [ "$dep" != "null" ]; then
  IFS=$'\t' read -r state url sha <<EOF
$dep
EOF
  echo "deployment_state=${state:-unknown}"
  echo "deployment_url=https://${url}"
  echo "deployed_sha=${sha:-unknown}"
  if [ "${sha:-}" != "$head_sha" ]; then
    echo "stale_deploy=yes deployed=${sha:-unknown} head=${head_sha}"
  fi
else
  echo "deployment_state=unavailable"
  echo "note=could not read Vercel deployments; is the CLI linked and authenticated?"
  url=""
fi

# ── health ───────────────────────────────────────────────────────────────────
if [ -n "${url:-}" ]; then
  echo "root_status=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 15 "https://${url}/" 2>/dev/null || echo unreachable)"
  echo "health_status=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 15 "https://${url}/api/health" 2>/dev/null || echo unreachable)"
else
  echo "root_status=unknown"
  echo "health_status=unknown"
fi

# ── supabase migration state ─────────────────────────────────────────────────
if [ -n "$ref" ]; then
  count="$(supabase migration list --project-ref "$ref" 2>/dev/null | grep -cE '^[[:space:]]*[0-9]{14}' || echo unavailable)"
  echo "applied_migrations=$count"
else
  echo "applied_migrations=unknown"
fi

exit 0
