# STATE — open threads

A living, prunable list of what is actually **open**. One line each; link to the note that
has the detail. **Delete a line when the thread closes.**

**Last updated:** 2026-10-18 by Grok Bot (org transfer + Forge CI)
**Last pruned:** 2026-10-18 (created; no prior STATE.md)
Wiki: `LLM Wiki/Projects/software-development-factory.md` — Obsidian `[[Projects/software-development-factory]]`

## Current state

Plugin `forge` **v1.2.0** on `main` (`aae9ee0`, pre-commit protected-branch guard). Repo
**transferred to `NetNerd-Ventures/forge` on 2026-10-18** (Andy's decision; old
`andybass/forge` URLs redirect). Marketplace name stays `andybass-forge`. This is the plugin
source, not a generated forge project: no `.forge/config.json`, hooks no-op. **Forge CI is
wired**: `gates.yml` + dispatch-only `open-pr.yml` calling `NetNerd-Ventures/forge-ci@v1`,
`auto-merge: false`, no cross-model-review. One ADR in
`brain/Decisions/` (statusline installed to a stable path). `AGENTS.md` is now the
canonical agent context; `CLAUDE.md` is a thin `@AGENTS.md` pointer.

## Active work

- Draft PR https://github.com/NetNerd-Ventures/forge/pull/2 (`cursor/agents-md-canonical-e90d`)
  — AGENTS.md-canonical, committed `brain/STATE.md`, Cursor rules, Claude/Codex plugin
  enablement, same pattern in `forge/templates/repo/`. Auto-merge off; do not merge.
  GitHub had **no other open PRs** (checked 2026-10-18).

## Open tasks

- None from a committed `.cleo/todo.json` (this repo has none).

## Next steps

- Andy reviews https://github.com/NetNerd-Ventures/forge/pull/2. Do not merge, do not bump
  plugin version, do not edit `marketplace.json`.
- **Forge CI follow-ups:** `make test` had 30 failing assertions locally on the Studio
  (macOS) on 2026-10-18; check the Linux runner result before relying on the gate.
  Consumers' `.claude/settings.json` still point the `andybass-forge` marketplace at
  `andybass/forge` (works via redirect); repoint to `NetNerd-Ventures/forge` in a later PR.
- After merge: `/plugin marketplace update andybass-forge` then `/plugin update forge`
  so generated-project templates reach installs. Re-run `forge/statusline/install.sh`
  only if `forge/statusline/` or `forge/lib/` changed (they did not in this PR).
