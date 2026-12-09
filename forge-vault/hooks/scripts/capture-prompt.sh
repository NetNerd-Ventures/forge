#!/usr/bin/env bash
# UserPromptSubmit hook. Appends every prompt to an append-only monthly archive in
# the vault. This is the raw evidence layer; /vault-wrap writes the curated notes.
#
# No-ops silently unless the project is a forge project AND a vault path is recorded.
# Always exits 0 — a capture failure must never cost you a turn.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
. "$HERE/../../lib/vault.sh" 2>/dev/null || exit 0
# shellcheck disable=SC1091
. "$HERE/../../lib/secrets.sh" 2>/dev/null || exit 0

input="$(cat)"
field() { printf '%s' "$input" | jq -r "$1 // \"\"" 2>/dev/null || true; }

cwd="$(field '.cwd')"
root="$(fv_root "${cwd:-$PWD}")" || exit 0
vault="$(fv_vault "$root")" || exit 0

prompt="$(field '.prompt')"
[ -n "$prompt" ] || exit 0

# One prompt is one line, or the archive stops being scannable.
prompt="$(printf '%s' "$prompt" | tr '\n\r\t' '   ' | sed 's/  */ /g')"

if forge_looks_secret "$prompt"; then
  prompt="(redacted: prompt contained a secret-shaped string)"
fi

month="$(date +%Y-%m)"
log="$vault/Prompts/${month}.md"
mkdir -p "$vault/Prompts" 2>/dev/null || exit 0

if [ ! -f "$log" ]; then
  {
    printf '# %s\n\n' "$month"
    printf 'Append-only prompt archive, written by the forge capture hook.\n'
    printf 'One line per prompt. Secret-shaped strings are redacted before writing.\n\n'
  } > "$log" 2>/dev/null || exit 0
fi

printf -- '- %s — %s\n' "$(date +%H:%M)" "$prompt" >> "$log" 2>/dev/null || exit 0
exit 0
