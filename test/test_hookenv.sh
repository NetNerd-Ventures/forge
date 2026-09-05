# shellcheck shell=bash
FIX="$(cd "$(mktemp -d)" && pwd)"; mkdir -p "$FIX/.forge" "$FIX/src"
jq -n '{project:"acme"}' > "$FIX/.forge/config.json"
jq -n --arg v "$FIX/vault" '{vault:$v}' > "$FIX/.forge/local.json"

probe() {
  printf '{"cwd":"%s","session_id":"s1","hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"ls"}}' "$1" \
    | bash -c '. forge/lib/hookenv.sh; forge_hook_read; forge_hook_active && echo ACTIVE || echo INACTIVE'
}
assert_eq "ACTIVE"   "$(probe "$FIX/src")" "active inside a forge project"
assert_eq "INACTIVE" "$(probe "/tmp")"     "inactive outside a forge project"

FIELD="$(printf '{"cwd":"/x","tool_name":"Bash","tool_input":{"command":"rm -rf /"}}' \
  | bash -c '. forge/lib/hookenv.sh; forge_hook_read; forge_hook_field ".tool_input.command"')"
assert_eq "rm -rf /" "$FIELD" "extracts a nested field"

MISSING="$(printf '{"cwd":"/x"}' \
  | bash -c '. forge/lib/hookenv.sh; forge_hook_read; forge_hook_field ".nope"')"
assert_eq "" "$MISSING" "missing field is empty, never the string null"

GARBAGE="$(printf 'not json' \
  | bash -c '. forge/lib/hookenv.sh; forge_hook_read; forge_hook_field ".tool_name"; echo "exit=$?"')"
assert_contains "$GARBAGE" "exit=0" "garbage stdin does not error"

# hookenv must source config.sh and project.sh itself, or guard.sh gets undefined functions
TRANSITIVE="$(printf '{"cwd":"/x"}' | bash -c '. forge/lib/hookenv.sh; forge_hook_read;
  for f in forge_config_get forge_git_state forge_root forge_stage; do
    command -v "$f" >/dev/null 2>&1 && echo "have:$f" || echo "MISSING:$f"; done')"
for f in forge_config_get forge_git_state forge_root; do
  assert_contains "$TRANSITIVE" "have:$f" "sourcing hookenv also provides $f"
done

# vault path resolution
VAULT="$(printf '{"cwd":"%s"}' "$FIX/src" \
  | bash -c '. forge/lib/hookenv.sh; forge_hook_read; forge_hook_vault')"
assert_eq "$FIX/vault" "$VAULT" "resolves the vault path from local.json"

ROOT="$(printf '{"cwd":"%s"}' "$FIX/src" \
  | bash -c '. forge/lib/hookenv.sh; forge_hook_read; forge_hook_root')"
assert_eq "$FIX" "$ROOT" "resolves the project root from the cwd field"

# No local.json means no vault, but the project is still active
rm -f "$FIX/.forge/local.json"
NOVAULT="$(printf '{"cwd":"%s"}' "$FIX/src" \
  | bash -c '. forge/lib/hookenv.sh; forge_hook_read; forge_hook_vault; echo "exit=$?"')"
assert_contains "$NOVAULT" "exit=1" "no local.json means forge_hook_vault fails"
assert_eq "ACTIVE" "$(probe "$FIX/src")" "a project with no local.json is still active"

rm -rf "$FIX"
