# Public forge, marketplace `netnerd-forge` — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** `NetNerd-Ventures/forge` can be made public and installed by anyone as `forge@netnerd-forge`. Projects it generates carry no Andy-specific names or paths.

**Architecture:** Docs, manifests and templates only; no script logic changes. The marketplace name is the `name` in `.claude-plugin/marketplace.json`. The plugin id `forge@<marketplace>` appears in rendered project settings and docs. Existing installs and existing projects keep working only after a one-time migration, which `docs/runbooks/forge-maintenance.md` documents.

**Tech Stack:** bash 3.2 test harness (`make verify`), jq.

**Spec:** Andy, 2026-12-08: "audit it for public, and rename to netnerd-forge"; the goal is a plugin usable by people other than Andy. The audit findings are in the PR description. This supersedes the "plugin stays private" line in `docs/plans/2026-12-08-any-org-pipeline.md`.

## Global Constraints

- License: MIT, "Copyright (c) 2026 NetNerd Ventures", the same as forge-ci.
- New marketplace name: `netnerd-forge`. Plugin name stays `forge`. Repo stays `NetNerd-Ventures/forge`.
- History is not rewritten. CHANGELOG, Session-Log and completed plans keep the old name as a record.
- Files under a `.claude/settings.json` path are guard-protected. If an edit is denied, the exact change goes to Andy; never route around it.

## Review Focus

- A rendered project (`scaffold.sh` output) has no `andybass` string anywhere.
- The marketplace `source` for a fresh project points at `NetNerd-Ventures/forge`, not the redirect.
- Migration steps work for a machine that already has `andybass-forge` installed, at user scope and project scope.
- Docs that tell a user what to type (`/plugin marketplace update …`) all use the new name.

---

### Task 1: License

**Files:** Create `LICENSE`; modify `README.md` (License section), `forge/.claude-plugin/plugin.json` (`"license": "MIT"`), `test/test_docs.sh`

- [x] **Step 1: Failing test** in `test/test_docs.sh`: `LICENSE` exists and starts with `MIT License`; `jq -r .license forge/.claude-plugin/plugin.json` is `MIT`; README has a `## License` heading.
- [x] **Step 2:** `make test`: the new assertions fail.
- [x] **Step 3:** Add `LICENSE` (MIT text), the plugin.json field and the README section.
- [x] **Step 4: Gate:** `make verify` → `0 failed`. Commit `docs: MIT license`.

### Task 2: Rename the marketplace to `netnerd-forge`

**Files:** `.claude-plugin/marketplace.json`, `forge/templates/repo/.claude/settings.json` (guard-protected), `.claude/settings.json` (guard-protected, this repo's own), `forge/templates/repo/AGENTS.md:36`, `forge/skills/project-brain/templates/AGENTS.md:30`, `test/test_templates.sh:13`, `AGENTS.md`, `CLAUDE.md`, `README.md`, `docs/runbooks/forge-maintenance.md`, `docs/runbooks/org-onboarding.md`, `docs/runbooks/factory-rollout.md`, `test/test_manifests.sh`

- [x] **Step 1: Failing tests.**
  - `test/test_manifests.sh`: marketplace `name` is `netnerd-forge`.
  - `test/test_templates.sh:13`: the rendered `enabledPlugins` has `forge@netnerd-forge`. The rendered marketplace source repo is `NetNerd-Ventures/forge`. The rendered project has no `andybass` string anywhere (`grep -rI andybass "$T"` is empty).
  - `test/test_docs.sh`: no `andybass-forge` in `AGENTS.md`, `CLAUDE.md`, `README.md` or `docs/runbooks/` outside the migration section of `forge-maintenance.md`.
- [x] **Step 2:** `make test`: they fail.
- [x] **Step 3:** Rename in every file listed. In the templates, the plugin line becomes `forge@netnerd-forge` (repo `NetNerd-Ventures/forge`). Add a **Migrating from `andybass-forge`** section to `forge-maintenance.md`:
  1. Run `/plugin marketplace remove andybass-forge`, then `/plugin marketplace add NetNerd-Ventures/forge`, then `/plugin install forge@netnerd-forge`, then restart.
  2. In each existing project's `.claude/settings.json`, rename the `extraKnownMarketplaces` key to `netnerd-forge`, set its `repo` to `NetNerd-Ventures/forge`, and set `enabledPlugins` to `forge@netnerd-forge`.
  3. Find leftovers with `grep -rl andybass-forge ~/.claude/settings.json */.claude/settings.json`.
- [x] **Step 4:** If the guard denies either `.claude/settings.json` edit, record a Ruling and hand Andy the exact JSON change.
- [x] **Step 5: Gate:** `make verify` → `0 failed`. Commit `feat!: marketplace renamed to netnerd-forge`.

### Task 3: Generated projects name no one

**Files:** `forge/templates/repo/AGENTS.md`, `forge/skills/project-brain/templates/AGENTS.md`, `forge/skills/project-brain/templates/STATE.md`, `test/test_templates.sh`

- [x] **Step 1: Failing test:** a rendered project's `AGENTS.md` and `brain/STATE.md` contain none of `Andy`, `LLM Wiki`, `portfolio reporter`.
- [x] **Step 2:** `make test`: it fails.
- [x] **Step 3:** Template wording:
  - "unless Andy said ship" becomes "unless a maintainer approved the merge".
  - "unless Andy already wired it" becomes "unless a maintainer already wired it".
  - "Andy's Claude plugin" becomes "the forge Claude plugin".
  - The `LLM Wiki/...` pointers and the portfolio-reporter sentence are removed. The context paragraph keeps "the repo is canonical; link any external wiki page here".
  - The `LLM Wiki/Decisions/...` "why" link is dropped.
- [x] **Step 4: Gate:** `make verify` → `0 failed`. Commit `feat: project templates name no one`.

### Task 4: Version 1.7.0, STATE, Session-Log

- [x] Bump the version to `1.7.0` everywhere AGENTS release step 2 lists. This repo has no CHANGELOG (Ruling): the breaking change and the migration link go in the README install section, STATE, the Session-Log and the PR. Update STATE and add a Session-Log entry.
- [x] **Gate:** `make verify` → `0 failed`. Commit `chore: forge 1.7.0`.

## Post-merge (Andy only)

1. Tag `v1.7.0`.
2. Make the repo public with the wiki off: `gh repo edit NetNerd-Ventures/forge --visibility public --accept-visibility-change-consequences --enable-wiki=false`.
3. Delete the merged branches `cursor/agents-md-canonical-e90d`, `feat/parallel-work-hygiene` and `fix/guard-commit-target-branch`. Decide on #3 (`wip/gates-linux-portability`).
4. Migrate each machine, then each existing project (AIPlatform, loom, council, tedx, netnerd-revival), following the migration section.
