# STATE — open threads

A living, prunable list of what is actually **open**. One line each; link to the note that
has the detail. **Delete a line when the thread closes.**

**Last updated:** 2026-10-18 by Cursor cloud agent
**Last pruned:** 2026-10-18 (created; no prior STATE.md)
Wiki: `LLM Wiki/Projects/forge.md` — Obsidian `[[Projects/forge]]`

## Current state

Plugin `forge` **v1.2.0** on `andybass/forge` `main` (`aae9ee0`, pre-commit protected-branch
guard). This is the plugin source, not a generated forge project: no `.forge/config.json`,
hooks no-op, no forge-ci callers (personal repo; org-only access). One ADR in
`brain/Decisions/` (statusline installed to a stable path). `AGENTS.md` is now the
canonical agent context; `CLAUDE.md` is a thin `@AGENTS.md` pointer.

## Active work

- Draft PR https://github.com/andybass/forge/pull/2 (`cursor/agents-md-canonical-e90d`)
  — AGENTS.md-canonical, committed `brain/STATE.md`, Cursor rules, Claude/Codex plugin
  enablement, same pattern in `forge/templates/repo/`. Auto-merge off; do not merge.
  GitHub had **no other open PRs** (checked 2026-10-18).

## Open tasks

- None from a committed `.cleo/todo.json` (this repo has none).

## Next steps

- Andy reviews https://github.com/andybass/forge/pull/2. Do not merge, do not bump
  plugin version, do not edit `marketplace.json`.
- **Flag (transfer):** forge-ci is private to `NetNerd-Ventures`. Wiring callers here is
  impossible until the repo is transferred (or made an org repo). Do not copy forge-ci
  files in as a workaround.
- After merge: `/plugin marketplace update andybass-forge` then `/plugin update forge`
  so generated-project templates reach installs. Re-run `forge/statusline/install.sh`
  only if `forge/statusline/` or `forge/lib/` changed (they did not in this PR).
