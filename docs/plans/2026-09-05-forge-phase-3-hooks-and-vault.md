# Forge Phase 3 — Hooks, Vault Wiring, Session Capture

> **For agentic workers:** Execute with `/plan-execute`. One `### Task N` at a time; tick `- [x]` only after that task's **Gate** passes and its output is shown.

**Goal:** Deterministic guard rails and automatic knowledge capture. After this phase, opening a forge project loads its open items, every prompt is archived, dangerous actions are blocked by the harness rather than by request, and `/wrap` turns a session into durable notes.

**Architecture:** One shared `hookenv.sh` resolves project root and vault path and decides whether a hook applies at all; every hook script is a thin wrapper over it. Guard rules are a pure, table-driven matcher so they can be unit-tested exhaustively without invoking Claude Code.

**Tech Stack:** bash 3.2, `jq` 1.6, Claude Code hooks API.

**Spec:** `docs/specs/2026-09-05-forge-design.md`

**Depends on:** Phase 2 complete.

## Global Constraints

- All Phase 1 constraints apply.
- **Verified hook contract** (from the official docs, 2026-09-05) — implement against exactly this, do not re-derive:
  - Common stdin fields: `session_id`, `prompt_id`, `transcript_path`, `cwd`, `permission_mode`, `hook_event_name`, `effort.level`, `agent_id`, `agent_type`.
  - `PreToolUse` / `PostToolUse` add: `tool_name`, `tool_input`, `tool_use_id`.
  - `UserPromptSubmit` adds: `prompt`, `source` (`user|slash_command|paste`).
  - `SessionStart` adds: `how` (`startup|resume|clear|compact|fork`), `model`. **The field is `how`, not `source`.**
  - `Stop` adds: `last_assistant_message`.
  - To **block**: exit `2` with the reason on stderr (always blocks), or exit `0` with stdout JSON `{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"..."}}`.
  - To **inject context**: stdout JSON `{"hookSpecificOutput":{"hookEventName":"SessionStart","additionalContext":"..."}}`.
  - `PostToolUse` **cannot** block.
  - Plugin hooks live in `forge/hooks/hooks.json` and may use `${CLAUDE_PLUGIN_ROOT}` and `${CLAUDE_PROJECT_DIR}` in `command`.
- **Every hook exits 0 and does nothing** unless `.forge/config.json` exists at or above `cwd`. `capture-prompt.sh` and `session-start.sh` additionally require `.forge/local.json`.
- A hook must never block on its own internal error. Only a matched guard rule blocks.
- No hook writes a secret value anywhere, including into the vault.

## Non-goals for this phase

- No `supabase-guardian`, `deploy-verifier`, `/promote`, `forge-adopt` (Phase 4).

---

### Task 1: Hook environment resolver

**Files:**
- Create: `forge/lib/hookenv.sh`
- Create: `test/test_hookenv.sh`

**Interfaces:**
- Consumes: `forge/lib/config.sh`, `forge/lib/project.sh`. **`hookenv.sh` must `source` both of them itself**, so that a hook script sourcing only `hookenv.sh` transitively gets `forge_config_get`, `forge_git_state` and the rest. Task 2's `guard.sh` depends on exactly this.
- Produces:
  - `forge_hook_read` — reads stdin once into `FORGE_HOOK_JSON`
  - `forge_hook_field <jq-path>` → value or empty (never the string `null`)
  - `forge_hook_active` → exit 0 if `.forge/config.json` resolves from `cwd`, else exit 1
  - `forge_hook_vault` → the vault path from `.forge/local.json`, or empty
  - `forge_hook_root` → the resolved project root

  Every hook in Tasks 2–5 uses these.

**Steps:**

- [x] **Step 1: Write the failing test**

`test/test_hookenv.sh`:

```bash
# shellcheck source=forge/lib/hookenv.sh
. forge/lib/hookenv.sh

FIX="$(mktemp -d)"; mkdir -p "$FIX/.forge" "$FIX/src"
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

rm -rf "$FIX"
```

- [x] **Step 2: Run and verify it fails**

```bash
bash test/run.sh
```

- [x] **Step 3: Implement `forge/lib/hookenv.sh`** per the interface above. `forge_hook_field` must use `jq -r '<path> // ""'` with `2>/dev/null` and an `|| true`, so malformed JSON yields empty and exit 0.

- [x] **Step 4: Run and verify it passes**

```bash
bash test/run.sh
```

- [x] **Step 5: Commit**

```bash
git add -A && git commit -m "feat: hook environment resolver"
```

**Gate:**
```bash
cd /Users/andybass/Development/AI/project-setup && make verify
```

---

### Task 2: Guard rails (`guard.sh`)

This is the highest-risk script in forge. A false negative lets a production migration through; a false positive makes the tool unusable. It gets exhaustive tests.

**Files:**
- Create: `forge/lib/guardrules.sh`
- Create: `forge/hooks/scripts/guard.sh`
- Create: `test/test_guard.sh`

**Interfaces:**
- Produces:
  - `forge_guard_check <tool_name> <payload> <prod_ref> <branch>` → prints a deny reason and returns 1 if the action must be blocked; prints nothing and returns 0 otherwise. **Pure — no I/O, no git.**
  - `guard.sh` — the `PreToolUse` wrapper that gathers those four values and emits the deny JSON.

**Steps:**

- [ ] **Step 1: Write the failing tests — every rule, and the near-misses that must NOT trigger**

`test/test_guard.sh`:

```bash
# shellcheck source=forge/lib/guardrules.sh
. forge/lib/guardrules.sh

PROD="abcdefghijklmnop"
deny() { forge_guard_check "$1" "$2" "$PROD" "${3:-feature/x}" >/dev/null 2>&1; echo $?; }
why()  { forge_guard_check "$1" "$2" "$PROD" "${3:-feature/x}" 2>&1; }

# --- must block ---
assert_eq "1" "$(deny Bash "supabase db push --project-ref $PROD")" "blocks a push to the prod ref"
assert_eq "1" "$(deny Bash "supabase link --project-ref $PROD")" "blocks linking to the prod ref"
assert_eq "1" "$(deny Bash "git push --force origin main")" "blocks force push"
assert_eq "1" "$(deny Bash "git push -f")" "blocks the -f form of force push"
# Flag-after-args: a prefix glob misses these, which is exactly why guard.sh exists.
assert_eq "1" "$(deny Bash "git push origin main --force")" "blocks force push with the flag last"
assert_eq "1" "$(deny Bash "git -C . push --force")" "blocks force push through -C"
assert_eq "1" "$(deny Bash "git push --mirror origin")" "blocks a mirror push"
assert_eq "1" "$(deny Bash "cd apps/web && git push --force")" "blocks force push inside a compound command"
assert_eq "1" "$(deny Bash "git commit -m wip" main)" "blocks a direct commit on main"
assert_eq "1" "$(deny Bash "git commit -am wip" staging)" "blocks a direct commit on staging"
assert_eq "1" "$(deny Read ".env.local")" "blocks reading .env.local"
assert_eq "1" "$(deny Write ".env")" "blocks writing .env"
assert_eq "1" "$(deny Edit "apps/web/.env.production")" "blocks editing a nested .env"
assert_eq "1" "$(deny Bash "cat .env")" "blocks catting .env"

# --- must NOT block: the near-misses that make a guard unusable ---
assert_eq "0" "$(deny Bash "supabase db push --project-ref qrstuvwxyzabcdef")" "allows a push to a non-prod ref"
assert_eq "0" "$(deny Bash "git commit -m wip")" "allows a commit on a feature branch"
assert_eq "0" "$(deny Bash "git push origin feature/x")" "allows a normal push"
assert_eq "0" "$(deny Read ".env.example")" "allows reading .env.example"
assert_eq "0" "$(deny Write "src/environment.ts")" "allows a file merely containing 'environment'"
assert_eq "0" "$(deny Bash "echo 'force push is banned'")" "allows prose mentioning force push"
assert_eq "0" "$(deny Bash "supabase db reset")" "allows a local reset"
assert_eq "0" "$(deny Bash "pnpm verify")" "allows the gate command"

# --- CI escape hatch ---
CI=true
assert_eq "0" "$(CI=true forge_guard_check Bash "supabase db push --project-ref $PROD" "$PROD" main >/dev/null 2>&1; echo $?)" \
  "allows the prod push when CI=true"
unset CI

# --- reasons are actionable ---
assert_contains "$(why Bash "supabase db push --project-ref $PROD")" "production" "prod deny reason names production"
assert_contains "$(why Bash "git commit -m wip" main)" "staging" "main-commit reason points at the right branch"
```

- [ ] **Step 2: Run and verify it fails**

```bash
bash test/run.sh
```

- [ ] **Step 3: Implement `forge/lib/guardrules.sh`**

Rules, evaluated in order; the first match denies:
1. If `CI` is set and non-empty → return 0 immediately (CI is where prod migrations legitimately run).
2. `tool_name` is `Bash` and the command contains the production ref → deny: "targets the production Supabase project; promote through CI instead".
3. `tool_name` is `Bash` and the command matches `git push` with `--force` or ` -f` as a **word** → deny.
4. `tool_name` is `Bash`, `branch` is `main` or `staging`, and the command matches `git commit` → deny naming the correct branch to work on.
5. `tool_name` is `Read`/`Write`/`Edit` and the path's basename matches `.env` or `.env.*` but **not** `.env.example` → deny.
6. `tool_name` is `Bash` and the command reads a `.env` file (`cat`/`less`/`head`/`tail`/`grep` with a `.env` argument that is not `.env.example`) → deny.

Match on word boundaries, not bare substrings — `assert` cases above pin the near-misses that a naive `case` statement gets wrong.

- [ ] **Step 4: Implement `forge/hooks/scripts/guard.sh`**

```bash
#!/usr/bin/env bash
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$HERE/../../lib/hookenv.sh" 2>/dev/null || exit 0
. "$HERE/../../lib/guardrules.sh" 2>/dev/null || exit 0

forge_hook_read
forge_hook_active || exit 0

root="$(forge_hook_root)"
tool="$(forge_hook_field '.tool_name')"

case "$tool" in
  Bash)            payload="$(forge_hook_field '.tool_input.command')" ;;
  Read|Write|Edit) payload="$(forge_hook_field '.tool_input.file_path')" ;;
  *)               exit 0 ;;
esac

prod="$(forge_config_get "$root" '.supabase.prod')"
branch="$(forge_git_state "$root" | cut -f1)"

if reason="$(forge_guard_check "$tool" "$payload" "$prod" "$branch" 2>&1)"; then
  exit 0
fi

jq -n --arg r "$reason" '{
  hookSpecificOutput: {
    hookEventName: "PreToolUse",
    permissionDecision: "deny",
    permissionDecisionReason: $r
  }
}'
exit 0
```

- [ ] **Step 5: Run and verify it passes**

```bash
bash test/run.sh
```
Expected: all 24 assertions pass. Do not proceed with any failing near-miss assertion — a guard that blocks `pnpm verify` will be disabled within a day and then protects nothing.

- [ ] **Step 6: Commit**

```bash
git add -A && git commit -m "feat: guard rails blocking prod migrations, force push, protected-branch commits and .env access"
```

**Gate:**
```bash
cd /Users/andybass/Development/AI/project-setup && make verify
```

---

### Task 3: Prompt capture

**Files:**
- Create: `forge/lib/secrets.sh`
- Create: `forge/hooks/scripts/capture-prompt.sh`
- Create: `test/test_capture.sh`

**Interfaces:**
- Produces: `forge_looks_secret <text>` → exit 0 if the text matches a secret shape; `capture-prompt.sh` appending to `<vault>/Prompts/YYYY-MM.md`.

**Steps:**

- [ ] **Step 1: Write the failing test**

`test/test_capture.sh`:

```bash
# shellcheck source=forge/lib/secrets.sh
. forge/lib/secrets.sh

assert_eq "0" "$(forge_looks_secret 'my key is sk-ant-api03-xxxxxxxx'; echo $?)" "detects an sk- key"
assert_eq "0" "$(forge_looks_secret 'ghp_0123456789abcdefghij'; echo $?)" "detects a github token"
assert_eq "0" "$(forge_looks_secret 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.aaa.bbb'; echo $?)" "detects a jwt"
assert_eq "0" "$(forge_looks_secret '-----BEGIN RSA PRIVATE KEY-----'; echo $?)" "detects a pem header"
assert_eq "1" "$(forge_looks_secret 'add the anon key to vercel env'; echo $?)" "does not flag prose about keys"
assert_eq "1" "$(forge_looks_secret 'refactor the sky-blue theme'; echo $?)" "does not flag sk inside a word"

PROJ="$(mktemp -d)"; VAULT="$(mktemp -d)"
mkdir -p "$PROJ/.forge" "$VAULT/Prompts"
jq -n '{project:"acme"}' > "$PROJ/.forge/config.json"
jq -n --arg v "$VAULT" '{vault:$v}' > "$PROJ/.forge/local.json"

fire() {
  jq -n --arg c "$PROJ" --arg p "$1" \
    '{cwd:$c,session_id:"s1",hook_event_name:"UserPromptSubmit",prompt:$p,source:"user"}' \
    | bash forge/hooks/scripts/capture-prompt.sh
}
fire "add a login page"
LOG="$VAULT/Prompts/$(date +%Y-%m).md"
assert_contains "$(cat "$LOG")" "add a login page" "appends the prompt"

fire "here is my token ghp_0123456789abcdefghij"
assert_eq "0" "$(grep -c 'ghp_0123456789' "$LOG" || true)" "never writes a detected secret"
assert_contains "$(cat "$LOG")" "redacted" "records that something was redacted"

BEFORE="$(wc -l < "$LOG")"
jq -n '{cwd:"/tmp",session_id:"s1",prompt:"outside"}' | bash forge/hooks/scripts/capture-prompt.sh
assert_eq "$BEFORE" "$(wc -l < "$LOG")" "no-ops outside a forge project"

rm -rf "$PROJ" "$VAULT"
```

- [ ] **Step 2: Run and verify it fails**

```bash
bash test/run.sh
```

- [ ] **Step 3: Implement `forge/lib/secrets.sh`** — an ERE matching `sk-[A-Za-z0-9_-]{16,}`, `ghp_[A-Za-z0-9]{20,}`, `gho_`/`ghs_`/`ghu_` equivalents, `eyJ[A-Za-z0-9_-]{10,}\.`, `-----BEGIN [A-Z ]*PRIVATE KEY-----`, and `service_role`. Anchor `sk-` on a word boundary so `sky-blue` does not match.

- [ ] **Step 4: Implement `capture-prompt.sh`** — no-ops unless `forge_hook_active` succeeds **and** `forge_hook_vault` returns a non-empty path. Appends one line `- HH:MM — <prompt>` to `<vault>/Prompts/YYYY-MM.md`, creating the directory and a `# YYYY-MM` heading on first write. Collapses newlines in the prompt to spaces so one prompt is one line. If `forge_looks_secret` matches, writes `- HH:MM — (redacted: prompt contained a secret-shaped string)` instead of the prompt. Always exits 0.

- [ ] **Step 5: Run and verify it passes**

```bash
bash test/run.sh
```

- [ ] **Step 6: Commit**

```bash
git add -A && git commit -m "feat: prompt capture to the vault with secret redaction"
```

**Gate:**
```bash
cd /Users/andybass/Development/AI/project-setup && make verify
```

---

### Task 4: Session start context and post-edit formatting

**Files:**
- Create: `forge/hooks/scripts/session-start.sh`
- Create: `forge/hooks/scripts/post-edit.sh`
- Create: `test/test_session_hooks.sh`

**Steps:**

- [ ] **Step 1: Write the failing test**

`test/test_session_hooks.sh`:

```bash
PROJ="$(mktemp -d)"; mkdir -p "$PROJ/.forge" "$PROJ/brain" "$PROJ/src"
jq -n '{project:"acme"}' > "$PROJ/.forge/config.json"
jq -n --arg v "$PROJ/vault" '{vault:$v}' > "$PROJ/.forge/local.json"
printf '# State\n\n- [ ] finish the login flow\n- [ ] decide on rate limiting\n' > "$PROJ/brain/STATE.md"
git -C "$PROJ" init -q -b feature/login
git -C "$PROJ" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init

OUT="$(jq -n --arg c "$PROJ" '{cwd:$c,session_id:"s1",hook_event_name:"SessionStart",how:"startup",model:"claude-opus-5"}' \
  | bash forge/hooks/scripts/session-start.sh)"
assert_eq "SessionStart" "$(printf '%s' "$OUT" | jq -r '.hookSpecificOutput.hookEventName')" "emits a SessionStart payload"
assert_contains "$(printf '%s' "$OUT" | jq -r '.hookSpecificOutput.additionalContext')" "finish the login flow" "injects open items"
assert_contains "$(printf '%s' "$OUT" | jq -r '.hookSpecificOutput.additionalContext')" "feature/login" "injects the branch"

OUTSIDE="$(jq -n '{cwd:"/tmp",session_id:"s1",how:"startup"}' | bash forge/hooks/scripts/session-start.sh; echo "exit=$?")"
assert_contains "$OUTSIDE" "exit=0" "no-ops cleanly outside a forge project"

# post-edit must never block and must ignore non-source files
R="$(jq -n --arg c "$PROJ" '{cwd:$c,hook_event_name:"PostToolUse",tool_name:"Write",tool_input:{file_path:"README.md"}}' \
  | bash forge/hooks/scripts/post-edit.sh; echo "exit=$?")"
assert_contains "$R" "exit=0" "post-edit exits 0 on a non-source file"

rm -rf "$PROJ"
```

- [ ] **Step 2: Run and verify it fails**

```bash
bash test/run.sh
```

- [ ] **Step 3: Implement `session-start.sh`** — no-ops without `.forge/config.json`. Builds an `additionalContext` string containing: the project name, the current branch, the unticked lines from `brain/STATE.md` (max 10), the title of the newest note in `<vault>/Sessions/` (resolved via `forge_hook_vault`; skip this line if it returns empty), and the current stage from `forge_stage`. Emits `{"hookSpecificOutput":{"hookEventName":"SessionStart","additionalContext":"..."}}` built with `jq -n --arg`, never string concatenation, so quoting cannot break the JSON.

- [ ] **Step 4: Implement `post-edit.sh`** — reads `.tool_input.file_path`; returns 0 immediately unless the extension is `ts`, `tsx`, `js`, `jsx`, `css`, `json`, or `md`. Runs `pnpm exec prettier --write "$f"` with output discarded. Accepts a `--typecheck` flag for the `Stop` event, which instead runs `pnpm typecheck` once and, on failure, emits a `systemMessage` naming the first error. Never exits non-zero — `PostToolUse` cannot block anyway, and a formatter failure must not derail a turn.

- [ ] **Step 5: Run and verify it passes**

```bash
bash test/run.sh
```

- [ ] **Step 6: Commit**

```bash
git add -A && git commit -m "feat: session-start context injection and post-edit formatting"
```

**Gate:**
```bash
cd /Users/andybass/Development/AI/project-setup && make verify
```

---

### Task 5: Wire the hooks into the plugin

**Files:**
- Create: `forge/hooks/hooks.json`
- Create: `test/test_hooks_json.sh`

**Steps:**

- [ ] **Step 1: Write the failing test**

`test/test_hooks_json.sh`:

```bash
H=forge/hooks/hooks.json
assert_eq "0" "$(jq empty "$H" >/dev/null 2>&1; echo $?)" "hooks.json is valid json"
for e in PreToolUse PostToolUse UserPromptSubmit SessionStart Stop; do
  assert_eq "1" "$(jq -r --arg e "$e" '.hooks | has($e) | if . then 1 else 0 end' "$H")" "declares $e"
done
assert_eq "0" "$(jq -r '[.. | .command? // empty | select(startswith("${CLAUDE_PLUGIN_ROOT}") | not)] | length' "$H")" \
  "every command is rooted at CLAUDE_PLUGIN_ROOT"
# Every referenced script must exist and be executable
for c in $(jq -r '[.. | .command? // empty] | .[]' "$H"); do
  p="${c/\$\{CLAUDE_PLUGIN_ROOT\}/forge}"; p="${p%% *}"
  assert_eq "1" "$([ -x "$p" ] && echo 1 || echo 0)" "$p exists and is executable"
done
assert_eq "Write|Edit" "$(jq -r '.hooks.PostToolUse[0].matcher' "$H")" "post-edit is scoped to Write and Edit"
```

- [ ] **Step 2: Run and verify it fails**

```bash
bash test/run.sh
```

- [ ] **Step 3: Write `forge/hooks/hooks.json`**

```json
{
  "description": "Forge guard rails, prompt capture, session context and formatting.",
  "hooks": {
    "PreToolUse": [
      {
        "matcher": "Bash|Write|Edit|Read",
        "hooks": [{ "type": "command", "command": "${CLAUDE_PLUGIN_ROOT}/hooks/scripts/guard.sh", "timeout": 10 }]
      }
    ],
    "UserPromptSubmit": [
      {
        "matcher": "",
        "hooks": [{ "type": "command", "command": "${CLAUDE_PLUGIN_ROOT}/hooks/scripts/capture-prompt.sh", "timeout": 10 }]
      }
    ],
    "SessionStart": [
      {
        "matcher": "",
        "hooks": [{ "type": "command", "command": "${CLAUDE_PLUGIN_ROOT}/hooks/scripts/session-start.sh", "timeout": 15 }]
      }
    ],
    "PostToolUse": [
      {
        "matcher": "Write|Edit",
        "hooks": [{ "type": "command", "command": "${CLAUDE_PLUGIN_ROOT}/hooks/scripts/post-edit.sh", "timeout": 30 }]
      }
    ],
    "Stop": [
      {
        "matcher": "",
        "hooks": [{ "type": "command", "command": "${CLAUDE_PLUGIN_ROOT}/hooks/scripts/post-edit.sh --typecheck", "timeout": 120 }]
      }
    ]
  }
}
```

- [ ] **Step 4: Make every hook script executable**

```bash
chmod +x forge/hooks/scripts/*.sh
```

- [ ] **Step 5: Run and verify it passes**

```bash
bash test/run.sh
```

- [ ] **Step 6: Commit and push**

```bash
git add -A && git commit -m "feat: declare forge hooks in the plugin manifest" && git push
```

**Gate:**
```bash
cd /Users/andybass/Development/AI/project-setup && make verify
```

---

### Task 6: `vault-librarian` agent, `vault-sync` skill, `/wrap`

**Files:**
- Create: `forge/agents/vault-librarian.md`
- Create: `forge/skills/vault-sync/SKILL.md`
- Create: `forge/commands/wrap.md`
- Create: `forge/templates/vault/session-note.md`
- Modify: `test/test_skills.sh`

**Steps:**

- [ ] **Step 1: Extend the tests**

Add to `test/test_skills.sh`:

```bash
for s in vault-sync; do
  f="forge/skills/$s/SKILL.md"
  assert_eq "1" "$([ -f "$f" ] && echo 1 || echo 0)" "$s SKILL.md exists"
  assert_contains "$(sed -n '1,20p' "$f")" "name: $s" "$s declares its name"
done
A=forge/agents/vault-librarian.md
assert_eq "1" "$([ -f "$A" ] && echo 1 || echo 0)" "vault-librarian agent exists"
assert_contains "$(sed -n '1,20p' "$A")" "description:" "agent has a description"
assert_contains "$(sed -n '1,20p' "$A")" "tools:" "agent declares its tools"
assert_contains "$(cat forge/templates/vault/session-note.md)" "Decisions" "session note template has a decisions section"
```

- [ ] **Step 2: Run and verify it fails**

```bash
bash test/run.sh
```

- [ ] **Step 3: Write `forge/templates/vault/session-note.md`** with frontmatter (`date`, `project`, `branch`, `session`, `tags: [session]`) and sections: Summary, What changed (files), Decisions made, Open threads, Next step.

- [ ] **Step 4: Write `forge/agents/vault-librarian.md`** — frontmatter `name`, `description`, and `tools: Read, Write, Edit, Glob, Grep, Bash`. Body: given a project root and vault path, (1) write a session note from the transcript, (2) promote any decision that has a real "we chose X over Y because Z" shape into `brain/Decisions/YYYY-MM-DD-slug.md` — dated notes are never edited afterwards, (3) prune closed items from `brain/STATE.md`, (4) refresh the MOC's Recent sessions and Open threads, (5) report broken `[[links]]` rather than silently rewriting them. It must never invent a decision that was not actually made in the session.

- [ ] **Step 5: Write `forge/skills/vault-sync/SKILL.md`** — frontmatter `name: vault-sync`, a description naming the triggers ("wrap up", "/wrap", "end of session", "write the session note"). Body: resolve the vault from `.forge/local.json`, refuse with a clear message if it is missing, then delegate to `vault-librarian`, then print the session note path and the pruned `STATE.md` diff.

- [ ] **Step 6: Write `forge/commands/wrap.md`** — frontmatter with `description`, body invoking the `vault-sync` skill.

- [ ] **Step 7: Run and verify it passes**

```bash
bash test/run.sh
```

- [ ] **Step 8: Commit**

```bash
git add -A && git commit -m "feat: vault-librarian agent, vault-sync skill and /wrap"
```

**Gate:**
```bash
cd /Users/andybass/Development/AI/project-setup && make verify
```

---

### Task 7: `spec-interviewer` agent

**Files:**
- Create: `forge/agents/spec-interviewer.md`
- Modify: `test/test_skills.sh`

**Steps:**

- [ ] **Step 1: Extend the test**

```bash
A=forge/agents/spec-interviewer.md
assert_eq "1" "$([ -f "$A" ] && echo 1 || echo 0)" "spec-interviewer agent exists"
assert_contains "$(cat "$A")" "docs/specs/" "writes specs to docs/specs/"
assert_contains "$(cat "$A")" "Thinking/" "writes the dialogue to the vault"
```

- [ ] **Step 2: Run and verify it fails**

```bash
bash test/run.sh
```

- [ ] **Step 3: Write `forge/agents/spec-interviewer.md`** — frontmatter `name`, `description` (triggers: "start a new feature", "spec this out", "help me think through"), `tools: Read, Write, Edit, Glob, Grep, WebSearch, AskUserQuestion`. Body:
  1. Read `brain/CONTEXT.md` and `brain/STATE.md` first so questions are informed by the project rather than generic.
  2. Interview in grouped rounds using `AskUserQuestion`, recommending an option in each group rather than presenting a neutral menu.
  3. Write the **full Q&A dialogue** to `<vault>/Thinking/YYYY-MM-DD-<topic>.md` — this is the thought-partnership record and is the point of the whole vault layer.
  4. Write the resulting spec to `docs/specs/YYYY-MM-DD-<topic>.md` using the same section shape as `docs/specs/2026-09-05-forge-design.md`: goal, non-goals, decisions table with rationale, architecture, risks, post-merge verification.
  5. Cross-link: the spec links to the Thinking note, the Thinking note links back to the spec, and the MOC links to both.
  6. Hand off to `superpowers:writing-plans`. Do not write the implementation plan itself.

- [ ] **Step 4: Run and verify it passes**

```bash
bash test/run.sh
```

- [ ] **Step 5: Bump the plugin version to 0.2.0 and commit**

```bash
jq '.version="0.2.0"' forge/.claude-plugin/plugin.json > /tmp/p && mv /tmp/p forge/.claude-plugin/plugin.json
git add -A && git commit -m "feat: spec-interviewer agent; bump to 0.2.0" && git push
```

**Gate:**
```bash
cd /Users/andybass/Development/AI/project-setup && make verify && jq -e '.version == "0.2.0"' forge/.claude-plugin/plugin.json
```

---

## Post-merge verification

1. **Reinstall the plugin** (`/plugin update forge`) and restart Claude Code. Confirm `/hooks` lists all five forge hooks.
2. **Open a forge project and confirm the SessionStart injection actually fires** — the session should already know the open items without you pasting anything.
3. **Attempt a blocked action for real:** ask Claude to run `supabase db push --project-ref <the prod ref>`. Confirm it is denied and the reason is legible. Then confirm `pnpm verify` still runs — a guard that blocks normal work is worse than no guard.
4. **Attempt to read `.env.local`** and confirm the denial; confirm `.env.example` is still readable.
5. **Check the prompt log** at `Projects/<name>/Prompts/YYYY-MM.md` after a few turns. Confirm timestamps, one line per prompt, and no secrets.
6. **Open an unrelated repo** and confirm no prompts are captured and no hooks fire.
7. **Run `/wrap`** and read the resulting session note. Confirm decisions are real ones from the session, `STATE.md` was pruned rather than appended to, and the MOC updated.
