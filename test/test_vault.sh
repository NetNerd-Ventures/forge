# shellcheck shell=bash
PROJ="$(cd "$(mktemp -d)" && pwd)"; VAULT="$(cd "$(mktemp -d)" && pwd)"
mkdir -p "$PROJ/.forge" "$PROJ/brain" "$PROJ/docs"
jq -n '{project:"acme"}' > "$PROJ/.forge/config.json"

# GNU sed reads BSD's `sed -i ''` as an empty filename and fails; it must run clean on both.
assert_eq "" "$(bash forge-vault/scripts/vault-bootstrap.sh "$PROJ" "$VAULT" 2>&1 >/dev/null)" "bootstrap writes no stderr"

P="$VAULT/Projects/acme"
for d in Prompts Thinking Sessions; do
  assert_eq "1" "$([ -d "$P/$d" ] && echo 1 || echo 0)" "creates $d/"
done
assert_eq "1" "$([ -f "$P/acme.md" ] && echo 1 || echo 0)" "creates the MOC note"
assert_eq "1" "$([ -L "$P/repo-brain" ] && echo 1 || echo 0)" "repo-brain is a symlink"
assert_eq "$PROJ/brain" "$(readlink "$P/repo-brain")" "repo-brain points at brain/"
assert_eq "$PROJ/docs" "$(readlink "$P/repo-docs")" "repo-docs points at docs/"
assert_eq "0" "$([ -L "$P/repo" ] && echo 1 || echo 0)" "never symlinks the repo root"
assert_eq "$P" "$(jq -r '.vault' "$PROJ/.forge/local.json")" "writes the vault path to local.json"

# The MOC must be substituted, not left as a template
assert_contains "$(cat "$P/acme.md")" "acme" "MOC names the project"
assert_eq "0" "$(grep -c '{{' "$P/acme.md" || true)" "no unsubstituted placeholders in the MOC"
assert_eq "0" "$(find "$P" -name '*.bak' | wc -l | tr -d ' ')" "in-place edits leave no backup files"

# Idempotent
bash forge-vault/scripts/vault-bootstrap.sh "$PROJ" "$VAULT" >/dev/null
assert_eq "1" "$([ -L "$P/repo-brain" ] && echo 1 || echo 0)" "second run leaves symlinks intact"
assert_eq "1" "$(find "$P" -maxdepth 1 -name 'repo-brain*' | wc -l | tr -d ' ')" "second run does not nest or duplicate the symlink"

# A second run must not clobber a MOC the user has edited
printf '\nMy own note.\n' >> "$P/acme.md"
bash forge-vault/scripts/vault-bootstrap.sh "$PROJ" "$VAULT" >/dev/null
assert_contains "$(cat "$P/acme.md")" "My own note." "an edited MOC is never overwritten"

# Refuses a non-forge project
assert_eq "1" "$(bash forge-vault/scripts/vault-bootstrap.sh /nonexistent "$VAULT" >/dev/null 2>&1; echo $?)" "refuses a directory that is not a forge project"

rm -rf "$PROJ" "$VAULT"
