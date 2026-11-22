# Guard exception for factory/* branches (rule 6)

**Date:** 2026-11-19
**Status:** Accepted

## Context

`/factory` runs work items end to end and, on `auto-merge`, must open and merge its own
PRs. Forge's PreToolUse guard blocks `gh pr create` (rule 5) and `gh pr merge` (rule 6) in
pipeline repos. Andy chose approver auto-merge (option 3) for the merge decision and
guard option (a) for the guard change. Design: `docs/specs/2026-11-19-factory-design.md`.

## Decision

Only rule 6 in `forge/lib/guardrules.sh` gains an exemption: a standalone, unquoted
merge of a `factory/*` branch with only `--squash`/`--merge`/`--rebase`/`--delete-branch`
flags, matched against the raw payload as one anchored whitelist (no quotes, `$`,
separators, `..` or other flags). Rule 5 (create) is unchanged: the factory opens PRs
through open-pr.yml in pipeline repos. Merges are pinned to the reviewed SHA: the
whitelist also admits `--match-head-commit` followed by one 40-hex SHA, and the factory
always passes the commit its final review round passed on. The factory merges with
`--merge`, because forge-ci rulesets allow only the merge method. There is no session-branch exemption, since
subagents share the main session's cwd. Rules 1-5 and 7-9 are unchanged.

Blocks that remain outside this change, all Andy's to lift: the CLAUDE.md ship rule,
the approval rulesets, the autonomy guard, and `gh` inside the sandbox.

## Consequences

The guard is branch-name scoping, not authentication: anyone can name a `factory/*`
branch in a standalone merge command. The real gates are the Approver and GitHub's
required checks. The change takes effect when Andy releases the plugin version that
contains it.
