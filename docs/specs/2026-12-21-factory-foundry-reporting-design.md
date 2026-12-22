# /factory reports its runs to Foundry — design

**Date:** 2026-12-21 · **Status:** built on `feat/factory-foundry-reporting`, awaiting Andy's review and a live smoke run · **Home:** forge plugin
**Builds on:** `docs/specs/2026-11-19-factory-design.md`
**Contract:** Foundry `docs/claude-code-reporting.md` (Part 1, "the plugin") and Foundry ADR 0011. Foundry's side is built; this is the plugin's half.

## Intent

A developer runs `/factory` in their own Claude Code, on their own Claude plan. Foundry should
see that run while it happens: who, which machine, which issue, the stage, the tokens used (so
Foundry can price them and count them against its budgets), the changed files and the pull
request. Foundry should also be able to refuse a start (project paused, budget spent) and to
stop a run. Andy decided all of this on 2026-12-18; Foundry shipped its half and the written
contract. Until the plugin reports, Foundry sees these runs only through the `factory:*` label.

## Goals

- A repo turns reporting on in `.forge/config.json`. No setting means no reporting and no
  change to how `/factory` behaves.
- Each GitHub item is one reported run: started before its worktree is made, reported at every
  change of stage, kept alive by a heartbeat while agents work, and finished with its outcome.
- A start Foundry refuses is not started. A stop from Foundry ends the item at its next stage
  boundary and is confirmed with a `stopped` finish.
- Token counts are cumulative per model for the whole run, as the contract asks.
- Reporting never changes what the factory builds, and a Foundry outage in the middle of a run
  never blocks or fails an item.

## Non-goals

- Linear items. Foundry accepts GitHub issues only (ADR 0011); in Linear mode reporting is off.
- Stopping an agent in the middle of a stage. A stop is honoured at the next stage boundary.
- Counting the tokens of the orchestrating conversation (the session that prepares items and
  calls the workflow). Only the workflow's agents are counted, per item.
- The Claude Code mod that shows the floor inside Claude Code (designed in Foundry, separate).

## Anti-goals

- The reporting token in a command line, a prompt, a state file, a log or a test fixture.
- Prompts, replies, file contents, diffs, tool calls or command output leaving the machine.
  A report holds only what the contract lists.
- Issue text or any model-written text interpolated into a command.
- A hook that slows or blocks ordinary work in a repo that does not report.

## Configuration

```json
{ "factory": { "foundry": { "url": "https://foundry.example.com" } } }
```

- `factory.foundry.url`: the Foundry address, `https://host[:port]` with no path. Absent or
  empty: reporting is off.
- `FOUNDRY_REPORTING_TOKEN` (environment, shell profile): the developer's own reporting token,
  minted in Foundry under Settings, Connections. Read from the environment only.
- The Bash sandbox must allow the Foundry host, and `~/worktrees` must be writable (already a
  `/factory` prerequisite).

Reporting is per repo and shared (the setting is committed), so everyone who runs `/factory`
there reports. When it is on and the token is missing or rejected, or Foundry cannot be reached
at the preflight, `/factory` stops before any item and says why: a repo that opted in gets its
pause, budget and stop controls, or no run.

## Parts

### 1. `forge/scripts/foundry.mjs` (Node 22, no dependencies)

Same shape as `linear.mjs`. One line on stdout; errors on stderr as `foundry: <msg>` with the
token redacted. Exit 0 ok, 1 error, 2 `FOUNDRY_REPORTING_TOKEN` not set.

| Command | Request | Prints |
|---|---|---|
| `whoami --url <url>` | `GET /api/v1/claude-code/floor` | `{"ok":true}` |
| `start --url <url> --repo <o/r> --issue <N> --worktree <abs> --branch <b> --base <base>` | `POST /api/v1/claude-code/runs` | `go <run_url>` or `refused <code>: <reason>` (exit 0 for both) |
| `report --worktree <abs> --stage <stage> [--round <n>] [--note <token>] [--pr <url>]` | `POST …/runs/{id}/reports` | `continue`, `stop <code>: <reason>`, `ended` (the run already ended, 409) or `off` (no run for this worktree) |
| `finish --worktree <abs> --outcome completed\|failed\|stopped --stage <stage> [--round <n>] [--note <token>] [--pr <url>]` | `POST …/runs/{id}/finish` | `finished <state>` or `off` |
| `hook` | hook JSON on stdin; see part 2 | nothing; always exit 0 |

Every argument is validated before any request: url (`https://host[:port]`; `http://` only for
`127.0.0.1` and `localhost`), repo (`owner/name`), issue (positive integer), worktree (absolute,
`[A-Za-z0-9/._-]`, no `..`), branch (`factory/…`), base, stage (the contract's nine), round
(1–99), note (`[a-z0-9-]{1,60}`), pr (`https://github.com/<repo>/pull/<n>`, in the run's repo).

**Every POST** carries `Authorization: Bearer <token>`, `Content-Type: application/json` and an
`Idempotency-Key`. A network error or 5xx is retried twice with the same key and body (1 s, 3 s);
each request times out after 10 s. A finish that answers 503 (Foundry cannot price) is retried
the same way.

**State**, under `<worktrees>/.factory-runs/` (the directory beside the worktree, next to
`.factory-bodies/`; `FORGE_FACTORY_RUNS_DIR` overrides it in tests), named after the worktree
(`<repo>-factory-<N>`):

- `<name>.json`: written only by `start`, `report` and `finish`. `{v, url, repo, issue,
  worktree, branch, base, start_key, run_id, run_url, started_ms, interval_s, stage, summary,
  pr}`. Never the token. Written to a temp file and renamed. Mode 0600.
- `<name>.beat`: empty; its mtime is when a report was last sent.
- `<name>.model`: the model id of the agent last seen working on the run (written by `hook`).
- `<name>.usage/<agent_id>.json`: one agent's cumulative usage per model (written by `hook`).

One writer per file, so the CLI and the hooks never overwrite each other.

**start** writes the state file with a fresh `start_key` before the request, so a repeated
`start` for the same worktree reuses the key (Foundry replays its first answer) or, once a
`run_id` is stored, prints `go <run_url>` without a request. A refusal removes the state file.
Body: `repository`, `issue_number`, `machine` (the host name's first label, at most 64
characters), `stage: "intake"`, `summary: "Starting"`.

**report** and **finish** body: `sequence`, `stage`, `summary`, `model` (from `<name>.model`,
when there is one), `usage` (the sum of `<name>.usage/*.json` per model, at most the 8 largest),
`changed_files` (from `git -C <worktree> diff --numstat origin/<base>...HEAD`, at most 300,
binary files as 0/0; omitted if git fails), `pull_request` (once known), and for finish
`outcome`. Nothing else: Foundry refuses unknown fields.

- `sequence` is the number of seconds since `started_ms`, plus one (so it rises without a
  shared counter between the CLI and the hooks), capped at 1,000,000.
- `summary` is composed from the arguments only: the stage's name, ` round <n>` when given, and
  `: <note with dashes as spaces>` when given. For example `Build round 2`, `Approval: ci pass`,
  `Blocked: fix cap reached`. One printable line, at most 200 characters.
- The `Idempotency-Key` is derived from run id, kind and sequence.
- A stage report answered `applied: false` is sent once more after 2.1 s with a new sequence
  (Foundry drops reports closer than 2 s, and a heartbeat may have just gone out).
- `finish` removes the run's state files when Foundry confirms, and on 409 (already ended).

### 2. Heartbeat and token usage: `forge/hooks/scripts/foundry-beat.sh`

Registered for `PostToolUse` (every tool) and `SubagentStop`, both `async`. Plugin hooks also
fire inside subagents, and the hook input names the agent (`agent_id`) and, on `SubagentStop`,
its transcript (`agent_transcript_path`).

The script exits 0 at once unless `~/worktrees/.factory-runs/` holds a run's state file and
`node` is on the PATH; then it hands its stdin to `foundry.mjs hook`. That is this hook's gate
in place of `.forge/config.json`: with no reported run live on the machine it does nothing.

`foundry.mjs hook`:

1. Needs `agent_id`; an event from the main conversation is ignored.
2. Finds the agent's transcript: `agent_transcript_path`, else
   `<dir of transcript_path>/<session_id>/subagents/agent-<agent_id>.jsonl`.
3. Decides which run the agent works on: reads the first user message of the transcript (the
   prompt the workflow gave it; at most the first 256 KiB of the file) and looks for each live
   run's worktree path as a whole token (the next character is not `[A-Za-z0-9._-]`, so
   `…-factory-1` does not match `…-factory-12`). The earliest match wins. No match: exit.
   Every stage prompt therefore names `{{worktree}}` (intake gains a line; a test keeps it so).
4. Writes `<name>.model` from the input's `model`.
5. On `SubagentStop`, or when the run's heartbeat is due (`interval_s` since `<name>.beat`):
   reads the whole transcript and writes `<name>.usage/<agent_id>.json`.
6. When the heartbeat is due: touches `<name>.beat`, then sends one report with the state
   file's stage and summary (`intake` / `Starting` before the first stage report), the summed
   usage, the model and the pull request. One attempt, 5 s. The answer is not acted on: Foundry
   repeats a stop on every report, so the next stage report sees it.

**Reading usage from a transcript.** For every line that parses and has `message.model` (a
string, not `<synthetic>`) and `message.usage`: key it by `message.id`, keep the largest value
of each counter per key (a response is written once per content block), then sum per model:
`input_tokens` + `cache_creation_input_tokens` as input (the contract counts cache writes as
input), `output_tokens` as output, `cache_read_input_tokens` as cached. A model name Foundry's
pattern would refuse is dropped. Claude Code documents the transcript entry format as internal
and subject to change, so this reader is one small tolerant function: a line it does not
understand is skipped, and the worst case is a report with fewer tokens, never a failed run.

### 3. The workflow, `forge/workflows/factory-run.js`

`args.foundry = {cli}` (absent: no reporting). `cli` is validated like `issues.cli`; with the
Linear provider `foundry` is ignored.

- After each stage label is set (`intake`, `design`, `build`, `fix`, `review`, `pr`,
  `approval`), one more ops step runs `node <cli> report --worktree … --stage …` (with
  `--round` in the build loop and `--pr` once the PR URL is known and matches
  `https://github.com/<repo>/pull/<n>`) and returns the line it prints. `stop <code>: <reason>`
  ends the item: it is labelled `factory:blocked` with the reason as its comment, the branch and
  worktree are left as they are, and the finish says `stopped`. Any other answer, a failed step
  included, changes nothing.
- Every item that got as far as its first ops step ends with one `finish`, sent after the last
  label, comment and close:

  | Result | outcome | stage | note |
  |---|---|---|---|
  | `factory:merged` | `completed` | `approval` | `merged` |
  | `factory:rejected` | `completed` | `intake` | `rejected-at-intake` |
  | `factory:needs-human` | `completed` | `needs-human` | `waiting-on-a-person` |
  | `factory:approved-merge` | `completed` | `needs-human` | `merge-refused` |
  | `factory:blocked` | `failed` | `blocked` | `blocked` |
  | stopped from Foundry | `stopped` | the stage it was in | `stopped-from-foundry` |

  The finish is best effort and never changes the item's result.
- The script cannot read a clock (`Date.now()` throws in a workflow), so sequences, keys and
  times all live in the CLI.

### 4. The skill, `forge/skills/factory/SKILL.md`

- New step 2b after the issue provider: read `factory.foundry.url`; validate it; in Linear mode
  say once that reporting is off; set `fcli`; preflight with `whoami` (exit 2: tell the user to
  set `FOUNDRY_REPORTING_TOKEN`, never print it; any other failure: stop before any item).
- Step 5, per item, before `git fetch` and `git worktree add`: `node <fcli> start …`.
  `refused <code>: <reason>`: skip the item, make no worktree, report it as skipped with the
  reason. Any failure: skip the item. If the worktree then cannot be made, `node <fcli> finish
  --worktree … --outcome failed --stage blocked --note not-started`.
- Step 6 passes `foundry: {cli: fcli}`.
- The authorization sentence gains: reporting the run to the Foundry address the repo
  configures.

## Decisions taken where the contract was silent

- **Opt-in per repo, not per machine.** A machine-wide switch would refuse every item in a repo
  Foundry does not know (`unknown_repository`).
- **Fail closed before the run, fail open during it.** See Configuration.
- **A rejected item finishes `completed`.** Intake did its job; nothing failed.
- **The last ops agent's own tokens are not counted** (it is still running when it sends the
  finish), nor is a `SubagentStop` hook that lands after the finish. A few thousand tokens of the
  smallest model per item.
- **Version:** forge 2.1.0.

## Verification

- `test/foundry.test.mjs`: the CLI against a stub server (every command, refusal, stop, retry,
  503 on finish, 409, `applied: false`, argument validation, no token in output or state) and
  the hook (attribution, the `-factory-1` / `-factory-12` boundary, usage from a fixture
  transcript with repeated message ids, the heartbeat interval).
- `test/factory.test.mjs`: with `foundry` args a report follows each stage label and a finish
  ends each item; a stop ends the item as stopped; without `foundry` args nothing changes.
- Checked once against Foundry's own request schemas (`packages/shared/src/api/claude-code.ts`).
- **Not verified here:** a live run. It needs Claude Code with the plugin installed, a Foundry
  with the repository registered, and a reporting token. In particular, that plugin hooks fire
  for workflow agents with `agent_id`, and that their transcripts sit where step 2 expects,
  comes from the Claude Code documentation, not from a run.
