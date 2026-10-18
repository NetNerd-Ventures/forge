# shellcheck shell=bash
FAKE="$(mktemp -d)"
mkdir -p "$FAKE/.claude"
echo '{"model":"opus[1m]","permissions":{"allow":[]}}' > "$FAKE/.claude/settings.json"

HOME="$FAKE" bash forge/statusline/install.sh >/dev/null

assert_eq "1" "$([ -x "$FAKE/.claude/statusline/forge.sh" ] && echo 1 || echo 0)" "installs an executable script"
assert_eq "1" "$([ -f "$FAKE/.claude/statusline/lib/stage.sh" ] && echo 1 || echo 0)" "installs the lib alongside it"
assert_eq "command" "$(jq -r '.statusLine.type' "$FAKE/.claude/settings.json")" "sets statusLine.type"
assert_contains "$(jq -r '.statusLine.command' "$FAKE/.claude/settings.json")" "statusline/forge.sh" "points at the stable path"
assert_eq "opus[1m]" "$(jq -r '.model' "$FAKE/.claude/settings.json")" "preserves unrelated settings keys"

# Idempotency: running twice must not change the file
BEFORE="$(cksum < "$FAKE/.claude/settings.json")"
HOME="$FAKE" bash forge/statusline/install.sh >/dev/null
assert_eq "$BEFORE" "$(cksum < "$FAKE/.claude/settings.json")" "second run is a no-op"

# A corrupt settings file must abort rather than clobber
echo 'not json' > "$FAKE/.claude/settings.json"
HOME="$FAKE" bash forge/statusline/install.sh >/dev/null 2>&1
assert_eq "not json" "$(cat "$FAKE/.claude/settings.json")" "refuses to overwrite unparseable settings"

# The installed copy must actually run and find its libs
rm -f "$FAKE/.claude/settings.json"
OUT="$(bash "$FAKE/.claude/statusline/forge.sh" < test/fixtures/statusline-input.json; echo "exit=$?")"
assert_contains "$OUT" "exit=0" "the installed copy runs from its stable path"
assert_contains "$OUT" "Opus" "the installed copy resolves its libs and renders"

rm -rf "$FAKE"
