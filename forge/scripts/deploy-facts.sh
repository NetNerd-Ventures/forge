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
# shellcheck disable=SC1091
. "$HERE/../lib/pipeline.sh"
# shellcheck disable=SC1091
. "$HERE/../lib/forgeci-cache.sh"
# shellcheck disable=SC1091
. "$HERE/../lib/ledger.sh"

ROOT="${1:-}"
ENVNAME="${2:-}"
FAKE="${FORGE_FAKE_CLI:-}"

if [ -z "$ROOT" ] || [ ! -f "$ROOT/.forge/config.json" ]; then
  echo "not a forge project: ${ROOT:-<none>}" >&2
  exit 1
fi
ROOT="$(cd "$ROOT" && pwd)"

# The branch behind each environment is the repo's, not the template's:
# branches.production defaults to main, branches.integration to production
# (single-tier). An adopted repo may use develop.
PRODUCTION_BRANCH="$(forge_config_get "$ROOT" '.branches.production')"; [ -n "$PRODUCTION_BRANCH" ] || PRODUCTION_BRANCH=main
INTEGRATION_BRANCH="$(forge_config_get "$ROOT" '.branches.integration')"; [ -n "$INTEGRATION_BRANCH" ] || INTEGRATION_BRANCH="$PRODUCTION_BRANCH"
case "$ENVNAME" in
  staging) key=staging; branch="$INTEGRATION_BRANCH" ;;
  production) key=prod; branch="$PRODUCTION_BRANCH" ;;
  *)
    echo "unknown environment: '${ENVNAME}' (expected staging or production)" >&2
    exit 1
    ;;
esac

ref="$(forge_config_get "$ROOT" ".supabase.${key}")"
project="$(forge_config_get "$ROOT" '.vercel.project')"
OWNER="$(forge_config_get "$ROOT" '.github.owner')"
REPO="$(forge_config_get "$ROOT" '.github.repo')"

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

# ── deploy status check-runs on the branch tip ───────────────────────────────
if [ -n "$FAKE" ]; then
  echo "deploy status (${project:-app})=success"
elif ! command -v gh >/dev/null 2>&1; then
  echo "deploy_status=unavailable (gh not installed)"
elif [ -z "$OWNER" ] || [ -z "$REPO" ]; then
  echo "deploy_status=unavailable (missing github.owner/github.repo)"
else
  full_sha="$(git -C "$ROOT" rev-parse "origin/$branch" 2>/dev/null \
    || git -C "$ROOT" rev-parse "$branch" 2>/dev/null || echo "")"
  if [ -z "$full_sha" ]; then
    echo "deploy_status=unavailable (could not resolve $branch)"
  else
    runs="$(gh api --paginate "repos/$OWNER/$REPO/commits/$full_sha/check-runs" \
      -q '.check_runs[] | select(.name | startswith("deploy status (")) | [.name, .conclusion] | @tsv' 2>/dev/null)"
    if [ -z "$runs" ]; then
      echo "deploy_status=unavailable (no deploy status check-run on $branch tip)"
    else
      while IFS=$'\t' read -r name concl; do
        [ -n "$name" ] || continue
        echo "${name}=${concl:-pending}"
      done <<< "$runs"
    fi
  fi
fi

if [ -n "$FAKE" ]; then
  echo "deployment_state=READY"
  echo "deployment_url=https://${project:-app}-${ENVNAME}.vercel.app"
  echo "deployed_sha=$head_sha"
  echo "health_status=200"
  echo "root_status=200"
  echo "note=FORGE_FAKE_CLI stubbed every external call"
else
  # ── vercel ─────────────────────────────────────────────────────────────────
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

  # ── health ─────────────────────────────────────────────────────────────────
  if [ -n "${url:-}" ]; then
    echo "root_status=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 15 "https://${url}/" 2>/dev/null || echo unreachable)"
    echo "health_status=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 15 "https://${url}/api/health" 2>/dev/null || echo unreachable)"
  else
    echo "root_status=unknown"
    echo "health_status=unknown"
  fi
fi

# ── migration ledger (forge-ci check-migration-drift.cjs, --check-db) ────────
# DATABASE_URL is read from scripts/.env.<environment> and never echoed —
# only the applied/unapplied counts the drift script prints are surfaced.
ENVFILE="$ROOT/scripts/.env.$ENVNAME"
if [ ! -f "$ENVFILE" ]; then
  echo "ledger ${ENVNAME}: unavailable (no scripts/.env.${ENVNAME})"
elif [ -n "$FAKE" ]; then
  echo "ledger ${ENVNAME}: 3 applied, 0 unapplied, 0 orphans"
else
  DATABASE_URL="$(grep -E '^DATABASE_URL=' "$ENVFILE" 2>/dev/null | tail -1 | cut -d= -f2-)"
  if [ -z "$DATABASE_URL" ]; then
    echo "ledger ${ENVNAME}: unavailable (no DATABASE_URL in scripts/.env.${ENVNAME})"
  else
    SHA="$(forge_ci_resolve_sha "$ROOT" 2>/dev/null || true)"
    if [ -z "$SHA" ]; then
      echo "ledger ${ENVNAME}: unavailable (could not resolve forge-ci)"
    else
      DRIFT_SCRIPT="$(forge_ci_cache_dir "$SHA")/scripts/check-migration-drift.cjs"
      MIGRATIONS_DIR="$(forge_pipeline_get "$ROOT" migrationsDir)"; [ -n "$MIGRATIONS_DIR" ] || MIGRATIONS_DIR=supabase/migrations
      result=""
      if forge_ci_fetch_file "$SHA" "scripts/check-migration-drift.cjs" "$DRIFT_SCRIPT" 2>/dev/null; then
        # Never --strict: an unapplied file is expected mid-promotion, not an
        # error here. Ignore the exit code — a real DB failure still exits
        # non-zero, but the "Checked ..."/"Ledger ..." summary lines print to
        # stdout before it does, so the parser reads them regardless.
        result="$(REPO_ROOT="$ROOT" MIGRATIONS_DIR="$MIGRATIONS_DIR" DATABASE_URL="$DATABASE_URL" \
          node "$DRIFT_SCRIPT" --check-db 2>/dev/null || true)"
      fi
      forge_ledger_summary "$ENVNAME" <<< "$result"
    fi
  fi
fi

exit 0
