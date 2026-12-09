#!/usr/bin/env bash
# Vault lookup for forge-vault. Self-contained: forge-vault is installed as its own
# plugin and cannot source forge's libs.

# fv_root [dir] — the nearest ancestor holding .forge/config.json, or fail.
fv_root() {
  local d="${1:-$PWD}"
  d="$(cd "$d" 2>/dev/null && pwd)" || return 1
  while [ "$d" != "/" ]; do
    if [ -f "$d/.forge/config.json" ]; then
      printf '%s\n' "$d"
      return 0
    fi
    d="$(dirname "$d")"
  done
  return 1
}

# fv_vault <root> — the vault folder recorded in <root>/.forge/local.json, or fail.
# Absent local.json is normal (a fresh clone on another machine); the caller no-ops.
fv_vault() {
  local v
  [ -f "$1/.forge/local.json" ] || return 1
  v="$(jq -r '.vault // ""' "$1/.forge/local.json" 2>/dev/null)"
  [ -n "$v" ] || return 1
  printf '%s\n' "$v"
}
