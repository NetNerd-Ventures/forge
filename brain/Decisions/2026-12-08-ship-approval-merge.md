# A maintainer can approve one merge for an agent

**Date:** 2026-12-08
**Status:** Accepted
**Extends:** `2026-11-19-factory-auto-merge.md`, `2026-12-05-factory-repos-open-and-merge-prs.md`

## Context

Guard rule 6 refuses every `gh pr merge` in a pipeline repo except a pinned `factory/*`
merge. Batches of small PRs (the netnerd-forge migration opened eight) then need the
maintainer to type each merge. Andy asked for the guard to let the agent merge once he
has said ship for a PR.

The machine's autonomy guard already has that mechanism (ship-approval, 2026-11-21): a file
`~/.config/agentic-guardrails/ship/<owner>__<repo>__<number>` that agents cannot write.
forge's guard ignored it, so in pipeline repos the merge stayed refused.

## Decision

- Rule 6 allows a merge when `forge_ship_approved` holds: the command is exactly one
  standalone `gh pr merge <n>` with only `--squash`/`--merge`/`--rebase`/`--delete-branch`
  and a required `--match-head-commit <sha>`, the repo comes from the project's `origin`,
  and the approval file holds that same SHA.
- Unlike the autonomy guard, an empty file approves nothing. The pin is what stops a push
  made after the approval from riding on it.
- Exactly one `--match-head-commit` (gh uses the last, the check the first), and the
  `origin` host must be github.com.
- Rule 10 refuses any agent command naming `agentic-guardrails`; Write/Edit refuse a path
  under it, also after resolving the nearest existing ancestor. Both matches ignore case
  (macOS paths do).

## Consequences

- The approval is a file on one machine. It says nothing to GitHub; required checks and
  rulesets still gate the merge.
- Rule 10 matches text, as the other rules do. A script that writes the file without naming
  the directory gets past it, as `bash -c` gets past every rule. The machine's autonomy
  guard, and the maintainer reading the command, remain the boundary.
- The repo is read from `origin`; gh may resolve another (a `gh repo set-default`). The SHA
  pin covers it: the approved SHA is the head of one PR, so a merge elsewhere fails.
- A commit security review (2026-12-08) rated the text-matched store HIGH. Accepted: a
  signed approval needs a key the agent's account cannot read, which no rule here can
  promise either. Upgrade path: an approval signed with a key in the macOS keychain,
  which the autonomy guard already denies to agents.
  A glob (`~/.config/a*/ship`) also gets past the text match; same ceiling, same upgrade.
- On a machine without the autonomy guard, `gh pr ready` is never refused by forge, and
  repos off the pipeline were never covered by rule 6.
