# STATE — open threads

A living, prunable list of what is actually **open**. One line each; link to the note that
has the detail. **Delete a line when the thread closes.**

**Last updated:** 2026-11-19 by Claude Code (feat/factory docs sync)
**Last pruned:** 2026-11-19
Wiki: `LLM Wiki/Projects/software-development-factory.md` — Obsidian `[[Projects/software-development-factory]]`

## Current state

Plugin `forge` **v1.2.0** on `main` (`aae9ee0`, pre-commit protected-branch guard). Repo
**transferred to `NetNerd-Ventures/forge` on 2026-10-18** (Andy's decision; old
`andybass/forge` URLs redirect). Marketplace name stays `andybass-forge`. This is the plugin
source, not a generated forge project: no `.forge/config.json`, hooks no-op. **Forge CI is
wired**: `gates.yml` + dispatch-only `open-pr.yml` calling `NetNerd-Ventures/forge-ci@v1`,
`auto-merge: false`, no cross-model-review. ADRs in `brain/Decisions/` (statusline installed
to a stable path; factory auto-merge guard exception). `AGENTS.md` is the canonical agent
context; `CLAUDE.md` is a thin `@AGENTS.md` pointer.

## Active work

- **Branch `feat/factory` (draft PR pending; push and PR wait for the live smoke run).**
  `/factory` is a skill plus saved Workflow (`forge/workflows/factory.js`, run as
  `forge:factory`) plus stage prompts and `forge/skills/factory/stages/models.json`. It takes
  issues or feature text through intake, design, build, five parallel reviews with a capped
  fix loop, PR, approver and merge, one worktree per item. Design:
  `docs/specs/2026-11-19-factory-design.md`; plan: `docs/plans/2026-11-19-factory.md`; ADR:
  `brain/Decisions/2026-11-19-factory-auto-merge.md`; guard exception: rule 6 only
  (`_forge_is_factory_merge`, merge pinned with `--match-head-commit <sha>`).
- **Status:** offline build and reviews complete (Tasks 0-5; whole-branch review fix wave and
  follow-up re-reviews clean). Tasks 6-7 (sandbox repo `NetNerd-Ventures/factory-sandbox`
  and the live smoke run) are blocked on Andy; Task 8 docs are done here, push and draft PR
  follow the smoke run.
- Andy's steps for the smoke run: set repo variable `PIPELINE_ENABLED=true` on the sandbox
  repo; give the sandbox repo access to the org secrets `FORGE_CI_APP_ID` and
  `FORGE_CI_APP_PRIVATE_KEY`; merge the sandbox scaffold PR (`chore/scaffold`) once
  `open-pr.yml` opens it and gates pass; optionally apply single-tier rulesets (without them
  `gh pr checks --required` reports none and the approver path ends `factory:needs-human`,
  not a merge). Out-of-repo: apply the autonomy-guard SHA-pin patch so merges with
  `--match-head-commit` are not denied (until then they end `factory:approved-merge`, which
  is safe).
- Prerequisites from the plan, current status: (1) `gh` in the Bash sandbox: resolved by
  running `gh`, `git push` and `git fetch` as standalone, unpiped commands with session cwd =
  the target repo main checkout. (2)/(3) autonomy guard and CLAUDE.md ship rule: Andy ran the
  settings script on 2026-11-19; SHA-pin patch pending. (4) plugin release and install:
  pending; the guard exception is only live after Andy releases and installs the version.
- Earlier draft PR https://github.com/NetNerd-Ventures/forge/pull/2
  (`cursor/agents-md-canonical-e90d`): AGENTS.md-canonical context, Cursor rules, gate
  portability fixes. Auto-merge off; do not merge.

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
  `<worktrees>/.factory-bodies/` files; `status`/`cleanup` skip the step that resolves
  `<repo-name>`; `--force` semantics and the `$HOME` expansion method are undocumented in the
  skill; the catch-path blocked result reports `pr_url` null and rounds 0 even after a PR
  opened; merge the five review prompts into one `review.md` plus `{{focus}}` to cut drift;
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
