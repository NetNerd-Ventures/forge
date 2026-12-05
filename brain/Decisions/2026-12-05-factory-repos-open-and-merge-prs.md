# Factory repos may open and merge their own PRs

**Date:** 2026-12-05
**Status:** Accepted
**Extends:** `2026-11-19-factory-auto-merge.md`

## Context

A Claude Code deny rule beats every allow rule and hook exception. forge's settings
template denied every PR merge, so in any repo that carried it the `/factory` approver
could not merge a `factory/*` PR, whatever the guard allowed. forge 1.5.1 dropped that
deny only on repos with `.forge/config.json` `pipeline.mode`, where guard rule 6 refuses
other hand merges.

Andy decided that every repo the factory runs in should let it push, open a PR and merge
to the integration branch when the factory's own process says so.

## Decision

- The template no longer carries the blanket merge deny. `--admin` and `--auto` merges
  stay denied everywhere.
- `merge-settings.sh` removes the blanket rule from any repo's settings, pipeline or not.
- PR creation is unchanged: pipeline repos still deny `gh pr create` because `open-pr.yml`
  opens the PR on push (the factory's `push` mode); repos off the pipeline never get that
  deny, so the factory's `gh` mode opens a draft PR itself.

## Consequences

- On a repo without forge's guard (no `.forge/config.json`), the settings no longer stop
  a hand merge by an agent. What remains: the CLAUDE.md ship rule, branch rulesets and
  the machine's autonomy guard. A commit security review rated this HIGH; Andy accepted
  it on 2026-12-05, since foundry and the forge repo (both without forge config) are the
  repos the factory needs to merge in, and the alternative of extending guard rule 6 to
  every repo with `.forge/config.json` would still leave both of them out.
- Repos adopted before 1.5.2 keep the old rule until someone re-runs
  `merge-settings.sh --apply` there.

## Amendment (forge 1.5.3, same day)

Andy: PR creation is not denied in any forge or foundry project. This replaces the
"PR creation is unchanged" bullet above.

- The template drops `Bash(gh pr create*)`; `merge-settings.sh` removes it from any repo.
- Guard rule 5 (refusing PR creation on pipeline repos) is removed.
- The factory keeps the `push` mode where `open-pr.yml` triggers on push, since an
  agent-opened PR would duplicate the one `open-pr.yml` opens. A dispatch-only
  `open-pr.yml` repo now gets the `gh` mode instead of being unsupported.
