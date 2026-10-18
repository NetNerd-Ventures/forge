---
name: project-brain
description: Use when a project needs agent-facing knowledge structure created or repaired — starting a repo from scratch, inheriting one with no AGENTS.md/CLAUDE.md, or finding that an existing AGENTS.md/docs set has gone stale, bloated, or contradicts the code. Triggers include "set up Claude for this project", "initialize the brain", "audit my Claude setup", "our CLAUDE.md is a mess". Also invoked by /forge-init (INIT mode) and /forge-adopt (AUDIT mode).
---

# project-brain

Creates or repairs the knowledge structure that lets agent sessions stay productive in a repo over months.

**Core principle: these structures fail by decay, not by absence.** A repo with no `AGENTS.md` is a
half-hour problem. A repo with a 40KB `AGENTS.md` that contradicts the code is worse than nothing —
agents follow it confidently and are wrong. So this skill has two modes, and **the audit mode is the
one that matters most**, because most repos you meet already have something.

## Pick the mode

```
Does the repo have an AGENTS.md (or CLAUDE.md) already?
  no  → Mode A: INIT    (scaffold, then backfill from git history)
  yes → Mode B: AUDIT   (measure drift, repair, THEN fill gaps)
```

Never run INIT over an existing setup. Overwriting a stale-but-true `AGENTS.md` destroys the only
record of why things are the way they are. Audit first, always. If forge overlay already wrote
`AGENTS.md`/`CLAUDE.md`, fill `brain/` only — do not replace those files.

## The layer map

Every fact has exactly one home. Wrong-layer writes are the main source of decay: everything drifts
into `AGENTS.md` until it is too big to load and too stale to trust.

| The fact | Home | Lifecycle |
|---|---|---|
| How it's wired, how to run it, what not to touch | `AGENTS.md` | edited in place; hard ceiling ~200 lines |
| Claude-only extras | `CLAUDE.md` | `@AGENTS.md` pointer, then at most a few Claude-only lines |
| What this project *is* + where everything is written down | `brain/CONTEXT.md` | edited in place; bump `Last updated` |
| What is **open right now** | `brain/STATE.md` | **pruned** — delete the line when it closes |
| Why we chose X on date Y | `brain/Decisions/YYYY-MM-DD-slug.md` | append-only, never edited |
| How subsystem X works today | `brain/Technical/Topic.md` | edited in place |
| What happened last session | `brain/Project/Session-Log.md` | prepend |
| A repeatable multi-step procedure | `.claude/skills/<name>/SKILL.md` | edited in place |
| A validated design | `docs/specs/YYYY-MM-DD-slug.md` | superseded by a new spec, never edited |
| A plan to execute | `docs/plans/<slug>.md` | ticked, then moved to `completed/` |
| Project identity, branch model and env refs | `.forge/config.json` | edited in place |
| An ops procedure a human runs | `docs/runbooks/<name>.md` | edited in place |
| About the human, not the code | auto-memory (`~/.claude/projects/.../memory/`) | edited in place |

Two note shapes, and the distinction is load-bearing:
- **Dated** (`YYYY-MM-DD-slug.md`) — an event froze in time. A decision, an incident, a session. Never edit; supersede with a new note.
- **Topic** (`Topic.md`) — a living description of how something works now. Always edit in place; never date it.

Getting this backwards is why vaults rot: edited decisions lose their history, dated subsystem docs
pile up as contradictory half-truths.

## Mode A — INIT

1. **Read the code before writing a word.** `package.json`/`pyproject.toml`/`go.mod`, the directory
   layout, the CI workflows, the test command. Everything you write must be a fact you verified, not
   a guess. An invented convention is worse than a missing one.
2. **Scaffold** from `templates/` in this skill directory:
   ```
   AGENTS.md                     ← templates/AGENTS.md
   CLAUDE.md                     ← templates/CLAUDE.md  (@AGENTS.md pointer)
   brain/CONTEXT.md              ← templates/CONTEXT.md
   brain/STATE.md                ← templates/STATE.md
   brain/{Decisions,Technical,Project,Bugs}/_index.md   ← templates/_index.md
   brain/Project/Session-Log.md  ← templates/Session-Log.md
   docs/plans/_template.md       ← templates/plan.md
   docs/runbooks/.gitkeep
   ```
   Rename `brain/` if the project prefers (`kb/`, `notes/`) — keep one root, and name it in `AGENTS.md`.
3. **Backfill from git history.** This is the step that makes the vault immediately worth reading
   instead of an empty shell:
   ```bash
   git log --oneline -n 300 | grep -iE 'fix|revert|hotfix|incident|security|rollback'
   ```
   Every revert and every `fix:` that took more than one commit is a decision note waiting to be
   written. Write the 3-5 biggest as dated notes. **Ask the user for the cost of each** (hours lost,
   dollars, customer impact) — see the incident rule below.
4. **Verify every gate command you documented actually runs.** Paste the output. An `AGENTS.md` whose
   test command is wrong is a trap that costs every future session.

A freshly scaffolded repo deliberately still fails its own audit on the commands check — the template
ships `<cmd>` placeholders, and the flag clears only once you replace them with commands you ran.
That is the scaffold working, not a bug. INIT is not finished while any `<placeholder>` remains.

## Mode B — AUDIT

Run the checks, report findings with evidence, then repair. `audit.sh` in this skill directory runs
the mechanical ones:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/skills/project-brain/audit.sh" /path/to/repo
```

| Check | Failure signal | Repair |
|---|---|---|
| `AGENTS.md` size | > ~250 lines / 15KB | Move the *why* to `brain/`, keep the *how* |
| Index bloat | any `_index.md` row > 2 lines | Collapse to one line + hook; detail belongs in the note |
| Stale open threads | `STATE.md` items with no `Last pruned` in 30d | Prune closed lines, date the prune |
| Doc/code contradiction | a documented path/command that doesn't exist | Fix the doc or the code — **ask which is current, never guess** |
| Orphan notes | note with no `_index.md` row | Add the row, or delete the note |
| Dated/topic confusion | a dated note edited repeatedly; a topic note with a date prefix | Re-shape per the layer map |
| Missing gate commands | `AGENTS.md` has no runnable test/lint/typecheck line | Add them, verified |
| Rules without cost | a "never do X" with no consequence attached | Ask the user what X cost; record it |

**The contradiction check is the highest-value one and it cannot be automated.** Pick the 10 most
load-bearing claims in `AGENTS.md` — paths, commands, table names, port numbers, branch names — and
verify each against the code. Report them as `claim → evidence → verdict`. Expect 2-4 to be wrong in
any repo older than six months.

When a doc and the code disagree, **say so and ask which is current.** Do not silently pick one.

## Every rule carries its cost

The single highest-leverage convention in this structure. A rule stated as a rule gets rationalized
away at 2am; a rule carrying its receipt does not.

```markdown
❌ Always keep the build gates in vercel.json.
✅ Never delete a build gate — doing so cost $606 in build CPU in one month, and a broken
   gate deploys perfectly, so the invoice is the only alarm.
```

When you write or repair a rule and the cost is not recorded, **ask the user for it.** "What did this
one cost when it went wrong?" is the most valuable question in this whole skill. If it never cost
anything, it is a preference — mark it as one, or drop it.

## Maintenance disciplines

These are what keep the structure alive. Without them a vault is a slow-motion liability.

- **`STATE.md` is pruned, not appended.** Delete a line when the thread closes. Record what you closed
  in `Last pruned: YYYY-MM-DD (what changed)`. An open-threads file nobody trusts is worse than none.
- **`_index.md` is one line per note**: link + a single-sentence hook. Never a paragraph. Indexes that
  grow into copies of their notes stop being scannable and become dead weight — a real vault hit 99KB
  this way before it was rebuilt.
- **Bump `Last updated` in `CONTEXT.md`** when the map changes. It is a date, not a changelog.
- **If a rule can be checked by a script, write the script instead of the doc.** Docs rot silently;
  checks fail loudly. A CI check is worth ten paragraphs of convention.

## Common mistakes

| Mistake | Why it hurts |
|---|---|
| Running INIT over an existing setup | Destroys the only record of why things are the way they are |
| Writing conventions you did not verify | An invented rule is followed as confidently as a real one |
| Putting the *why* in `AGENTS.md` | It grows past its ceiling and stops being loadable |
| Dating a living doc, or editing a dated one | Decisions lose history; subsystem docs contradict each other |
| Documenting a rule that a script could enforce | Silent rot instead of a loud failure |
| Scaffolding empty folders and stopping | An empty vault teaches nothing; backfill from git history |
| Leaving a doc/code contradiction unresolved | The next session trusts the doc and is wrong |

## Red flags — stop

- "I'll write the structure now and verify the commands later" → verify first, or don't document it
- "The AGENTS.md is probably still accurate" → check 10 claims; 2-4 will be wrong
- "I'll just fix the doc to match the code" → ask which is current; the code may be the bug
- "This rule is obviously important" → then it has a cost; find it and record it
