# Factory #14: run multiple Linear issues at the same time

Issue: NetNerd-Ventures/forge#14. Risk: low. No UI.

## Reading of the request

"Start and run multiple issues at the same time from the Linear issue tracker" means: one
`/factory` invocation in Linear mode accepts several Linear issues (`/factory ENG-1 ENG-2 <url>`)
and runs them concurrently, each in its own worktree and branch, without one item's state,
files, labels or failure affecting another.

Out of scope (each needs its own issue if wanted):

- Starting runs from inside Linear (webhook, polling, label trigger).
- Two separate `/factory` sessions in the same repo at once. The existing "branch or worktree
  already exists: stop that item" rule (`forge/skills/factory/SKILL.md` step 5) already keeps
  them from clobbering the same item; nothing more is promised.
- Any change to the merge, approver or guard path.

## What the code already does

- `forge/workflows/factory-run.js:270` runs all items through one `pipeline()`; the design spec
  (`docs/specs/2026-11-19-factory-design.md:21,256`) defines that as concurrent, capped by the
  workflow runtime.
- `runItem` holds all per-item state in locals (`round`, `pr_url`, `current`, `v`); module-level
  `const`s are immutable. Body files are keyed by worktree name (`factory-run.js:137`); branch and
  worktree are keyed by the Linear id (`SKILL.md` step 5).
- Gap: the test harness `pipeline` stub (`test/factory.test.mjs:50-58`) runs items strictly in
  sequence, and no test drives two Linear items through one run. So concurrency isolation is
  unproven. README and the skill show only single-id Linear forms.

Expected outcome: no production code change in `factory-run.js`. If a new test exposes a
cross-item collision, fix it at its root in `factory-run.js` and keep the test.

## Behaviour

1. `/factory` in Linear mode accepts any number of items in one invocation, in any mix of the
   accepted forms (`ENG-1`, `eng-1`, bare `1`, Linear URL, quoted feature text).
2. Items that normalise to the same Linear id are run once; the duplicate is reported as skipped
   (`duplicate of ENG-1`), not as a branch/worktree-exists error.
3. All accepted items are passed in one `items` array to one `forge:factory-run` call and run
   concurrently.
4. Each item uses only its own id, branch, worktree, body files and labels. A blocked, rejected
   or needs-human item does not stop or alter any other item.
5. The returned table has one row per item, in input order.

## Acceptance criteria

- AC1: With a concurrent `pipeline` stub, two Linear items `ENG-1` and `ENG-2` both reach
  `factory:merged`; `result` is in input order (`ENG-1`, `ENG-2`).
- AC2: The run interleaves: at least one `ENG-2` agent call is recorded before the last `ENG-1`
  agent call (proves the stub actually ran them concurrently, so AC3 is meaningful).
- AC3: Every agent call labelled `…#ENG-1` has a prompt that does not contain `ENG-2`,
  `eng-2`, or ENG-2's worktree path, and vice versa. Each item's `--body-file` paths are under
  its own worktree name (`r-factory-eng-1-<step>.md` vs `r-factory-eng-2-<step>.md`).
- AC4: With the concurrent stub, when `ENG-1`'s security review blocks every round, `ENG-1`
  ends `factory:blocked` and `ENG-2` still ends `factory:merged`; no `ops:blocked#ENG-2` call is
  made.
- AC5: `forge/skills/factory/SKILL.md` step 1 (Linear mode) states that several items may be
  given in one invocation and run concurrently, and that ids normalising to the same id run once.
- AC6: `README.md` "Factory issue provider" shows a multi-id example (e.g. `/factory ENG-1 ENG-2`)
  and says the issues run concurrently, one worktree each.
- AC7: `make verify` is green with `0 failed`. No plugin version bump.

## Tests to write (first, red before any doc/code change where applicable)

In `test/factory.test.mjs`:

- Extend `run()` with a `concurrent` option: when true, `pipeline` runs every item at once
  (`Promise.all` over items, each item through its stages) and `agent` yields one macrotask
  (`await new Promise(r => setImmediate(r))`) before returning, so items interleave. Default
  stays sequential so existing tests are unchanged.
- `L6 two linear items run concurrently and stay isolated` — covers AC1, AC2, AC3.
- `L7 one linear item blocking does not affect another running concurrently` — covers AC4.

In `test/test_factory.sh` (skill/README text assertions):

- `assert_contains` that `SKILL.md` mentions running several Linear items concurrently (AC5),
  e.g. the phrase `run concurrently`.
- `assert_contains` that `README.md` contains a multi-id Linear example such as
  `/factory ENG-1 ENG-2` (AC6).

## Files likely touched

- `test/factory.test.mjs` — concurrent harness option, tests L6 and L7.
- `test/test_factory.sh` — two text assertions.
- `forge/skills/factory/SKILL.md` — step 1 Linear bullet: multiple items, concurrency, dedupe.
- `README.md` — "Factory issue provider" paragraph (and, if it reads better, the `/factory` row
  in the commands table) with the multi-id example.
- `forge/workflows/factory-run.js` — only if L6/L7 expose a collision.
