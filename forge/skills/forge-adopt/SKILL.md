---
name: forge-adopt
description: Bring an existing repo onto the forge conventions — audits what is already there, then backfills only the missing layers without overwriting anything. Use when the user says "adopt this repo", "/forge-adopt", "set this project up for forge", or wants an existing project on the same rails as a forge-init one.
argument-hint: "[path to repo, or omit for the current directory]"
disable-model-invocation: true
---

# forge-adopt

You bring an existing repo onto the forge conventions. **You never overwrite anything.**

A repo with no `CLAUDE.md` is a half-hour problem. A repo whose stale-but-true
`CLAUDE.md` you replaced is a much worse one — you destroyed the only record of why
things are the way they are, and nobody will notice until an agent confidently follows
your invention. Add what is missing; propose changes to what exists; never edit in
place without being asked.

## 1. Audit

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/adopt-audit.sh" <root>
```

Show the whole table, including what is already present. The `summary=` line tells the
user the size of the job before they commit to it.

## 2. Audit what exists, do not just count it

For every layer reported `present`, invoke the `project-brain` skill in **AUDIT** mode.
Present is not the same as correct: a 40KB `CLAUDE.md` that contradicts the code is
worse than none, and the audit is the part that catches it.

Report drift as findings for a human. When a doc and the code disagree, **ask which is
current** — do not pick one.

## 3. Read the repo before proposing anything

This repo is not a forge-init project and may legitimately differ:

- a single Supabase project instead of two
- `develop` instead of `staging`
- npm or yarn instead of pnpm
- no Supabase at all

None of those are errors. Record each as a deviation in `.forge/config.json` and write
a dated note in `brain/Decisions/` explaining the repo's actual model. **Do not
migrate a working project onto forge's branch model** because the template assumes it.

## 4. Propose, then get approval

Present a numbered list: each missing layer, the exact file it would create, and one
line on why it earns its place. Get approval **for the set** before writing anything.

The user may want three of eleven. That is a complete answer, not a partial one.

## 5. Backfill only what was approved

- Write missing files from `${CLAUDE_PLUGIN_ROOT}/templates/repo/`, substituting
  `{{PROJECT}}`, `{{OWNER}}`, `{{DATE}}`.
- Where a template conflicts with an existing file, write the template content to
  `<file>.forge-proposed` and list it for the human to merge. Never merge it yourself.
- `.forge/config.json` gets the repo's **real** branch names and refs, not the
  defaults.
- Fill `brain/CONTEXT.md` from what the code actually says: read `package.json`, the
  directory layout, the CI workflows, the test command. Everything you write must be a
  fact you verified. An invented convention is worse than a missing one.
- Backfill `brain/Decisions/` from git history only where the reason is genuinely
  recoverable from commits or PRs. If you cannot tell why something was done, leave it
  out rather than guess.

## 6. Bootstrap the vault

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/vault-bootstrap.sh" <root> "<vault>"
```

## 7. Report

State what you created, what you left as `.forge-proposed`, what drift you found, and
what still needs a human. Then run the audit again and show the new `summary=` line so
the user can see the delta they actually got.

## Refresh mode

Running `/forge-adopt` on an already-adopted project is how you pick up a newer forge
version's templates. The same rules apply: nothing is overwritten, changes land as
`.forge-proposed`.
