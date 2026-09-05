#!/usr/bin/env bash
# Accessors for .forge/config.json (committed) and .forge/local.json (gitignored).
#
# Reads never return the literal string "null" — a missing key is an empty string,
# so callers can use [ -z ] without special-casing jq's output.
# Writes are atomic (mktemp + mv) and refuse to touch an unparseable file.

# forge_config_get <root> <jq-path>
forge_config_get() {
  local root="$1" path="$2"
  jq -r "${path} // \"\"" "$root/.forge/config.json" 2>/dev/null || printf ''
}

# forge_local_get <root> <jq-path>
forge_local_get() {
  local root="$1" path="$2"
  jq -r "${path} // \"\"" "$root/.forge/local.json" 2>/dev/null || printf ''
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

# forge_config_validate <root>
# Prints the name of every required key that is empty; returns 1 if any are.
forge_config_validate() {
  local root="$1" missing=0 key val
  for key in project supabase.staging supabase.prod github.owner github.repo vercel.project; do
    val="$(forge_config_get "$root" ".${key}")"
    if [ -z "$val" ]; then
      echo "missing: ${key}"
      missing=1
    fi
  done
  return "$missing"
}
