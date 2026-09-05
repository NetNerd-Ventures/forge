# forge

A Claude Code plugin that makes every new AI-assisted project start the same way, carry
the same knowledge structure, and follow the same path from idea to production. It
scaffolds a Next.js app on Vercel backed by two Supabase environments and a GitHub repo
with `staging` and `main` branches, keeps durable context in the repo where it travels
with clones and PRs, keeps the thinking in an Obsidian vault, enforces its rules with
hooks rather than requests, and shows you where you are in the process with a status line.

## Install

```
/plugin marketplace add andybass/forge
/plugin install forge
```

The status line is installed separately, once, from a clone of this repo:

```bash
bash forge/statusline/install.sh
```

It copies the renderer and its libraries to `~/.claude/statusline/` and adds a
`statusLine` key to `~/.claude/settings.json`. **This is the only thing forge writes to
global config** — `statusLine` is a settings key, not a plugin component type, and
plugin install paths are version-stamped, so pointing at the cache would break on every
upgrade. See
[`brain/Decisions/2026-09-05-statusline-installed-to-stable-path.md`](brain/Decisions/2026-09-05-statusline-installed-to-stable-path.md).

The installer is idempotent, preserves your existing settings, and refuses to touch an
unparseable `settings.json`. Re-run it after any plugin upgrade that changes the
renderer.

### What the status line shows

```
⚒ acme-app  ⎇ staging ✚3  ◷ 41%  $2.14
▸ VERIFY — deploy-verifier, then /promote
```

Row 1 is state; row 2 infers where you are in the process and names what to reach for
next — `SPEC` → `PLAN` → `BUILD n/m` → `REVIEW` → `SHIP` → `VERIFY` → `PROMOTE`, with
`PROD` in red on `main`. In a non-forge repo it degrades to a single minimal row, so it
is useful everywhere, not only in adopted projects.

## Design

The full design, including the decisions and the reasoning behind them, is in
[`docs/specs/2026-09-05-forge-design.md`](docs/specs/2026-09-05-forge-design.md).
Implementation is phased across four plans in [`docs/plans/`](docs/plans/README.md).

## Development

```bash
make verify   # shellcheck + json validation + the test suite
make lint     # shellcheck only
make test     # test suite only
```

The test suite is dependency-free bash — no bats, no npm. Test files under `test/` are
**sourced**, not executed, so each one must open with `# shellcheck shell=bash`.

Scripts target **bash 3.2** (the version macOS ships at `/bin/bash`): no associative
arrays, no `${var,,}`, no `mapfile`.

## Status

Phase 1 in progress. See `docs/plans/README.md` for what each phase delivers.
