#!/usr/bin/env bash
# Accessors for .forge/config.json (committed) and .forge/local.json (gitignored).
#
# Reads never return the literal string "null" — a missing key is an empty string,
# so callers can use [ -z ] without special-casing jq's output.
# Writes are atomic (mktemp + mv) and refuse to touch an unparseable file.

# forge_config_get <root> <jq-path>
# Missing/null keys read as "". A literal `false` or `0` is a real value, not
# missing, so this checks for null explicitly rather than using jq's `//`
# (which also substitutes on `false`).
forge_config_get() {
  local root="$1" path="$2"
  jq -r "(${path}) as \$v | if \$v == null then \"\" else \$v end" "$root/.forge/config.json" 2>/dev/null || printf ''
}

# forge_local_get <root> <jq-path>
forge_local_get() {
  local root="$1" path="$2"
  jq -r "(${path}) as \$v | if \$v == null then \"\" else \$v end" "$root/.forge/local.json" 2>/dev/null || printf ''
}

# forge_config_set <root> <jq-path> <value>
forge_config_set() {
  local root="$1" path="$2" value="$3"
  local f="$root/.forge/config.json" tmp

  if [ ! -f "$f" ]; then
    echo "no config at $f" >&2
    return 1
  fi
  if ! jq empty "$f" >/dev/null 2>&1; then
    echo "refusing to modify unparseable $f" >&2
    return 1
  fi

  tmp="$(mktemp)"
  if jq --arg v "$value" "${path} = \$v" "$f" > "$tmp" 2>/dev/null; then
    mv "$tmp" "$f"
    return 0
  fi
  rm -f "$tmp"
  echo "failed to set $path in $f" >&2
  return 1
}

# forge_config_set_json <root> <jq-path> <json>
# Twin of forge_config_set, but the value is spliced in as JSON (via --argjson)
# instead of a string. Rejects a value that is not valid JSON.
forge_config_set_json() {
  local root="$1" path="$2" value="$3"
  local f="$root/.forge/config.json" tmp

  if [ ! -f "$f" ]; then
    echo "no config at $f" >&2
    return 1
  fi
  if ! jq empty "$f" >/dev/null 2>&1; then
    echo "refusing to modify unparseable $f" >&2
    return 1
  fi
  # `jq empty`, not `jq -e .`: -e exits 1 on a valid `false` or `null`, which
  # would reject exactly the booleans this is used for (pipeline.reviewRequired).
  if ! jq empty >/dev/null 2>&1 <<<"$value"; then
    echo "not valid JSON: $value" >&2
    return 1
  fi

  tmp="$(mktemp)"
  if jq --argjson v "$value" "${path} = \$v" "$f" > "$tmp" 2>/dev/null; then
    mv "$tmp" "$f"
    return 0
  fi
  rm -f "$tmp"
  echo "failed to set $path in $f" >&2
  return 1
}

# forge_config_validate <root>
# Prints the name of every required key that is empty; returns 1 if any are.
forge_config_validate() {
  local root="$1" missing=0 key val mode

  # shellcheck source=forge/lib/pipeline.sh
  [ "$(type -t forge_pipeline_mode)" = function ] || . "$(dirname "${BASH_SOURCE[0]}")/pipeline.sh"
  mode="$(forge_pipeline_mode "$root")"

  for key in project supabase.prod github.owner github.repo vercel.project; do
    val="$(forge_config_get "$root" ".${key}")"
    if [ -z "$val" ]; then
      echo "missing: ${key}"
      missing=1
    fi
  done

  if [ "$mode" != "single-tier" ]; then
    val="$(forge_config_get "$root" '.supabase.staging')"
    if [ -z "$val" ]; then
      echo "missing: supabase.staging"
      missing=1
    fi
  fi

  return "$missing"
}
