# STATE — open threads

A living, prunable list of what is actually **open**. One line each; link to the note that
has the detail. **Delete a line when the thread closes** — an open-threads file nobody
prunes stops being trusted, and an untrusted one is worse than none.

**Last pruned:** 2026-10-18 (created from the project-brain template; no prior STATE.md on `main`)

## Act now

- Andy reviews draft PR `wip/gates-linux-portability` (gates Linux/bash-3.2 portability). Do not merge without Andy's go. See [[Project/Session-Log]] 2026-10-18.
- `gates / gitleaks` fails on a historical `private-key` match: `docs/plans/2026-09-05-forge-phase-3-hooks-and-vault.md:278` (commit `c124c2c`). Andy to choose: `.gitleaks.toml` allowlist for that fingerprint, or leave. Not fixed (out of brief).
- `gates / unit tests` still needs `actionlint` on PATH (`test/test_callers.sh:30,39` exit 127 on the runner). Proposed: forge-ci `gates.yml` `prebuild` input installs actionlint, set in the caller once PR #2 lands. Needs Andy's ok (CI caller change).

## Deadlines

## In flight

- Draft PR #2 (`cursor/agents-md-canonical-e90d`) also adds `brain/STATE.md` and edits the single-tier block in `forge/scripts/scaffold.sh` — whichever lands second must merge both (keep `sed -i.bak` + `rm -f "$TARGET/$doc.bak"` in the AGENTS.md/CLAUDE.md loop).

## Waiting on someone
