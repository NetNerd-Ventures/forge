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

FORGE_CI_REPO="NetNerd-Ventures/forge-ci"

_gh() { gh "$@"; }

ROOT="${1:-}"; ACTION="${2:-}"
[ -n "$ROOT" ] && [ -f "$ROOT/.forge/config.json" ] || { echo "not a forge project: ${ROOT:-<none>}" >&2; exit 1; }
ROOT="$(cd "$ROOT" && pwd)"

case "$ACTION" in
  ""|--dry-run|--check) ;;
  *) echo "usage: rulesets.sh <root> [--dry-run | --check]" >&2; exit 1 ;;
esac

OWNER="$(forge_config_get "$ROOT" '.github.owner')"
REPO="$(forge_config_get "$ROOT" '.github.repo')"
[ -n "$OWNER" ] && [ -n "$REPO" ] || { echo "missing github.owner/github.repo in .forge/config.json" >&2; exit 1; }

MODE="$(forge_pipeline_mode "$ROOT")"
INTEGRATION="$(forge_config_get "$ROOT" '.branches.integration')"
PRODUCTION="$(forge_config_get "$ROOT" '.branches.production')"; [ -n "$PRODUCTION" ] || PRODUCTION=main
[ -n "$INTEGRATION" ] || INTEGRATION="$PRODUCTION"
FORGE_CI_TAG="$(forge_pipeline_get "$ROOT" forgeCi)"
[ -n "$FORGE_CI_TAG" ] || { echo "missing pipeline.forgeCi in .forge/config.json" >&2; exit 1; }

mapfile -t EXTRA_GATES < <(jq -r '.pipeline.extraGates[]? // empty' "$ROOT/.forge/config.json" 2>/dev/null)

# --- resolve pipeline.forgeCi to a commit sha, dereferencing annotated tags ---
resolve_sha() {
  local tag="$1" sha type
  read -r sha type < <(_gh api "repos/$FORGE_CI_REPO/git/ref/tags/$tag" -q '.object.sha + " " + .object.type') || return 1
  if [ "$type" = "tag" ]; then
    sha="$(_gh api "repos/$FORGE_CI_REPO/git/tags/$sha" -q .object.sha)" || return 1
  fi
  [ -n "$sha" ] || return 1
  printf '%s\n' "$sha"
}
SHA="$(resolve_sha "$FORGE_CI_TAG")" || { echo "failed to resolve $FORGE_CI_REPO tag $FORGE_CI_TAG" >&2; exit 1; }

# --- fetch (and cache) apply-rulesets.sh and its templates at that sha --------
CACHE_ROOT="${XDG_CACHE_HOME:-$HOME/.cache}/forge-ci/$SHA"
SCRIPT="$CACHE_ROOT/scripts/apply-rulesets.sh"
TPL_INTEGRATION="$CACHE_ROOT/rulesets/integration.json"
TPL_PRODUCTION="$CACHE_ROOT/rulesets/production.json"

fetch_file() { # <repo-relative-path> <dest>
  local path="$1" dest="$2" tmp
  mkdir -p "$(dirname "$dest")"
  tmp="$(mktemp)"
  if ! _gh api "repos/$FORGE_CI_REPO/contents/$path?ref=$SHA" -q .content | base64 -d > "$tmp"; then
    rm -f "$tmp"
    echo "failed to fetch $path@$SHA from $FORGE_CI_REPO" >&2
    exit 1
  fi
  mv "$tmp" "$dest"
}

if [ ! -f "$SCRIPT" ] || [ ! -f "$TPL_INTEGRATION" ] || [ ! -f "$TPL_PRODUCTION" ]; then
  fetch_file "scripts/apply-rulesets.sh" "$SCRIPT"
  chmod +x "$SCRIPT"
  fetch_file "rulesets/integration.json" "$TPL_INTEGRATION"
  fetch_file "rulesets/production.json" "$TPL_PRODUCTION"
fi

# --- build the apply-rulesets.sh invocation -----------------------------------
ARGS=(--repo "$OWNER/$REPO" --mode "$MODE" --integration "$INTEGRATION" --production "$PRODUCTION")
for gate in "${EXTRA_GATES[@]}"; do
  [ -n "$gate" ] && ARGS+=(--extra-gate "$gate")
done

if [ "$ACTION" != "--check" ]; then
  if [ "$ACTION" = "--dry-run" ]; then
    exec "$SCRIPT" "${ARGS[@]}" --dry-run
  else
    exec "$SCRIPT" "${ARGS[@]}"
  fi
fi

# --- --check: render, then diff each rendered ruleset against the live one ---
RENDER_OUTPUT="$("$SCRIPT" "${ARGS[@]}" --dry-run)" || { echo "apply-rulesets.sh --dry-run failed" >&2; exit 1; }

NAMES=()
declare -A RENDERED
name="" buf=""
while IFS= read -r line; do
  case "$line" in
    "# would apply ruleset '"*)
      rest="${line#"# would apply ruleset '"}"
      name="${rest%%"' to "*}"
      RENDERED["$name"]="$buf"
      NAMES+=("$name")
      buf=""
      ;;
    *)
      buf+="$line"$'\n'
      ;;
  esac
done <<< "$RENDER_OUTPUT"

norm() {
  jq -S '{
    contexts: ([.rules[]? | select(.type == "required_status_checks") | .parameters.required_status_checks[]?.context] | sort),
    pull_request: ([.rules[]? | select(.type == "pull_request") | .parameters])
  }'
}

LIVE_TSV="$(_gh api "repos/$OWNER/$REPO/rulesets" --paginate -q '.[] | [.id, .name] | @tsv')" \
  || { echo "error: could not read rulesets for $OWNER/$REPO" >&2; exit 2; }

EXIT=0
for name in "${NAMES[@]}"; do
  id="$(printf '%s\n' "$LIVE_TSV" | awk -F'\t' -v n="$name" '$2 == n {print $1; exit}')"
  if [ -z "$id" ]; then
    echo "missing: ruleset $name"
    EXIT=1
    continue
  fi
  live_json="$(_gh api "repos/$OWNER/$REPO/rulesets/$id")" \
    || { echo "error: could not read rulesets for $OWNER/$REPO" >&2; exit 2; }
  rendered_norm="$(norm <<< "${RENDERED[$name]}")"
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
