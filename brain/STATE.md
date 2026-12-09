# STATE — open threads

A living, prunable list of what is actually **open**. One line each; link to the note that
has the detail. **Delete a line when the thread closes.**

**Last updated:** 2026-12-09 by Claude Code (docs/readme-refresh)
**Last pruned:** 2026-12-08
Wiki: `LLM Wiki/Projects/software-development-factory.md` — Obsidian `[[Projects/software-development-factory]]`

## Current state

Plugin `forge` **v1.8.0** on `main` (`27f3110`, tag `v1.8.0`); public, MIT. Repo
**transferred to `NetNerd-Ventures/forge` on 2026-10-18** (Andy's decision; old
`andybass/forge` URLs redirect). Marketplace renamed to `netnerd-forge` in 1.7.0. This is the plugin
source, not a generated forge project: no `.forge/config.json`, hooks no-op. **Forge CI is
wired**: `gates.yml` + dispatch-only `open-pr.yml` calling `NetNerd-Ventures/forge-ci@v1`,
`auto-merge: false`, no cross-model-review. ADRs in `brain/Decisions/` (statusline installed
to a stable path; factory auto-merge guard exception). `AGENTS.md` is the canonical agent
context; `CLAUDE.md` is a thin `@AGENTS.md` pointer.

## Active work

- **Branch `docs/readme-refresh` (docs only, no version bump):** README install (prerequisites, status line clone, `/factory` machine setup, upgrade, start a project), a Documentation index, a hooks row that matches the guard (PR creation never blocked), and `org-onboarding.md` no longer calling forge private. Open: Andy's review.
- **CI red on `main` since 1.8.0 (`27f3110`), fixed on `docs/readme-refresh`:** `_forge_uid` tried BSD `stat -f` first; on GNU that prints a filesystem block, so every ship approval was refused on Linux (fail closed). Now GNU first, only a successful call's output counts. Linux guards need a 1.8.1 release on Andy's go. PR #15 (`/factory` issue #14, concurrent Linear items, `factory:needs-human`) goes green once this merges and it is rebased.
- **Autonomy guard false positives (agent-config, 2026-12-09):** `self-modify` fired on a `printf | tr | sed | cut` slug pipeline, `pr-draft` on a `grep` for the PR-create string, `env-file` on a heredoc mentioning `.env`.
- **Branch `feat/ship-approval-merge` -> forge 1.8.0:** guard rule 6 honours a root-owned per-PR approval in /etc/forge/ship pinned to the head SHA (ADR `2026-12-08-ship-approval-merge`). Pair: an approval helper in agent-config (Andy). Open: Andy's review and release go.
- **forge 1.7.0 shipped (PR #12, `27b1dcc`, tag `v1.7.0`):** public as `netnerd-forge`. Project migration PRs open (draft) in netnerd-revival, forge-ci, foundry, council, foresight-workflow, aiplatform, loom, tedx-macatawa-platform; then each machine. PR #3 still open.
- **Branch `fix/allow-pr-create` -> forge 1.5.3:** PR creation is never denied: the template drops the PR-create deny, `merge-settings.sh` removes it anywhere, guard rule 5 is gone, and dispatch-only `open-pr.yml` repos get the factory's `gh` mode (ADR amendment in `2026-12-05-factory-repos-open-and-merge-prs`). **Open:** release on Andy's go, then re-run `merge-settings.sh --apply` in adopted repos; foundry and council settings PRs wait on it.
- **forge 1.5.2 shipped (PR #9, `3cb7366`, tag `v1.5.2`):** no blanket merge deny in any repo; `--admin`/`--auto` stay denied.
- **forge 1.5.1 shipped (PR #8, `a828831`, tag `v1.5.1`):** the guard strips quoted strings with a shell-aware scanner that fails closed, so a multi-line commit message naming a banned command is no longer refused. Installed at user scope and four project scopes.
- **forge 1.5.0 shipped (PR #7, `9000529`, tag `v1.5.0`; `v1.4.0` tagged retroactively on `c72161a`):** Linear as an optional `/factory` issue
  provider (`.forge/config.json` `factory.issues`; GitHub stays default). `forge/scripts/linear.mjs`,
  provider-aware `factory-run.js` and skill; trust check hardened (creator, bot/integration markers,
  all description and title editors must be active non-guest, non-app members of the team; bot-performed edits fail). Spec
  `docs/specs/2026-12-03-factory-linear-provider-design.md`; plan
  `docs/plans/2026-12-03-factory-linear-provider.md` (Tasks 1-6 done, final review and `/second-opinion` fixes in). **Open:** Andy's live smoke on `NetNerd-Ventures/factory-sandbox` with `LINEAR_API_KEY` set
  (post-merge verification in the plan). Feasibility spike passed 2026-12-03 (`whoami` returned `{"ok":true}`).

- **Draft branch `docs/factory-pipeline-enabled`:** the factory skill and rollout runbook said push
  mode needs `PIPELINE_ENABLED=true`. forge-ci `open-pr.yml` @v1 opens the PR on push whenever the
  `forge-ci-app` secrets are present; `PIPELINE_ENABLED` only gates its auto-merge step, which the
  factory does not use. Docs only, no version bump.
- **`feat/factory` → forge 1.4.0, merged as PR #5 (`c72161a`); install per `docs/runbooks/factory-rollout.md`.**
  `/factory` is a skill plus saved Workflow (`forge/workflows/factory-run.js`, run as
  `forge:factory-run`) plus stage prompts and `forge/skills/factory/stages/models.json`. It takes
  issues or feature text through intake, design, build, five parallel reviews with a capped
  fix loop, PR, approver and merge, one worktree per item. Design:
  `docs/specs/2026-11-19-factory-design.md`; plan: `docs/plans/2026-11-19-factory.md`; ADR:
  `brain/Decisions/2026-11-19-factory-auto-merge.md`; guard exception: rule 6 only
  (`_forge_is_factory_merge`, merge pinned with `--match-head-commit <sha>`).
- **Status:** Tasks 0-8 done. Live smoke run 2026-11-22 on `NetNerd-Ventures/factory-sandbox`:
  issues #2 and #3 each merged in one round (PRs #4, #5) via the approver path, worktrees
  removed, issues closed `factory:merged`; 46 agents, 0 errors. The run exposed a command
  collision: the saved workflow auto-registered as `/forge:factory` and shadowed the skill's
  command, passing raw text as `args`. Fixed by renaming it to `forge/workflows/factory-run.js`
  (`forge:factory-run`) and making it return `factory:blocked` on unprepared args.
- Re-smoke 2026-11-24: #6 reached PR #8 (CI green, approver auto-merge) but the SHA-pinned
  merge was denied by the installed forge 1.3.0 guard (no factory exception); #7 correctly
  rejected as a duplicate. Fixed since: repeat build failure stops the item, body-file
  unescape, `--no-track` worktrees, mandatory token-anchored SHA pin, rollout runbook +
  `docs/runbooks/factory-machine-setup.sh`.
- After install: sync `~/.config/agentic-guardrails/claude-forge` to the 1.4.0 guard, then one
  fresh sandbox item to prove auto-merge end to end; re-check `/forge:factory` resolves to the
  skill. Sandbox PR #8 is still open for a human.

## Open tasks

- None from a committed `.cleo/todo.json` (this repo has none).

## Follow-ups

- Forge guard rule 6 misses a backslash-newline continuation (`gh pr \<NL>merge 12`);
  pre-existing, not introduced by `/factory`.
- 98 test failures in the Bash sandbox are environmental (`mktemp` inside scripts under test,
  hard-coded `/tmp` paths); `test/run.sh` wraps its own `mktemp`. CI is the real gate. Never
  source fixture-using test files outside `test/run.sh` (a failing `mktemp` once ran fixture
  git in the real repo).
- Deferred minors worth acting on after the smoke run: cleanup does not remove an item's
  `<worktrees>/.factory-bodies/` files; merge the five review prompts into one `review.md` plus `{{focus}}` to cut drift;
  test gaps (failed ready, null approver, null build, whole-file `models.json` compare).

## Next steps

- Andy reviews https://github.com/NetNerd-Ventures/forge/pull/2. Do not merge, do not bump
  plugin version, do not edit `marketplace.json`.
- Run the sandbox steps above, then Tasks 6-7 (live smoke run), record the result here,
  push `feat/factory`, open a draft PR (dispatch `open-pr.yml`), `/second-opinion` before it
  leaves draft.
- **Forge CI follow-up:** the PR #2 gate fixes are committed locally; the operator must
  push them and confirm the reusable-workflow run is green. Consumers'
  `.claude/settings.json` still point the `andybass-forge` marketplace at
  `andybass/forge` (works via redirect); repoint to `NetNerd-Ventures/forge` in a later PR.
- After merge: `/plugin marketplace update andybass-forge` then `/plugin update forge`
  so generated-project templates reach installs. Re-run `forge/statusline/install.sh`;
  this PR changes both `forge/statusline/` and `forge/lib/`.
