---
description: Bring an existing repo onto the forge conventions — audit what is there, then backfill only the missing layers. Never overwrites; conflicts land as .forge-proposed files.
argument-hint: "[path to repo, or omit for the current directory]"
---

Invoke the `forge-adopt` skill with `$ARGUMENTS` as the repo path.

Never overwrite an existing AGENTS.md, CLAUDE.md, brain note, or .claude file. Show the audit
before proposing anything, and get approval for the set of additions before writing.
If the repo's branch model or tooling differs from the forge defaults, record the
deviation — do not migrate a working project to match a template.
