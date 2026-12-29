# Session Log

## 2026-12-29 — Claude Code — `chore/release-2.2.0`

- Version 2.2.0 for the `/factory` availability check and `--take` (PR #27).
- Next: Andy reviews; then tag `v2.2.0` and update each machine.

## 2026-12-29 — Claude Code — `fix/factory-respects-foundry`

- `/factory` checks that an issue is free before it labels anything: open, not `foundry:in-progress`, no open Linear blocker, no open PR on a branch named for it. A `factory:*` label on an issue Foundry is building makes Foundry cancel its run and close its draft PR.
- The PR check exists because Foundry had not written its label on three Linear issues it built in `fsmgmt/foundation`.
- New flag `--take` overrides the check; `--force` keeps its meaning.
- Next: Andy reviews; then release.

## 2026-12-24 — Claude Code — `chore/release-2.1.1`

- Version 2.1.1 for the quoted-merge guard fix (PR #25).
- Andy: the repo template's `.claude/settings.json` no longer lists plugins or marketplaces. Project installs had stayed on 1.8.0 and 2.0.0 while the user install was on 2.1.0. The deny baseline stays. Existing projects are not changed; the maintenance runbook says how to find and update their installs.
- Next: Andy reviews; then tag `v2.1.1` and update each machine.

## 2026-12-24 — Claude Code — `fix/guard-quoted-merge`

- The guard dropped quoted words with their quotes, so `gh pr "merge" 12` passed rule 6 (and `supabase "db" push` rule 7). A quoted plain word now keeps its text; quoted phrases are still dropped. Found in an unpushed 2026-11-24 note.
- Next: Andy reviews; then release as 2.1.1.

## 2026-12-24 — Claude Code — `fix/factory-foundry-ended`

- `/factory` treats Foundry's `ended` answer as a stop, and reports once more just before marking the PR ready, so a run closed or stopped during approval is not merged.
- Next: Andy reviews; then release forge 2.1.0 (with #22 and #23) and update each machine.

## 2026-12-24 — Claude Code — `feat/chat-ship-approval`

- Guard rule 6: a pinned standalone `gh pr merge <n>` with no approval file now asks instead of denying; every other merge stays denied. README and ADR updated.
- Next: Andy reviews; then release forge and update each machine. The agent-config branch of the same name is the other half.

## 2026-12-09 — Claude Code (Opus 5.5) — `fix/deploy-readiness`

- Released forge 2.0.0 (tag `v2.0.0`, GitHub release); opened agent-config draft PR #2 for the `/wrap` removal.
- Deploy-readiness check: forge and forge-ci are public, MIT, tagged, CI green. Fixed `factory-machine-setup.sh` failing on any machine without Andy's autonomy guard, global `CLAUDE.md`, or pre-existing permission keys; runbook says which parts are optional.
- Next: a clean install by someone else; close forge-ci issue #13 once a live review run confirms it.

## 2026-12-09 — Claude Code (Opus 5.5) — `feat/vault-plugin-split` (forge 2.0.0, forge-vault 1.0.0)

- Andy: make forge usable without Obsidian; dropped `/wrap` from the required-skills minimum in agent-config (Claude and Codex files, edited by hand: the guard refuses agent edits to instruction files).
- Vault layer moved to a second plugin `forge-vault` (prompt hook, vault-sync, vault-librarian, bootstrap, templates, `/vault-wrap`); forge keeps a repo-only `/wrap` skill; recall reads the Session-Log and git instead of vault notes.
- Also checked the Linear provider: 38/38 stub tests, and all 14 GraphQL documents validate against Linear's published schema; the live smoke is still open.
- Next: Andy reviews the draft branch and releases both plugins; install forge-vault where the vault is wanted.

## 2026-12-09 — Claude Code (Opus 5.5) — `chore/release-1.8.1`

- #17 and #15 merged; `/factory cleanup` closed out issue #14 (`factory:merged`, worktree removed).
- Andy: release 1.8.1. Version bumped in `plugin.json`, `marketplace.json`, `AGENTS.md` and the four test assertions; STATE pruned (1.8.0 shipped line, merged-branch lines).
- Next: merge, tag `v1.8.1`, update each machine.

## 2026-12-09 — Claude Code (Opus 5.5) — `fix/docs-test-factory-specs`

- PR #16 merged. PR #15 updated with `main`; its unit tests then failed one new assertion: the README spec-link check from #16 required a link to the factory item spec `docs/specs/factory-14-….md`.
- The check now skips `docs/specs/factory-*` (one spec per `/factory` item, per `factory-run.js`). Probe spec red before, green after.
- Next: Andy merges this; PR #15 then needs another branch update and green CI.

## 2026-12-09 — Claude Code (Opus 5.5) — `docs/readme-refresh`

- `/factory` ran issue #14 (run several Linear items at once): PR #15, `factory:needs-human` because `main`'s unit tests are red since 1.8.0 (two `ship:` guard tests fail on the Ubuntu runner).
- Andy: bring the README up to date for install and documentation. Added prerequisites, status line clone, `/factory` machine setup, upgrade order and a Documentation index; corrected the hooks row (opening a PR is never blocked; hook-bypass and `/etc/forge` writes are). `test/test_docs.sh` now asserts these. `org-onboarding.md` no longer says forge is private.
- Next: Andy reviews; fix the two red `ship:` tests on `main`; report the autonomy-guard false positives.

## 2026-12-08 — Claude Code (Opus 5.5) — `feat/ship-approval-merge` (forge 1.8.0)

- forge 1.7.0 merged (PR #12) and tagged; repo public. Eight project migration PRs opened as drafts.
- Andy: let the agent merge once he has approved a PR. Guard rule 6 now honours the autonomy guard's ship-approval file, pinned to the head SHA; agents cannot name or write the approvals directory (ADR `2026-12-08-ship-approval-merge`).
- After seven security-review rounds found text-match bypasses: approvals moved to root-owned `/etc/forge/ship`, and the guard checks ownership (the boundary for a public plugin); the text rules stay as hints.
- Next: Andy reviews and releases 1.8.0, adds the approval helper to agent-config, then approves the migration PRs.

## 2026-12-08 — Claude Code (Opus 5.5) — `feat/public-netnerd-forge` (forge 1.7.0)

- Andy: make forge public and rename the marketplace to `netnerd-forge`. Audit: gitleaks clean over all history; author emails, client names and `/Users/andybass` paths in docs/history stay (accepted, not rewritten); wiki to turn off; merged branches to delete.
- MIT license; marketplace renamed (breaking; migration section in `docs/runbooks/forge-maintenance.md`); project templates say "a maintainer" instead of Andy and drop the LLM Wiki / portfolio-reporter lines.
- Next: Andy applies the guard-protected settings template change, merges, tags `v1.7.0`, flips the repo public, migrates machines and projects.

## 2026-12-08 — Claude Code (Opus 5.5) — `feat/any-org-pipeline` (forge 1.6.0)

- Andy: fsmgmt developers will use forge; forge-ci goes public (audited; MIT and example.com fixtures in forge-ci PR #15; stale forge-ci branches and PRs #7, #9 closed).
- forge: `pipeline-github.sh` no longer hardcodes NetNerd-Ventures; org secrets go to the owning organization. Skills, README (install line now `NetNerd-Ventures/forge`) and AGENTS updated; new `docs/runbooks/org-onboarding.md`.
- forge-ci branch `wip/public-checkout`: checkouts use the caller's `GITHUB_TOKEN`.
- Next: Andy merges forge-ci #15, flips forge-ci public, releases forge-ci 1.4.0 / moves `v1`, then this branch.

## 2026-12-05 — Claude Code (Opus 5.5) — `fix/allow-pr-create` (forge 1.5.3)

- forge 1.5.2 merged (PR #9) and tagged; installs updated.
- Andy: PR creation is not denied in any forge or foundry project. Template and `merge-settings.sh` drop the PR-create deny, guard rule 5 is removed, and the factory uses `gh` mode on dispatch-only `open-pr.yml` repos instead of refusing them. `push` mode stays where `open-pr.yml` triggers on push, to avoid duplicate PRs.
- Next: Andy's release go for 1.5.3; then the foundry and council settings PRs.

## 2026-12-05 — Claude Code (Opus 5.5) — `fix/factory-merge-baseline` (forge 1.5.2)

- forge 1.5.1 merged (PR #8) and tagged; plugin updated at user scope and four project scopes. Old forge worktrees and the merged `feat/factory` remote branch removed.
- Andy decided every factory repo may push, open a PR and merge when the factory says so. The template drops the blanket merge deny everywhere and `merge-settings.sh` removes it in any repo (ADR `2026-12-05-factory-repos-open-and-merge-prs`). `--admin`/`--auto` stay denied; pipeline repos keep the PR-create deny because `open-pr.yml` opens the PR on push.
- Next: Andy's release go for 1.5.2; then the foundry and council settings PRs (worktrees `foundry-deny-baseline`, `council-merge-deny`).

## 2026-12-05 — Claude Code (Opus 5.5) — `fix/guard-multiline-quotes` (forge 1.5.1)

- forge 1.5.0 shipped as PR #7 and tagged `v1.5.0`; `v1.4.0` tagged retroactively. Plugin updated at user scope and in four project-scope installs.
- council adopt refresh merged as council PR #744; adopting it showed two forge bugs, fixed here.
- Guard: `_forge_strip_quotes` is now a shell-aware awk scanner: quotes pair across lines, while comments, escapes, heredoc bodies and unclosed quotes cannot hide a later command (a commit security review caught that a plain cross-line regex could). Tests in `test/test_guard.sh` also pass under mawk and gawk.
- Settings baseline: pipeline repos drop the blanket merge deny and keep `--admin`/`--auto` denies, matching `factory-machine-setup.sh`; `merge-settings.sh` removes the old rule only there. Repos off the pipeline keep it.
- Not forge: most text-match denials this session came from the machine's autonomy guard (pr-draft, pr-ready, ship-approval, self-modify-bash, prod-deploy, print-env, shell-quoting, rm-outside-repo), which this repo does not own.
- Next: Andy's release go for 1.5.1.

## 2026-12-04 — Claude Code (Opus 5.5) — `feat/factory-linear` (forge 1.5.0)

- Final whole-branch review fixes: title edits checked by `trusted`, cleanup closes the Linear issue after a human merge, workflow rejects ids outside the configured team, skill relies on `whoami` exit 2 for a missing key.
- `/second-opinion` (Codex; Grok clean on `linear.mjs`): `trusted` now rejects app accounts (`User.app`) and bot-performed edits (`IssueHistory.botActor`); mutations that return `success:false` fail; GraphQL error text is single-line with the key redacted.
- PR #7 security review: `trusted` now also requires the creator and every editor to be members of the issue's team (`Team.members`), the Linear stand-in for GitHub's write-access check (Andy chose this).
- Andy said ship: PR to `main`, merge, tag `v1.5.0`.
- Next: `/plugin marketplace update andybass-forge`, `/plugin update forge`, then the live Linear smoke in the plan's post-merge section.

## 2026-12-03 — Claude Code (Opus 5.5 controller, subagent-driven development) — `feat/factory-linear` (forge 1.5.0)

- Added Linear as an optional `/factory` issue provider: `forge/scripts/linear.mjs` CLI, provider-aware `factory-run.js`, Linear branches in the factory skill; GitHub stays the default.
- Hardened the Linear `trusted` check after a security review: creator and every description editor must be active non-guests, and bot/integration/external-user markers fail it.
- Bumped plugin to 1.5.0 (manifest and doc test assertions), documented setup in README and the rollout runbook.
- Next: `/second-opinion`, then a draft PR, then Andy's live smoke test on `NetNerd-Ventures/factory-sandbox`.

## 2026-11-26 — Claude Code — `docs/factory-pipeline-enabled`

- Corrected the `PIPELINE_ENABLED` prerequisite in `forge/skills/factory/SKILL.md` and
  `docs/runbooks/factory-rollout.md`: forge-ci `open-pr.yml` @v1 gates only auto-merge on it
  (PR step conditions on the app secrets). Found while checking netnerd-revival
  (`PIPELINE_ENABLED=false`, PR opening unaffected).
- STATE.md: `feat/factory` marked merged (#5).
- Next: Andy reviews the draft PR; no release needed (docs only).

## 2026-11-24 — Claude Code — `feat/factory` (forge 1.4.0)

- Re-smoke: #6 reached PR #8 with CI green and approver auto-merge, but the merge was denied by the installed 1.3.0 guard (no factory exception yet); #7 rejected as a duplicate.
- Security-review fixes: SHA pin now mandatory and token-anchored in the forge guard and the autonomy-guard patch; `gh workflow run` stays denied.
- Smoke fixes: an identical build failure twice blocks the item (was 4 Opus builds); body files unescape `&lt;`/`&gt;`; `git worktree add --no-track`.
- Added `docs/runbooks/factory-rollout.md` and `docs/runbooks/factory-machine-setup.sh`; bumped forge to 1.4.0. `make verify`: 958 assertions, 0 failed.
- Next: Andy merges the draft PR, installs 1.4.0 per the rollout runbook, syncs the `claude-forge` guard copy; then one fresh sandbox item proves auto-merge.

## 2026-11-22 — Claude Code — `feat/factory`

- Live smoke run on `NetNerd-Ventures/factory-sandbox` (skill steps by hand, this branch's prompts): issues #2 and #3 merged in one round each (PRs #4, #5), 46 agents, 0 errors.
- Fixed a slash-command collision: the saved workflow `factory.js` auto-registered as `/forge:factory` and shadowed the skill, so `/forge:factory 2 3` crashed on raw-string args. Renamed to `factory-run.js` (`forge:factory-run`) and added an args guard that returns `factory:blocked` with a pointer to the skill; test 0 in `test/factory.test.mjs`.
- Fixed pre-existing `test/test_promote.sh` drift assertion failing on macOS (`TMPDIR` trailing slash gave `//` in the expected path). `make test`: 951 assertions, 0 failed.
- Next: Andy's go to push `feat/factory` and open the draft PR; after install, confirm `/forge:factory` runs the skill.

## 2026-11-19 — Claude Code — `feat/factory`

- Built `/factory` on `feat/factory` (Tasks 0-5, each reviewed): saved Workflow `forge:factory`, `/factory` skill (run, status, cleanup), stage prompts and `models.json`, and a narrow guard exception (rule 6 only, anchored whitelist, merge pinned with `--match-head-commit`). Offline scenario tests in `test/factory.test.mjs`; model probe passed for fable, opus, sonnet, haiku.
- Whole-branch review fix wave: worktree removed before merge then state verified, issue-author permission check, body files in `<worktrees>/.factory-bodies/`, untrusted text fenced and kept out of ops actions, reviewers diff against `origin/<base>`, cleanup never runs `git branch -D`.
- Incident: in the sandbox a failing `mktemp` made `make test` run fixture git in the real worktree (stray "init" and empty commits plus four test branches). Repaired with a soft reset and recommit; the branches were deleted. `test/run.sh` now wraps `mktemp`, which cut sandbox failures from 379 to 98 (the rest are environmental).
- Sandbox repo `NetNerd-Ventures/factory-sandbox` created with scaffold on `chore/scaffold`; live smoke run not done.
- Next: Andy does the sandbox steps listed in `brain/STATE.md` (PIPELINE_ENABLED, org-secret access, merge the scaffold PR, optional rulesets, SHA-pin patch), then Tasks 6-7, push and draft PR, `/second-opinion`.

## 2026-10-18 — Codex — PR #2 (`cursor/agents-md-canonical-e90d`)

- Fixed Forge CI gates on Ubuntu and stock macOS Bash without weakening guard rails.
- Made shell validation, test fixtures, file mtimes, and optional actionlint checks portable; allowlisted one historical gitleaks test-fixture false positive.
- Next: operator reviews and pushes the local commit, confirms PR #2's reusable Forge CI gates are green, and after merge reinstalls the changed status line. Keep the PR draft; do not merge.
