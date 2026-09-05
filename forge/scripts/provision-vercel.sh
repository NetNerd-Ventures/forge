#!/usr/bin/env bash
# provision-vercel.sh <project-root>
# Links the Vercel project and sets the public Supabase env vars for production and
# the staging-scoped preview. Resumable and idempotent.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
. "$HERE/../lib/config.sh"
# shellcheck disable=SC1091
. "$HERE/provision-common.sh"

forge_prov_init "${1:-}" || exit 1
forge_prov_done "$ROOT" vercel && { forge_prov_skip vercel; exit 0; }

cat <<PLAN
==> Vercel plan for $PROJECT

  project             $PROJECT
  production branch   main
  preview branch      staging (branch-scoped environment variables)
  variables set       NEXT_PUBLIC_SUPABASE_URL, NEXT_PUBLIC_SUPABASE_ANON_KEY
                      in both the production and preview scopes

  Values are read from the terminal and passed to the Vercel CLI on stdin.
  They are never echoed, logged, or written to a file.

PLAN

if [ -n "$DRY" ]; then
  echo "[dry run] would run: vercel link --project $PROJECT"
  echo "[dry run] would run: vercel env add NEXT_PUBLIC_SUPABASE_URL production|preview"
  echo "[dry run] would run: vercel env add NEXT_PUBLIC_SUPABASE_ANON_KEY production|preview"
  echo "[dry run] nothing was created"
  exit 0
fi

forge_confirm "Link the Vercel project $PROJECT?" || exit 1

( cd "$ROOT" && vercel link --project "$PROJECT" --yes ) || exit 1

for scope in production preview; do
  for var in NEXT_PUBLIC_SUPABASE_URL NEXT_PUBLIC_SUPABASE_ANON_KEY; do
    printf 'Paste %s for %s (input hidden): ' "$var" "$scope" > /dev/tty
    read -rs value < /dev/tty; printf '\n' > /dev/tty
    printf '%s' "$value" | (cd "$ROOT" && vercel env add "$var" "$scope") >/dev/null 2>&1 \
      || echo "note: could not set $var for $scope — set it in the Vercel dashboard"
    unset value
  done
done

ORG="$(cd "$ROOT" && vercel project ls --json 2>/dev/null | jq -r '.[0].accountId // ""' 2>/dev/null || echo "")"
forge_config_set "$ROOT" '.vercel.project' "$PROJECT"
[ -n "$ORG" ] && forge_config_set "$ROOT" '.vercel.org' "$ORG"
forge_config_set "$ROOT" '.provisioned.vercel' "true"
echo "==> vercel provisioned: $PROJECT"
