#!/usr/bin/env bash
# Shared forge-ci cache: resolves pipeline.forgeCi to a commit sha and fetches
# files from NetNerd-Ventures/forge-ci at that sha, caching them under
# ${XDG_CACHE_HOME:-$HOME/.cache}/forge-ci/<sha>/ so repeated callers
# (rulesets.sh, deploy-facts.sh, promote-preflight.sh) never refetch unchanged
# content. Requires lib/config.sh and lib/pipeline.sh to be sourced first.

FORGE_CI_REPO="NetNerd-Ventures/forge-ci"

# forge_ci_resolve_sha <root> — resolves pipeline.forgeCi to a commit sha,
# dereferencing annotated tags. Prints the sha; returns 1 on failure.
forge_ci_resolve_sha() {
  local root="$1" tag sha type
  tag="$(forge_pipeline_get "$root" forgeCi)"
  [ -n "$tag" ] || return 1
  read -r sha type < <(gh api "repos/$FORGE_CI_REPO/git/ref/tags/$tag" -q '.object.sha + " " + .object.type') || return 1
  if [ "$type" = "tag" ]; then
    sha="$(gh api "repos/$FORGE_CI_REPO/git/tags/$sha" -q .object.sha)" || return 1
  fi
  [ -n "$sha" ] || return 1
  printf '%s\n' "$sha"
}

# forge_ci_cache_dir <sha> — prints the cache root for that sha. Does not create it.
forge_ci_cache_dir() {
  printf '%s/forge-ci/%s\n' "${XDG_CACHE_HOME:-$HOME/.cache}" "$1"
}

# forge_ci_fetch_file <sha> <repo-relative-path> <dest> — fetches a file from
# forge-ci at <sha> into <dest>, skipping the fetch when <dest> already exists
# (caching is by presence of the destination file, keyed by the sha in its path).
forge_ci_fetch_file() {
  local sha="$1" path="$2" dest="$3" tmp
  [ -f "$dest" ] && return 0
  mkdir -p "$(dirname "$dest")"
  tmp="$(mktemp)"
  if ! gh api "repos/$FORGE_CI_REPO/contents/$path?ref=$sha" -q .content | base64 -d > "$tmp"; then
    rm -f "$tmp"
    echo "failed to fetch $path@$sha from $FORGE_CI_REPO" >&2
    return 1
  fi
  mv "$tmp" "$dest"
}
