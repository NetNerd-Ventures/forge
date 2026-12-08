#!/usr/bin/env bash
# pipeline-github.sh <project-root> [--dry-run] [--force]
#
# Provisions the pipeline-specific GitHub state that provision-github.sh's repo
# creation does not cover. The ownership/visibility check runs FIRST so a repo
# that will be refused is never partially written. Then: auto-merge, the deployment-branch-scoped environments,
# PIPELINE_ENABLED (starts false — a human flips it on once the rulesets are
# live), org-scoped secrets (or a per-repo fallback for a repo owned by a
# personal account), and the forge-ci rulesets. Idempotent: every action is
# printed before it runs, so re-running is always safe.
#
# On full success (not --dry-run) this sets .provisioned.pipeline=true and, on
# a later run, skips (message only) unless --force — this is a separate flag
# from .provisioned.github so a run that fails partway (e.g. the admin:org
# check, or a private repo owned by a personal account) is retried on the next
# provision-github.sh invocation instead of silently skipping forever.
#
# Org secrets live in the organization that owns the repo (any organization,
# not only NetNerd-Ventures). A repo owned by a personal account either needs
# transferring to an organization (private) or falls back to per-repo secrets
# (public).
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FORGE_ROOT="$(cd "$HERE/.." && pwd)"
# shellcheck disable=SC1091  # path is resolved at runtime from BASH_SOURCE
. "$FORGE_ROOT/lib/config.sh"
# shellcheck disable=SC1091  # path is resolved at runtime from BASH_SOURCE
. "$FORGE_ROOT/lib/pipeline.sh"

APP_SECRETS=(FORGE_CI_APP_ID FORGE_CI_APP_PRIVATE_KEY)
# Cross-model review keys: at least one. With two or more, a vendor that did
# not write a change reviews it; with one, that vendor reviews its own changes.
REVIEW_SECRETS=(FORGE_REVIEW_OPENAI_API_KEY FORGE_REVIEW_XAI_API_KEY FORGE_REVIEW_ANTHROPIC_API_KEY)
ORG_SECRETS=("${APP_SECRETS[@]}" "${REVIEW_SECRETS[@]}")

_gh() { gh "$@"; }

ROOT="${1:-}"
if [ -z "$ROOT" ] || [ ! -f "$ROOT/.forge/config.json" ]; then
  echo "not a forge project: ${ROOT:-<none>}" >&2; exit 1
fi
shift || true
ROOT="$(cd "$ROOT" && pwd)"

DRY=""
FORCE=""
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY=1 ;;
    --force) FORCE=1 ;;
    *) echo "usage: pipeline-github.sh <root> [--dry-run] [--force]" >&2; exit 1 ;;
  esac
done

OWNER="$(forge_config_get "$ROOT" '.github.owner')"
REPO="$(forge_config_get "$ROOT" '.github.repo')"
if [ -z "$OWNER" ] || [ -z "$REPO" ]; then
  echo "missing github.owner/github.repo in .forge/config.json" >&2; exit 1
fi
SLUG="$OWNER/$REPO"

if [ "$(forge_config_get "$ROOT" '.provisioned.pipeline')" = "true" ] && [ -z "$FORCE" ]; then
  echo "pipeline already provisioned for $SLUG — skipping (use --force to re-run)"
  exit 0
fi

MODE="$(forge_pipeline_mode "$ROOT")"
PRODUCTION="$(forge_config_get "$ROOT" '.branches.production')"; [ -n "$PRODUCTION" ] || PRODUCTION=main
INTEGRATION="$(forge_config_get "$ROOT" '.branches.integration')"; [ -n "$INTEGRATION" ] || INTEGRATION="$PRODUCTION"

forge_pipeline_warnings "$ROOT"

# 0. ownership/visibility — decided FIRST, before anything is written. Org
# secrets need an organization owner, so a private repo owned by a personal
# account is refused here with nothing touched: no auto-merge flip, no
# environments, no PIPELINE_ENABLED on a repo that then has to be transferred.
OWNER_TYPE="$(_gh api "users/$OWNER" -q .type 2>/dev/null || echo "")"
if [ -z "$OWNER_TYPE" ]; then
  echo "error: cannot read owner type of $OWNER (does the account exist?)" >&2
  exit 1
fi
VISIBILITY=""
if [ "$OWNER_TYPE" != "Organization" ]; then
  VISIBILITY="$(_gh repo view "$SLUG" --json visibility -q .visibility 2>/dev/null || echo "")"
  case "$VISIBILITY" in
    PRIVATE)
      echo "repo is private and owned by the personal account $OWNER — org secrets need it transferred to an organization"
      echo "next: bash \"\${CLAUDE_PLUGIN_ROOT}/scripts/transfer-repo.sh\" $ROOT <org>"
      exit 1 ;;
    PUBLIC|INTERNAL) ;;
    "")
      echo "error: cannot read visibility of $SLUG (does it exist yet?)" >&2
      exit 1 ;;
    *)
      echo "error: unexpected visibility '$VISIBILITY' for $SLUG" >&2
      exit 1 ;;
  esac
fi

# act <gh ...> — prints the command, then runs it unless --dry-run.
act() {
  echo "$*"
  [ -n "$DRY" ] && return 0
  "$@"
}

# act_tolerate <gh ...> — like act, but a failure whose message mentions
# "already exists" is not an error (idempotent re-run of a create call).
act_tolerate() {
  echo "$*"
  [ -n "$DRY" ] && return 0
  local out rc=0
  out="$("$@" 2>&1)" || rc=$?
  if [ "$rc" -ne 0 ]; then
    if grep -qi 'already exists' <<< "$out"; then
      return 0
    fi
    printf '%s\n' "$out" >&2
    return "$rc"
  fi
  return 0
}

echo "==> pipeline GitHub setup for $SLUG ($MODE)"

# 1. auto-merge + delete-branch-on-merge, so the merge queue can clean up after itself
act _gh repo edit "$SLUG" --enable-auto-merge --delete-branch-on-merge

# 2. deployment environments, each scoped to the one branch that may deploy to it.
# A single PUT both creates the environment and sets its branch policy (the API
# upserts) — no separate bare-create PUT needed.
# -F (not -f) so the booleans are sent typed; -f would send the strings "false"/"true"
# and the API rejects the PUT with a 422 (seen live on 2026-09-20).
add_environment() { # add_environment <name> <branch>
  local name="$1" branch="$2"
  act_tolerate _gh api -X PUT "repos/$SLUG/environments/$name" \
    -F 'deployment_branch_policy[protected_branches]=false' \
    -F 'deployment_branch_policy[custom_branch_policies]=true' \
    || { echo "pipeline: could not create environment $name — fix and re-run (nothing marked done)" >&2; exit 1; }
  act_tolerate _gh api -X POST "repos/$SLUG/environments/$name/deployment-branch-policies" -f "name=$branch" \
    || { echo "pipeline: could not set the branch policy for $name" >&2; exit 1; }
}
add_environment production-db "$PRODUCTION"
if [ "$MODE" = "two-tier" ]; then
  add_environment staging-db "$INTEGRATION"
fi

# 3. PIPELINE_ENABLED starts false — the human flips it once the rulesets are live
VAR_LIST="$(_gh variable list -R "$SLUG" 2>/dev/null || true)"
if grep -q '^PIPELINE_ENABLED' <<< "$VAR_LIST"; then
  echo "PIPELINE_ENABLED already set — skipping"
else
  act _gh variable set PIPELINE_ENABLED --body false -R "$SLUG"
fi

# 4. org secrets live in the owning organization; a personal account gets
#    per-repo secrets (its private case already exited in step 0)
if [ "$OWNER_TYPE" != "Organization" ]; then
  echo "repo is public and owned by the personal account $OWNER — falling back to per-repo secrets"
  for s in "${ORG_SECRETS[@]}"; do
    echo "gh secret set $s -R $SLUG"
  done
  # Record the deviation once, and never from a dry run (a dry run must not
  # mutate config).
  if [ -z "$DRY" ] && ! jq -e '(.deviations // []) | any(.secrets == "per-repo")' "$ROOT/.forge/config.json" >/dev/null 2>&1; then
    NEW_DEVIATIONS="$(jq -c '(.deviations // []) + [{"secrets":"per-repo"}]' "$ROOT/.forge/config.json")"
    forge_config_set_json "$ROOT" '.deviations' "$NEW_DEVIATIONS"
  fi
else
  PROBE_OUT="$(_gh api -H 'Accept: application/vnd.github+json' "orgs/$OWNER/actions/secrets" 2>&1)"
  PROBE_RC=$?
  if [ "$PROBE_RC" -ne 0 ]; then
    printf '%s\n' "$PROBE_OUT" >&2
    echo "needs admin:org on $OWNER: an owner of that organization, with the admin:org scope"
    echo "needs admin:org: gh auth refresh -h github.com -s admin:org"
    exit 1
  fi

  REPO_ID="$(_gh api "repos/$SLUG" -q .id)"
  # A PUT against an org secret that does not exist yet is a silent 404, so
  # check existence first and stop with the list of missing names: creating
  # them (App id/key, review vendor keys) is a human step.
  MISSING_SECRETS=()
  for s in "${APP_SECRETS[@]}"; do
    _gh api "orgs/$OWNER/actions/secrets/$s" >/dev/null 2>&1 || MISSING_SECRETS+=("$s")
  done
  REVIEW_PRESENT=()
  for s in "${REVIEW_SECRETS[@]}"; do
    if _gh api "orgs/$OWNER/actions/secrets/$s" >/dev/null 2>&1; then REVIEW_PRESENT+=("$s"); fi
  done
  if [ "${#MISSING_SECRETS[@]}" -gt 0 ]; then
    echo "missing org secrets on $OWNER: ${MISSING_SECRETS[*]}" >&2
  fi
  if [ "${#REVIEW_PRESENT[@]}" -eq 0 ]; then
    echo "no review key on $OWNER: create at least one of ${REVIEW_SECRETS[*]}" >&2
  fi
  if [ "${#MISSING_SECRETS[@]}" -gt 0 ] || [ "${#REVIEW_PRESENT[@]}" -eq 0 ]; then
    echo "create them (visibility: selected repositories) with: gh secret set <NAME> --org $OWNER --visibility selected --repos $REPO" >&2
    echo "then re-run this script (nothing marked done)" >&2
    exit 1
  fi
  if [ "${#REVIEW_PRESENT[@]}" -eq 1 ]; then
    echo "review keys on $OWNER: ${REVIEW_PRESENT[0]} (one vendor: it reviews its own changes)"
  fi
  for s in "${APP_SECRETS[@]}" "${REVIEW_PRESENT[@]}"; do
    act _gh api -X PUT "orgs/$OWNER/actions/secrets/$s/repositories/$REPO_ID" \
      || { echo "pipeline: could not scope $s to $SLUG" >&2; exit 1; }
  done
fi

# 5. rulesets (Task 6) replace branch protection
RULESETS_FLAG=""
[ -n "$DRY" ] && RULESETS_FLAG="--dry-run"
# shellcheck disable=SC2086  # RULESETS_FLAG is either empty or one flag word, never split
bash "$HERE/rulesets.sh" "$ROOT" $RULESETS_FLAG \
  || { echo "pipeline: rulesets step failed — fix and re-run (nothing marked done)" >&2; exit 1; }

# 6. what still needs a human
DATABASE_URL_LINE=""
if [ "$(forge_config_get "$ROOT" '.provisioned.supabase')" != "true" ]; then
  DATABASE_URL_LINE=$'\n  - add DATABASE_URL to each environment (provision-supabase.sh does this for you)'
fi
VERIFY_LINES="  - verify: DATABASE_URL in environment production-db matches the Supabase dashboard's transaction-pooler string (host may be aws-0 or aws-1)"
if [ "$MODE" = "two-tier" ]; then
  VERIFY_LINES="$VERIFY_LINES"$'\n'"  - verify: DATABASE_URL in environment staging-db matches the Supabase dashboard's transaction-pooler string (host may be aws-0 or aws-1)"
fi
cat <<EOF

==> still needs a human for $SLUG
  - install the FORGE_CI_APP on $SLUG (GitHub UI)${DATABASE_URL_LINE}
${VERIFY_LINES}
  - add VERCEL_TOKEN
  - once the rulesets are live: gh variable set PIPELINE_ENABLED --body true -R $SLUG
EOF

# Full success (never in --dry-run) — tracked separately from .provisioned.github so
# a partial failure above (admin:org, private-owner) is retried on the next run.
if [ -z "$DRY" ]; then
  forge_config_set "$ROOT" '.provisioned.pipeline' "true"
fi
