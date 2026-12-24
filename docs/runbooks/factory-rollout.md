# /factory rollout

How `/factory` gets from this repo to every forge-ci repo. A human runs these steps.

`/factory` ships with the **forge plugin**, not with forge-ci. forge-ci needs no change: the
factory uses the `gates.yml` and `open-pr.yml` callers every pipeline repo already has. A repo
can use `/factory` once three layers are in place: the plugin release, the machine setup, and
the per-repo checks.

## 1. Release the plugin (once)

1. Smoke-test on `NetNerd-Ventures/factory-sandbox` first (plan
   `docs/plans/2026-11-19-factory.md`, Task 7), from a session started in the sandbox's main
   checkout.
2. Release per `docs/runbooks/forge-maintenance.md`: bump `forge/.claude-plugin/plugin.json`,
   `.claude-plugin/marketplace.json` and the version assertions in `test/test_manifests.sh`
   and `test/test_docs.sh`; merge the PR.
3. On each machine: `/plugin marketplace update netnerd-forge`, **then** `/plugin update forge`,
   then restart Claude Code. The marketplace update must come first.

## 2. Machine setup (each machine that runs /factory)

Run in your own terminal, not from an agent (it edits the agent's own settings and guard):

```bash
bash docs/runbooks/factory-machine-setup.sh
```

It is idempotent and backs up every file it touches. It:

- narrows the `gh pr merge` / `gh pr ready` denies in `~/.claude/settings.json` and allows the
  factory's own `gh` commands. `gh workflow run` stays denied outright: a permission glob
  cannot pin the workflow name. There is deliberately **no** `git push` allow: a glob would also
  admit `factory/x:main`, `--mirror` or `-uf`, so the factory's `git push -u origin factory/<name>`
  goes through auto mode's normal judgment, the forge guard still blocks force pushes, and the
  base branch's ruleset (deletion, non-fast-forward, PR required) is the server-side backstop.
  If auto mode refuses the push, the item stops at `factory:blocked` with the denial;
- adds `~/Development/**/.git/worktrees` to the sandbox's writable paths so the factory can
  create item worktrees. Tradeoff: sandboxed commands can then write any repo's worktree
  metadata (including per-worktree config) under `~/Development`; narrow the glob to the repos
  you run `/factory` on if that matters on a machine;
- adds the factory exception to the `autoMode.soft_deny` "never merge" rule, if that rule exists;
- if a separate autonomy guard is installed (`FACTORY_GUARD`, default
  `~/.config/agentic-guardrails/autonomy_guard.py`), patches it to allow only a standalone, unquoted
  `gh pr merge factory/<name> --merge --delete-branch --match-head-commit <sha>` and
  `gh pr ready factory/<name>`, with the SHA pin required on every merge, then self-tests that
  everything else (an unpinned merge included) is still denied;
- adds the `/factory exception` paragraph to `~/.claude/CLAUDE.md` if that file exists, or
  rewrites an older `--squash` form to `--merge`.

Only `~/.claude/settings.json` is required. A machine without the separate guard or a global
`CLAUDE.md` gets a "not found: skipped" line for each. Without the guard the setup fails
closed: it keeps any blanket `gh pr merge*` / `gh pr ready*` denies, does not allow
`gh pr merge factory/*` or `gh pr ready factory/*` (and removes those allows if an earlier run
added them). A refused merge leaves the item labelled `factory:approved-merge` for a human to
merge. Restart Claude Code afterwards.

**Second guard copy.** If the machine has `~/.config/agentic-guardrails/claude-forge`, sync it to
the released forge guard (`forge/lib/guardrules.sh`, plugin ≥ 1.4.0). It is a separate copy of
forge's guard: an older copy judges commits by the session-cwd branch (`main`) and has no factory
merge exception, so it denies every factory commit and merge. The smoke run hit both.

## 3. Per-repo checks (each target repo)

| Check | Why | How |
|---|---|---|
| NetNerd-Ventures repo on forge-ci `gates.yml` + `open-pr.yml` `@v1` | CI and PR opening | Already true for pipeline repos |
| `open-pr.yml` trigger | With a `push` trigger, `open-pr.yml` opens the factory PR; a dispatch-only repo gets the `gh` mode (the factory opens a draft PR itself) | `on:` block of `.github/workflows/open-pr.yml` |
| `forge-ci-app` secrets reach the repo | in `push` mode `open-pr.yml` opens the factory PR with the app token. `PIPELINE_ENABLED` only gates forge-ci's own auto-merge, which the factory does not use, so either value works | The `open-pr` run's "Check the forge-ci-app secrets" step |
| forge-ci ruleset on the base branch | Without required checks the item stops at `factory:needs-human` | `gh api repos/<owner>/<repo>/rulesets --jq '.[].name'`; else run forge-ci `scripts/apply-rulesets.sh` (private repos: `--no-merge-queue`) |
| Ruleset allows the merge method | forge-ci rulesets allow only `merge`, so the factory merges with `--merge` | Nothing to do on forge-ci rulesets |
| Non-Supabase repo | `gates.yml` fails migration drift without migrations | `has-migrations: false` in the `gates` caller |
| Repo outside `~/Development` | The sandbox grant covers only `~/Development/**/.git/worktrees`; elsewhere `git worktree add` fails ("could not create directory of '.git/worktrees/...'") | Add `<repo>/.git/worktrees` to `sandbox.filesystem.allowWrite` in `~/.claude/settings.json` |
| `~/worktrees` writable from the repo's session | Item checkouts and `.factory-bodies/` live under `~/worktrees/`; a session started in the repo's main checkout may not be allowed to write there | `~/worktrees` in `sandbox.filesystem.allowWrite` or `permissions.additionalDirectories`; check with a test write to a new file under `~/worktrees` before the first run |
| Labels | Factory stages are tracked as `factory:*` labels | None: the skill creates them on first run |
| Linear provider (optional) | A repo with `"factory": {"issues": {"provider": "linear", "team": "<KEY>"}}` in `.forge/config.json` needs `LINEAR_API_KEY` set in the session that runs `/factory` | Test only that it is non-empty, never print it; `node <plugin>/scripts/linear.mjs whoami` prints `{"ok":true}`. If the Bash sandbox is on, allow `api.linear.app` |
| Foundry reporting (optional) | A repo with `"factory": {"foundry": {"url": "https://foundry.example.com"}}` in `.forge/config.json` reports every run, and needs `FOUNDRY_REPORTING_TOKEN` (the developer's own) and `FOUNDRY_URL` (exactly the config's url; the token is sent nowhere else) set in the session that runs `/factory` | Test only that the token is non-empty, never print it; `node <plugin>/scripts/foundry.mjs whoami --url <url>` prints `{"ok":true}`. If the Bash sandbox is on, allow the Foundry host |

Two-tier repos: the factory targets the integration branch, whose ruleset still requires an
approval, so the factory's merge is refused and the item ends at `factory:approved-merge` for a
human to merge. Single-tier repos without a merge queue merge automatically.

Run `/factory` from the target repo's **main checkout**, with the session's cwd left there: only
a standalone `git push` from the cwd and `gh` (which infers the repo from the cwd) run outside the
Bash sandbox.

## Rollback

Remove the plugin version (`docs/runbooks/forge-maintenance.md`, "Rolling back a bad version"), and restore the
`*.bak.<timestamp>` files the setup script wrote next to `settings.json`, `autonomy_guard.py` and
`CLAUDE.md`.
