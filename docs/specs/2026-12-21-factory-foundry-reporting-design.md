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

- Stopping an agent in the middle of a stage. A stop is honoured at the next stage boundary.
- Counting the tokens of the orchestrating conversation (the session that prepares items and
  calls the workflow). Only the workflow's agents are counted, per item.
- The Claude Code mod that shows the floor inside Claude Code (designed in Foundry, separate).

## Anti-goals

- The reporting token in a command line, a prompt, a state file, a log or a test fixture.
- The token sent to an address only the repo names.
- Text a person typed in Foundry (a stop's reason, a refusal's) reaching an agent.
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
- `FOUNDRY_URL` (environment, beside the token): the only address the token is sent to. The
  config is committed, so a branch or a pull request can change its url; without this check it
  could point another developer's token at any host. The two must be equal, character for
  character, or no request is made.
- The Bash sandbox must allow the Foundry host, and `~/worktrees` must be writable (already a
  `/factory` prerequisite).

Reporting is per repo and shared (the setting is committed), so everyone who runs `/factory`
there reports. When it is on and the token or `FOUNDRY_URL` is missing or wrong, or Foundry cannot be
reached at the preflight, `/factory` stops before any item and says why: a repo that opted in gets its
pause, budget and stop controls, or no run.

## Parts

### 1. `forge/scripts/foundry.mjs` (Node 22, no dependencies)

Same shape as `linear.mjs`. One line on stdout; errors on stderr as `foundry: <msg>` with the
token redacted. Exit 0 ok, 1 error, 2 `FOUNDRY_REPORTING_TOKEN` or `FOUNDRY_URL` not set.

| Command | Request | Prints |
|---|---|---|
| `whoami --url <url>` | `GET /api/v1/claude-code/floor` | `{"ok":true}` |
| `start --url <url> --repo <o/r> --issue <N|TEAM-N> --worktree <abs> --branch <b> --base <base>` | `POST /api/v1/claude-code/runs` | `go <run_url>` or `refused <code>: <fixed text>` (exit 0 for both) |
| `report --worktree <abs> --stage <stage> [--round <n>] [--note <token>] [--pr <url>]` | `POST …/runs/{id}/reports` | `continue`, `stop <code>`, `ended` (the run already ended, 409) or `off` (no run for this worktree) |
| `finish --worktree <abs> --outcome completed\|failed\|stopped --stage <stage> [--round <n>] [--note <token>] [--pr <url>]` | `POST …/runs/{id}/finish` | `finished <state>` (`finished ended` on 409) or `off` |
| `hook` | hook JSON on stdin; see part 2 | nothing; always exit 0 |

Every argument is validated before any request: url (`https://host[:port]`; `http://` only for
`127.0.0.1` and `localhost`), repo (`owner/name`), issue (positive integer), worktree (absolute,
`[A-Za-z0-9/._-]`, no `..`), branch (`factory/…`), base, stage (the contract's nine), round
(1–99), note (`[a-z0-9-]{1,60}`), pr (`https://github.com/<repo>/pull/<n>`, in the run's repo).

**Where the token goes.** Before every request the target url (`--url` for `whoami` and `start`,
the state file's for `report`, `finish` and `hook`) must equal `FOUNDRY_URL`. If not, a command
exits 1 with both addresses and changes no state; the hook records usage and sends nothing. A
changed state file therefore cannot redirect the token. Redirects are not followed.

**What is printed.** Agents read stdout, so it holds the plugin's own words only. A stop prints one
of the contract's eight codes (anything else reads as `stop_requested`). A refusal prints its code
with a fixed sentence per code (`refused unknown: Foundry refused the start.` for any other). The
server's run url is printed if it is a plain url, else one is built from the url and run id.

**Every POST** carries `Authorization: Bearer <token>`, `Content-Type: application/json` and an
`Idempotency-Key` that ends in a short hash of the body, because Foundry refuses a key it has seen
with another body. A network error or 5xx is retried twice with the same key and body (1 s, 3 s);
each request times out after 10 s. A finish that answers 503 (Foundry cannot price) is retried
the same way. A 409 has three meanings, told apart by its `detail`: the first try is "still in
progress" (retried), the key was used for a "different request" (an error), otherwise the run has
ended.

**State**, under `<worktrees>/.factory-runs/` (the directory beside the worktree, next to
`.factory-bodies/`; `FORGE_FACTORY_RUNS_DIR` overrides it in tests), named after the worktree
(`<repo>-factory-<N>`):

- `<name>.json`: written only by `start`, `report` and `finish`. `{v, url, repo, issue,
  worktree, branch, base, start_key, run_id, run_url, started_ms, interval_s, stage, summary,
  pr}`. Never the token. Written to a temp file and renamed. Mode 0600.
- `<name>.beat`: empty; its mtime is when a report was last sent (`start` sets it too, so the first
  heartbeat waits one interval).
- `<name>.model`: the model id of the agent last seen working on the run (written by `hook`).
- `<name>.usage/<agent_id>.json`: one agent's cumulative usage per model (written by `hook`).

One writer per file (`.beat` holds no data, so both touch it), so the CLI and the hooks never
overwrite each other.

**start** writes the state file with a fresh `start_key` before the request, so a repeated
identical `start` reuses the key (Foundry replays its first answer) or, once a `run_id` is stored,
prints `go <run_url>` without a request. A `start` with any other url, repo, issue, branch or base
is a new run. A refusal removes the state file, and so does a 4xx other than 409: Foundry would
replay that error for the same key.
Body: `repository`, `issue_number` (GitHub) or `issue_key` (a Linear id, upper-cased; amended 2026-12-23), `machine` (the host name's first label, at most 64
characters), `stage: "intake"`, `summary: "Starting"`.

**report** and **finish** body: `sequence`, `stage`, `summary`, `model` (from `<name>.model`,
when there is one), `usage` (the sum of `<name>.usage/*.json` per model, at most the 8 largest),
`changed_files` (from `git -C <worktree> diff --numstat --no-renames -z origin/<base>...HEAD`, at
most 300 and fewer if the body would pass 64 KiB, binary files as 0/0, paths the contract refuses
left out; omitted if git fails), `pull_request` (once known), and for finish
`outcome`. Nothing else: Foundry refuses unknown fields.

- `sequence` is the number of seconds since `started_ms`, plus one (so it rises without a
  shared counter between the CLI and the hooks), capped at 1,000,000.
- `summary` is composed from the arguments only: the stage's name, ` round <n>` when given, and
  `: <note with dashes as spaces>` when given. For example `Build round 2`, `Approval: ci pass`,
  `Blocked: fix cap reached`. One printable line, at most 200 characters.
- The `Idempotency-Key` is derived from kind (`report`, `beat` or `finish`), run id, sequence and
  body.
- A stage report answered `applied: false` is sent once more after 2.1 s with a new sequence
  (Foundry drops reports closer than 2 s, and a heartbeat may have just gone out), unless the
  answer is a stop, which is acted on at once.
- `finish` removes the run's state files when Foundry confirms, and on 409 (already ended).

### 2. Heartbeat and token usage: `forge/hooks/scripts/foundry-beat.sh`

Registered for `PostToolUse` (every tool) and `SubagentStop`, both `async`. Plugin hooks also
fire inside subagents, and the hook input names the agent (`agent_id`) and, on `SubagentStop`,
its transcript (`agent_transcript_path`).

The script exits 0 at once unless `~/worktrees/.factory-runs/` holds a run's state file and
`node` is on the PATH; then it hands its stdin to `foundry.mjs hook`. That is this hook's gate
in place of `.forge/config.json`: with no reported run live on the machine it does nothing.

`foundry.mjs hook` first removes the files of any run whose `.json` and `.beat` are both older than
48 hours: a session that died never finishes its run, and its files would start node on every tool
call. (48, because a workflow can wait up to 24 hours for a usage limit to reset.) Then:

1. Needs `agent_id`; an event from the main conversation is ignored.
2. Finds the agent's transcript: `agent_transcript_path`, else
   `<dir of transcript_path>/<session_id>/subagents/agent-<agent_id>.jsonl`, else the same file
   name under `subagents/workflows/*/`.
3. Decides which run the agent works on: reads the first user message of the transcript (the
   prompt the workflow gave it; at most the first 256 KiB of the file) and looks for each live
   run's worktree path as a whole token (the next character is not `[A-Za-z0-9._-]`, so
   `…-factory-1` does not match `…-factory-12`). The earliest match wins. No match: exit.
   Every stage prompt therefore names `{{worktree}}` (intake gains a line; a test keeps it so).
4. Writes `<name>.model` from the input's `model`, without a suffix such as `[1m]`, which
   Foundry's pattern refuses.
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

`args.foundry = {cli}` (absent: no reporting). `cli` is validated like `issues.cli`. Linear items are reported
the same way (amended 2026-12-23; first version ignored `foundry` with Linear).

- After each stage label is set (`intake`, `design`, `build`, `fix`, `review`, `pr`,
  `approval`), one more ops step runs `node <cli> report --worktree … --stage …` (with
  `--round` in the build loop and `--pr` once the PR URL is known and matches
  `https://github.com/<repo>/pull/<n>`) and returns the line it prints. Exactly `stop <code>`
  ends the item: it is labelled `factory:blocked` with `stopped from Foundry (<code>)` as its
  comment, the branch and
  worktree are left as they are, and the finish says `stopped`. Exactly `ended` (the run is closed
  in Foundry) ends it the same way, with `the run already ended in Foundry`. Any other answer, a
  failed step included, changes nothing.
- `approval` is reported once more just before the PR is marked ready, so a stop that came in while
  the approver worked is seen (both amended 2026-12-24).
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

- New step 2b after the issue provider: read `factory.foundry.url`; validate it; set `fcli`; preflight with `whoami` (exit 2: tell the user to
  set `FOUNDRY_URL` and `FOUNDRY_REPORTING_TOKEN`, never print the token; any other failure: stop before any item).
- Step 5, per item, before `git fetch` and `git worktree add`: check that neither the worktree nor
  the branch exists (else `start` would answer for a live run and the failed `git worktree add`
  would then finish it), then `node <fcli> start …`. `refused <code>: <fixed text>`: skip the item, make no worktree, report it as skipped with the
  reason. Any failure: skip the item. If the worktree then cannot be made, `node <fcli> finish
  --worktree … --outcome failed --stage blocked --note not-started`.
- Step 6 passes `foundry: {cli: fcli}`.
- The authorization sentence gains: reporting the run to the Foundry address the repo
  configures.

## Decisions taken where the contract was silent

- **Opt-in per repo, not per machine.** A machine-wide switch would refuse every item in a repo
  Foundry does not know (`unknown_repository`).
- **Fail closed before the run, fail open during it.** See Configuration.
- **The developer, not the repo, decides where the token goes.** `FOUNDRY_URL` repeats the config's
  url on purpose. The Linear client needs no such check: its address is fixed.
- **Why someone stopped a run is read in Foundry.** The reason is typed by a person, and an agent
  with a shell would read it here.
- **A rejected item finishes `completed`.** Intake did its job; nothing failed.
- **The last ops agent's own tokens are not counted** (it is still running when it sends the
  finish), nor is a `SubagentStop` hook that lands after the finish. A few thousand tokens of the
  smallest model per item.
- **Version:** forge 2.1.0.

## Verification

- `test/foundry.test.mjs`: the CLI against a stub server (every command, refusal, stop, retry,
  503 on finish, each 409, `applied: false`, argument validation, no token in output or state, no
  request to an address other than `FOUNDRY_URL`, no typed reason in the output) and
  the hook (attribution, the `-factory-1` / `-factory-12` boundary, usage from a fixture
  transcript with repeated message ids, the heartbeat interval, clearing dead runs).
- `test/factory.test.mjs`: with `foundry` args a report follows each stage label and a finish
  ends each item; a stop ends the item as stopped; without `foundry` args nothing changes.
- Checked once against Foundry's own request schemas (`packages/shared/src/api/claude-code.ts`).
- **Not verified here:** a live run. It needs Claude Code with the plugin installed, a Foundry
  with the repository registered, and a reporting token. In particular, that plugin hooks fire
  for workflow agents with `agent_id`, and that their transcripts sit where step 2 expects,
  comes from the Claude Code documentation, not from a run.
  Check first that Node's `fetch` gets out of the Bash sandbox: it ignores `HTTPS_PROXY` unless
  `NODE_USE_ENV_PROXY=1` is set, so allowing the host may not be enough.

## Known limits

- A run stays open when its session dies, when the workflow call is refused after `start`, or when
  the workflow rejects the item before its first ops step. Foundry shows it as not reporting after
  10 minutes, and it counts toward the 10 live runs for 60.
- A finish in the same second as another report ends the run, but its last token counts are dropped.
- The approver's prompt names the issue title before the worktree, so a title holding another live
  run's worktree path credits the approver's tokens to that run.
- The hook input has a `model` from Claude Code 2.1.345. Before that a report has no `model` line;
  usage per model still works.
