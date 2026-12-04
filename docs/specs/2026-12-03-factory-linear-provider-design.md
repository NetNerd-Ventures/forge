# Factory issue provider (GitHub or Linear) — design

**Date:** 2026-12-03 · **Status:** draft, awaiting Andy's approval · **Home:** forge plugin
**Builds on:** `docs/specs/2026-11-19-factory-design.md`

## Intent

`/factory` reads, creates and tracks its work items as GitHub issues. Andy wants the item
source to be configurable per repo, with Linear as the second option: work items are created
in Linear, `/factory` is invoked with a Linear issue reference or with feature text (which
creates the Linear issue first), and the factory tracks progress on the Linear issue the same
way it does on a GitHub issue today. Code, branches, PRs, CI and merge stay on GitHub in both
modes.

## Goals

- A repo chooses its provider in `.forge/config.json`; no setting means GitHub, unchanged.
- Linear mode: `/factory ENG-123`, `/factory 123` (team key from config), a Linear issue URL,
  or `"quoted feature text"` (creates a Linear issue in the configured team).
- Full parity of tracking (Andy's choice, option 1): the same 12 `factory:*` labels and the
  same per-stage comments live on the Linear issue; the issue is closed on merge;
  `/factory status` and `/factory cleanup` read Linear.
- The untrusted-author check has a Linear equivalent.
- GitHub mode behaves exactly as today (existing tests keep passing unchanged, apart from the
  mechanical rename of the item id described below).

## Non-goals

- Other providers (Jira, ClickUp, …). Two providers, no plugin interface.
- Two-way sync between GitHub issues and Linear, or migrating existing issues.
- Using Linear's GitHub integration for status moves. It may also be enabled; the factory
  neither needs nor fights it (see Close).
- Mapping factory stages onto Linear workflow states (other than "completed" on close).

## Anti-goals

- The Linear API key appearing in a command line, a prompt, a log, a comment or a test
  fixture.
- Linear issue text gaining any path to instructions that GitHub issue text lacks: it is
  fenced and escaped exactly like GitHub issue text, and free text reaches Linear only
  through a body file.
- A regression in GitHub mode.

## Constraints

- Ops agents run commands as single standalone commands (no pipes, chaining, `$(...)`,
  redirects); the Linear CLI must fit that form.
- Plugin code has no npm dependencies; Node 22 is available (the workflow and
  `test/factory.test.mjs` already rely on it).
- The guard's factory-merge exception (`forge/lib/guardrules.sh` `_forge_is_factory_merge`)
  already accepts `factory/eng-123-slug`; no guard change.
- Bash sandbox is currently off. If it is turned back on, `api.linear.app` must be allowed
  for `node`; only `gh` and bare `git push` escape it today. Documented, not solved here.

## Approaches

1. **Linear CLI script in the plugin (chosen).** `forge/scripts/linear.mjs`: Node built-in
   `fetch` against Linear's GraphQL API, subcommands mirroring the `gh issue` calls, key from
   `LINEAR_API_KEY`. Deterministic, testable offline, fits the existing standalone-command
   ops pattern. Cost: the plugin owns a small API client; each machine needs the env var.
2. **Linear MCP server.** No key handling, but untested whether workflow subagents get MCP
   tools, per-machine OAuth, model-dependent behaviour, not unit-testable. Rejected for an
   auto-merging pipeline.
3. **Third-party Linear CLI.** New per-machine dependency, still needs the key. Strictly
   worse than 1.

Tracking options considered: full mirroring (chosen), Linear's GitHub integration for status
plus outcome comments only, and no tracking in Linear.

## Design

### Configuration

`.forge/config.json`:

```json
{ "factory": { "issues": { "provider": "linear", "team": "ENG" } } }
```

- `provider`: `github` (default when absent) or `linear`. Any other value: stop before any
  item with `unsupported issue provider`.
- `team`: Linear team key, required in Linear mode. Used to create issues, expand bare
  numbers, create labels and scope `status`.
- Not added to `forge_config_validate`'s required keys (optional section).
- Repos without `.forge/config.json` (e.g. non-pipeline repos) are GitHub mode.

### Item id

The workflow's `issue` field changes from an integer to a string id plus a display ref:

| | GitHub | Linear |
|---|---|---|
| `issue` (id) | `"12"` | `"ENG-123"` |
| `ref` (display, prompts) | `#12` | `ENG-123` |
| branch | `factory/12-slug` | `factory/eng-123-slug` |
| worktree | `~/worktrees/<repo>-factory-12` | `~/worktrees/<repo>-factory-eng-123` |

- Validation in the workflow: GitHub `^[0-9]+$`; Linear `^[A-Z][A-Z0-9]*-[0-9]+$`.
  `BRANCH_RE` becomes `^factory\/([0-9]+|[a-z][a-z0-9]*-[0-9]+)-[a-z0-9-]+$`.
- Lowercase id in the branch keeps Linear's own branch-name linking working if the
  integration is on.
- Stage prompts replace `Issue #{{issue}}` / `issue #{{issue}}` with `{{ref}}`.

### `forge/scripts/linear.mjs`

`node <plugin>/scripts/linear.mjs <command> [args]`. Reads `LINEAR_API_KEY` (sent as the
`Authorization` header, never printed); `LINEAR_API_URL` overrides the endpoint for tests.
Prints JSON on stdout; on any error prints a one-line message on stderr (never the key, never
the raw response body if it could echo the request) and exits non-zero.

| Command | Does | Output |
|---|---|---|
| `view <ID>` | issue title, body, url, state type, labels, creator | `{id,title,body,url,state,labels:[…],creator:{active,guest}\|null}` |
| `create --team <KEY> --title <t> --body-file <path>` | `issueCreate` | `{id,url}` |
| `ensure-labels --team <KEY> <name>…` | create team labels that are missing | `{created:[…]}` |
| `label <ID> --add <name> [--remove <name>]` | add one label, remove one | `{labels:[…]}` |
| `comment <ID> --body-file <path>` | `commentCreate` with the file's markdown | `{ok:true}` |
| `close <ID>` | move to the team's first workflow state of type `completed` | `{state}` |
| `list --team <KEY> --label <name>` | issues with that label | array shaped like the `gh issue list --json` output the status dashboard already uses (`number`→`id`, plus `title,labels,updatedAt,url,state,closedAt`) |
| `trusted <ID>` | creator exists, `active`, not `guest`; not created by an integration or external user (`botActor`, `externalUserCreator`, `integrationSourceType`, `asksExternalUserRequester`, `sourceComment` all null); every description or title edit in the issue history (`actor` and all `descriptionUpdatedBy`) made by an active, non-guest member of the issue's team (`Team.members`), not an app account (`User.app`), with no edit `botActor` (title edits have `actor` only) | prints `trusted` or `untrusted`, exit 0 either way |

- Free text (title for `create`, all bodies) arrives only via `--title` from the skill
  (not from an ops agent) or `--body-file`; ops agents never put issue text on a command line.
- `--title` for `create` comes from the user's own command-line text, same as `gh issue
  create --title` today.
- Exact GraphQL operations are the builder's call; verify every field against Linear's
  published schema rather than memory (rule: inspect real API shapes first).

### Skill (`forge/skills/factory/SKILL.md`)

- New step after "Repo and base branch": read the provider from `.forge/config.json`. In
  Linear mode, check `team` is set and run `linear.mjs whoami`; if it fails, stop before any
  item and report its stderr line (exit 2 means `LINEAR_API_KEY` is not set; never echo it).
- Item parsing in Linear mode: `ENG-123`, bare `123` → `<team>-123`, a
  `linear.app/<ws>/issue/<ID>/…` URL → `<ID>`, quoted text → `create`. GitHub forms are
  unchanged in GitHub mode; a GitHub-style item in Linear mode (or vice versa) is reported
  and skipped.
- Labels step: Linear mode runs `linear.mjs ensure-labels --team <KEY>` with the 12 names
  instead of 12 `gh label create`.
- Author check: Linear mode uses `linear.mjs trusted <ID>`; `untrusted` skips the item
  unless `--force`, exactly like today. Issues created by integrations (no creator) are
  untrusted.
- Passes to the workflow: `issues: {provider, team, cli}` where `cli` is the absolute path
  of `linear.mjs` in the installed plugin (resolved from the skill's base directory).
- `status`: Linear mode lists each label via `linear.mjs list`; same 7-day filter, same
  dashboard. `cleanup`: issue state and labels come from `linear.mjs view`; PR state still
  from `gh pr list`; relabel to `factory:merged` via `linear.mjs label`.

### Workflow (`forge/workflows/factory-run.js`)

- Validate `args.issues` (`provider` in `github|linear`; Linear needs `team` matching
  `^[A-Z][A-Z0-9]*$` and `cli` matching the existing path regex, absolute, no `..`).
  Missing `args.issues` means GitHub (keeps old callers working).
- One small table of command builders per provider for the four tracker actions the
  workflow issues: add/remove label, comment with body file, close. `labelAction` and the
  close step use it; everything else is unchanged.
- PR body: `Closes #12` (GitHub) / `Fixes ENG-123` (Linear; harmless with or without
  Linear's integration).
- Close: Linear mode always runs `linear.mjs close`. If the integration already closed it,
  moving to a completed state again is a no-op.

### Documentation

- README factory section: provider config, `LINEAR_API_KEY` (name only), team key, the
  sandbox note. `docs/runbooks/factory-rollout.md`: per-machine `LINEAR_API_KEY` setup.
- Plugin version bump (minor) and AGENTS.md layout row for `scripts/linear.mjs`.

## Testing

- `test/linear.test.mjs` (new, offline): runs `linear.mjs` against a local stub GraphQL
  server via `LINEAR_API_URL`; covers each command, missing key, API error, and asserts the
  key never appears in stdout/stderr.
- `test/factory.test.mjs`: existing GitHub scenarios keep passing with string ids; new Linear
  scenarios assert the ops action strings (label, comment, close via `linear.mjs`; branch
  `factory/eng-123-…`; `Fixes ENG-123`) and that invalid `issues` args block.
- `test/test_factory.sh` / `test_skills.sh`: whatever static checks they make on the skill
  and stages still hold.
- Gate: `bash test/run.sh` plus the repo's lint (`make lint json`).
- Live check (post-merge, human): one Linear item on `NetNerd-Ventures/factory-sandbox`
  through to merge.

### Settled after the builder check

- **Feasibility first.** Plan Task 1 is a spike: from a `forge:factory-run`-style workflow
  ops agent, run `node <abs>/linear.mjs` (a `whoami` stub) and confirm it sees
  `LINEAR_API_KEY` and reaches the network. If it cannot, stop and bring the finding back to
  Andy before building further; no fallback is designed up front.
- **One team per repo.** An item whose team prefix is not the configured `team` (e.g.
  `OPS-5` with `team: ENG`) is reported and skipped, like a GitHub-style item in Linear mode.
- **`ensure-labels`:** a label with the exact name already visible to the team (team-level
  or workspace-level) counts as present; only missing names are created, at team level. No
  label groups.
- **Item id types:** the workflow accepts a GitHub id as an integer or a digit string, so
  existing callers and fixtures stay valid.
- **State mapping** for `view` and `list`: `state` is `CLOSED` when the Linear state type
  is `completed` or `canceled`, else `OPEN`; `closedAt` is `completedAt ?? canceledAt`.
- **Trust check scope:** creator plus description and title editors. Amended 2026-12-03 (Andy, after a
  security review): GitHub's creator-only check is safe because only write-access users can
  edit someone else's issue body, but Linear lets guests and other members edit any
  description, and integration-created issues can show an active member as creator. So
  `trusted` also fails when `botActor`, `externalUserCreator`, `integrationSourceType`,
  `asksExternalUserRequester` or `sourceComment` is set, or on any description or title edit (archived
  history included, plus every user in `descriptionUpdatedBy`) by someone who is not an
  active, non-guest member, by an app account (`User.app`), or with a `botActor` on the edit
  (added 2026-12-04 from /second-opinion), or by anyone, creator included, who is not a member
  of the issue's team: team membership stands in for GitHub's write-access check (added
  2026-12-04 after the PR #7 security review; Andy's call). The skill runs `view` before `trusted`, so the text used is the
  text checked.

## Calls I made (Andy to check)

- Config location and shape (`factory.issues.provider/team`).
- `LINEAR_API_KEY` personal key as the auth mechanism.
- Trust = creator is an active, non-guest, non-app member of the issue's team (team scope added 2026-12-04), the issue was not created by an integration or external user (`botActor`, `externalUserCreator`, `integrationSourceType`, `asksExternalUserRequester`, `sourceComment` all null), and every description or title edit (`actor` and every `descriptionUpdatedBy` user) was made by such a member; deleted users may be absent from grouped entries; no creator = untrusted (amended 2026-12-03).
- Labels are created at team level, not workspace level.
- `issue` becomes a string id in the workflow args (mechanical change to GitHub mode too).

## Left to the builder

- GraphQL query shapes and pagination for `list`.
- How `linear.mjs` is split internally; the stub-server mechanics in tests.
