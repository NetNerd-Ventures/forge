# Session Log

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
