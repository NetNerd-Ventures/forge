# `/factory` in a sandboxed session — Implementation Plan

**Goal:** a new developer's first `/factory` run works with the Bash sandbox on.

**Non-goals:** making the forge test suite or the other forge scripts pass inside the
sandbox (bare `mktemp`, literal `/tmp` paths); README beyond one sentence; a version bump.

**Spec:** Andy's brief of 2026-12-14. Decision record:
`brain/Decisions/2026-12-14-factory-harness-worktrees.md`.

### Task 1: Linear client honours the sandbox proxy

**Files:** `forge/scripts/linear.mjs`, `test/linear.test.mjs`

- [x] Failing test: a stub HTTP proxy in `HTTP_PROXY`, an unresolvable API host.
- [x] `linear.mjs` re-runs itself with `NODE_USE_ENV_PROXY=1` when a proxy variable is set.

**Gate:** `node --test test/linear.test.mjs` → 39 pass, 0 fail.

### Task 2: item worktrees come from the harness

**Files:** `forge/skills/factory/SKILL.md`, `forge/workflows/factory-run.js` (comment),
`docs/runbooks/factory-machine-setup.sh`, `docs/runbooks/factory-rollout.md`, `README.md`,
`test/test_factory.sh`, `test/test_factory_setup.sh`

- [x] Reproduce the `git worktree add` refusal; probe the alternatives (ADR table).
- [x] Failing assertions, then the skill, setup script, runbook and README sentence.

**Gate:** `make verify` → `0 failed` (in CI; see below).

### Post-merge verification

- `make verify` cannot pass inside the sandbox on `main` either: 102 assertions fail there
  before and after this change (same set), from bare `mktemp` in shipped scripts and literal
  `/tmp` paths in tests. CI is the gate.
- Live `/factory` run on `NetNerd-Ventures/factory-sandbox`, sandbox on, from the main
  checkout: item worktree created, build agent commits, PR opens.
- Live `node forge/scripts/linear.mjs whoami` in a sandboxed session with `LINEAR_API_KEY`
  set and `api.linear.app` allowed.
