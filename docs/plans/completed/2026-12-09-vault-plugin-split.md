# Split the vault layer into `forge-vault` — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** `forge` works with no Obsidian vault; every vault behaviour lives in a second plugin `forge-vault` in the same repo and marketplace.

**Architecture:** `git mv` the vault files into `forge-vault/` (own manifest, own `hooks.json` with only `UserPromptSubmit`, own tiny `lib/vault.sh`). `forge` keeps a vault-free `/wrap` skill, and `/catchup`, SessionStart and the status line read `brain/Project/Session-Log.md` plus git instead of the vault.

**Tech Stack:** bash 3.2, jq, the dependency-free harness (`make verify`).

**Spec:** `docs/specs/2026-12-09-vault-plugin-split-design.md`

## Global Constraints

- Scripts target bash 3.2: no associative arrays, no `${var,,}`, no `mapfile`.
- Every `test/test_*.sh` opens with `# shellcheck shell=bash`; test files are sourced by `test/run.sh`.
- Every hook exits 0 outside a forge project (no `.forge/config.json`) and without `.vault` in `.forge/local.json`.
- `forge-vault` files never source anything outside `forge-vault/`.
- Versions: `forge` **2.0.0**, `forge-vault` **1.0.0**.
- Command names: forge keeps `/wrap`; forge-vault's is `/vault-wrap`. No second `wrap`.
- Anything written to the vault still goes through `secrets.sh` redaction.
- Baseline before Task 1: `make verify` → `1096 assertions, 0 failed`.

## Review Focus

- No `brain/Project/Session-Log.md` → recall emits neither `last_session` nor `unwrapped`; SessionStart and the status line print nothing about sessions. (Task 1 test.)
- Session-Log modified but not yet committed (a `/wrap` just ran) → `unwrapped=no`. (Task 1 test.)
- Repo with no commits → no `unwrapped` key, no stderr. (Task 1 test.)
- An existing project with `.vault` in local.json on forge 2.0.0 without forge-vault → no file written anywhere, hooks exit 0. (Task 2 test: forge has no `UserPromptSubmit` hook and no script references `.vault`.)
- Both plugins installed → exactly one prompt line per prompt. (Task 2 test: only forge-vault declares `UserPromptSubmit`.)

---

### Task 1: Recall reads the Session-Log, not the vault

**Files:** Modify `forge/lib/recall.sh:106-130`, `forge/hooks/scripts/session-start.sh:88-92`; test `test/test_recall.sh` (sections 5, 8, 9 rewritten), `test/test_session_hooks.sh`

**Interfaces:** Produces unchanged keys `last_session=<text>` and `unwrapped=yes|no` from `forge_recall <root>`; consumers `session-start.sh` and `forge/statusline/forge-statusline.sh:111` stay as they are.

- [x] **Step 1: Failing tests.** Replace the vault fixtures in `test_recall.sh` with a git repo holding `brain/Project/Session-Log.md` (`# Session Log`, then `## 2026-12-08 — Claude Code — \`feat/x\``):
  - `last_session` = `2026-12-08 — Claude Code — \`feat/x\`` (first `## ` heading, prefix stripped).
  - Commit Session-Log, then a later commit touching another file → `unwrapped=yes`.
  - Session-Log is in the newest commit → `unwrapped=no`.
  - Same-day: both commits today, the code commit last → `yes` (keeps section 8's point).
  - Session-Log edited, uncommitted → `unwrapped=no`.
  - No Session-Log → `grep -c '^last_session=\|^unwrapped='` is `0`.
  - Repo with no commits → no `unwrapped` line, empty stderr.
  - Section 9 (zsh/isolated load) asserts the heading still loads without sibling libs.
  - `test_session_hooks.sh`: fixture Session-Log heading `## 2026-01-02 — wired up auth`; context contains `wired up auth`; drop the vault fixture.
- [x] **Step 2:** `bash -c '. test/lib.sh; . test/test_recall.sh'` → new assertions fail.
- [x] **Step 3:** In `recall.sh`, replace the vault block: `log="$root/brain/Project/Session-Log.md"`; heading via `grep -m1 '^## ' | sed 's/^## //'`; `unwrapped` = `no` if `git -C "$root" status --porcelain -- "$log"` is non-empty, else compare `git log -1 --format=%ct` with `git log -1 --format=%ct -- brain/Project/Session-Log.md` (strictly greater → `yes`); omit the key when either is empty. Remove the `local.json` read. In `session-start.sh` change the label to `Last session:` and keep the `/wrap` hint.
- [x] **Step 4: Gate:** `make verify` → `0 failed`. Commit `feat: recall reads the Session-Log instead of the vault`.

### Task 2: `forge-vault` plugin with the prompt-archive hook

**Files:**
- Create `forge-vault/.claude-plugin/plugin.json` (`name: forge-vault`, `version: 1.0.0`, `license: MIT`, author as forge's, description "Obsidian vault layer for forge projects: prompt archive, session notes, project MOC."), `forge-vault/hooks/hooks.json` (only `UserPromptSubmit` → `${CLAUDE_PLUGIN_ROOT}/hooks/scripts/capture-prompt.sh`, timeout 10), `forge-vault/lib/vault.sh`.
- Move (`git mv`) `forge/hooks/scripts/capture-prompt.sh` → `forge-vault/hooks/scripts/`, `forge/lib/secrets.sh` → `forge-vault/lib/`.
- Modify `forge/hooks/hooks.json` (drop `UserPromptSubmit`), `forge/lib/hookenv.sh:51-66` (drop `forge_hook_vault`, reword the vault comment), `.claude-plugin/marketplace.json` (second entry `{name: forge-vault, source: ./forge-vault, version: 1.0.0, description}`).
- Tests: `test/test_hooks_json.sh`, `test/test_capture.sh`, `test/test_hookenv.sh:33-46`, `test/test_manifests.sh`.

**Interfaces:** `forge-vault/lib/vault.sh` defines `fv_root [dir]` (walk up to the dir holding `.forge/config.json`, same as `forge_root`) and `fv_vault <root>` (prints `.vault` from `<root>/.forge/local.json`, returns 1 if absent/empty). `capture-prompt.sh` reads stdin JSON with `jq` directly (`.cwd`, `.prompt`) and sources only `../../lib/vault.sh` and `../../lib/secrets.sh`.

- [x] **Step 1: Failing tests.**
  - `test_hooks_json.sh`: loop over `forge/hooks/hooks.json` (events `PreToolUse PostToolUse SessionStart Stop`, asserts `has("UserPromptSubmit")` is false) and `forge-vault/hooks/hooks.json` (keys exactly `["UserPromptSubmit"]`); the executable-script check maps `${CLAUDE_PLUGIN_ROOT}` to the owning plugin dir; timeout check for both; neither `plugin.json` declares `hooks`.
  - `test_capture.sh`: paths → `forge-vault/…`; existing cases unchanged (writes `Prompts/YYYY-MM.md`, redacts secrets, no-op outside a forge project, no-op without local.json, malformed input exits 0).
  - New in `test_capture.sh`: `grep -rhoE '\.\./[^"]+' forge-vault/hooks forge-vault/scripts` never resolves outside `forge-vault/` (assert every sourced path exists under `forge-vault/`).
  - `test_hookenv.sh`: remove the vault-resolution cases; assert `type -t forge_hook_vault` is empty after sourcing hookenv.
  - `test_manifests.sh`: marketplace `.plugins | map(.name)` = `["forge","forge-vault"]`; forge-vault manifest version `1.0.0`; each `source` dir has a `.claude-plugin/plugin.json` whose `name` matches.
- [x] **Step 2:** `make test` → the new assertions fail.
- [x] **Step 3:** Create the manifest, hooks.json and `vault.sh`; `git mv` the two files; adjust `capture-prompt.sh` to `vault.sh`; edit forge's hooks.json, hookenv.sh and the marketplace.
- [x] **Step 4: Gate:** `make verify` → `0 failed`. Commit `feat: forge-vault plugin owns the prompt archive`.

### Task 3: Move the vault skill, agent, bootstrap and templates

**Files:** `git mv` `forge/skills/vault-sync/` → `forge-vault/skills/vault-sync/`, `forge/agents/vault-librarian.md` → `forge-vault/agents/`, `forge/scripts/vault-bootstrap.sh` → `forge-vault/scripts/`, `forge/templates/vault/` → `forge-vault/templates/vault/`. Create `forge-vault/commands/vault-wrap.md`. Tests `test/test_vault.sh`, `test/test_skills.sh:2-35,94-95`.

**Interfaces:** `bash forge-vault/scripts/vault-bootstrap.sh <project-root> <vault-root>` (same contract as today). `/vault-wrap` invokes `vault-sync`.

- [x] **Step 1: Failing tests.**
  - `test_vault.sh`: paths → `forge-vault/scripts/vault-bootstrap.sh`; all existing assertions kept.
  - `test_skills.sh`: `vault-sync` checked under `forge-vault/skills/`; `vault-librarian` under `forge-vault/agents/`; session-note template under `forge-vault/templates/vault/`; `forge-vault/commands/vault-wrap.md` exists and contains `vault-sync`; `forge/commands/` has no file mentioning `vault-sync`.
  - Librarian scope: `vault-librarian.md` does not contain `Decisions/` promotion or `STATE.md` pruning steps (`assert_eq 0 "$(grep -c 'STATE.md' …)"`), and the "Right now" assertions (lines 94-95) move to Task 4's wrap skill.
- [x] **Step 2:** `make test` → fail.
- [x] **Step 3:** `git mv`; in `vault-bootstrap.sh` replace `. "$FORGE_ROOT/lib/config.sh"` and `forge_config_get` with `jq -r '.project // ""' "$PROJ/.forge/config.json"`; template path → its own `templates/vault`. `vault-sync` step 3 delegates to `vault-librarian` for the session note, MOC and broken links only, then tells the user to run `/wrap` for STATE.md and ADRs. Trim `vault-librarian.md` to those duties. Write `vault-wrap.md` (description: write the vault session note and refresh the project MOC; "Invoke the `vault-sync` skill." plus today's "record only what happened" line).
- [x] **Step 4: Gate:** `make verify` → `0 failed`. Commit `feat: vault skill, agent and bootstrap move to forge-vault`.

### Task 4: Vault-free `/wrap` in forge

**Files:** Create `forge/skills/wrap/SKILL.md`; modify `forge/commands/wrap.md`; test `test/test_skills.sh`.

**Interfaces:** `/wrap` → `wrap` skill, `disable-model-invocation: true`.

- [x] **Step 1: Failing tests** in `test_skills.sh`: `forge/skills/wrap/SKILL.md` exists with `name: wrap`; contains `brain/STATE.md`, `Session-Log.md`, `brain/Decisions/`, `Right now`, `rendered view, not a source`, `Do not commit`; contains no `vault` (case-insensitive); `forge/commands/wrap.md` contains `wrap` skill and no `vault`.
- [x] **Step 2:** `make test` → fail.
- [x] **Step 3:** Write the skill from today's `vault-sync` steps 2, 4, 5 and the librarian's STATE/ADR/"Right now" rules: check there is something to record; prune `brain/STATE.md` and print the diff; prepend a Session-Log entry `## YYYY-MM-DD — <tool> — \`<branch>\`` (what changed, what's next; heading format Task 1 parses); promote real decisions to `brain/Decisions/YYYY-MM-DD-slug.md`; never invent a decision; do not commit. Keep it under ~60 lines.
- [x] **Step 4: Gate:** `make verify` → `0 failed`. Commit `feat: vault-free /wrap in forge`.

### Task 5: Remove the vault from init, adopt, the interviewer and the brain

**Files:** `forge/skills/forge-init/SKILL.md` (interview row line 35, step 7, hand-off line 176, purpose row line 29), `forge/commands/forge-init.md`, `forge/skills/forge-adopt/SKILL.md` (step 7), `forge/agents/spec-interviewer.md` (step 3), `forge/skills/project-brain/templates/{AGENTS,STATE}.md`, `forge/templates/repo/AGENTS.md:10`, `forge/templates/repo/.worktreeinclude:7`; tests `test/test_skills.sh:18,44`, `test/test_templates.sh:28`, new assertion in `test/test_docs.sh`.

- [x] **Step 1: Failing tests.**
  - `test_skills.sh:18` → forge-init does **not** contain `vault-bootstrap.sh`; forge-init and forge-adopt each contain `forge-vault` (the pointer).
  - `test_skills.sh:44` → spec-interviewer writes `docs/specs/` and `-dialogue.md`, not `Thinking/`.
  - `test_templates.sh:28` → message reworded ("carries local.json for forge-vault in a worktree"); assertion unchanged.
  - `test_docs.sh`: `grep -rliE 'obsidian|forge-vault|vault-(bootstrap|sync|librarian)|\.vault\b|forge_hook_vault|Prompts/' forge/` returns only the allow-list `forge/skills/forge-init/SKILL.md forge/skills/forge-adopt/SKILL.md`, and each has exactly one matching line (the pointer). Plain "vault" is not matched: `project-brain/audit.sh` uses it for the repo's own `brain/` folder and stays as is.
- [x] **Step 2:** `make test` → fail; note the files the grep lists.
- [x] **Step 3:** Drop step 7 in both skills and renumber; replace with one hand-off line: "For an Obsidian vault, install `forge-vault@netnerd-forge` and run its `vault-bootstrap.sh`." Interviewer step 3 → `docs/specs/YYYY-MM-DD-<topic>-dialogue.md`. Project-brain templates: `AGENTS.md:11` and `STATE.md:9` say "notes folder" instead of "vault folder"; `audit.sh` unchanged. `forge/templates/repo/.worktreeinclude:7` comment → "points forge-vault at the project's vault" (no "Obsidian"), `.forge/local.json` line kept.
- [x] **Step 4: Gate:** `make verify` → `0 failed`. Commit `refactor: forge no longer asks for or writes a vault`.

### Task 6: Versions, docs and handoff

**Files:** `forge/.claude-plugin/plugin.json` (2.0.0, description without "Obsidian knowledge layer"), `.claude-plugin/marketplace.json` (forge 2.0.0), `test/test_manifests.sh:3`, `test/test_docs.sh:15`, `test/test_skills.sh:97-98`, `README.md`, `AGENTS.md` (layout row, version, `vault-sync`/`vault-librarian` moved, Hard constraints mention), `CLAUDE.md` if it names vault behaviour, `docs/runbooks/forge-maintenance.md`, `docs/plans/README.md`, `brain/STATE.md`, `brain/Project/Session-Log.md`.

- [x] **Step 1: Failing tests.**
  - Version assertions → `2.0.0`; marketplace entry for forge → `2.0.0`, forge-vault → `1.0.0`.
  - `test_docs.sh`: the skill and agent loops also cover `forge-vault/skills/*/SKILL.md` and `forge-vault/agents/*.md`; README documents `/vault-wrap`, `forge-vault`; runbook contains `forge-vault@netnerd-forge` and `stops archiving prompts`.
- [x] **Step 2:** `make test` → fail.
- [x] **Step 3:** Bump; README gets a `## forge-vault` section (install line, `/vault-wrap`, `vault-sync`, `vault-librarian`, `UserPromptSubmit` prompt archive) and forge's hook table loses `UserPromptSubmit`; runbook: install command and the 2.0.0 upgrade note; AGENTS.md layout row `forge-vault/`; plans index row; STATE.md entry for this branch; Session-Log entry.
- [x] **Step 4: Gate:** `make verify` → `0 failed`. Commit `chore: forge 2.0.0 and forge-vault 1.0.0`.
- [x] **Step 5:** `ponytail-review` and `superpowers:requesting-code-review` on the branch diff; fix findings; re-run `make verify`.

## Post-merge verification (Andy)

- Release: tag, `/plugin marketplace update netnerd-forge`, `/plugin update forge`, `/plugin install forge-vault@netnerd-forge`, restart.
- `bash forge/statusline/install.sh` (recall.sh changed; the status line is a copy).
- In one forge project with a vault: a prompt lands once in `Prompts/YYYY-MM.md`; `/wrap` updates STATE.md and Session-Log; `/vault-wrap` writes the session note.
- In one project without forge-vault: no vault writes, SessionStart shows the Session-Log heading.
