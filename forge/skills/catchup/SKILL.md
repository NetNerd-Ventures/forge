---
name: catchup
description: Answer "what was I doing, and what did I plan next?" for the current repo — last work, last Session-Log entry, open threads, and the next action. Use when the user says "catch me up", "/catchup", "where was I", "what was I doing", or returns to a project after time away.
disable-model-invocation: true
---

# catchup

Answers two questions about the repo you are in. Works in any git repo, not just
forge projects — it degrades rather than refusing.

## 1. Gather

```bash
bash -c '. "${CLAUDE_PLUGIN_ROOT}/lib/recall.sh"; forge_recall "$PWD"'
```

Returns `key=value` lines: `branch`, `dirty`, `last_kind`, `last`, `last_session`,
`unwrapped`, `next_kind`, `next` (repeated), `plan`, `plan_progress`. `last_session` is
the newest `## ` heading of `brain/Project/Session-Log.md`.

## 2. Answer, in this shape

**What you were doing** — from `last`. If `last_kind=in_progress` the uncommitted work
*is* the answer; also show what changed, so the user recognises it:

```bash
git status --short | head -15
git diff --stat | tail -1
```

If `last_kind=commit`, show the last few commits instead:

```bash
git log --oneline -5
```

**What you planned next** — from the `next` lines. Say where they came from:
`brain/STATE.md`, the active plan, or nothing recorded. `next_kind=none` means say so
plainly — silence would read as "nothing pending", which is a lie.

**One concrete next action.** Not a menu. Pick the thing you would actually do first
and say why. This is the part that makes it worth running.

## 3. Flag the traps

- `unwrapped=yes` — there are commits newer than the last Session-Log commit. Mention `/wrap`
  once, at the end. Do not nag.
- A dirty tree on `main` or `staging` — the guard will block a commit there. Say so
  before the user hits it.
- A large `dirty` count (>50) — worth triaging before starting anything new.

## 4. Keep it short

Under about fifteen lines. This is read on arrival, when the user has no context loaded
and no patience. If the repo has nothing recorded, three lines is the correct answer —
do not pad it to look thorough.

## What not to do

- Do not read the whole plan or the whole `STATE.md` back. `forge_recall` already caps
  the list; respect the cap.
- Do not invent what the user "was probably doing". Report what the files and git say.
- Do not start the work. Answer, then stop.
