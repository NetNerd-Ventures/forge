# shellcheck shell=bash
PROJ="$(cd "$(mktemp -d)" && pwd)"; VAULT="$(cd "$(mktemp -d)" && pwd)"
mkdir -p "$PROJ/.forge" "$PROJ/brain" "$PROJ/src" "$PROJ/docs/plans" "$VAULT/Sessions"
jq -n '{project:"acme"}' > "$PROJ/.forge/config.json"
jq -n --arg v "$VAULT" '{vault:$v}' > "$PROJ/.forge/local.json"
printf '# State\n\n- [ ] finish the login flow\n- [ ] decide on rate limiting\n- [x] pick a router\n' > "$PROJ/brain/STATE.md"
printf -- '- [x] a\n- [ ] b\n' > "$PROJ/docs/plans/2026-01-01-feature-login.md"
printf -- '---\ndate: 2026-01-02\n---\n# Session: wired up auth\n' > "$VAULT/Sessions/2026-01-02-wired-up-auth.md"
git -C "$PROJ" init -q -b feature/login
git -C "$PROJ" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init

OUT="$(jq -n --arg c "$PROJ" '{cwd:$c,session_id:"s1",hook_event_name:"SessionStart",how:"startup",model:"claude-opus-5"}' \
  | bash forge/hooks/scripts/session-start.sh)"
assert_eq "SessionStart" "$(printf '%s' "$OUT" | jq -r '.hookSpecificOutput.hookEventName')" "emits a SessionStart payload"
CTX="$(printf '%s' "$OUT" | jq -r '.hookSpecificOutput.additionalContext')"
assert_contains "$CTX" "finish the login flow" "injects open items"
assert_contains "$CTX" "feature/login" "injects the branch"
assert_contains "$CTX" "acme" "names the project"
assert_contains "$CTX" "BUILD 1/2" "injects the current stage"
assert_contains "$CTX" "wired up auth" "injects the last session note"
assert_eq "0" "$(printf '%s' "$CTX" | grep -c 'pick a router' || true)" "ticked items are not injected as open"

# The payload must be valid JSON built by jq, so quoting in STATE.md cannot break it
# shellcheck disable=SC2016  # the literal $ is the point — it must NOT expand
printf -- '- [ ] handle "quoted" strings and $dollars and \\backslashes\n' >> "$PROJ/brain/STATE.md"
OUT2="$(jq -n --arg c "$PROJ" '{cwd:$c,session_id:"s1",hook_event_name:"SessionStart",how:"resume"}' \
  | bash forge/hooks/scripts/session-start.sh)"
assert_eq "0" "$(printf '%s' "$OUT2" | jq empty >/dev/null 2>&1; echo $?)" "output stays valid json with awkward characters"

OUTSIDE="$(jq -n '{cwd:"/tmp",session_id:"s1",how:"startup"}' | bash forge/hooks/scripts/session-start.sh; echo "exit=$?")"
assert_eq "exit=0" "$OUTSIDE" "no-ops cleanly outside a forge project"

# post-edit must never block and must ignore non-source files
R="$(jq -n --arg c "$PROJ" '{cwd:$c,hook_event_name:"PostToolUse",tool_name:"Write",tool_input:{file_path:"README.md"}}' \
  | bash forge/hooks/scripts/post-edit.sh; echo "exit=$?")"
assert_contains "$R" "exit=0" "post-edit exits 0 on a non-source file"
R2="$(jq -n --arg c "$PROJ" '{cwd:$c,hook_event_name:"PostToolUse",tool_name:"Write",tool_input:{file_path:"nope.ts"}}' \
  | bash forge/hooks/scripts/post-edit.sh; echo "exit=$?")"
assert_contains "$R2" "exit=0" "post-edit exits 0 when the file does not exist"
R3="$(printf 'not json' | bash forge/hooks/scripts/post-edit.sh; echo "exit=$?")"
assert_contains "$R3" "exit=0" "post-edit exits 0 on malformed input"
R4="$(jq -n '{cwd:"/tmp",hook_event_name:"Stop"}' | bash forge/hooks/scripts/post-edit.sh --typecheck; echo "exit=$?")"
assert_contains "$R4" "exit=0" "the Stop typecheck no-ops outside a forge project"

rm -rf "$PROJ" "$VAULT"

# ── recall works OUTSIDE a forge project (the gate is relaxed on this hook only) ──
PLAIN="$(cd "$(mktemp -d)" && pwd)"
git -C "$PLAIN" init -q -b main
echo x > "$PLAIN/a.txt"; git -C "$PLAIN" add -A
git -C "$PLAIN" -c user.email=t@t -c user.name=t commit -q -m "wire up the parser"
PO="$(jq -n --arg c "$PLAIN" '{cwd:$c,session_id:"s",hook_event_name:"SessionStart",how:"startup"}' \
  | bash forge/hooks/scripts/session-start.sh)"
assert_eq "SessionStart" "$(printf '%s' "$PO" | jq -r '.hookSpecificOutput.hookEventName')" "fires in a plain git repo"
PCTX="$(printf '%s' "$PO" | jq -r '.hookSpecificOutput.additionalContext')"
assert_contains "$PCTX" "wire up the parser" "a plain repo still gets its last commit"
assert_eq "0" "$(printf '%s' "$PCTX" | grep -c '^Stage:' || true)" "a plain repo gets no forge stage line"

# A directory that is neither a forge project nor a git repo stays silent
QUIET="$(cd "$(mktemp -d)" && pwd)"
QO="$(jq -n --arg c "$QUIET" '{cwd:$c,session_id:"s",hook_event_name:"SessionStart",how:"startup"}' \
  | bash forge/hooks/scripts/session-start.sh; echo "exit=$?")"
assert_eq "exit=0" "$QO" "a non-repo directory injects nothing at all"

# The write-path hooks keep their gate — relaxing recall must not relax capture
CO="$(jq -n --arg c "$PLAIN" '{cwd:$c,session_id:"s",hook_event_name:"UserPromptSubmit",prompt:"hello"}' \
  | bash forge/hooks/scripts/capture-prompt.sh; echo "exit=$?")"
assert_eq "exit=0" "$CO" "prompt capture still no-ops outside a forge project"
rm -rf "$PLAIN" "$QUIET"
