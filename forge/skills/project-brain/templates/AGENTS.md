# <Project> — Project Guide

<One sentence: what this is and who it serves.>

## Context & handoff

Every tool (Claude Code, Codex, Cursor, Grok Bot, cloud agents) reads `brain/STATE.md`
first. At session end, update STATE.md (open threads, next step, branch/PR) **in the
same PR** as the work, and run the portfolio reporter if it is available locally. The
repo is canonical for engineering facts, state and ADRs. Business context lives on the
wiki page `LLM Wiki/Projects/<slug>.md` (Obsidian `[[Projects/<slug>]]`), which links here.

## Hard constraints

Standing rules for all code work (why: `LLM Wiki/Decisions/2026-10-17-ai-swe-hard-constraints.md`):

- **Forge CI** comes from `NetNerd-Ventures/forge-ci` reusable workflows pinned `@v1`
  (`forge-ci-ref: v1`), `auto-merge: false`, any GitHub organization (forge-ci is
  public). A private repo owned by a personal account: flag a transfer to an
  organization; do not copy forge-ci files in.
- **Superpowers** (`obra/superpowers`) is mandatory. Draft PRs only; never merge unless
  Andy said ship.
- **Ponytail** (`DietrichGebert/ponytail`) is mandatory in `full` mode.

## Required skills

- **Forge CI** — caller workflows from `NetNerd-Ventures/forge-ci`.
- **Superpowers** — `obra/superpowers`.
- **Ponytail** — `DietrichGebert/ponytail`, `full` mode.
- **Forge** — Andy's Claude plugin `forge@netnerd-forge` (repo `NetNerd-Ventures/forge`): `/catchup`, `/wrap`, `project-brain`.

## Layout

| Part | Path | Purpose |
|------|------|---------|
| <app> | `<path>/` | <what it does, port if any> |

## Where knowledge lives

- **This file** — operational: how things are wired, how to run them. Keep it under ~200 lines.
- **`CLAUDE.md`** — `@AGENTS.md` pointer plus Claude-only notes. See AGENTS.md.
- **`brain/`** — *why* a decision was made. Read `brain/CONTEXT.md` first; find things through the
  folder `_index.md` files. New note: dated filename (`YYYY-MM-DD-slug.md`) for a decision or an
  incident, topic filename (`Topic.md`) for a living description. Add a one-line row to that folder's
  `_index.md` and bump `Last updated` in `brain/CONTEXT.md`.
- **`brain/STATE.md`** — what is open right now. Prune it as threads close. Update it in the same PR as the work.
- **`docs/plans/`** — executable plans. **`docs/runbooks/`** — procedures a human runs.

## Commands

| Task | Command |
|------|---------|
| install | `<cmd>` |
| dev | `<cmd>` |
| test | `<cmd>` |
| typecheck | `<cmd>` |
| lint | `<cmd>` |
| build | `<cmd>` |

<!-- Every command above must be one you have actually run. A wrong command here
     costs every future session. -->

## Environments

| Environment | Where | Branch | Use |
|---|---|---|---|

## Standing rules

<!-- Each rule states its cost. A rule with no recorded consequence gets
     rationalized away; a rule carrying its receipt does not.
     e.g. "Never delete a build gate — it cost $606 in one month, and a broken
     gate deploys perfectly, so the invoice is the only alarm." -->

- **<Rule>** — <what it cost when it went wrong>.

## Conventions

- <Naming, formatting, copy rules. Prefer a CI check over a paragraph.>
