# shellcheck shell=bash
FIX="$(cd "$(mktemp -d)" && pwd)"; mkdir -p "$FIX/.forge"
cp forge/templates/repo/.forge/config.json "$FIX/.forge/config.json"
jq '.project="acme"' "$FIX/.forge/config.json" > "$FIX/t" && mv "$FIX/t" "$FIX/.forge/config.json"

for s in github supabase vercel; do
  S="forge/scripts/provision-$s.sh"
  assert_eq "1" "$([ -x "$S" ] && echo 1 || echo 0)" "provision-$s.sh is executable"
  assert_contains "$(cat "$S")" "provision-common.sh" "provision-$s.sh sources the shared dry-run/confirm helpers"
  OUT="$(FORGE_DRY_RUN=1 bash "$S" "$FIX" 2>&1)"
  assert_contains "$OUT" "would" "provision-$s dry run says what it would do without doing it"
  assert_eq "false" "$(jq -r ".provisioned.$s" "$FIX/.forge/config.json")" "dry run does not mark $s provisioned"
done

# Already-provisioned services are skipped
jq '.provisioned.github=true' "$FIX/.forge/config.json" > "$FIX/t" && mv "$FIX/t" "$FIX/.forge/config.json"
assert_contains "$(FORGE_DRY_RUN=1 bash forge/scripts/provision-github.sh "$FIX" 2>&1)" "already" "provisioned service is skipped"

# The Supabase script must surface the free-tier cost before anything is created
assert_contains "$(FORGE_DRY_RUN=1 bash forge/scripts/provision-supabase.sh "$FIX" 2>&1)" "free tier" "supabase provisioning warns about the free-tier project cap"

# No provisioning script may ever write a password or key into a file
for s in github supabase vercel; do
  assert_eq "0" "$(grep -cE '(PASSWORD|SECRET|KEY|TOKEN)[A-Z_]*=.*>[^&]' "forge/scripts/provision-$s.sh" || true)" \
    "provision-$s never redirects a secret into a file"
done

# Missing project root must fail loudly, not half-provision
assert_eq "1" "$(FORGE_DRY_RUN=1 bash forge/scripts/provision-github.sh /nonexistent >/dev/null 2>&1; echo $?)" \
  "provisioning refuses a directory that is not a forge project"

rm -rf "$FIX"

# The dry-run switch and the confirmation prompt live in one place, so no script
# can quietly omit them.
assert_contains "$(cat forge/scripts/provision-common.sh)" "FORGE_DRY_RUN" "the shared lib reads FORGE_DRY_RUN"
assert_contains "$(cat forge/scripts/provision-common.sh)" "/dev/tty" "confirmation reads from the terminal, not stdin"
# An unattended run must never create billable resources by default.
assert_contains "$(cat forge/scripts/provision-common.sh)" "no terminal available to confirm" "refuses to confirm without a terminal"

# An unattended run must decline CLEANLY — exit non-zero with a clear message, not
# crash on an unbound variable. It failed safe by accident before this was pinned.
FIX3="$(cd "$(mktemp -d)" && pwd)"; mkdir -p "$FIX3/.forge"
cp forge/templates/repo/.forge/config.json "$FIX3/.forge/config.json"
jq '.project="acme"' "$FIX3/.forge/config.json" > "$FIX3/t" && mv "$FIX3/t" "$FIX3/.forge/config.json"
# FORGE_NO_TTY forces the no-terminal path deterministically. setsid is not on macOS,
# and using it here made these assertions pass for the wrong reason (command not found).
UNATTENDED="$(FORGE_NO_TTY=1 bash forge/scripts/provision-github.sh "$FIX3" < /dev/null 2>&1; echo "exit=$?")"
assert_contains "$UNATTENDED" "exit=1" "an unattended real run exits 1"
assert_contains "$UNATTENDED" "nothing was created" "an unattended real run says nothing was created"
assert_eq "0" "$(printf '%s' "$UNATTENDED" | grep -c 'unbound variable' || true)" "declining does not crash on an unbound variable"
assert_eq "false" "$(jq -r '.provisioned.github' "$FIX3/.forge/config.json")" "an unattended run leaves nothing provisioned"
rm -rf "$FIX3"
