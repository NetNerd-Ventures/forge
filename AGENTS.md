# forge — Project Guide

The `forge` Claude Code plugin (repo `NetNerd-Ventures/forge`, moved from `andybass/forge` on 2026-10-18; marketplace `netnerd-forge`; older installs: `docs/runbooks/forge-maintenance.md` migration): scaffolds Next.js + Supabase ×2 +
Vercel + GitHub projects, installs guard-rail hooks, a stage-aware status line, and the
`brain/` knowledge layer. The optional Obsidian vault layer is a second plugin,
`forge-vault`, in the same repo and marketplace (split out in 2.0.0). This repo **develops the plugin**; it is not itself a forge
project (no `.forge/config.json`, so the plugin's hooks no-op here). `README.md` is the
user-facing reference and is accurate — read it first; this file covers working on the code.

## Context & handoff

Every tool (Claude Code, Codex, Cursor, Grok Bot, cloud agents) reads `brain/STATE.md`
first. At session end, update STATE.md (open threads, next step, branch/PR) **in the
same PR** as the work, and run the portfolio reporter if it is available locally. The
repo is canonical for engineering facts, state and ADRs. Business context lives on the
wiki page `LLM Wiki/Projects/software-development-factory.md` (Obsidian `[[Projects/software-development-factory]]`), which links here.

## Hard constraints

Standing rules for all code work (why: `LLM Wiki/Decisions/2026-10-17-ai-swe-hard-constraints.md`):

- **Forge CI** comes from `NetNerd-Ventures/forge-ci` reusable workflows pinned `@v1`
  (`forge-ci-ref: v1`), `auto-merge: false`. forge-ci is public (from 1.4.0); each consuming organization holds
  its own `FORGE_CI_APP_*` and review secrets. Wired here since the
  2026-10-18 org transfer: `.github/workflows/gates.yml` (typecheck = `make lint json`,
  unit tests = `make test` via the dev-only `package.json` shim, `has-migrations: false`)
  and `open-pr.yml` (dispatch-only, `auto-merge: false`). No cross-model-review (needs
  paid API keys).
- **Superpowers** (`obra/superpowers`) is mandatory. Unattended runs treat the written
  brief as the approved design. `finishing-a-development-branch` may only open or keep a
  draft PR, never merge, unless Andy said ship.
- **Ponytail** (`DietrichGebert/ponytail`) is mandatory in `full` mode: smallest change
  that meets the criteria, reuse before writing, no speculative abstraction.

## Required skills

Guaranteed minimum, every session:

- **Forge CI** — caller workflows from `NetNerd-Ventures/forge-ci` `@v1` (`gates.yml`, `open-pr.yml`; see Hard constraints).
- **Superpowers** — `obra/superpowers` (`using-superpowers`, TDD, verification-before-completion).
- **Ponytail** — `DietrichGebert/ponytail`, `full` mode.
- **Forge** — Andy's Claude plugin `forge@netnerd-forge` (this repo): `/catchup`, `/wrap`, `project-brain`.

No extra `.claude/skills/` in this repo. Plugin skills live under `forge/skills/`.

## Layout

| Part | Path | Purpose |
|------|------|---------|
| marketplace manifest | `.claude-plugin/marketplace.json` | Marketplace `netnerd-forge` → plugin sources `./forge` and `./forge-vault` |
| plugin manifest | `forge/.claude-plugin/plugin.json` | Name, **version** (2.1.1), author |
| commands | `forge/commands/*.md` | `/forge-init`, `/forge-adopt`, `/wrap`, `/promote`, `/catchup`, `/factory` |
| skills | `forge/skills/<name>/SKILL.md` | forge-init, forge-adopt, project-brain (+ `audit.sh`, `templates/`), wrap, promote, catchup, factory (+ `stages/*.md`, `models.json`) |
| workflows | `forge/workflows/*.js` | `factory-run.js`, invoked as `Workflow({name: "forge:factory-run", args})` by the factory skill |
| agents | `forge/agents/*.md` | spec-interviewer, supabase-guardian, deploy-verifier |
| hooks | `forge/hooks/hooks.json` → `hooks/scripts/{guard,session-start,post-edit,foundry-beat}.sh` | PreToolUse / SessionStart / PostToolUse / SubagentStop / Stop |
| shared bash | `forge/lib/*.sh` | `config` (.forge JSON accessors), `guardrules` (pure matcher), `hookenv` (sources the rest), `project` (git/fs probes), `recall` (git + `brain/Project/Session-Log.md`), `stage` (pure stage ladder) |
| forge-vault plugin | `forge-vault/` | Own `.claude-plugin/plugin.json` (1.0.0), `hooks/hooks.json` (UserPromptSubmit → `capture-prompt.sh`), `lib/{vault,secrets}.sh`, `commands/vault-wrap.md`, `skills/vault-sync/`, `agents/vault-librarian.md`, `scripts/vault-bootstrap.sh`, `templates/vault/`. Never sources anything under `forge/` |
| provisioning | `forge/scripts/*.sh` | scaffold, provision-{github,supabase,vercel,common}, adopt-audit, deploy-facts, migration-facts, promote-preflight, `linear.mjs` (Node CLI for the factory Linear provider; needs `LINEAR_API_KEY`), `foundry.mjs` (Node CLI and hook that report factory runs to Foundry; needs `FOUNDRY_REPORTING_TOKEN` and `FOUNDRY_URL`) |
| status line | `forge/statusline/` | `forge-statusline.sh` + `install.sh` (copies to `~/.claude/statusline/`) |
| templates | `forge/templates/repo/` (overlay incl. generated-project `AGENTS.md` + thin `CLAUDE.md`) | What `/forge-init` and `/forge-adopt` copy into *target* projects — not this repo's own config |
| tests | `test/run.sh`, `test/lib.sh`, `test/test_*.sh`, `test/fixtures/` | Dependency-free bash harness |
| knowledge | `brain/STATE.md`, `brain/Decisions/`, `docs/specs/`, `docs/plans/` (+ `completed/`), `docs/runbooks/forge-maintenance.md` | See below |

## Where knowledge lives

- **This file** — how the repo is wired and tested. Canonical for every tool.
- **`CLAUDE.md`** — `@AGENTS.md` pointer plus Claude-only notes. See AGENTS.md.
- **`README.md`** — user-facing behaviour; `test/test_docs.sh` asserts it documents every skill, agent, command and hook event, so **adding one means updating README in the same change**.
- **`docs/specs/2026-09-05-forge-design.md`** — the validated design (decisions table, layer map, hooks, stage ladder). Superseded by a new spec, never edited.
- **`docs/plans/`** — executable plans; finished ones are in `completed/` (phases 1–4 + statusline-ccsm-waiting). `docs/plans/README.md` indexes only phases 1–4 — update it when adding a plan. The `recall` feature (`forge/lib/recall.sh`, `/catchup`) shipped without a plan.
- **`docs/runbooks/forge-maintenance.md`** — release, install/upgrade (two-level cache), hook debugging, rollback. A human runs these.
- **`docs/runbooks/org-onboarding.md`** — onboarding another GitHub organization (fsmgmt first): its own App and org secrets, plugin access and per-machine install, per-repo `/forge-init` or `/forge-adopt`, human-only steps.
- **`docs/runbooks/factory-rollout.md`** — getting `/factory` to every forge-ci repo: plugin release, per-machine `factory-machine-setup.sh` (human-run; edits settings and the autonomy guard), per-repo checks.
- **`brain/STATE.md`** — what is open right now. Update it in the same PR as the work.
- **`brain/Decisions/`** — dated ADRs (statusline stable path, factory auto-merge, factory repos open and merge PRs).
- The plugin's own opinion on knowledge structure is `forge/skills/project-brain/SKILL.md`; keep that skill under its ~200-line ceiling.

## Commands

| Task | Command |
|------|---------|
| everything (pre-commit gate) | `make verify` — shellcheck + `jq empty` on every JSON + tests |
| lint only | `make lint` |
| JSON validity only | `make json` |
| tests only | `make test` (= `bash test/run.sh`) |
| one test file | `bash -c '. test/lib.sh; . test/test_guard.sh'` from the repo root (files are sourced, not executed) |
| knowledge audit of any repo | `bash forge/skills/project-brain/audit.sh <repo>` |
| install status line locally | `bash forge/statusline/install.sh` |

Toolchain present: `/opt/homebrew/bin/shellcheck` 0.11.0, `jq`. Nothing else is needed — no
node, no bats. Done = `make verify` green with `0 failed`.

## Release / install (details in the runbook)

1. `make verify`.
2. Bump `forge/.claude-plugin/plugin.json` version (and `forge-vault/.claude-plugin/plugin.json` if `forge-vault/` changed), the matching `.claude-plugin/marketplace.json` entries, **and the version assertions in `test/test_manifests.sh`, `test/test_docs.sh` and `test/test_skills.sh` (two)** (the runbook names only the first). Do not bump the version as a side effect of a docs/config PR.
3. Commit, push, tag `vX.Y.Z`.
4. `/plugin marketplace update netnerd-forge` **then** `/plugin update forge`, then restart Claude Code. Verify with `jq -r .version ~/.claude/plugins/cache/netnerd-forge/forge/<ver>/.claude-plugin/plugin.json`.
5. If `forge/statusline/` or `forge/lib/` changed: re-run `bash forge/statusline/install.sh` (the status line is a copy, not a reference).

## Git

Remote `NetNerd-Ventures/forge` (old `andybass/forge` URLs redirect); integration branch `main` (tracks `origin/main`). Conventional commits
(`feat:`, `fix:`, `docs:`, `chore:`, `test:`). Work on short-lived `feat/*` branches, merge to
`main`, delete after merge (`feat/recall`, `feat/statusline-ccsm-waiting` are merged leftovers).
Keep PRs draft until Andy says ship; never merge from the agent.

## Env (names only)

- Test/dev knobs: `FORGE_DRY_RUN`, `FORGE_ASSUME_YES`, `FORGE_FAKE_CLI`, `FORGE_SKIP_CLI`,
  `FORGE_SKIP_CI`, `FORGE_NO_TTY`, `FORGE_ROOT`, `FORGE_HOOKENV_DIR`, `FORGE_HOOK_JSON`,
  `FORGE_RECALL_DIR`, `CCSM_SUMMARY_FILE`, `FORGE_FACTORY_RUNS_DIR` (where `foundry.mjs` keeps run
  state), `FORGE_FOUNDRY_RETRY_MS` (replaces its retry delays).
- Factory: `LINEAR_API_KEY`, `FOUNDRY_REPORTING_TOKEN` (never printed, stored or committed),
  `FOUNDRY_URL` (the only address that token is sent to; set by the developer, never by a repo).
- Provisioning inputs: `FORGE_SUPABASE_ORG`, `FORGE_SUPABASE_REGION`, `SUPABASE_STAGING_REF`,
  `SUPABASE_PROD_REF`. Hooks resolve their scripts via `${CLAUDE_PLUGIN_ROOT}`.

## Standing rules

- **Scripts target bash 3.2** (macOS `/bin/bash`): no associative arrays, no `${var,,}`, no `mapfile`. A bashism that passes on Homebrew bash breaks every hook on a stock Mac.
- **Every `test/test_*.sh` opens with `# shellcheck shell=bash`** — files are sourced by `run.sh`, so shellcheck cannot infer the shell and `make lint` fails otherwise.
- **`forge/lib/guardrules.sh` and `forge/lib/stage.sh` stay pure** (no I/O, git or filesystem) so every rule and near-miss is unit-testable in milliseconds. Put probes in `project.sh`, not there.
- **A guard rail that blocks legitimate work is an urgent bug**, not a nuisance: a guard that fires on ordinary work gets switched off and then protects nothing. Fix via a failing assertion in `test/test_guard.sh` → fix `guardrules.sh` → `make verify` → release. Never by disabling the hook.
- **Every hook write path exits 0 without `.forge/config.json`**; only `SessionStart` degrades instead of refusing. Keep that gate — plugin hooks fire in every repo on the machine. `foundry-beat.sh` is gated on a live reported `/factory` run instead (it writes only run state, never the repo).
- **Never point `settings.json` into `~/.claude/plugins/cache/`** — paths are version-stamped and break on upgrade (`brain/Decisions/2026-09-05-statusline-installed-to-stable-path.md`).
- **`/plugin update forge` installs from the marketplace clone, not GitHub.** On 2026-09-05 three pushed phases were "installed" with no `hooks/` directory at all. Always `marketplace update` first.
- Anything forge-vault writes to the Obsidian vault goes through `forge-vault/lib/secrets.sh` redaction — the vault syncs off-machine.
- **forge never reads or writes a vault**; `test/test_docs.sh` fails if vault references reappear under `forge/` beyond the forge-vault pointer lines in forge-init and forge-adopt.

## Conventions

- `forge/templates/repo/AGENTS.md`, `forge/templates/repo/CLAUDE.md` and `forge/skills/project-brain/templates/{AGENTS,CLAUDE}.md` are templates shipped to other projects; `{{PROJECT}}` / `<placeholder>` markers are intentional.
- Plan files use `### Task N`, `- [ ]` checkboxes and a literal **Gate** line. `test/test_docs.sh` and `test/test_templates.sh` assert facts about README and the templates, so treat docs as code.
- Status line reads `~/.claude/ccsm/summary.json` (CCSM dashboard) if present; override with `CCSM_SUMMARY_FILE` in tests (`test/fixtures/ccsm-summary-waiting.json`).
- The plugin generates projects on `pnpm`, Next.js App Router, two Supabase projects (`<name>-staging`, `<name>-prod`), branches `staging`→`main`. Those are *target*-project facts — don't apply them to this repo.
