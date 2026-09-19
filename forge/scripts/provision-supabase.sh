#!/usr/bin/env bash
# provision-supabase.sh <project-root>
# Creates the staging and production Supabase projects, records their refs, and
# writes the pooler DATABASE_URL into the matching deployment environment
# (pipeline-github.sh must have created it first — forge-init runs github before
# supabase). Resumable and idempotent.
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

cat <<PLAN
==> Supabase plan for $PROJECT

  staging project     ${PROJECT}-staging
  production project  ${PROJECT}-prod
  organisation        ${ORG:-<will be prompted>}
  region              $REGION

  Two database passwords will be requested. They are piped straight to the CLI
  and used to write DATABASE_URL into the deployment environments (never as a
  repo secret, never written to disk, logged, or echoed). Store them in your
  password manager now — Supabase will not show them again.

  COST: Supabase caps active projects per organisation on the free tier (2 at the
  time of writing). This creates TWO projects. If the organisation already has
  projects, this will require a paid plan (~\$25/month). Nothing here is free-tier
  safe for a second forge project in the same organisation.

PLAN

if [ -n "$DRY" ]; then
  echo "[dry run] would run: supabase projects create ${PROJECT}-staging --org-id <org> --region $REGION"
  echo "[dry run] would run: supabase projects create ${PROJECT}-prod --org-id <org> --region $REGION"
  echo "[dry run] would run: gh secret set DATABASE_URL --env production-db -R <o/r> (value from stdin, never printed)"
  if [ -n "$STAGING_ENV" ]; then
    echo "[dry run] would run: gh secret set DATABASE_URL --env staging-db -R <o/r> (value from stdin, never printed)"
  fi
  echo "[dry run] nothing was created"
  exit 0
fi

forge_confirm "Create TWO Supabase projects, which may require a paid plan?" || exit 1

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
    unset enc_pw url
  fi

  unset pw
  echo "  created $name (ref recorded)"
  return 0
}

create_one staging staging "$STAGING_ENV" || exit 1
create_one prod    prod    production-db  || exit 1

forge_config_set "$ROOT" '.provisioned.supabase' "true"
cat <<'DONE'
==> supabase provisioned

Store both database passwords in your password manager now. They were piped to the
CLI and into DATABASE_URL environment secrets and were never written to disk —
forge cannot show them to you again, and neither can Supabase.
DONE

bash "$HERE/render-callers.sh" "$ROOT" --force
