#!/usr/bin/env bash
# scaffold.sh <target-dir> <project-name> [--single-tier]
#
# Produces a complete, buildable local project. Makes NO network calls to GitHub,
# Supabase or Vercel — provisioning is separate and confirmed. The upstream CLIs
# (create-next-app, shadcn, supabase) do reach the network unless FORGE_SKIP_CLI=1.
#
# Two-step by design: run the real upstream CLIs, then overlay forge's own files.
# Vendoring a Next.js skeleton would go stale within weeks; the CLIs do not.
#
# FORGE_SKIP_CLI=1 runs the overlay only. Used by the test suite.
# FORGE_GITHUB_OWNER sets .github.owner (default NetNerd-Ventures — the org the
# merge queue and org secrets live in). The personal `gh api user` login is only
# the fallback when the env var is empty AND the org is not reachable.
# --single-tier writes branches.integration = branches.production = main and
# pipeline.mode = single-tier BEFORE the callers and runbook are rendered, so a
# project that declined the second Supabase project never gets two-tier artefacts.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FORGE_ROOT="$(cd "$HERE/.." && pwd)"
# shellcheck disable=SC1091  # path is resolved at runtime from BASH_SOURCE
. "$FORGE_ROOT/lib/config.sh"
# shellcheck disable=SC1091  # path is resolved at runtime from BASH_SOURCE
. "$FORGE_ROOT/lib/pipeline.sh"

TARGET="${1:-}"
NAME="${2:-}"
SKIP_CLI="${FORGE_SKIP_CLI:-}"
SINGLE_TIER=""
case "${3:-}" in
  "") ;;
  --single-tier) SINGLE_TIER=1 ;;
  *) echo "usage: scaffold.sh <target-dir> <project-name> [--single-tier]" >&2; exit 1 ;;
esac

if [ -z "$TARGET" ] || [ -z "$NAME" ]; then
  echo "usage: scaffold.sh <target-dir> <project-name> [--single-tier]" >&2
  exit 1
fi

# ── guard ────────────────────────────────────────────────────────────────────
if [ -f "$TARGET/.forge/config.json" ]; then
  echo "refusing: $TARGET is already a forge project (.forge/config.json exists)" >&2
  echo "use /forge-adopt to update an existing project" >&2
  exit 1
fi

mkdir -p "$TARGET" || exit 1
TARGET="$(cd "$TARGET" && pwd)"

# The owner decides whether the merge queue and org secrets are available at all,
# so it is settled here, not discovered later by pipeline-github.sh refusing.
FORGE_ORG="NetNerd-Ventures"
OWNER="${FORGE_GITHUB_OWNER:-}"
if [ -z "$OWNER" ]; then
  if gh api "orgs/$FORGE_ORG" >/dev/null 2>&1; then
    OWNER="$FORGE_ORG"
  else
    OWNER="$(gh api user -q .login 2>/dev/null || echo "${USER:-unknown}")"
  fi
fi
TODAY="$(date +%Y-%m-%d)"

# ── 1. upstream CLIs ─────────────────────────────────────────────────────────
if [ -z "$SKIP_CLI" ]; then
  echo "==> create-next-app"
  pnpm dlx create-next-app@latest "$TARGET" \
    --typescript --tailwind --app --src-dir --eslint --use-pnpm \
    --import-alias "@/*" --yes || exit 1

  echo "==> shadcn init"
  (cd "$TARGET" && pnpm dlx shadcn@latest init -d) || exit 1

  echo "==> supabase init"
  (cd "$TARGET" && supabase init) || exit 1
else
  echo "==> FORGE_SKIP_CLI set: overlay only"
fi

# ── 2. overlay forge templates ───────────────────────────────────────────────
echo "==> overlaying forge templates"
TPL="$FORGE_ROOT/templates/repo"
# -R copies dotfiles when the source is a directory path ending in /.
cp -R "$TPL/." "$TARGET/" || exit 1
rm -f "$TARGET/.gitignore.append"

# ── 3. gitignore: append, never replace ──────────────────────────────────────
touch "$TARGET/.gitignore"
if ! grep -q '^\.forge/local\.json$' "$TARGET/.gitignore" 2>/dev/null; then
  cat "$TPL/.gitignore.append" >> "$TARGET/.gitignore"
fi

# ── 4. project-brain scaffolding ─────────────────────────────────────────────
# Only the brain/ layer. The forge templates own AGENTS.md, CLAUDE.md and
# docs/plans/_template.md, so project-brain's generic versions of those are
# deliberately not copied.
echo "==> scaffolding the brain"
BRAIN_TPL="$FORGE_ROOT/skills/project-brain/templates"
mkdir -p "$TARGET/brain/Decisions" "$TARGET/brain/Technical" "$TARGET/brain/Project"
[ -f "$BRAIN_TPL/CONTEXT.md" ]      && cp "$BRAIN_TPL/CONTEXT.md"      "$TARGET/brain/CONTEXT.md"
[ -f "$BRAIN_TPL/STATE.md" ]        && cp "$BRAIN_TPL/STATE.md"        "$TARGET/brain/STATE.md"
[ -f "$BRAIN_TPL/Session-Log.md" ]  && cp "$BRAIN_TPL/Session-Log.md"  "$TARGET/brain/Project/Session-Log.md"
[ -f "$BRAIN_TPL/_index.md" ]       && cp "$BRAIN_TPL/_index.md"       "$TARGET/brain/_index.md"

# ── 5. config ────────────────────────────────────────────────────────────────
forge_config_set "$TARGET" '.project' "$NAME"
forge_config_set "$TARGET" '.created' "$TODAY"
forge_config_set "$TARGET" '.github.owner' "$OWNER"
forge_config_set "$TARGET" '.github.repo' "$NAME"
forge_config_set "$TARGET" '.pipeline.packageManager' pnpm
if [ -n "$SINGLE_TIER" ]; then
  forge_config_set "$TARGET" '.branches.integration' main
  forge_config_set "$TARGET" '.branches.production' main
  forge_config_set "$TARGET" '.pipeline.mode' single-tier
  forge_config_set_json "$TARGET" '.pipeline.reviewRequired' false
fi

# ── 6a. render the forge-ci caller workflows and the mode runbook ───────────
# Runs after the config writes above so nothing here can see stale values.
# Must still run before the placeholder substitution below so the copied
# runbook's {{PROJECT}}/{{INTEGRATION}}/{{PRODUCTION}}/{{PKG}} placeholders get
# resolved in the same pass as everything else.
echo "==> rendering CI caller workflows"
bash "$HERE/render-callers.sh" "$TARGET" --force

MODE="$(forge_pipeline_mode "$TARGET")"
RUNBOOK_SRC="$FORGE_ROOT/templates/runbooks/developer-workflow.$MODE.md"
mkdir -p "$TARGET/docs/runbooks"
[ -f "$RUNBOOK_SRC" ] && cp "$RUNBOOK_SRC" "$TARGET/docs/runbooks/developer-workflow.md"
# The promote runbook describes the standing promote PR, which only exists in
# two-tier. The repo template copies it unconditionally; drop it in single-tier.
[ "$MODE" = "two-tier" ] || rm -f "$TARGET/docs/runbooks/promote-to-production.md"

# ── 6b. substitute placeholders ──────────────────────────────────────────────
echo "==> substituting placeholders"
INTEGRATION="$(forge_config_get "$TARGET" '.branches.integration')"
PRODUCTION="$(forge_config_get "$TARGET" '.branches.production')"; [ -n "$PRODUCTION" ] || PRODUCTION=main
[ -n "$INTEGRATION" ] || INTEGRATION="$PRODUCTION"
PKG="$(forge_pipeline_get "$TARGET" packageManager)"
while IFS= read -r f; do
  LC_ALL=C sed -i.bak \
    -e "s|{{PROJECT}}|${NAME}|g" \
    -e "s|{{OWNER}}|${OWNER}|g" \
    -e "s|{{DATE}}|${TODAY}|g" \
    -e "s|{{INTEGRATION}}|${INTEGRATION}|g" \
    -e "s|{{PRODUCTION}}|${PRODUCTION}|g" \
    -e "s|{{PKG}}|${PKG}|g" \
    "$f" 2>/dev/null
  rm -f "$f.bak"
done < <(find "$TARGET" \
  \( -path "$TARGET/node_modules" -o -path "$TARGET/.git" -o -path "$TARGET/.next" \) -prune -o \
  -type f \( -name '*.md' -o -name '*.yml' -o -name '*.yaml' -o -name '*.sql' \
             -o -name '*.sh' -o -name '*.ts' -o -name '*.tsx' -o -name '*.mdc' \) -print)

# ── 6c. single-tier: collapse the two-branch phrasing in agent docs ─────────
# With integration == production the generic template renders "`main` or `main`",
# an integration tier row for a staging project that does not exist, and "after
# the promote PR is approved" for a PR that is itself the approval. Tidy those in
# place rather than keeping a second template that would drift. AGENTS.md is
# canonical; CLAUDE.md is a pointer and the rewrite is a no-op there.
if [ "$MODE" = "single-tier" ]; then
  for doc in AGENTS.md CLAUDE.md; do
    [ -f "$TARGET/$doc" ] || continue
    LC_ALL=C sed -i.bak \
      -e "s|\`${PRODUCTION}\` or \`${PRODUCTION}\`|\`${PRODUCTION}\`|g" \
      -e "s|\`${PRODUCTION}\` → \`${PRODUCTION}\` (in single-tier|\`${PRODUCTION}\` (single-tier:|" \
      -e "s|these are the same branch)|integration and production are the same branch)|" \
      -e "/^| integration | \`${PRODUCTION}\` | Supabase .*(two-tier only)/d" \
      -e "s|after the promote PR is approved|after the PR into \`${PRODUCTION}\` is approved|g" \
      "$TARGET/$doc"
    rm -f "$TARGET/$doc.bak"
  done
fi

# ── 7. gate tooling ──────────────────────────────────────────────────────────
# create-next-app ships tsc and eslint but NOT prettier, vitest or playwright.
# Without these, `pnpm lint` fails with "prettier: command not found" on a project
# that has never been touched. Found by the Task 4 Step 5 smoke test.
if [ -z "$SKIP_CLI" ]; then
  echo "==> installing gate tooling"
  (cd "$TARGET" && pnpm add -D prettier vitest @playwright/test) || exit 1
fi

# ── 7b. package.json scripts ─────────────────────────────────────────────────
if [ -z "$SKIP_CLI" ] && [ -f "$TARGET/package.json" ]; then
  echo "==> adding gate scripts to package.json"
  tmp="$(mktemp)"
  jq '.scripts += {
        "typecheck": "tsc --noEmit",
        "lint": "eslint . && prettier --check .",
        "test": "vitest run",
        "test:db": "supabase test db",
        "test:e2e": "playwright test",
        "verify": "pnpm typecheck && pnpm lint && pnpm test && pnpm test:db && pnpm test:e2e && touch .forge/last-verify"
      }' "$TARGET/package.json" > "$tmp" && mv "$tmp" "$TARGET/package.json"
fi

# ── 7c. baseline format pass ─────────────────────────────────────────────────
# create-next-app and shadcn emit their own house style (double quotes), which
# `prettier --check` then rejects. Formatting once here means `pnpm verify` is green
# on a project nobody has touched yet. A red gate on day one teaches people to skip it.
if [ -z "$SKIP_CLI" ]; then
  echo "==> formatting baseline"
  (cd "$TARGET" && pnpm exec prettier --write . >/dev/null 2>&1) || true
fi

# ── 8. summary ───────────────────────────────────────────────────────────────
cat <<SUMMARY

==> scaffolded $NAME at $TARGET

  AGENTS.md                      project entry point, ${OWNER}/${NAME} ($MODE)
  CLAUDE.md                      @AGENTS.md pointer
  .claude/rules/                  path-globbed rules for supabase and testing
  .claude/settings.json           permission denies for .env and force-push
  .forge/config.json              project identity (unprovisioned)
  brain/                          CONTEXT, STATE, Decisions/, Technical/
  docs/plans/_template.md         plan shape for /plan-execute
  docs/runbooks/                  $(find "$TARGET/docs/runbooks" -maxdepth 1 -type f -name '*.md' -exec basename {} .md \; 2>/dev/null | sort | paste -sd, - | sed 's/,/, /g')
  supabase/migrations/            baseline placeholder so the migration-drift gate has a directory
  supabase/tests/                 pgTAP RLS example
  .github/workflows/              $(RENDERED_CALLERS="$(find "$TARGET/.github/workflows" -maxdepth 1 -type f -name '*.yml' -exec basename {} .yml \; 2>/dev/null | sort | paste -sd, -)"; echo "${RENDERED_CALLERS//,/, }")

Nothing has been provisioned. Next:
  provision-github.sh   $TARGET
  provision-supabase.sh $TARGET
  provision-vercel.sh   $TARGET
SUMMARY
