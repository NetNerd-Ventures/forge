# Status line is installed to a stable path, not referenced in the plugin cache

**Date:** 2026-09-05
**Status:** Accepted

## Context

Forge ships a status line that infers where you are in the development process and
names the skill to reach for next. Every other forge component — skills, agents,
hooks — is contributed by the plugin and resolved by Claude Code automatically.

The status line is not. `statusLine` is a **settings key**, not a plugin component
type: a plugin cannot contribute one. So something has to write a command path into
`settings.json`, and that path has to survive plugin upgrades.

Plugin install paths are version-stamped
(`~/.claude/plugins/cache/<marketplace>/forge/<version>/…`), so a `settings.json`
pointing into the cache breaks on the next `/plugin update`.

## Options considered

1. **Reference `${CLAUDE_PLUGIN_ROOT}` from `settings.json`.** The placeholder is
   documented for `hooks.json` `command` fields. Whether it expands inside
   `statusLine.command` is **not documented and was not verified**. Attractive if it
   works — zero copies, always current.
2. **Copy to a stable path outside the versioned cache** and point `settings.json`
   there. One copy to keep current, but it cannot break on upgrade.
3. **Copy into each project's `.claude/settings.json`.** Self-contained per project
   and works for collaborators, but N copies to update and no status line in
   non-forge repos.

## Decision

**Option 2.** `forge/statusline/install.sh` copies the renderer and its two libraries
to `~/.claude/statusline/` and sets `statusLine` in `~/.claude/settings.json` with `jq`.

The renderer looks for its libraries at `$HERE/../lib` (repo layout) then `$HERE/lib`
(installed layout), so one script works from either location.

## Consequences

- **This is the only part of forge that writes to global config.** Everything else is
  contributed by the plugin or lives in the project repo. Called out in the spec and
  the README so it is never a surprise.
- The installer is idempotent, preserves unrelated settings keys, and refuses to touch
  an unparseable `settings.json` rather than clobbering it. All three are asserted in
  `test/test_install.sh` against a fake `HOME`.
- The status line renders in **every** repo, not just forge projects — it degrades to a
  single minimal row when `.forge/config.json` is absent. This turned out to be a
  feature: it is useful in existing repos before any of them are adopted.
- Re-running `install.sh` is required after a plugin upgrade that changes the renderer.
  Documented in `docs/runbooks/forge-maintenance.md` (Phase 4).

## Open

Option 1 was never tested. If `${CLAUDE_PLUGIN_ROOT}` does expand in
`statusLine.command`, the copy step could be dropped in a later version. This is a
post-merge experiment in the Phase 1 plan — **resolve it by observation, not by
assumption**, and supersede this note with a new dated decision if the answer changes
the design.
