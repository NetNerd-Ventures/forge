# The permission prompt can approve a pinned merge

**Date:** 2026-12-24
**Status:** Proposed
**Extends:** `2026-12-08-ship-approval-merge.md`

## Context

An approval file needs a second terminal and `sudo` for each PR. Andy asked to approve merges in
the session instead.

## Decision

- With no approval file, rule 6 returns "ask" instead of "deny" for exactly one standalone
  `gh pr merge <n>` with one `--match-head-commit <sha>` in a repo with a github.com `origin`.
  The prompt names the repo, PR and SHA.
- It asks only when rule 6 is the sole refusal: the check is repeated with the merge approved,
  and any other rule still denies.
- `bypassPermissions` and `dontAsk` keep the denial. Unpinned, chained, `--admin`, `--auto` and
  `-R` merges stay denied.
- The prompt names `origin`, so it appears only when gh must act on `origin`: `GH_REPO` and
  `GH_HOST` unset, and `origin` is gh's sole explicit default or the only remote. Otherwise denied.

## Consequences

- Every forge user gets the prompt, not only those who set up `/etc/forge/ship`.
- Weaker than a root-owned file: it relies on a person reading the prompt. Required checks and
  rulesets still gate the merge on GitHub. The approval file still works and skips the prompt.
