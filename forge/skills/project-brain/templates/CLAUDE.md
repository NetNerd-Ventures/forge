# <Project> — Project Guide

<One sentence: what this is and who it serves.>

## Layout

| Part | Path | Purpose |
|------|------|---------|
| <app> | `<path>/` | <what it does, port if any> |

## Where knowledge lives

- **This file** — operational: how things are wired, how to run them. Keep it under ~250 lines.
- **`brain/`** — *why* a decision was made. Read `brain/CONTEXT.md` first; find things through the
  folder `_index.md` files. New note: dated filename (`YYYY-MM-DD-slug.md`) for a decision or an
  incident, topic filename (`Topic.md`) for a living description. Add a one-line row to that folder's
  `_index.md` and bump `Last updated` in `brain/CONTEXT.md`.
- **`brain/STATE.md`** — what is open right now. Prune it as threads close.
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
