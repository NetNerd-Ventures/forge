# Factory — design

**Date:** 2026-11-19 · **Status:** draft, awaiting Andy's approval · **Home:** forge plugin

## Intent

Andy wants a software factory he can start from Claude Code with one command: hand it a
GitHub issue or a plain-text feature description, and it carries the item from "should we
do this?" through spec, build, multi-angle review, PR and (when the approver allows) merge,
with several items in flight at once and a view of where each one is. It runs from Claude
Code today; Foundry (`js/foundry`, `NetNerd-Ventures/foundry`) is expected to evolve toward
the same stage model later, so the stage definitions must be portable data, not logic buried
in one orchestrator.

## Goals

- `/factory` accepts one or more items: issue numbers, issue URLs, or quoted feature text.
- Fixed stage sequence with a fixed model per stage (table below).
- The five reviews run in parallel; any blocking finding sends the item back to the builder
  with the findings, and the loop repeats until every review passes.
- Each item gets its own git worktree and branch; items run concurrently.
- Status is visible at any time, during and after the run.
- After merge: the issue is updated and closed, and the worktree is removed.

## Non-goals

- Replacing Foundry, or running headless / unattended outside a Claude Code session.
- A bespoke CI system. Forge CI (`gates.yml`, `open-pr.yml`) stays the CI; the factory
  only pushes branches and reads check results.
- Scheduling, queues or cross-session coordination. One `/factory` call = one workflow run.

## Anti-goals (failure even if it "works")

- Routing around a guard denial, ruleset or branch protection to get a merge through.
- An unbounded fix loop that burns tokens on an item that will never pass.
- Stage prompts that only make sense inside this workflow script (blocks the Foundry move).
- Reviews that rubber-stamp: a review with no findings must still say what it checked.

## Approaches considered

| | Approach | Trade-off | Outcome |
|---|---|---|---|
| A | Saved Claude Code workflow (`forge/workflows/factory-run.js`) started by a `/factory` skill | Least new code; deterministic loops, per-agent model, native parallel and `/workflows` progress. Lives only while a session is open; script has no filesystem/shell access, so side effects go through agents | **Chosen by Andy** |
| B | TypeScript runner on the Claude Agent SDK, launched by `/factory` | Headless, own state store and dashboard, closest to Foundry's Temporal stack. 3–5× the code | Rejected for now; revisit if unattended runs are needed before Foundry adopts the model |
| C | One subagent file per stage, orchestrated by the main session | Model decides when to loop and stop: weakest guarantee for "repeat until all reviews pass" | Dropped |

## Decided by Andy

- Approach A, in the forge plugin.
- Stages and models (below), including the risk-based code-review upgrade.
- **Approver may merge automatically** when it decides to (option 3), and the process should
  be as automated as possible. Forge's gh guard rule 6 (merge) is relaxed for `factory/*`
  branches (option a). See *Merge and its current blocks* — the merge is attempted, never forced.
- A sandbox repo is created for a live end-to-end smoke run.
- One new worktree per item; after merge, the issue is updated and the worktree removed.

## Invocation

```
/factory <item> [<item> ...] [--force]
/factory status
/factory cleanup
```

- `<item>` is `#123`, `123`, an issue URL, or `"quoted feature text"`. The current repo is
  the target.
- Feature text becomes a GitHub issue at intake (title + description), so every item has an
  issue from the first stage on. *(Claude's call: one tracking model for both inputs.)*
- For an existing issue, the factory checks the author's repository permission (`admin`,
  `maintain` or `write`); otherwise the item is skipped as untrusted. `--force` overrides
  that check and also proceeds past an intake no-go (recorded on the issue).
- Run the session with cwd = the target repo's main checkout: `gh` and `git push` only
  escape the Bash sandbox from there, and `gh` infers the repo from cwd. Every `gh`,
  `git push` and `git fetch` the factory issues is a standalone, unpiped command.
- `status` and `cleanup` are described under *Status* and *Lifecycle*.

## Stages

| # | Stage | Model | Output |
|---|---|---|---|
| 1 | Intake | Fable | `{go, risk: low\|medium\|high, touches_ui, summary, rationale}` |
| 2 | Design | Opus | Spec: behaviour, acceptance criteria, tests to write, files likely touched |
| 3 | Build | Opus | Commits on the item branch; repo's own gates green |
| 4a | Code review | Haiku; **Sonnet when intake risk = high** | Review result (schema below) |
| 4b | UX review | Sonnet | Review result |
| 4c | UI design review | Haiku | Review result |
| 4d | Security review | Opus | Review result |
| 4e | Scalability review | Opus | Review result |
| 5 | PR | (ops) | Branch pushed, draft PR exists, CI result known |
| 6 | Approver | Opus | `{decision: auto-merge\|human, reasoning}` |
| 7 | Merge + close | (ops) | Merged, issue closed, worktree removed — or labelled and stopped |

"Olympus" in the original request is read as Opus. Only *high* risk upgrades the code review
*(Claude's call; Andy said "higher-risk")*.

**Intake no-go** stops the item: Fable's rationale is posted to the issue, label
`factory:rejected`. `--force` overrides.

**Design** commits the spec on the item branch at `docs/specs/factory-<issue>-<slug>.md` and
posts a summary to the issue *(Claude's call)*. The spec's acceptance criteria and test list
are the contract the reviewers check against.

**Build** follows the target repo's `AGENTS.md`, writes tests first (Superpowers TDD), and
runs the repo's own test/lint/typecheck commands before handing off. The build returns
`{ok, summary, failing_command}`; `ok: false` (or no result) counts as a failed round with
a blocking finding naming the failing command, and the reviews are skipped that round.

### Reviews

All five run in parallel against the same diff (item branch vs. `origin/<base>`) plus the
spec. Issue and diff text reach the prompts fenced as untrusted data.
Common result schema:

```json
{ "pass": true, "checked": "what was examined",
  "findings": [{ "severity": "blocking|advisory", "file": "...", "line": 0,
                 "issue": "...", "fix": "..." }] }
```

- `pass` = no `blocking` findings. Advisory findings are carried to the PR body, not looped.
- If intake says `touches_ui: false`, UX and UI design reviews are skipped and recorded as
  passed-not-applicable *(Claude's call)*.

### Fix loop

- Any failed review → builder gets every blocking finding from that round, fixes, re-runs
  gates → **all five reviews run again** (a fix for one can break another) *(Claude's call)*.
- **Cap: 3 fix rounds** (so at most 4 review passes). No token or item-count cap beyond the
  workflow's own concurrency limit *(Claude's call)*. After the third failed round the item stops with label
  `factory:blocked` and the outstanding findings posted to the issue *(Claude's call: cost
  bound)*.

### PR

- Push the item branch. "Pipeline repo" uses the guard's own test
  (`forge/hooks/scripts/guard.sh:56`): `.forge/config.json` has `.pipeline.mode`, or
  `.github/workflows/open-pr.yml` exists. In a pipeline repo the guard denies `gh pr create`
  (`forge/lib/guardrules.sh` rule 5), so the PR comes from `open-pr.yml`: if its `on:` has a
  push trigger, wait for the PR to appear; a `workflow_dispatch`-only repo (as in forge
  itself) is unsupported, because forge-ci `open-pr.yml` opens PRs only on push events. Outside the pipeline, the factory
  opens it with `gh pr create --draft`. Any denial → stop the item and report, never work
  around it.
- PR text: link to issue (`Closes #N`), spec path, review summary, advisory findings. When
  the factory opens the PR itself this is the PR body; in pipeline repos `open-pr.yml` writes the
  body, so the factory posts this text as a PR comment (and closes the issue itself).
  Multi-line text (comments, PR body) is written verbatim to a body file under
  `<worktrees>/.factory-bodies/` and passed with `--body-file`; untrusted text appears only
  in the fenced `{{comment}}` payload, never in the ops action instruction.
- After the final passing review, an ops step records the head SHA; the CI wait checks that
  SHA. Wait for the PR's required checks to finish; CI result is an approver input. With no
  required checks configured (for example a repo without rulesets) the approver path ends
  `factory:needs-human`.

### Approver

Inputs: intake result, spec, diff, all review results across rounds, CI result. Output:
`auto-merge` or `human`, with reasoning posted to the PR. A red CI is always `human`.

### Merge and its current blocks

On `auto-merge`, the factory marks the PR ready (`gh pr ready <branch>`), removes the item's
worktree (a worktree holding the local branch would make `--delete-branch` report failure),
then merges with exactly `gh pr merge <branch> --merge --delete-branch --match-head-commit
<sha>`, where `<sha>` is the head the final review round passed on. It then verifies the
merged state with `gh pr view`; only a verified merge is reported as merged. Each op is one
standalone command in its own ops call, and every ops agent returns `{ok, detail, url}`.

**Guard change (Andy, option a):** only forge guard rule 6 (`gh pr merge`) in
`forge/lib/guardrules.sh` gains an exception (`_forge_is_factory_merge`). It is an anchored
whitelist matched against the raw payload (no quote stripping): one standalone, unquoted
`gh pr merge factory/<name>` whose only flags are `--squash`, `--merge`, `--rebase`,
`--delete-branch`, plus a required `--match-head-commit <40-hex sha>`. Separators, `$`, backticks,
quotes, `..` and any other flag fall through to the normal block. There is no exemption for
rule 5 (`gh pr create`; pipeline repos open PRs through `open-pr.yml`) and no
session-branch exemption (subagents share the main session's cwd, so the session branch is
not the item branch). Every other session in a pipeline repo stays blocked exactly as
today. Rules 1–5 and 7–9 are unchanged. Covered by cases in `test/test_guard.sh`. This is
scoping, not authentication: anyone can name a `factory/*` branch in a standalone merge
command, so the real gates are the Approver, GitHub's required checks and the SHA pin.
Takes effect when Andy releases the plugin version that contains it.

Blocks that remain outside this change and are **Andy's to lift** (the agent must not edit
them):

1. Andy's global `CLAUDE.md` ship rule: no merge without his go for that PR (scoped for
   `factory/*` branches by Andy's `/factory` exception).
2. Branch rulesets that require an approving review (a bot cannot approve its own PR).
3. Andy's user-level `autonomy-guard` hook (outside forge), which denies a Bash command
   containing a PR-merge invocation unless it is scoped; it must also accept
   `--match-head-commit <sha>` (a separate out-of-repo patch). Until then merges are denied
   and the item ends `factory:approved-merge`.
4. `gh` inside the Bash sandbox: its config is unreadable to sandboxed commands, but
   `gh`, `git push` and `git fetch` run outside the sandbox when issued as standalone,
   unpiped commands from the target repo's main checkout (see *Invocation*).

When a merge is still refused for any reason: label `factory:approved-merge`, post the
approver's reasoning, stop. No retry, no workaround. The factory needs no change once Andy
lifts them. Recorded as ADR `brain/Decisions/2026-11-19-factory-auto-merge.md`.

**Remote authorization:** invoking `/factory` authorizes, for its own items only: creating
issues, labels and comments; pushing `factory/*` branches; opening, readying and merging
their PRs; closing the issue; deleting the merged branch.
Nothing else remote (no ruleset, secret, release, deploy or migration actions).

On `human`: label `factory:needs-human`, stop.

## Status

- **Labels on the issue** are the durable status, one at a time:
  `factory:intake`, `factory:design`, `factory:build`, `factory:review`, `factory:fix`,
  `factory:pr`, `factory:approval`, `factory:merged`, plus terminal
  `factory:rejected`, `factory:blocked`, `factory:needs-human`, `factory:approved-merge`.
  Each stage transition also posts a short issue comment (stage, model, outcome, round).
- **Live:** `/workflows` shows the running pipeline per item for free.
- **`/factory status`** lists every open issue with a `factory:*` label in the current repo
  and publishes/updates a private Artifact dashboard page (item, stage, round, last update,
  PR link). *(Claude's call: GitHub is the store, so Foundry can read the same labels later.)*

## Lifecycle

- **Start:** the skill (main session, before calling the workflow) resolves each item,
  creates issues for feature text, and creates one worktree per item at
  `~/worktrees/<repo>-factory-<issue>` on branch `factory/<issue>-<slug>` from the repo's
  integration branch (`AGENTS.md`, else `.forge/config.json` `branches.integration`, else the
  remote default). Worktree paths are passed to the workflow in `args`.
- Every build/fix agent works in its item's worktree (not workflow `isolation: 'worktree'`,
  which is per-agent and would lose the branch between rounds).
- **After merge:** the worktree is already removed (before the merge); comment on the issue
  and ensure it is closed. The remote branch is deleted by `--delete-branch`; cleanup never
  runs `git branch -D`, so stale local `factory/*` branches may remain and can be pruned
  by hand.
- Worktree paths are passed as absolute expanded paths and validated (`^[A-Za-z0-9/._-]+$`,
  no `..`); branches must match `^factory/[0-9]+-[a-z0-9-]+$`. A mismatch blocks the item.
- **Items that stop** (blocked, needs-human, approved-merge) keep their worktree.
  `/factory cleanup` removes worktrees whose PR has since merged or whose issue is closed,
  and updates those issues to `factory:merged`.

## Structure

```
forge/skills/factory/SKILL.md        /factory entry: parse args, set up items, call Workflow, status, cleanup
forge/skills/factory/stages/*.md     one prompt per stage (intake, design, build, review-*, approver)
forge/skills/factory/stages/models.json   stage → model map, incl. the risk upgrade rule
forge/workflows/factory-run.js           orchestration only: pipeline over items, parallel reviews, loop, cap
forge/commands/factory.md            only if forge's command convention requires it alongside the skill
```

- Plugins ship saved workflows from a root `workflows/` directory with no manifest key
  (precedent: the claude-security plugin's `workflows/scan.js`, invoked as
  `Workflow(claude-security:scan)`). Ours is invoked as `forge:factory-run`.
- The skill reads `stages/*` and passes prompts + model map to the workflow via `args`, so the
  script holds control flow only. Foundry can later load the same files.
- The workflow script has no filesystem, shell, or clock. All git/GitHub side effects
  (labels, comments, push, merge, cleanup) are done by small Haiku "ops" agent calls inside the
  workflow, each with a narrow prompt and a structured result.
- Items run through one `pipeline()`; workflow concurrency caps how many agents run at once.

## Constraints

- forge's test harness is dependency-free bash (`make verify`: shellcheck, `jq empty`,
  `test/run.sh`). `test/test_docs.sh` requires README to document every skill/command.
  Do not bump the plugin version in this change.
- Agents never read `.env*`; ports and databases come from each worktree's env files.
- Subagents load Andy's global CLAUDE.md; stage prompts must not contradict it except where
  this design says the factory attempts a merge.
- Workflow `opts.model` values must be accepted by the runtime. The plan's first task is a
  tiny probe workflow that spawns one agent per model (`fable`, `opus`, `sonnet`, `haiku`)
  and checks each answers; if any is refused, stop and ask Andy before building on it.
- Keep the loop/cap/skip logic in plain functions inside `factory.js` so they can be checked
  without live agents where node is available.

## Acceptance

- `make verify` green (`0 failed`), including the new guard tests, README coverage of the
  skill/command, and shape tests for `stages/models.json`.
- Model probe passes for all four models.
- **Live smoke run (Andy approved the cost):** create private repo
  `NetNerd-Ventures/factory-sandbox` *(Claude's call on the name)* on the forge-ci pipeline
  (`.forge/config.json` with `pipeline.mode`, `gates.yml` and `open-pr.yml` callers,
  `auto-merge: false`), with a tiny app and test suite. Run `/factory` on one trivial issue
  and one quoted feature text concurrently. Pass = both reach `factory:merged` or a
  correct terminal label (`factory:approved-merge` while Andy's CLAUDE.md/ruleset blocks
  stand), every stage comment present, worktrees removed for merged items. The smoke run
  needs the guard change installed locally, so it runs after Andy installs the new version.

## Left to the builder

- Exact stage prompt wording; how the diff and spec are handed to reviewers.
- How `factory.js` is verified given a bash-only harness (e.g. `node --check` if node is
  present, plus bash tests over the skill's argument parsing and `models.json` shape).
- Dashboard page layout.
- Slug derivation and label colours.
