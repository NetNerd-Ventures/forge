# STATE — open threads

A living, prunable list of what is actually **open**. One line each; link to the note that
has the detail. **Delete a line when the thread closes.**

**Last updated:** 2026-12-29 by Claude Code (chore/release-2.2.0)
**Last pruned:** 2026-12-09
Wiki: `LLM Wiki/Projects/software-development-factory.md` — Obsidian `[[Projects/software-development-factory]]`

## Current state

Plugin `forge` **v2.1.1** (`7978bdb`, tag `v2.1.1`; 2.2.0 in a draft PR) and `forge-vault` **v1.0.0** released from `main`; public, MIT. Repo
**transferred to `NetNerd-Ventures/forge` on 2026-10-18** (Andy's decision; old
`andybass/forge` URLs redirect). Marketplace renamed to `netnerd-forge` in 1.7.0. This is the plugin
source, not a generated forge project: no `.forge/config.json`, hooks no-op. **Forge CI is
wired**: `gates.yml` + dispatch-only `open-pr.yml` calling `NetNerd-Ventures/forge-ci@v1`,
`auto-merge: false`, no cross-model-review. ADRs in `brain/Decisions/` (statusline installed
to a stable path; factory auto-merge guard exception). `AGENTS.md` is the canonical agent
context; `CLAUDE.md` is a thin `@AGENTS.md` pointer.

## Active work

- **Branch `chore/release-2.2.0` (draft PR):** releases the check that keeps `/factory` off an issue Foundry is building, that is closed or that has an open blocker, with `--take` to override (PR #27, `2aab593`). Foundry writes `foundry:in-progress` for its factory orders since foundry #371 (merged 2026-12-29); the open-PR check covers orders started before that. **Open:** merge, tag `v2.2.0`, update each machine. Known gap: Foundry can start an issue between the check and `/factory`'s own label. Foundry's reporting API accepts only `issue_number`, so do not set `factory.foundry.url` in a Linear repo until it accepts `issue_key`.
- **forge 2.1.1 shipped (PR #26, `7978bdb`, tag `v2.1.1`):** releases the quoted-merge guard fix (PR #25, `0d262ea`) and stops the repo template listing plugins, which left projects on old forge versions. **Open:** update each machine, and update the old project-scope installs (`docs/runbooks/forge-maintenance.md`).
- **Chat merge approval (PR #23, forge 2.1.0):** a pinned `gh pr merge <n>` with no approval file asks the person at the session instead of being denied. The agent-config half is merged (agent-config PR #13). **Open:** update each machine; try the prompt in a live forge project. ADR `brain/Decisions/2026-12-24-chat-merge-approval.md`.
- **Factory reporting to Foundry (PR #22 and #24, forge 2.1.0, tag `v2.1.0`):** `/factory` reports each GitHub item to Foundry when `.forge/config.json` sets `factory.foundry.url` (`forge/scripts/foundry.mjs`, `foundry-beat.sh` hook, `factory-run.js`). Spec `docs/specs/2026-12-21-factory-foundry-reporting-design.md`. **Open:** a live smoke run on `NetNerd-Ventures/factory-sandbox` with a Foundry reporting token and `FOUNDRY_URL` set: first that `whoami` works from the Bash sandbox (Node may need `NODE_USE_ENV_PROXY=1`), then that plugin hooks fire for workflow agents and their transcripts are where the hook looks; Foundry's `brain/STATE.md` still says the plugin does not report.
- **Branch `fix/deploy-readiness`:** `factory-machine-setup.sh` no longer requires Andy's autonomy guard or a global `CLAUDE.md` and tolerates a `settings.json` without the keys it edits (`test/test_factory_setup.sh`), so another machine or organization can set up `/factory`. Open before outside use: a clean install on a machine that is not Andy's (`/forge-init` in another org through first CI).
- **forge 2.0.0 + forge-vault 1.0.0 shipped (PR #19, `5991e3f`, tag `v2.0.0`):** vault layer split into `forge-vault`. Per machine: `/plugin install forge-vault@netnerd-forge` where the vault is wanted, re-run `forge/statusline/install.sh`. The `/wrap` requirement removal is in agent-config draft PR #2 (not merged). Spec `docs/specs/2026-12-09-vault-plugin-split-design.md`, plan `docs/plans/completed/2026-12-09-vault-plugin-split.md`.
- **forge 1.8.1 shipped (PR #18, `8e6337c`, tag `v1.8.1`):** includes GNU stat support, the README refresh, the docs-check fix, and concurrent Linear items; update each machine.
- **Autonomy guard false positives (agent-config, 2026-12-09):** `self-modify` fired on a `printf | tr | sed | cut` slug pipeline, `pr-draft` on a `grep` for the PR-create string, `env-file` on a heredoc mentioning `.env`.
- **forge 1.8.0 shipped (PR #13, `27f3110`, tag `v1.8.0`):** guard rule 6 honours a root-owned per-PR approval in /etc/forge/ship pinned to the head SHA (ADR `2026-12-08-ship-approval-merge`). Open: the approval helper in agent-config (Andy).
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
