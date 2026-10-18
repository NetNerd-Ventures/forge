#!/usr/bin/env bash
# Applies and checks forge-ci GitHub rulesets for a project via .forge/config.json.
# Fetches scripts/apply-rulesets.sh and rulesets/*.json from NetNerd-Ventures/forge-ci
# at the tag pinned in pipeline.forgeCi, caching them by resolved commit sha, then
# either applies them (default), renders them without applying (--dry-run), or
# renders and diffs them against the live rulesets (--check, never writes).
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FORGE_ROOT="$(cd "$HERE/.." && pwd)"
# shellcheck disable=SC1091  # path is resolved at runtime from BASH_SOURCE
. "$FORGE_ROOT/lib/config.sh"
# shellcheck disable=SC1091  # path is resolved at runtime from BASH_SOURCE
. "$FORGE_ROOT/lib/pipeline.sh"
# shellcheck disable=SC1091  # path is resolved at runtime from BASH_SOURCE
. "$FORGE_ROOT/lib/forgeci-cache.sh"

_gh() { gh "$@"; }

ROOT="${1:-}"; ACTION="${2:-}"
if [ -z "$ROOT" ] || [ ! -f "$ROOT/.forge/config.json" ]; then
  echo "not a forge project: ${ROOT:-<none>}" >&2; exit 1
fi
ROOT="$(cd "$ROOT" && pwd)"

case "$ACTION" in
  ""|--dry-run|--check) ;;
  *) echo "usage: rulesets.sh <root> [--dry-run | --check]" >&2; exit 1 ;;
esac

OWNER="$(forge_config_get "$ROOT" '.github.owner')"
REPO="$(forge_config_get "$ROOT" '.github.repo')"
if [ -z "$OWNER" ] || [ -z "$REPO" ]; then
  echo "missing github.owner/github.repo in .forge/config.json" >&2; exit 1
fi

MODE="$(forge_pipeline_mode "$ROOT")"
INTEGRATION="$(forge_config_get "$ROOT" '.branches.integration')"
PRODUCTION="$(forge_config_get "$ROOT" '.branches.production')"; [ -n "$PRODUCTION" ] || PRODUCTION=main
[ -n "$INTEGRATION" ] || INTEGRATION="$PRODUCTION"
FORGE_CI_TAG="$(forge_pipeline_get "$ROOT" forgeCi)"
[ -n "$FORGE_CI_TAG" ] || { echo "missing pipeline.forgeCi in .forge/config.json" >&2; exit 1; }

# bash 3.2 (stock macOS) has no mapfile.
EXTRA_GATES=()
while IFS= read -r gate; do
  EXTRA_GATES+=("$gate")
done < <(jq -r '.pipeline.extraGates[]? // empty' "$ROOT/.forge/config.json" 2>/dev/null)

# --- resolve pipeline.forgeCi to a commit sha, dereferencing annotated tags ---
SHA="$(forge_ci_resolve_sha "$ROOT")" || { echo "failed to resolve $FORGE_CI_REPO tag $FORGE_CI_TAG" >&2; exit 1; }

# --- fetch (and cache) apply-rulesets.sh and its templates at that sha --------
CACHE_ROOT="$(forge_ci_cache_dir "$SHA")"
SCRIPT="$CACHE_ROOT/scripts/apply-rulesets.sh"
TPL_INTEGRATION="$CACHE_ROOT/rulesets/integration.json"
TPL_PRODUCTION="$CACHE_ROOT/rulesets/production.json"

forge_ci_fetch_file "$SHA" "scripts/apply-rulesets.sh" "$SCRIPT" || exit 1
chmod +x "$SCRIPT"
forge_ci_fetch_file "$SHA" "rulesets/integration.json" "$TPL_INTEGRATION" || exit 1
forge_ci_fetch_file "$SHA" "rulesets/production.json" "$TPL_PRODUCTION" || exit 1

# --- build the apply-rulesets.sh invocation -----------------------------------
ARGS=(--repo "$OWNER/$REPO" --mode "$MODE" --integration "$INTEGRATION" --production "$PRODUCTION")
# ${a[@]+...}: bash 3.2 treats an empty array as unbound under set -u.
for gate in ${EXTRA_GATES[@]+"${EXTRA_GATES[@]}"}; do
  [ -n "$gate" ] && ARGS+=(--extra-gate "$gate")
done
# Merge queues need a public repo or Enterprise Cloud; on a private repo the API
# rejects the rule, so ask forge-ci to leave it out (seen live 2026-09-20).
VISIBILITY="$(_gh repo view "$OWNER/$REPO" --json visibility -q .visibility 2>/dev/null || echo "")"
if [ "$VISIBILITY" = "PRIVATE" ]; then
  ARGS+=(--no-merge-queue)
  echo "note: $OWNER/$REPO is private — merge queue omitted (single-tier: checks + human merge, no review count)"
fi

if [ "$ACTION" != "--check" ]; then
  if [ "$ACTION" = "--dry-run" ]; then
    exec "$SCRIPT" "${ARGS[@]}" --dry-run
  else
    exec "$SCRIPT" "${ARGS[@]}"
  fi
fi

# --- --check: render, then diff each rendered ruleset against the live one ---
RENDER_OUTPUT="$("$SCRIPT" "${ARGS[@]}" --dry-run)" || { echo "apply-rulesets.sh --dry-run failed" >&2; exit 1; }

# Parallel indexed arrays: bash 3.2 has no associative arrays.
NAMES=()
RENDERED=()
name="" buf=""
while IFS= read -r line; do
  case "$line" in
    "# would apply ruleset '"*)
      rest="${line#"# would apply ruleset '"}"
      name="${rest%%"' to "*}"
      RENDERED+=("$buf")
      NAMES+=("$name")
      buf=""
      ;;
    *)
      buf+="$line"$'\n'
      ;;
  esac
done <<< "$RENDER_OUTPUT"

# The live API decorates pull_request parameters with fields the template never
# sets (dismissal_restriction, required_reviewers, ...); compare only the keys
# forge-ci's template declares so a freshly applied ruleset reads as "ok".
PR_KEYS='["required_approving_review_count","dismiss_stale_reviews_on_push","require_code_owner_review","require_last_push_approval","required_review_thread_resolution","allowed_merge_methods"]'
norm() {
  jq -S --argjson keys "$PR_KEYS" '{
    contexts: ([.rules[]? | select(.type == "required_status_checks") | .parameters.required_status_checks[]?.context] | sort),
    pull_request: ([.rules[]? | select(.type == "pull_request") | .parameters | with_entries(select(.key as $k | $keys | index($k)))])
  }'
}

LIVE_TSV="$(_gh api "repos/$OWNER/$REPO/rulesets" --paginate -q '.[] | [.id, .name] | @tsv')" \
  || { echo "error: could not read rulesets for $OWNER/$REPO" >&2; exit 2; }

EXIT=0
i=0
while [ "$i" -lt "${#NAMES[@]}" ]; do
  name="${NAMES[$i]}" rendered="${RENDERED[$i]}"
  i=$((i + 1))
  id="$(printf '%s\n' "$LIVE_TSV" | awk -F'\t' -v n="$name" '$2 == n {print $1; exit}')"
  if [ -z "$id" ]; then
    echo "missing: ruleset $name"
    EXIT=1
    continue
  fi
  live_json="$(_gh api "repos/$OWNER/$REPO/rulesets/$id")" \
    || { echo "error: could not read rulesets for $OWNER/$REPO" >&2; exit 2; }
  rendered_norm="$(norm <<< "$rendered")"
  live_norm="$(norm <<< "$live_json")"
  if [ "$rendered_norm" = "$live_norm" ]; then
    echo "ok: ruleset $name"
  else
    echo "DRIFT: ruleset $name"
    diff -u <(printf '%s\n' "$rendered_norm") <(printf '%s\n' "$live_norm")
    EXIT=1
  fi
done

exit "$EXIT"
