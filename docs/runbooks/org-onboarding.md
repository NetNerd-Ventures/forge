# Runbook: onboard a new GitHub organization

How developers in another GitHub organization (first: `fsmgmt`) install forge and run
their repos on the forge-ci pipeline. A human runs every step here; the agent-run parts
are `/forge-init` and `/forge-adopt`.

## 1. Preconditions

- `NetNerd-Ventures/forge-ci` is **public** and its `v1` tag is at **1.4.0 or later**.
  Before 1.4.0 its workflows check themselves out with NetNerd's App token, which no
  other organization has.
- The repos live in a GitHub **Organization**, not a personal account. A private repo
  owned by a personal account gets no org secrets and `pipeline-github.sh` refuses it.
- forge 1.6.0 or later.
- **GitHub Team or higher** for private repos. On GitHub Free, org secrets are not
  available to private repos and rulesets / environment branch policies on private
  repos are not enforced, so provisioning succeeds but `open-pr` skips and nothing is
  gated. Check with `gh api orgs/<org> --jq .plan.name` (`fsmgmt` was `team` on
  2026-12-08).
- **Actions policy** (org Settings → Actions → General): if it does not allow all
  actions, allow `NetNerd-Ventures/forge-ci/.github/workflows/*` and the actions those
  workflows pin (`actions/*`, `pnpm/action-setup`, the gitleaks action, and so on;
  `grep -h 'uses:' .github/workflows/*.yml` in forge-ci lists them). Otherwise every
  caller fails at startup.

## 2. Once per organization (an org owner)

1. **Create a GitHub App** owned by the organization. Repository permissions, matching
   NetNerd's `forge-ci-app`: Actions read, Contents read and write, Metadata read,
   Pull requests read and write. No webhook. Install it on the organization (all repos,
   or the forge repos). forge-ci uses it only in `open-pr.yml` (PRs opened as the App
   trigger gates; PRs opened with `GITHUB_TOKEN` do not) and two-tier `promote.yml`.
2. **Organization secrets**, visibility "selected repositories" (`pipeline-github.sh`
   adds each repo to the selection):
   - `FORGE_CI_APP_ID`, `FORGE_CI_APP_PRIVATE_KEY`: the App above.
   - `FORGE_REVIEW_OPENAI_API_KEY`, `FORGE_REVIEW_XAI_API_KEY`,
     `FORGE_REVIEW_ANTHROPIC_API_KEY`: cross-model review, **at least one**. These bill
     at API rates; the organization decides how many. With two or more, a vendor that
     did not write a change reviews it. With exactly one, that vendor also reviews its
     own changes, and the PR comment says "Same-vendor review". Needs forge-ci with
     key-aware reviewer selection; on older forge-ci a missing key fails the review.
     `pipeline-github.sh` stops until both App secrets and one review key exist, and
     adds the repo only to the review keys that exist.

   Per repo, not org: `VERCEL_TOKEN` if the project deploys on Vercel. The developer
   running `pipeline-github.sh` must be an owner of the organization (the org-secret
   calls need `admin:org`).
3. **Access to the plugin:** `NetNerd-Ventures/forge` is public (since 1.7.0), so
   developers need no grant to install it.

## 3. Once per developer machine

1. `gh auth login`, and `gh auth refresh -h github.com -s admin:org` if this developer
   provisions pipelines.
2. In Claude Code:
   ```
   /plugin marketplace add NetNerd-Ventures/forge
   /plugin install forge@netnerd-forge
   ```
3. Only if you install from a private fork instead: export `GITHUB_TOKEN` (or `GH_TOKEN`)
   in the shell profile, e.g. `export GITHUB_TOKEN="$(gh auth token)"`. Background
   marketplace updates of a private repo need it.
4. `gh repo clone NetNerd-Ventures/forge`, then `bash forge/forge/statusline/install.sh`.
5. Install the Superpowers and Ponytail plugins.

Upgrades: `/plugin marketplace update netnerd-forge`, then `/plugin update forge`, then
restart (see `forge-maintenance.md`, two-level cache).

## 4. Per repo

- **New project:** `/forge-init <name>`. Answer the GitHub owner question with the
  organization (for example `fsmgmt`); the default is `NetNerd-Ventures`.
- **Existing repo** (including an empty one already created): clone it, then
  `/forge-adopt <path>`.
- Optional: commit an `extraKnownMarketplaces` entry for `NetNerd-Ventures/forge` and an
  `enabledPlugins` entry for `forge@netnerd-forge` in the repo's `.claude/settings.json`,
  so trusting the folder offers the plugin. The template leaves them out since 2.1.1: each
  checkout and worktree can record its own project-scope install, which stays on its old
  version when the user-scope one is updated (see `forge-maintenance.md`, project-scope installs).

## 5. Human-only, after provisioning

1. Confirm the branch rulesets are live (`gh api repos/<org>/<repo>/rulesets`).
2. Set the repo variable `PIPELINE_ENABLED` to `true` (it starts `false`).
3. Only for `/forge-adopt` on a repo with existing Supabase migrations: once,
   `gh workflow run migrate.yml -f bootstrap=true --ref <branch>`.
4. Merging PRs and approving the promote PR stay human.

## 6. Known limits

- Private repos have no merge queue (GitHub offers it on public repos or Enterprise
  Cloud only). Single-tier: required checks plus a human merge click.
- Two-tier creates two Supabase projects; past the free-tier project cap that needs a
  paid Supabase plan.
