---
project: {{PROJECT}}
repo: {{REPO_PATH}}
created: {{DATE}}
tags: [project, forge]
---

# {{PROJECT}}

<!-- One paragraph: what {{PROJECT}} is and who it is for. -->

## Status

Current stage: scaffolded, not yet provisioned.

## Environments

| Tier | URL | Database |
|---|---|---|
| staging | _not yet deployed_ | `{{PROJECT}}-staging` |
| production | _not yet deployed_ | `{{PROJECT}}-prod` |

## Open threads

Pruned, not appended — delete a line when it closes. The authoritative list is
[[repo-brain/STATE]]; this is the readable view.

- Nothing open yet.

## Recent sessions

Newest first. Written by `/wrap`.

- _none yet_

## Decisions

Dated notes in [[repo-brain/Decisions]] — never edited once written, superseded by a
newer note.

- _none yet_

## Where things are

- [[repo-brain/CONTEXT]] — what this project is and where everything lives
- [[repo-brain/STATE]] — what is open right now
- `repo-docs/specs/` — validated designs
- `repo-docs/plans/` — plans to execute
- `repo-docs/runbooks/` — procedures a human runs
- `Prompts/` — raw prompt archive, append-only
- `Thinking/` — brainstorms and spec interviews
- `Sessions/` — curated session notes

`repo-brain` and `repo-docs` are symlinks into the repo, so the notes there are the
committed ones — edit them and the change is in git. Everything else in this folder
is vault-only and never committed.
