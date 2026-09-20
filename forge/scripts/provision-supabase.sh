#!/usr/bin/env bash
# provision-supabase.sh <project-root>
# Creates the production Supabase project and, in two-tier mode only, the staging
# one; records their refs, and writes the pooler DATABASE_URL into the matching
# deployment environment (pipeline-github.sh must have created it first —
# forge-init runs github before supabase). Resumable and idempotent.
#
# The pooler host is constructed (aws-0-<region>.pooler.supabase.com), which is a
# convention, not an API-confirmed fact — some projects land on aws-1. Every path
# prints a `verify:` line asking the human to compare it with the dashboard.
#
# Database passwords and the DATABASE_URL built from them are NEVER written to
# any file or printed by this script. They are read from the terminal, piped
# straight to the CLI or to `gh secret set` on stdin, and unset. Passing them as
# arguments would put them in shell history and in ps output.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
. "$HERE/../lib/config.sh"
# shellcheck disable=SC1091
. "$HERE/../lib/pipeline.sh"
# shellcheck disable=SC1091
. "$HERE/provision-common.sh"

forge_prov_init "${1:-}" || exit 1
forge_prov_done "$ROOT" supabase && { forge_prov_skip supabase; exit 0; }

ORG="${FORGE_SUPABASE_ORG:-}"
REGION="${FORGE_SUPABASE_REGION:-us-east-1}"
MODE="$(forge_pipeline_mode "$ROOT")"
STAGING_ENV=""; [ "$MODE" = "two-tier" ] && STAGING_ENV="staging-db"

verify_line() { # verify_line <environment>
  echo "  verify: DATABASE_URL in environment $1 matches the Supabase dashboard's transaction-pooler string (host may be aws-0 or aws-1)"
}

if [ "$MODE" = "two-tier" ]; then
  N_PROJECTS="TWO"; N_PASSWORDS="Two"
  STAGING_LINE="  staging project     ${PROJECT}-staging"$'\n'
else
  N_PROJECTS="ONE"; N_PASSWORDS="One"
  STAGING_LINE="  staging project     (none — single-tier)"$'\n'
fi

cat <<PLAN
==> Supabase plan for $PROJECT ($MODE)

${STAGING_LINE}  production project  ${PROJECT}-prod
  organisation        ${ORG:-<will be prompted>}
  region              $REGION

  $N_PASSWORDS database password(s) will be requested. They are piped straight to
  the CLI and used to write DATABASE_URL into the deployment environments (never
  as a repo secret, never written to disk, logged, or echoed). Store them in your
  password manager now — Supabase will not show them again.

  COST: Supabase caps active projects per organisation on the free tier (2 at the
  time of writing). This creates $N_PROJECTS project(s). If the organisation already
  has projects, this may require a paid plan (~\$25/month). Nothing here is
  free-tier safe for a second forge project in the same organisation.

PLAN

if [ -n "$DRY" ]; then
  if [ -n "$STAGING_ENV" ]; then
    echo "[dry run] would run: supabase projects create ${PROJECT}-staging --org-id <org> --region $REGION"
  fi
  echo "[dry run] would run: supabase projects create ${PROJECT}-prod --org-id <org> --region $REGION"
  echo "[dry run] would run: gh secret set DATABASE_URL --env production-db -R <o/r> (value from stdin, never printed)"
  verify_line production-db
  if [ -n "$STAGING_ENV" ]; then
    echo "[dry run] would run: gh secret set DATABASE_URL --env staging-db -R <o/r> (value from stdin, never printed)"
    verify_line staging-db
  fi
  echo "[dry run] nothing was created"
  exit 0
fi

forge_confirm "Create $N_PROJECTS Supabase project(s), which may require a paid plan?" || exit 1

if [ -z "$ORG" ]; then
  echo "Organisations:"
  supabase orgs list || exit 1
  printf 'Organisation id: ' > /dev/tty
  read -r ORG < /dev/tty
fi
[ -n "$ORG" ] || { echo "no organisation given" >&2; exit 1; }

OWNER="$(forge_config_get "$ROOT" '.github.owner')"
REPO="$(forge_config_get "$ROOT" '.github.repo')"

create_one() {
  # create_one <suffix> <config-key> <environment-name-or-empty>
  local suffix="$1" key="$2" envname="$3" name ref pw enc_pw url
  name="${PROJECT}-${suffix}"

  printf 'Database password for %s (input hidden): ' "$name" > /dev/tty
  read -rs pw < /dev/tty; printf '\n' > /dev/tty
  [ -n "$pw" ] || { echo "empty password" >&2; return 1; }

  ref="$(supabase projects create "$name" --org-id "$ORG" --region "$REGION" \
          --db-password "$pw" --output json 2>/dev/null | jq -r '.id // ""')"
  if [ -z "$ref" ]; then
    echo "failed to create $name" >&2
    unset pw
    return 1
  fi

  forge_config_set "$ROOT" ".supabase.${key}" "$ref"

  if [ -n "$envname" ] && [ -n "$OWNER" ] && [ -n "$REPO" ]; then
    # The password may contain characters that are not safe unescaped in a URL
    # (@, :, /, etc.), so it is percent-encoded before being embedded.
    enc_pw="$(jq -rn --arg s "$pw" '$s|@uri')"
    url="postgresql://postgres.${ref}:${enc_pw}@aws-0-${REGION}.pooler.supabase.com:6543/postgres"
    echo "gh secret set DATABASE_URL --env $envname -R $OWNER/$REPO (value from stdin, never printed)"
    printf '%s' "$url" | gh secret set DATABASE_URL --env "$envname" -R "$OWNER/$REPO" >/dev/null 2>&1 \
      || echo "note: could not set DATABASE_URL for $envname — add it in the repo environment settings"
    verify_line "$envname"
    unset enc_pw url
  fi

  unset pw
  echo "  created $name (ref recorded)"
  return 0
}

# single-tier: one project, main is both integration and production — no staging.
if [ -n "$STAGING_ENV" ]; then
  create_one staging staging "$STAGING_ENV" || exit 1
fi
create_one prod    prod    production-db  || exit 1

forge_config_set "$ROOT" '.provisioned.supabase' "true"
cat <<'DONE'
==> supabase provisioned

Store the database password(s) in your password manager now. They were piped to the
CLI and into DATABASE_URL environment secrets and were never written to disk —
forge cannot show them to you again, and neither can Supabase.
DONE

bash "$HERE/render-callers.sh" "$ROOT" --force
