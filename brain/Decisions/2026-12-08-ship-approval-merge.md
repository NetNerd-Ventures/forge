# A maintainer can approve one merge for an agent

**Date:** 2026-12-08
**Status:** Accepted
**Extends:** `2026-11-19-factory-auto-merge.md`, `2026-12-05-factory-repos-open-and-merge-prs.md`

## Context

Guard rule 6 refuses every `gh pr merge` in a pipeline repo except a pinned `factory/*`
merge. Batches of small PRs (the netnerd-forge migration opened eight) then need the
maintainer to type each merge. Andy asked for the guard to let the agent merge once he
has said ship for that PR.

The first design kept approvals in the user's home and relied on text rules to stop an
agent writing them. Seven rounds of commit security review each found another spelling
(case, globs, braces, symlinks, `..`, variables, a symlink made earlier in the same
command). forge is public, and most users have no other guard, so a text match cannot be
the boundary.

## Decision

- An approval is `/etc/forge/ship/<owner>__<repo>__<number>` holding the PR's head SHA,
  written by the maintainer with `sudo`.
- `forge_ship_approved` trusts it only when the file and its directory are owned by root
  and not writable by the user. The agent runs as the user, so it cannot create or change
  one, however it spells the path. Without the directory nothing is approved.
- Rule 6 allows exactly one standalone `gh pr merge <n>` with only `--squash`/`--merge`/
  `--rebase`/`--delete-branch` and exactly one `--match-head-commit <sha>` equal to the
  approved SHA (an empty file approves nothing; gh uses the last pin, so a second is
  refused). The repo comes from `origin`, which must be a github.com URL.
- Rule 10 and the Write/Edit rule still refuse anything naming `/etc/forge`, as an early,
  clear message. They are a hint, not the boundary.

## Consequences

- An agent with root (passwordless `sudo`, a cached sudo ticket on its terminal, a root
  shell) can approve its own merge. The README says not to give it one.
- The approval is a file on one machine. Required checks and rulesets still gate the merge
  on GitHub.
- The repo is read from `origin`; gh may resolve another (`gh repo set-default`). The SHA
  pin covers it: the approved SHA is the head of one PR, so a merge elsewhere fails.
  The autonomy guard's unpinned ready-for-review approval can mark the same number ready in
  another repo; that does not merge anything.
- Ownership is compared exactly per path (`stat`), and the directory is fixed: no
  environment variable can point the guard elsewhere.
- Andy's machines: the autonomy guard (agent-config) reads the same directory with the same
  ownership check, and `scripts/ship` writes approvals with `sudo`.
