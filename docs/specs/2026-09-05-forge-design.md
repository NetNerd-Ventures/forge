# Forge — AI Development Project Framework

**Date:** 2026-09-05
**Status:** Approved for v1 implementation
**Author:** Andy Bass + Claude (brainstorming session)

## Goal

A single installable Claude Code plugin (`forge`) that makes every new AI-assisted
project start the same way, carry the same knowledge structure, and follow the same
path from idea to production — with an Obsidian vault holding the thinking and the
repo holding the durable context.

## Non-goals (v1)

- Multi-framework support. Next.js App Router only.
- Team collaboration features (CODEOWNERS, required reviews). Structure allows for
  them later; v1 is solo-operated.
- Public distribution / marketplace publishing. Private repo only.
- Mobile or native targets.
- Replacing `plan-execute` or `second-opinion`. Forge composes with them.

## Decisions taken

| Decision | Choice | Rationale |
|---|---|---|
| Knowledge topology | Hybrid: repo brain (committed) + central vault (not committed) | Context travels with clones/CI/PRs; cross-project thinking lives in the graph |
| Packaging | One Claude Code plugin from a private GitHub marketplace | Versioned, rollback-able, syncs across machines |
| `setup-project-brain` | Absorbed into the plugin, removed from `~/.claude/skills` | One definition of the layer map; prevents drift |
| Prompt capture | Both raw (hook) and curated (agent) | Raw is evidence, curated is what gets read |
| App template | Next.js App Router + TS + Tailwind + shadcn/ui | Vercel-native, best model coverage |
| Supabase envs | Local CLI + persistent `staging` + persistent `prod` projects | Works without paid branching; staging is a stable demo URL |
| Branch model | `main` = prod, `staging` = integration | Explicit promotion gate, maps 1:1 to Supabase projects |
| Gates | typecheck, lint, vitest, playwright, pgTAP | pgTAP catches the most dangerous Supabase mistake |
| Automation | Provision GitHub/Supabase/Vercel with per-service confirmation | External + billable actions never happen silently |
| Methodology | brainstorm → spec → plan → execute → review → promote | Extends the existing `docs/plans/` + `/plan-execute` convention |
| Vault location | `~/Documents/Obsidian Vault/Projects/<name>/` | Joins the existing graph; plugin writes only inside this folder |
| Scope | `init` (greenfield) + `adopt` (existing repos) | Lets existing repos migrate onto the same rails |

### Stated assumptions

- Plugin name `forge`; commands `/forge-init`, `/forge-adopt`, `/wrap`, `/promote`.
- Package manager `pnpm`.
- Templates invoke the real CLIs (`create-next-app`, `shadcn init`, `supabase init`)
  and then overlay forge-specific files, rather than vendoring a Next.js skeleton
  that would go stale.

---

## 1. Repository layout

```
~/Development/AI/project-setup/           → private GitHub: andybass/forge
├── .claude-plugin/
│   └── marketplace.json                  # marketplace manifest, lists ./forge
├── forge/
│   ├── .claude-plugin/plugin.json        # name, version, description, author
│   ├── skills/
│   │   ├── forge-init/SKILL.md
│   │   ├── forge-adopt/SKILL.md
│   │   ├── project-brain/SKILL.md        # absorbed setup-project-brain
│   │   │   └── templates/                # CLAUDE.md, CONTEXT.md, STATE.md, …
│   │   ├── vault-sync/SKILL.md
│   │   ├── supabase-envs/SKILL.md
│   │   └── promote/SKILL.md
│   ├── agents/
│   │   ├── spec-interviewer.md
│   │   ├── supabase-guardian.md
│   │   ├── deploy-verifier.md
│   │   └── vault-librarian.md
│   ├── commands/
│   │   ├── forge-init.md
│   │   ├── forge-adopt.md
│   │   ├── wrap.md
│   │   └── promote.md
│   ├── hooks/
│   │   ├── hooks.json
│   │   └── scripts/
│   │       ├── capture-prompt.sh
│   │       ├── session-start.sh
│   │       ├── guard.sh
│   │       └── post-edit.sh
│   ├── statusline/
│   │   └── forge-statusline.sh
│   └── templates/
│       ├── repo/                         # overlay files for a scaffolded project
│       └── vault/                        # note templates for Projects/<name>/
├── docs/specs/
└── README.md
```

Install: `/plugin marketplace add andybass/forge` then `/plugin install forge`.

---

## 2. Knowledge architecture

Every fact has exactly one home. Wrong-layer writes are the main source of decay.

### Layer 1 — repo, committed

| Fact | Home | Lifecycle |
|---|---|---|
| How it's wired, how to run it, what not to touch | `CLAUDE.md` | edited in place; hard ceiling ~200 lines |
| Path-scoped guidance | `.claude/rules/*.md` with `paths:` globs | edited in place |
| What this project *is* + where things are written down | `brain/CONTEXT.md` | edited in place |
| What is open **right now** | `brain/STATE.md` | pruned — delete the line when it closes |
| Why we chose X on date Y | `brain/Decisions/YYYY-MM-DD-slug.md` | append-only, never edited |
| How subsystem X works today | `brain/Technical/Topic.md` | edited in place |
| A validated design | `docs/specs/YYYY-MM-DD-slug.md` | superseded, not edited |
| A plan to execute | `docs/plans/<slug>.md` | ticked, then moved to `completed/` |
| An ops procedure a human runs | `docs/runbooks/<name>.md` | edited in place |

Two note shapes, load-bearing: **dated** notes freeze an event and are never edited;
**topic** notes describe how something works now and are always edited in place.

### Layer 2 — vault, never in git

`~/Documents/Obsidian Vault/Projects/<name>/`

| File | Shape | Written by |
|---|---|---|
| `<name>.md` | MOC hub — links to everything, current status | vault-librarian |
| `Prompts/YYYY-MM.md` | append-only raw prompt log, timestamped | `capture-prompt.sh` |
| `Thinking/YYYY-MM-DD-<topic>.md` | brainstorm & spec-interview transcripts | spec-interviewer |
| `Sessions/YYYY-MM-DD-<slug>.md` | curated session note | `/wrap` |
| `repo-brain` | symlink → `<repo>/brain/` | forge-init |
| `repo-docs` | symlink → `<repo>/docs/` | forge-init |

Symlinks point at `brain/` and `docs/` **only**. Symlinking the repo root would drag
`node_modules` into the Obsidian index.

### Layer 3 — `~/.claude` auto-memory

Facts about the operator, not the code. Unchanged by this design.

### Project identity

`.forge/config.json` — **committed**:

```json
{
  "project": "acme-app",
  "branches": { "integration": "staging", "production": "main" },
  "supabase": { "staging": "<ref>", "prod": "<ref>" },
  "vercel": { "project": "acme-app" }
}
```

`.forge/local.json` — **gitignored**, machine-specific:

```json
{ "vault": "/Users/andybass/Documents/Obsidian Vault/Projects/acme-app" }
```

The presence of `.forge/config.json` is what tells every hook and the status line that
this repo is forge-managed. Without it they no-op.

---

## 3. Environments

| Tier | Branch | Vercel | Supabase | Secrets |
|---|---|---|---|---|
| local | `feature/*` | `vercel dev` | `supabase start` (Docker) | `.env.local`, gitignored |
| staging | `staging` | Preview, branch-scoped vars, stable alias | project `<name>-staging` | Vercel Preview scoped to `staging` |
| production | `main` | Production | project `<name>-prod` | Vercel Production |

### Migration flow

1. Author migration locally.
2. `supabase db reset` — verifies migration applies from scratch; pgTAP suite runs.
3. PR into `staging`. CI runs `pnpm verify`, then `supabase db push --project-ref $STAGING`.
4. `deploy-verifier` checks the staging deploy.
5. PR `staging` → `main`. CI runs `supabase db push --project-ref $PROD` behind a
   GitHub Actions **manual approval environment**.

`guard.sh` denies any command containing the production project ref when not running
in CI.

### Known constraint

Supabase's free tier caps active projects per organization (2 at time of writing).
Two projects per app means the second forge project in the same org requires Pro
(~$25/mo). Documented here so it is a decision, not a surprise. The alternative —
Supabase Branching for ephemeral preview databases — was considered and rejected for
v1 because it makes a stable staging URL awkward.

---

## 4. Gates

Identical commands in every scaffolded project. These are what `### Task N` **Gate**
lines point at, so `/plan-execute` works unmodified.

```
pnpm typecheck   → tsc --noEmit
pnpm lint        → eslint . && prettier --check .
pnpm test        → vitest run
pnpm test:db     → supabase test db          (pgTAP / RLS policy assertions)
pnpm test:e2e    → playwright test
pnpm verify      → all of the above          ← CI gate and plan gate
```

A successful `pnpm verify` touches `.forge/last-verify` (gitignored). Freshness of that
stamp relative to the newest source file drives the status line's stale-gate marker.

---

## 5. Hooks

All hook scripts exit 0 immediately unless `.forge/config.json` exists in the project
root. Plugin hooks apply globally; without this guard, opening an unrelated repo would
write prompts into a vault folder that does not exist. `capture-prompt.sh` and
`session-start.sh` additionally require `.forge/local.json` (for the vault path) and
no-op without it — so a fresh clone on another machine degrades quietly until
`/forge-adopt` regenerates it.

| Event | Script | Behaviour |
|---|---|---|
| `SessionStart` | `session-start.sh` | Injects `brain/STATE.md` open items, current branch, and last session note title as additional context. In a forge project, also installs the protected-branch `pre-commit` hook (`lib/githook.sh`) unless the project has its own |
| `UserPromptSubmit` | `capture-prompt.sh` | Appends `- HH:MM — <prompt>` to `Projects/<name>/Prompts/YYYY-MM.md` |
| `PreToolUse(Bash\|Write\|Edit)` | `guard.sh` | Denies: production project ref outside CI; `git push --force`; read/write of `.env*`; ways around the `pre-commit` hook (`--no-verify`, `commit -n`, `hooksPath`, `GIT_CONFIG_*`, `CLAUDECODE`, `.git/hooks` writes, `commit-tree`, `update-ref`). Direct commits to `main` or `staging` are rejected by the git hook in whichever worktree they land; without the hook, the guard falls back to denying them by the session's branch |
| `PostToolUse(Edit\|Write)` | `post-edit.sh` | `prettier --write` on the changed file only |
| `Stop` | `post-edit.sh --typecheck` | `tsc --noEmit` once per turn |

### Deviations from the initial menu, and why

- **`tsc` moved from `PostToolUse` to `Stop`.** A full typecheck after every edit adds
  seconds to every edit and thrashes during multi-file changes. Once per turn surfaces
  the same errors in the same turn.
- **Every hook is gated on `.forge/config.json`.** See above.

### Privacy

The raw prompt log lives in a synced vault. `capture-prompt.sh` skips any prompt
matching obvious secret shapes (`sk-`, `ghp_`, `eyJ`, `-----BEGIN`), consistent with the
standing rule never to write secret values anywhere.

---

## 6. Subagents

| Agent | Job | Invoked |
|---|---|---|
| `spec-interviewer` | Interviews idea → spec; writes full Q&A to `Thinking/`, spec to `docs/specs/` | Start of a feature |
| `supabase-guardian` | Audits migrations for RLS coverage, destructive ops, missing indexes, staging/prod drift | Pre-merge; by `guard.sh` referral |
| `deploy-verifier` | Vercel build logs, health checks, migration-state diff; pass/fail with evidence | After staging deploy, before promote |
| `vault-librarian` | Session notes, ADR promotion, `[[link]]` repair, MOC upkeep, `STATE.md` pruning | `/wrap` |

---

## 7. The loop

```
/forge-init  →  spec-interviewer  →  superpowers:writing-plans  →  /plan-execute
                     ↓                        ↓                          ↓
              Thinking/ + docs/specs/   docs/plans/<slug>.md        gates pass
                                                                        ↓
    /wrap  ←  /promote  ←  deploy-verifier  ←  PR→staging  ←  /second-opinion + /code-review
      ↓           ↓
  vault note   staging→main, manual approval
```

Existing `/plan-execute` and `/second-opinion` are used as-is.

---

## 8. `/forge-adopt`

For repos that already exist. Runs the audit half of the absorbed `setup-project-brain`
first — measures drift, never overwrites a stale-but-true `CLAUDE.md` — then backfills
only the missing layers and reports which of the three tiers already exist. Also serves
as `--refresh` for repos scaffolded by an older plugin version.

---

## 9. Status line

### Verified contract

`statusLine` in `settings.json` takes `{ "type": "command", "command": "…", "padding": N }`.
The script receives this JSON on stdin (verified against the official docs, 2026-09-05):

```
cwd, session_id, session_name, prompt_id, transcript_path,
model.{id, display_name},
workspace.{current_dir, project_dir, added_dirs, git_worktree,
           repo.{host, owner, name}},
version, output_style.name,
cost.{total_cost_usd, total_duration_ms, total_api_duration_ms,
      total_lines_added, total_lines_removed},
context_window.{total_input_tokens, total_output_tokens, context_window_size,
                used_percentage, remaining_percentage, current_usage.{…}},
exceeds_200k_tokens,
prompt_cache.{warm, caching_observed, ttl, expires_at, requests, misses,
              expected_rebuilds, hit_ratio, cache_write_tokens,
              miss_recache_tokens, last_miss_at}
```

Behaviour: each `echo` renders as a row; ANSI colours and OSC 8 links are supported;
updates debounce at 300ms and an **in-flight script is cancelled** when a new update
fires. Cache files must be keyed on `session_id`, not `$$`.

### Display

```
⚒ acme-app  ⎇ staging ✚3  ◷ 41%  $2.14
▸ VERIFY — deploy-verifier, then /promote
```

Row 1 is state. Row 2 is the nudge. Outside a forge project only row 1 renders, in a
reduced form, so the status line is still useful in every repo.

### Stage inference

Derived, never stored. Cheap file checks, evaluated top-down; first match wins.

| # | Condition | Stage | Nudge |
|---|---|---|---|
| 0 | no `.forge/config.json` | *(none)* | minimal row 1 only |
| 1 | branch = `main` | `PROD` (red) | read-only — branch first |
| 2 | branch = `staging`, gates fresh | `PROMOTE` (yellow) | `/promote` |
| 3 | branch = `staging` | `VERIFY` (yellow) | `deploy-verifier` |
| 4 | no spec, no plan | `SPEC` (cyan) | `spec-interviewer` |
| 5 | spec, no plan | `PLAN` (cyan) | `superpowers:writing-plans` |
| 6 | plan has unchecked boxes | `BUILD 3/7` (green) | `/plan-execute` |
| 7 | plan complete, tree dirty | `REVIEW` (magenta) | `/second-opinion` → `/code-review` |
| 8 | plan complete, tree clean | `SHIP` (magenta) | PR → `staging` |

Overlays, applied on top of the stage:

| Condition | Marker |
|---|---|
| `.forge/last-verify` older than newest source file | `!` — run `pnpm verify` |
| `context_window.used_percentage` > 70 | `⏳78%` — `/wrap` before losing the thread |

Plan selection: branch name supplies the slug (`feature/user-auth` →
`docs/plans/*user-auth*.md`), falling back to the newest un-completed plan.

### Performance budget

One `jq` invocation extracting all needed fields tab-separated, one
`git status --porcelain=v2 --branch`, one `grep -c` over the selected plan file.
Results cached ~3s in a file keyed on `session_id`. Target under 50ms.

### Installation wrinkle

`statusLine` is a settings key, not a plugin component type — a plugin cannot
contribute one directly. Plugin install paths are version-stamped, so referencing the
plugin cache directory would break on every upgrade.

Resolution: the install step copies `statusline/forge-statusline.sh` to a stable
`~/.claude/statusline/forge.sh` and patches `~/.claude/settings.json` once,
idempotently. **This is the only part of the design that writes to global config.**

Open question to resolve by experiment during implementation, not by assumption:
whether `${CLAUDE_PLUGIN_ROOT}` expands inside a `statusLine.command`. If it does, the
copy step can be dropped in favour of a direct reference.

---

## Risks

| Risk | Mitigation |
|---|---|
| Supabase free-tier org project cap makes project #2 cost money | Documented in §3; alternative considered and rejected explicitly |
| Vault sync (iCloud/Obsidian Sync) carries raw prompt logs off-device | Secret-shape denylist in `capture-prompt.sh`; vault is never committed |
| Global plugin hooks fire in every repo | Every hook no-ops without `.forge/config.json` |
| Obsidian indexing `node_modules` via symlink | Symlink `brain/` and `docs/` only, never the repo root |
| Status line script exceeding the debounce budget | Single-pass `jq`, 3s session-keyed cache, 50ms target |
| Two definitions of the brain layer map | `setup-project-brain` is moved into the plugin and deleted from `~/.claude/skills` |
| Templates drifting from upstream framework changes | Real CLIs generate the app; forge only overlays its own files |

## Post-merge verification

Human-only checks, performed after the plugin is built and installed:

1. Run `/forge-init` end-to-end on a throwaway project; confirm a working staging
   deploy and that `pnpm verify` passes.
2. Confirm the Obsidian graph resolves `[[CONTEXT]]` and decision links through the
   symlinks.
3. Confirm the status line renders correctly in the real terminal, including the
   multi-line and ANSI behaviour, and measure its actual latency.
4. Confirm `guard.sh` actually blocks a production migration attempt.
5. Run `/forge-adopt` against one existing repo (`InvoiceTool` or `hermes`) and confirm
   nothing is overwritten.
