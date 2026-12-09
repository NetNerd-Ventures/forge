# Split the Obsidian vault layer out of forge

Date: 2026-12-09. Status: approved approach (option 1), design awaiting sign-off.

## Intent

`forge` must be fully usable on a machine with no Obsidian vault. Today the vault is
woven into init, adopt, a hook, `/wrap`, `/catchup`, the status line and an agent. Move
every vault behaviour into a second plugin, `forge-vault`, that people who want the
vault install alongside `forge`.

Andy has already dropped `/wrap` from the required-skills minimum in his global
instructions (applied by hand; the agent guard refuses edits to instruction files).

## Goals

- `forge` has no code path that reads or writes a vault, asks for a vault, or mentions
  Obsidian in user-facing docs, apart from a pointer to `forge-vault`.
- `forge-vault` reproduces today's vault behaviour for forge projects: bootstrap, prompt
  archive, session notes, MOC refresh, spec-interview dialogue.
- `forge` keeps a vault-free `/wrap`: prune `brain/STATE.md`, prepend a
  `brain/Project/Session-Log.md` entry, promote real decisions to `brain/Decisions/`.
- `/catchup`, the SessionStart summary and the status line's `⏮ unwrapped` overlay keep
  working, driven by the repo instead of the vault.
- `make verify` green, `0 failed`.

## Non-goals

- No change to what the vault folder looks like or where it lives.
- No migration tool. Existing projects keep `.forge/local.json` `.vault`; they get the
  vault back by installing `forge-vault`.
- No `/catchup` vault overlay in `forge-vault` (YAGNI; add if missed).
- No separate repo, CI or release process for `forge-vault`.

## Anti-goals

- `forge` depending on `forge-vault` being installed, or vice versa breaking when
  `forge` is absent from a non-forge repo (both no-op outside forge projects).
- Two commands both named `wrap`: that makes `/wrap` ambiguous.

## Approaches

1. **Second plugin in this repo and marketplace** (chosen). `netnerd-forge` lists
   `./forge` and `./forge-vault`; one test harness, one `make verify`, one CI, released
   together.
2. Separate repo `NetNerd-Ventures/forge-vault`: full independence, but a second
   harness, gates workflow, marketplace and runbook for ~10 files. Rejected.
3. Keep it in `forge` behind a config switch: not a separate plugin. Rejected.

Andy picked 1, and the vault-free `/wrap` in `forge`.

## Design

### What moves to `forge-vault/`

| From `forge/` | To `forge-vault/` |
|---|---|
| `skills/vault-sync/` | `skills/vault-sync/` (command `/vault-wrap`) |
| `commands/wrap.md` (vault half) | `commands/vault-wrap.md` |
| `agents/vault-librarian.md` | `agents/vault-librarian.md`, trimmed to vault work: session note, MOC refresh, broken links. STATE/ADR work stays in forge `/wrap`. |
| `scripts/vault-bootstrap.sh` | `scripts/vault-bootstrap.sh` |
| `templates/vault/` | `templates/vault/` |
| `hooks/scripts/capture-prompt.sh` + `UserPromptSubmit` entry | `hooks/scripts/capture-prompt.sh`, `hooks/hooks.json` with only `UserPromptSubmit` |
| `lib/secrets.sh` | `lib/secrets.sh` (forge has no other user) |
| `forge_hook_vault` in `lib/hookenv.sh` | `fv_vault` in `forge-vault/lib/vault.sh` (see below) |
| `test/test_vault.sh`, `test/test_capture.sh` | stay in `test/`, pointed at `forge-vault/` |

Installed plugins cannot share files. `forge-vault` needs very little: the hook needs
"find the forge root from cwd, read `.vault` from local.json", and `vault-bootstrap.sh`
uses only `forge_config_get` (one `jq` call). So `forge-vault/lib/vault.sh` is a small
self-contained file (`fv_root`, `fv_vault`) and the bootstrap calls `jq` directly. No
copied forge libs, so nothing to drift. (Amended while planning; the first draft copied
six helpers and added a drift test.)

`forge-vault` gates on `.forge/config.json` exactly as today: every hook exits 0 outside
a forge project or without `.vault` in `.forge/local.json`.

`/vault-wrap` writes the vault session note and refreshes the MOC, then tells the user to
run `/wrap` for the repo side if they have not. It does not call forge's `/wrap`.

### What changes in `forge/`

- **`/wrap`** becomes its own skill `forge/skills/wrap/SKILL.md` (no agent): check there
  is something to record, prune `brain/STATE.md` (print the diff), prepend a
  Session-Log entry (date, tool, branch/PR, what changed, what's next), promote real
  decisions to `brain/Decisions/YYYY-MM-DD-slug.md`. No commit; leave changes staged at
  most. Content comes from today's `vault-librarian` STATE/ADR steps.
- **`forge-init` / `forge-adopt`**: drop the vault interview row and step 7; renumber;
  hand-off drops the vault path and adds one line: "for an Obsidian vault, install
  `forge-vault` and run its bootstrap".
- **`spec-interviewer`**: writes the dialogue to `docs/specs/YYYY-MM-DD-<topic>-dialogue.md`
  next to the spec instead of `<vault>/Thinking/`. `forge-vault` does not override this.
- **`lib/recall.sh`**: `last_session` = first `## ` heading of
  `brain/Project/Session-Log.md`; `unwrapped=yes` when the newest commit is newer than the
  newest commit that touched that file (`git log -1 --format=%ct -- <file>`). No file:
  both keys absent, as today with no vault. Status line and SessionStart are unchanged
  consumers.
- **`lib/hookenv.sh`**: remove `forge_hook_vault`; reword the vault comment.
- **`hooks/hooks.json`**: remove `UserPromptSubmit`.
- **`project-brain` skill and templates**: "vault" wording that means the repo brain
  becomes "brain"; `templates/repo/AGENTS.md` notes line no longer names a vault folder.
- **`adopt-audit.sh`**: keep the `.forge/local.json` check (local.json may hold other
  keys); nothing vault-specific there.
- **Manifests**: `forge/.claude-plugin/plugin.json` description drops "Obsidian
  knowledge layer"; version **2.0.0** (behaviour removed). Marketplace lists both;
  `forge-vault` starts at **1.0.0**. Version assertions in `test_manifests.sh`,
  `test_docs.sh`, `test_skills.sh` updated.
- **Docs**: README splits into forge and a short `forge-vault` section (`test_docs.sh`
  must cover both plugins' skills, agents, commands, hook events). AGENTS.md layout table
  gains a `forge-vault/` row. Runbook `forge-maintenance.md`: install `forge-vault`, and
  the upgrade note that 2.0.0 stops prompt capture until it is installed.
  `brain/STATE.md` and Session-Log updated in the same PR.

### Tests (TDD, red first)

- `test_hooks_json.sh`: forge has no `UserPromptSubmit`; forge-vault has only that.
- `test_recall.sh`: Session-Log-driven `last_session` / `unwrapped`, including the
  same-day case the old comment calls out, and no Session-Log → keys absent.
- `test_vault.sh`, `test_capture.sh`: run against `forge-vault/`.
- `forge-vault` scripts never source anything outside `forge-vault/`.
- New: `grep -ri 'vault\|obsidian' forge/` hits only the pointer lines (allow-list).
- `test_skills.sh` / `test_docs.sh`: both plugins' manifests and docs.

## Left to the builder

- Exact Session-Log heading format parsed by recall: read the existing file and match it.
- Allow-list wording for the forge pointer lines.
- Whether `vault-librarian` keeps its broken-link report (keep unless it needs repo state).

## Builder-check notes (self-review; the Agent tool is not authorised for this step)

- Release: two plugins, one tag `vX.Y.Z` for forge; forge-vault version lives in its own
  manifest and marketplace entry. Runbook says `/plugin install forge-vault@netnerd-forge`.
- Upgrade order risk: a project upgraded to forge 2.0.0 without forge-vault silently stops
  archiving prompts. Mitigation: release note and runbook line; SessionStart does not nag
  (forge must not know about the vault).
