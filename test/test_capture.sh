# shellcheck shell=bash
# shellcheck source=forge-vault/lib/secrets.sh
. forge-vault/lib/secrets.sh

assert_eq "0" "$(forge_looks_secret 'my key is sk-ant-api03-xxxxxxxxxxxxxxxx'; echo $?)" "detects an sk- key"
assert_eq "0" "$(forge_looks_secret 'ghp_0123456789abcdefghij'; echo $?)" "detects a github token"
assert_eq "0" "$(forge_looks_secret 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.aaa.bbb'; echo $?)" "detects a jwt"
assert_eq "0" "$(forge_looks_secret '-----BEGIN RSA PRIVATE KEY-----'; echo $?)" "detects a pem header"
assert_eq "0" "$(forge_looks_secret 'use the service_role key here'; echo $?)" "detects a service_role mention"
assert_eq "1" "$(forge_looks_secret 'add the anon key to vercel env'; echo $?)" "does not flag prose about keys"
assert_eq "1" "$(forge_looks_secret 'refactor the sky-blue theme'; echo $?)" "does not flag sk inside a word"
assert_eq "1" "$(forge_looks_secret 'fix the login page'; echo $?)" "does not flag ordinary prose"

PROJ="$(cd "$(mktemp -d)" && pwd)"; VAULT="$(cd "$(mktemp -d)" && pwd)"
mkdir -p "$PROJ/.forge"
jq -n '{project:"acme"}' > "$PROJ/.forge/config.json"
jq -n --arg v "$VAULT" '{vault:$v}' > "$PROJ/.forge/local.json"

fire() {
  jq -n --arg c "$PROJ" --arg p "$1" \
    '{cwd:$c,session_id:"s1",hook_event_name:"UserPromptSubmit",prompt:$p,source:"user"}' \
    | bash forge-vault/hooks/scripts/capture-prompt.sh
}
fire "add a login page"
LOG="$VAULT/Prompts/$(date +%Y-%m).md"
assert_eq "1" "$([ -f "$LOG" ] && echo 1 || echo 0)" "creates the monthly log"
assert_contains "$(cat "$LOG")" "add a login page" "appends the prompt"
assert_contains "$(head -1 "$LOG")" "$(date +%Y-%m)" "writes a heading on first use"

fire "here is my token ghp_0123456789abcdefghij"
assert_eq "0" "$(grep -c 'ghp_0123456789' "$LOG" || true)" "never writes a detected secret"
assert_contains "$(cat "$LOG")" "redacted" "records that something was redacted"

# A multi-line prompt must stay one line, or the log stops being scannable
fire "$(printf 'line one\nline two\nline three')"
assert_eq "0" "$(grep -c '^line two' "$LOG" || true)" "newlines are collapsed, not written raw"
assert_contains "$(cat "$LOG")" "line one line two line three" "the whole prompt survives on one line"

BEFORE="$(wc -l < "$LOG")"
jq -n '{cwd:"/tmp",session_id:"s1",prompt:"outside"}' | bash forge-vault/hooks/scripts/capture-prompt.sh
assert_eq "$BEFORE" "$(wc -l < "$LOG")" "no-ops outside a forge project"

# A forge project with no local.json must no-op rather than error
rm -f "$PROJ/.forge/local.json"
NOVAULT="$(fire "should not be captured"; echo "exit=$?")"
assert_eq "exit=0" "$NOVAULT" "no local.json means a clean no-op"
assert_eq "0" "$(grep -c 'should not be captured' "$LOG" || true)" "nothing written without a vault path"

# Malformed input must never break the hook
assert_eq "exit=0" "$(printf 'not json' | bash forge-vault/hooks/scripts/capture-prompt.sh; echo "exit=$?")" "malformed input exits 0"

rm -rf "$PROJ" "$VAULT"

# forge-vault is installed as its own plugin: nothing it sources may live outside it.
while IFS= read -r f; do
  # shellcheck disable=SC2016  # matching a literal $HERE in the sourced scripts
  while IFS= read -r rel; do
    p="$(cd "$(dirname "$f")" && cd "$(dirname "$rel")" 2>/dev/null && pwd)/$(basename "$rel")"
    assert_contains "$p" "/forge-vault/" "$(basename "$f") sources $rel from inside forge-vault"
    assert_eq "1" "$([ -f "$p" ] && echo 1 || echo 0)" "$(basename "$f") sources $rel, which exists"
  done < <(grep -oE '^\. "\$HERE/[^"]+' "$f" | sed 's#^\. "\$HERE/##')
done < <(find forge-vault -name '*.sh' 2>/dev/null)
assert_eq "1" "$([ -f forge-vault/hooks/scripts/capture-prompt.sh ] && echo 1 || echo 0)" "forge-vault ships the capture hook"

# A connection string with an inline password is a likely paste on a Supabase project
# and a real leak. Found by probing beyond the written assertions.
assert_eq "0" "$(forge_looks_secret 'postgres://postgres:hunter2@db.abc.supabase.co:5432/postgres'; echo $?)" "detects a password in a connection string"
assert_eq "0" "$(forge_looks_secret 'https://admin:s3cret@internal.example.com'; echo $?)" "detects inline http credentials"
assert_eq "1" "$(forge_looks_secret 'clone https://github.com/andybass/forge'; echo $?)" "does not flag an ordinary url"
assert_eq "1" "$(forge_looks_secret 'see https://supabase.com/docs/guides/auth'; echo $?)" "does not flag a docs link"
