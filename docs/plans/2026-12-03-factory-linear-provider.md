# Factory Issue Provider (GitHub or Linear) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let a repo choose GitHub (default) or Linear as `/factory`'s issue provider, with full label/comment/close parity on Linear.

**Architecture:** A dependency-free Node CLI, `forge/scripts/linear.mjs`, wraps the Linear GraphQL API with subcommands that mirror the `gh issue` calls. The factory skill reads `factory.issues` from `.forge/config.json`, resolves Linear items and passes `args.issues = {provider, team, cli}` to the workflow; `factory-run.js` builds its tracker commands from a per-provider table. PRs, CI and merge stay on GitHub.

**Tech Stack:** Node 22 (`fetch`, `node:util` `parseArgs`, `node:test`, `node:http` for the test stub), plain-JS workflow script, bash test harness, Markdown skill/prompt files.

**Spec:** `docs/specs/2026-12-03-factory-linear-provider-design.md`

## Global Constraints

- Worktree `/Users/andybass/worktrees/forge-factory-linear`, branch `feat/factory-linear`. Commit at every passing gate; never push without Andy's go.
- Every task's gate ends with `make verify` green (`shellcheck` + `jq empty` on every JSON + `bash test/run.sh`, `0 failed`).
- No npm dependencies. No `package.json` changes.
- `LINEAR_API_KEY` is read only from the environment, sent as the `Authorization` header (no `Bearer` prefix), and never printed, logged, put on a command line, or written to a fixture. Tests use the literal fake key `lin_test_SECRET_DO_NOT_PRINT` and assert it never appears in stdout/stderr.
- `LINEAR_API_URL` overrides the endpoint (default `https://api.linear.app/graphql`); used only by tests.
- Linear id regex `^[A-Z][A-Z0-9]*-[0-9]+$`; team key regex `^[A-Z][A-Z0-9]*$`; GitHub id: integer or `^[0-9]+$`.
- Branch regex `^factory\/([0-9]+|[a-z][a-z0-9]*-[0-9]+)-[a-z0-9-]+$`; Linear branch `factory/eng-123-<slug>`, worktree `$HOME/worktrees/<repo-name>-factory-eng-123`.
- PR body opener: GitHub `Closes #12`, Linear `Fixes ENG-123`.
- State mapping: `CLOSED` when Linear state type is `completed` or `canceled`, else `OPEN`; `closedAt = completedAt ?? canceledAt`.
- Trust: creator present, `active`, not `guest`, no integration/external-user creator, and every description edit in history by an active non-guest actor → `trusted`; anything else → `untrusted` (hardened in Task 3b).
- Linear labels: exact-name match on labels visible to the team (team or workspace) counts as present; create missing ones at team level.
- Labels (exact, 12): `factory:intake`, `factory:design`, `factory:build`, `factory:review`, `factory:fix`, `factory:pr`, `factory:approval`, `factory:merged`, `factory:rejected`, `factory:blocked`, `factory:needs-human`, `factory:approved-merge`.
- GitHub mode stays behaviourally identical; all 44 existing `test/factory.test.mjs` tests keep passing.
- Verify every GraphQL field against Linear's published schema (developers.linear.app / the schema introspection) before relying on it; do not write field names from memory.

## Review Focus

- **Linear issue with no description** (`description: null`): `view` returns `body: ""`, and the workflow's `fill()` must not throw `missing var: body`. Test in Task 2 (CLI) and Task 4 (workflow item with `body: ''`).
- **Team with more labels than one page**: `ensure-labels` must page through and not create a duplicate of a `factory:*` label on page 2. Test in Task 3.
- **Linear API failure** (HTTP 429/500, GraphQL `errors`): one-line `linear: …` on stderr, exit 1, no key in output. Test in Task 1.
- **Lower-case or mixed-case id** typed by the user (`eng-123`): the skill upper-cases it; the CLI rejects anything not matching the id regex with a clear message. CLI test in Task 2; skill text in Task 5.
- **Re-applying or removing a label that is already in that state** (re-run after a crash): `label --add` of a present label and `--remove` of an absent label both succeed. Test in Task 3.

---

### Task 1: `linear.mjs` core and feasibility spike

**Files:**
- Create: `forge/scripts/linear.mjs`
- Create: `test/linear.test.mjs`
- Modify: `test/test_factory.sh` (run `node --test test/linear.test.mjs` the same way it runs `factory.test.mjs`)

**Interfaces:**
- Produces: CLI `node forge/scripts/linear.mjs <command> [...]`; exit 0 + JSON on stdout on success; exit 1 + `linear: <msg>` on stderr on API/usage error; exit 2 + `linear: LINEAR_API_KEY is not set` when the key is missing.
- Produces (internal): `gql(operationName, query, variables) -> data`, POSTing `{query, variables, operationName}`. Every request carries a named GraphQL operation; the test stub routes on `operationName`. Names used across tasks: `Viewer`, `Issue`, `Team`, `IssueCreate`, `TeamLabels`, `LabelCreate`, `IssueAddLabel`, `IssueRemoveLabel`, `CommentCreate`, `TeamStates`, `IssueUpdate`, `Issues`.
- Produces (test helper, in `test/linear.test.mjs`): `stub(handlers) -> {url, requests, close()}` (a `node:http` server on port 0; `handlers[operationName](variables) -> {data}|{errors}|{status}`), and `cli(args, {env}) -> {code, stdout, stderr}` run with **async** `execFile` (a sync spawn would block the in-process stub server).
- Command this task: `whoami` → `{"ok":true}` (queries `Viewer`; prints nothing about the user).

- [x] **Step 1: Write failing tests** in `test/linear.test.mjs`:
  - `whoami succeeds against the stub`: stub `Viewer` → `{data:{viewer:{id:'u1'}}}`; expect code 0, `JSON.parse(stdout)` deep-equals `{ok:true}`, and the request's `authorization` header equals the fake key.
  - `missing key exits 2`: env without `LINEAR_API_KEY`; code 2, stderr `linear: LINEAR_API_KEY is not set\n`.
  - `HTTP 500 and 429 fail cleanly`: stub `{status:500}` then `{status:429}`; code 1, stderr matches `/^linear: HTTP (500|429)/`.
  - `GraphQL errors fail cleanly`: stub `{errors:[{message:'boom'}]}`; code 1, stderr `linear: boom\n`.
  - `key never printed`: across every case above, neither stdout nor stderr contains `lin_test_SECRET_DO_NOT_PRINT`.
  - `unknown command`: code 1, stderr matches `/^linear: unknown command/`.
- [x] **Step 2: Run** `node --test test/linear.test.mjs`. Expected: FAIL (script missing).
- [x] **Step 3: Implement** `gql`, the key check, error handling and `whoami` in `forge/scripts/linear.mjs` (`parseArgs` from `node:util`; header comment documents `LINEAR_API_KEY`, `LINEAR_API_URL` and every command, following the other `forge/scripts/*` headers).
- [x] **Step 4: Run** `node --test test/linear.test.mjs`. Expected: PASS. Add the harness call to `test/test_factory.sh` (`assert_eq pass … "factory: linear CLI tests pass (node --test test/linear.test.mjs)"`, same node-absent skip as the existing block).
- [x] **Step 5: Feasibility spike.** First run `[ -n "$LINEAR_API_KEY" ] && echo set || echo unset` in the main session. If `unset`, stop and ask Andy to set it (do not proceed past this task). If `set`, dispatch one subagent (closest available proxy for a workflow ops agent) with the instruction: "Run `node /Users/andybass/worktrees/forge-factory-linear/forge/scripts/linear.mjs whoami` as a single standalone command and report its exact stdout, stderr and exit code." Expected: `{"ok":true}`, exit 0. If it fails (env not inherited, command denied, network blocked), **stop and report to Andy verbatim**; the spec has no fallback.
- [x] **Step 6: Gate** `make verify` → `0 failed`.
- [x] **Step 7: Commit** `feat(factory): linear.mjs core with whoami`.

### Task 2: `linear.mjs` read commands — `view`, `trusted`

**Files:**
- Modify: `forge/scripts/linear.mjs`
- Test: `test/linear.test.mjs`

**Interfaces:**
- Consumes: Task 1 `gql`, `stub`, `cli`.
- Produces: `view <ID>` → `{id, title, body, url, state, closedAt, labels: [name…], creator: {active, guest} | null}` (`state` and `closedAt` per the Global Constraints mapping; `body` is `""` when the description is null). `trusted <ID>` → stdout `trusted` or `untrusted`, exit 0 either way.
- Produces (internal): `assertId(id)` → throws `invalid issue id: <id>` (exit 1) unless the Linear id regex matches.

- [x] **Step 1: Write failing tests:**
  - `view maps an issue`: stub `Issue` with identifier `ENG-123`, title `T`, description `D`, state type `started`, two labels, creator `{active:true, guest:false}`; expect `{id:'ENG-123', title:'T', body:'D', url, state:'OPEN', closedAt:null, labels:['factory:build','bug'], creator:{active:true,guest:false}}`.
  - `view with null description returns empty body`: `body === ''`.
  - `view maps completed and canceled to CLOSED`: state type `completed` with `completedAt: X` → `state:'CLOSED', closedAt:X`; type `canceled` with `canceledAt: Y` → `CLOSED, Y`.
  - `view rejects a malformed id`: `view eng-123`, `view 123`, `view ENG-12a` → code 1, stderr `linear: invalid issue id: …`, and the stub received no request.
  - `trusted`: creator active non-guest → `trusted`; guest → `untrusted`; inactive → `untrusted`; creator null → `untrusted`; all exit 0.
- [x] **Step 2: Run** `node --test test/linear.test.mjs`. Expected: new tests FAIL.
- [x] **Step 3: Implement** `view` and `trusted` (both use the `Issue` operation; `issue(id:)` accepts the identifier).
- [x] **Step 4: Run** `node --test test/linear.test.mjs`. Expected: PASS.
- [x] **Step 5: Gate** `make verify` → `0 failed`.
- [x] **Step 6: Commit** `feat(factory): linear.mjs view and trusted`.

### Task 3: `linear.mjs` write and list commands

**Files:**
- Modify: `forge/scripts/linear.mjs`
- Test: `test/linear.test.mjs`

**Interfaces:**
- Consumes: Tasks 1–2 (`gql`, `assertId`, the state mapping).
- Produces:
  - `create --team <KEY> --title <t> --body-file <path>` → `{id, url}`.
  - `ensure-labels --team <KEY> <name>…` → `{created: [name…]}` (pages `TeamLabels` to the end).
  - `label <ID> --add <name> [--remove <name>]` → `{labels: [name…]}` (idempotent both ways; the label is resolved by exact name among labels visible to the issue's team; a missing label is an error `label not found: <name>`).
  - `comment <ID> --body-file <path>` → `{ok:true}`.
  - `close <ID>` → `{state: <name of the state moved to>}` (team's first state of type `completed`, lowest `position`).
  - `list --team <KEY> --label <name>` → array of `{number: <identifier>, title, labels: [{name}], updatedAt, url, state, closedAt}` (gh-compatible field names for the status dashboard; pages to the end).
- Body files: `lstat` first; a symlink → error `body file is a symlink`; read UTF-8 verbatim.
- Team key validated with the team regex; label names with `^[a-z0-9:_-]+$`.

- [x] **Step 1: Write failing tests:**
  - `create sends title and body file`: stub `Team` (key → id) + `IssueCreate`; assert the request variables carry title `T` and description equal to the file's contents; output `{id:'ENG-9', url}`.
  - `ensure-labels pages and creates only missing`: `TeamLabels` page 1 (`hasNextPage:true`) has `bug`, page 2 has `factory:intake`; call with `factory:intake factory:design` → `{created:['factory:design']}`, exactly one `LabelCreate` request, with the team id.
  - `ensure-labels treats a workspace label as present`: workspace-level `factory:intake` (no team) on the list → not created.
  - `label add and remove`: issue has `factory:intake`; `--add factory:design --remove factory:intake` → one add and one remove request; output labels `['factory:design']`.
  - `label is idempotent`: `--add` a present label and `--remove` an absent label → code 0, no mutation requests sent.
  - `comment posts the body file`: `CommentCreate` variables `body` equals file contents including `<`/`>` characters.
  - `body file symlink is refused`: code 1, stderr `linear: body file is a symlink`, no request.
  - `close picks the completed state`: `TeamStates` returns `started`(pos 1), `completed` "Done"(pos 3), `completed` "Shipped"(pos 2), `canceled`(pos 4) → `IssueUpdate` with the "Shipped" state id; output `{state:'Shipped'}`.
  - `list pages and maps state`: two pages; output length = sum; a `completed` issue has `state:'CLOSED'` and `closedAt` = `completedAt`; `number` is the identifier.
- [x] **Step 2: Run** `node --test test/linear.test.mjs`. Expected: new tests FAIL.
- [x] **Step 3: Implement** the six commands.
- [x] **Step 4: Run** `node --test test/linear.test.mjs`. Expected: PASS.
- [x] **Step 5: Gate** `make verify` → `0 failed`.
- [x] **Step 6: Commit** `feat(factory): linear.mjs create, labels, comment, close, list`.

### Task 3b: Harden `trusted` against description edits and integration creators

Added 2026-12-03 after a security review of Task 2; Andy chose to harden.

**Files:**
- Modify: `forge/scripts/linear.mjs`
- Test: `test/linear.test.mjs`

**Interfaces:**
- Consumes: Task 2 `trusted`, `fetchIssue`; Task 1 `stub`, `cli`.
- Produces: `trusted <ID>` keeps its output contract (`trusted`/`untrusted`, exit 0 either way) with the stricter rule from Global Constraints. The history check uses its own named operation, `IssueHistory`, paged to the end.

- [x] **Step 1: Verify the schema** by read-only introspection: the issue fields that mark an integration or external-user creator, the issue-history connection, and the history-entry fields that flag a description change and name its actor. Record the names in the task report.
- [x] **Step 2: Write failing tests:** an integration-created issue → `untrusted`. An external-user-created issue → `untrusted`. A description edit by a guest, by an inactive user, or with a null actor → `untrusted`. A description edit by an active member → `trusted`. A non-description history entry by a guest → `trusted`. A history list spanning two pages with the bad edit on page 2 → `untrusted`. The fake key never appears in stdout or stderr.
- [x] **Step 3: Run** `node --test test/linear.test.mjs`. Expected: new tests FAIL.
- [x] **Step 4: Implement.**
- [x] **Step 5: Run** `node --test test/linear.test.mjs`. Expected: PASS.
- [x] **Step 6: Gate** `make verify` → `0 failed`.
- [x] **Step 7: Commit** `fix(factory): linear trusted checks description editors and integrations`.

### Task 4: Workflow and stage prompts are provider-aware

**Files:**
- Modify: `forge/workflows/factory-run.js`
- Modify: `forge/skills/factory/stages/{intake,design,build,approver,ops}.md` and any other stage using `{{issue}}`
- Modify: `test/test_factory.sh` (known-vars list: add `ref`, drop `issue` if no prompt uses it any more)
- Test: `test/factory.test.mjs`

**Interfaces:**
- Consumes: Task 3 CLI command shapes (`label`, `comment`, `close`).
- Produces: workflow `args.issues = {provider: 'github'|'linear', team?: string, cli?: string}`; absent → GitHub. Items: `{issue: number|string, …}`. Template var `ref` (`#12` or `ENG-123`) available to every prompt; `out()` returns `issue` as given.
- Tracker table inside the workflow (one entry per provider), each a function returning standalone command text:
  - `label(add, remove|null)`: GitHub → today's `gh issue edit` pair; Linear → `node <cli> label <ID> --add <add> [--remove <remove>]`.
  - `comment(file)`: `gh issue comment <N> --body-file <file>` / `node <cli> comment <ID> --body-file <file>`.
  - `close()`: `gh issue close <N>` / `node <cli> close <ID>`.
  - `closes`: `Closes #<N>` / `Fixes <ID>`.

- [x] **Step 1: Write failing tests** in `test/factory.test.mjs` (extend `run()` with an `issues` option passed through to `args.issues`; add `litem(id='ENG-123')` with branch `factory/eng-123-add-widget`, worktree `/wt/r-factory-eng-123`):
  - `linear item runs end to end`: `issues:{provider:'linear', team:'ENG', cli:'/p/linear.mjs'}`; result label `factory:merged`; `ops:intake#ENG-123` prompt matches `/node \/p\/linear\.mjs label ENG-123 --add factory:intake/` and `/node \/p\/linear\.mjs comment ENG-123 --body-file /`; no ops prompt contains `gh issue`; `ops:close#ENG-123` matches `/node \/p\/linear\.mjs close ENG-123/`; `ops:pr#ENG-123` comment text starts `Fixes ENG-123.`; the intake agent prompt contains `ENG-123` and not `#ENG-123`.
  - `linear label swap removes the previous label`: the design-stage ops prompt matches `--add factory:design --remove factory:intake`.
  - `linear item with empty body runs`: `body: ''` → no `missing var` error, label `factory:merged`.
  - `invalid issues args block`: provider `jira`; Linear without team; team `eng`; cli `relative/linear.mjs`; cli containing `..`; Linear item id `eng-123`; GitHub item id `ENG-1` → each `factory:blocked` with no agent calls (assert `calls.length === 0`).
  - `github string id is accepted`: `item('12')` with `issue:'12'` → `factory:merged`, ops prompts still use `gh issue edit 12`.
  - Existing 44 tests unchanged and passing (`issues` absent).
- [x] **Step 2: Run** `node --test test/factory.test.mjs`. Expected: new tests FAIL, old PASS.
- [x] **Step 3: Implement** in `factory-run.js`: `args.issues` validation (cli absolute, matches `WORKTREE_RE`, no `..`), per-item id validation by provider, new `BRANCH_RE`, `ref` in `v`, the tracker table used by `labelAction`, the close step and the PR text. Replace `Issue #{{issue}}`/`issue #{{issue}}` with `{{ref}}` in the stage prompts.
- [x] **Step 4: Run** `node --test test/factory.test.mjs` then `bash test/run.sh 2>&1 | tail -3`. Expected: all PASS; `0 failed`.
- [x] **Step 5: Gate** `make verify` → `0 failed`.
- [x] **Step 6: Commit** `feat(factory): provider-aware tracker commands in factory-run`.

### Task 5: Skill reads the provider and drives Linear

**Files:**
- Modify: `forge/skills/factory/SKILL.md`
- Modify: `test/test_factory.sh` (static assertions on the skill text)

**Interfaces:**
- Consumes: Task 3 CLI; Task 4 `args.issues` and string ids.
- Produces: skill behaviour per spec sections "Configuration" and "Skill".

- [x] **Step 1: Write failing assertions** in `test/test_factory.sh` (`assert_contains "$S" …`): `factory.issues.provider`, `LINEAR_API_KEY`, `linear.mjs whoami`, `linear.mjs ensure-labels`, `linear.mjs trusted`, `linear.mjs create`, `linear.mjs list`, `issues: {provider`. Also `assert_eq "" "$(grep -n 'echo \$LINEAR_API_KEY\|printenv LINEAR' forge/skills/factory/SKILL.md)" "factory skill never prints the Linear key"`.
- [x] **Step 2: Run** `bash test/run.sh 2>&1 | grep -E 'FAIL|failed'`. Expected: the new assertions fail.
- [x] **Step 3: Edit `SKILL.md`:**
  - New step "Issue provider" after step 2: `jq -r '.factory.issues.provider // "github"' .forge/config.json` (missing file → `github`); `team` via `.factory.issues.team`; unknown provider or Linear without a valid team → stop before any item. Linear preflight: `[ -n "$LINEAR_API_KEY" ]` (never echo), then `node <skill-dir>/../../scripts/linear.mjs whoami` must print `{"ok":true}`; resolve `cli` to that absolute path.
  - Step 1 item forms in Linear mode: `ENG-123`, any-case input upper-cased, bare `123` → `<TEAM>-123`, `https://linear.app/<ws>/issue/<ID>/…` → `<ID>`; wrong-provider or wrong-team items reported and skipped.
  - Step 4 labels: Linear runs one `linear.mjs ensure-labels --team <TEAM>` with all 12 names.
  - Step 5 items: feature text → write the text to `$HOME/worktrees/.factory-bodies/<repo-name>-create-<n>.md` with the Write tool, then `linear.mjs create --team <TEAM> --title <short title> --body-file <path>`; existing issue → `linear.mjs view <ID>`; author check → `linear.mjs trusted <ID>`. Slug, branch (`factory/<id lower-cased>-<slug>`) and worktree (`…-factory-<id lower-cased>`) as in the spec.
  - Step 6 args: add `issues: {provider, team, cli}`; `issue` is the Linear id string or the GitHub integer.
  - `status`: Linear lists each label via `linear.mjs list --team <TEAM> --label <label>`. `cleanup`: Linear takes the issue id from the worktree name (upper-cased), state and labels from `linear.mjs view`, relabels via `linear.mjs label <ID> --add factory:merged --remove <previous>`; PR state still from `gh pr list`.
  - Keep the "Command form" rule: every `node …/linear.mjs` call standalone.
- [x] **Step 4: Run** `bash test/run.sh 2>&1 | tail -3`. Expected: `0 failed`.
- [x] **Step 5: Gate** `make verify` → `0 failed`.
- [x] **Step 6: Commit** `feat(factory): skill supports the Linear issue provider`.

### Task 6: Docs, version and project state

**Files:**
- Modify: `README.md` (factory section: provider config, `LINEAR_API_KEY` by name, team key, sandbox note for `api.linear.app`)
- Modify: `docs/runbooks/factory-rollout.md` (per-machine `LINEAR_API_KEY`; the live Linear smoke item)
- Modify: `AGENTS.md` (layout row lists `scripts/linear.mjs`; plugin version)
- Modify: `forge/.claude-plugin/plugin.json` (`1.4.0` → `1.5.0`)
- Modify: `docs/plans/README.md` (row for this plan)
- Modify: `brain/STATE.md` (open thread: branch `feat/factory-linear`, live smoke pending; bump "Last updated")
- Modify: `brain/Project/Session-Log.md` (prepend dated entry: tool, branch, what changed, next)

- [x] **Step 1: Run** `bash test/run.sh 2>&1 | grep -iE 'docs|version|manifest' | tail -5` to see which doc/manifest checks apply before editing.
- [x] **Step 2: Make the edits above.**
- [x] **Step 3: Gate** `make verify` → `0 failed`, and `grep -rn 'LINEAR_API_KEY' README.md docs/runbooks/factory-rollout.md` shows the name only, no value.
- [x] **Step 4: Commit** `docs(factory): Linear provider setup; forge 1.5.0`.

## Post-merge verification (Andy)

- Set `LINEAR_API_KEY` on the machine; add `"factory": {"issues": {"provider": "linear", "team": "<KEY>"}}` to `NetNerd-Ventures/factory-sandbox`'s `.forge/config.json`.
- Run `/forge:factory "<small feature>"` there: a Linear issue is created, carries the `factory:*` labels and stage comments, its PR body starts `Fixes <ID>`, and it ends closed with `factory:merged`.
- An issue whose trusted creator edited its own description must come back `trusted` (`node <cli> trusted <ID>`). If `untrusted`, `descriptionUpdatedBy` is not filled on single edits; relax the check to accept an empty list when `actor` is ok.
- `/forge:factory status` and `cleanup` show and clear that item.
