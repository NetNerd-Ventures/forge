# shellcheck shell=bash
FIX="$(cd "$(mktemp -d)" && pwd)"; mkdir -p "$FIX/.forge"
cp forge/templates/repo/.forge/config.json "$FIX/.forge/config.json"
jq '.project="acme"' "$FIX/.forge/config.json" > "$FIX/t" && mv "$FIX/t" "$FIX/.forge/config.json"

for s in github supabase vercel; do
  S="forge/scripts/provision-$s.sh"
  assert_eq "1" "$([ -x "$S" ] && echo 1 || echo 0)" "provision-$s.sh is executable"
  assert_contains "$(cat "$S")" "provision-common.sh" "provision-$s.sh sources the shared dry-run/confirm helpers"
  OUT="$(FORGE_DRY_RUN=1 bash "$S" "$FIX" 2>&1)"
  assert_contains "$OUT" "would" "provision-$s dry run says what it would do without doing it"
  assert_eq "false" "$(jq -r ".provisioned.$s" "$FIX/.forge/config.json")" "dry run does not mark $s provisioned"
done

# Already-provisioned services are skipped
jq '.provisioned.github=true' "$FIX/.forge/config.json" > "$FIX/t" && mv "$FIX/t" "$FIX/.forge/config.json"
assert_contains "$(FORGE_DRY_RUN=1 bash forge/scripts/provision-github.sh "$FIX" 2>&1)" "already" "provisioned service is skipped"

# The Supabase script must surface the free-tier cost before anything is created
assert_contains "$(FORGE_DRY_RUN=1 bash forge/scripts/provision-supabase.sh "$FIX" 2>&1)" "free tier" "supabase provisioning warns about the free-tier project cap"

# No provisioning script may ever write a password or key into a file
for s in github supabase vercel; do
  assert_eq "0" "$(grep -cE '(PASSWORD|SECRET|KEY|TOKEN)[A-Z_]*=.*>[^&]' "forge/scripts/provision-$s.sh" || true)" \
    "provision-$s never redirects a secret into a file"
done

# Missing project root must fail loudly, not half-provision
assert_eq "1" "$(FORGE_DRY_RUN=1 bash forge/scripts/provision-github.sh /nonexistent >/dev/null 2>&1; echo $?)" \
  "provisioning refuses a directory that is not a forge project"

rm -rf "$FIX"

# The dry-run switch and the confirmation prompt live in one place, so no script
# can quietly omit them.
assert_contains "$(cat forge/scripts/provision-common.sh)" "FORGE_DRY_RUN" "the shared lib reads FORGE_DRY_RUN"
assert_contains "$(cat forge/scripts/provision-common.sh)" "/dev/tty" "confirmation reads from the terminal, not stdin"
# An unattended run must never create billable resources by default.
assert_contains "$(cat forge/scripts/provision-common.sh)" "no terminal available to confirm" "refuses to confirm without a terminal"

# An unattended run must decline CLEANLY — exit non-zero with a clear message, not
# crash on an unbound variable. It failed safe by accident before this was pinned.
FIX3="$(cd "$(mktemp -d)" && pwd)"; mkdir -p "$FIX3/.forge"
cp forge/templates/repo/.forge/config.json "$FIX3/.forge/config.json"
jq '.project="acme"' "$FIX3/.forge/config.json" > "$FIX3/t" && mv "$FIX3/t" "$FIX3/.forge/config.json"
# FORGE_NO_TTY forces the no-terminal path deterministically. setsid is not on macOS,
# and using it here made these assertions pass for the wrong reason (command not found).
UNATTENDED="$(FORGE_NO_TTY=1 bash forge/scripts/provision-github.sh "$FIX3" < /dev/null 2>&1; echo "exit=$?")"
assert_contains "$UNATTENDED" "exit=1" "an unattended real run exits 1"
assert_contains "$UNATTENDED" "nothing was created" "an unattended real run says nothing was created"
assert_eq "0" "$(printf '%s' "$UNATTENDED" | grep -c 'unbound variable' || true)" "declining does not crash on an unbound variable"
assert_eq "false" "$(jq -r '.provisioned.github' "$FIX3/.forge/config.json")" "an unattended run leaves nothing provisioned"
rm -rf "$FIX3"

# --- pipeline-github.sh / transfer-repo.sh, driven by the fake gh -------------

FAKE_GH_DIR="$(cd test/fixtures/fake-gh && pwd)"

_pipeline_env() {
  export PATH="$FAKE_GH_DIR:$PATH"
  export XDG_CACHE_HOME; XDG_CACHE_HOME="$(mktemp -d)"
  export FAKE_GH_LOG; FAKE_GH_LOG="$(mktemp)"
  unset FAKE_GH_VISIBILITY FAKE_GH_ORG_SECRETS FAKE_GH_REPO_ID FAKE_GH_VARIABLE_PIPELINE_ENABLED FAKE_GH_FAIL \
    FAKE_GH_OWNER_TYPE FAKE_GH_MISSING_SECRETS
}

_pipeline_mk() { # _pipeline_mk <dir> <mode> <owner>
  local d="$1" mode="$2" owner="$3"
  mkdir -p "$d/.forge"
  jq -n --arg mode "$mode" --arg owner "$owner" '{
    project: "acme",
    branches: {integration: "staging", production: "main"},
    supabase: {staging: "", prod: ""},
    vercel: {project: "", org: ""},
    github: {owner: $owner, repo: "acme"},
    provisioned: {github: false, supabase: false, vercel: false},
    pipeline: {mode: $mode, forgeCi: "v1", reviewRequired: false, packageManager: "npm",
      migrationsDir: "supabase/migrations", vercel: {teamId: "", projects: []}, extraGates: []}
  }' > "$d/.forge/config.json"
}

# dry-run prints every intended command and makes none
_pipeline_env
D="$(mktemp -d)"; _pipeline_mk "$D" two-tier NetNerd-Ventures
OUT="$(bash forge/scripts/pipeline-github.sh "$D" --dry-run 2>&1)"
assert_contains "$OUT" "gh repo edit NetNerd-Ventures/acme --enable-auto-merge --delete-branch-on-merge" "dry-run prints the repo-edit command"
assert_contains "$OUT" "gh variable set PIPELINE_ENABLED --body false" "dry-run prints the PIPELINE_ENABLED command"
assert_eq "0" "$(grep -cE '^repo edit|^variable set|environments/.*/deployment-branch-policies$' "$FAKE_GH_LOG")" "dry-run's fake gh log has no write calls"

# two-tier creates both environments; single-tier only production-db — and each
# environment gets EXACTLY ONE creating/configuring PUT (no separate bare-create PUT).
_pipeline_env
D2="$(mktemp -d)"; _pipeline_mk "$D2" two-tier NetNerd-Ventures
OUT2="$(bash forge/scripts/pipeline-github.sh "$D2" 2>&1)"
assert_contains "$OUT2" "environments/production-db" "two-tier creates the production-db environment"
assert_contains "$OUT2" "environments/staging-db" "two-tier creates the staging-db environment"
assert_eq "1" "$(grep -cE -- '-X PUT repos/[^ ]+/environments/production-db( |$)' "$FAKE_GH_LOG")" "exactly one PUT creates+configures production-db"
assert_eq "1" "$(grep -cE -- '-X PUT repos/[^ ]+/environments/staging-db( |$)' "$FAKE_GH_LOG")" "exactly one PUT creates+configures staging-db"

_pipeline_env
D3="$(mktemp -d)"; _pipeline_mk "$D3" single-tier NetNerd-Ventures
OUT3="$(bash forge/scripts/pipeline-github.sh "$D3" 2>&1)"
assert_contains "$OUT3" "environments/production-db" "single-tier creates the production-db environment"
assert_eq "0" "$(grep -c 'environments/staging-db' <<< "$OUT3")" "single-tier does not create a staging-db environment"
assert_eq "1" "$(grep -cE -- '-X PUT repos/[^ ]+/environments/production-db( |$)' "$FAKE_GH_LOG")" "single-tier: exactly one PUT creates+configures production-db"

# NetNerd-Ventures owner scopes five secrets when the probe answers 200
_pipeline_env
export FAKE_GH_ORG_SECRETS=200
D4="$(mktemp -d)"; _pipeline_mk "$D4" single-tier NetNerd-Ventures
OUT4="$(bash forge/scripts/pipeline-github.sh "$D4" 2>&1)"
assert_eq "5" "$(grep -c 'actions/secrets/FORGE_' <<< "$OUT4")" "five org secrets are scoped to the repo"
unset FAKE_GH_ORG_SECRETS

# ... and stops with the admin:org message when it answers 403
_pipeline_env
export FAKE_GH_ORG_SECRETS=403
D5="$(mktemp -d)"; _pipeline_mk "$D5" single-tier NetNerd-Ventures
rc=0
OUT5="$(bash forge/scripts/pipeline-github.sh "$D5" 2>&1)" || rc=$?
assert_eq "1" "$rc" "a 403 on the org-secrets probe exits 1"
assert_contains "$OUT5" "needs admin:org: gh auth refresh -h github.com -s admin:org" "the 403 case prints the admin:org remediation"
assert_eq "0" "$(grep -c 'actions/secrets/FORGE_' <<< "$OUT5")" "no secret is scoped before the admin:org check passes"
unset FAKE_GH_ORG_SECRETS

# a failed rulesets step (Step 5) must never mark .provisioned.pipeline true, and
# must not be masked once fixed: a clean re-run applies the rulesets and sets the flag.
_pipeline_env
export FAKE_GH_ORG_SECRETS=200
export FAKE_GH_FAIL=rulesets-fetch
D5B="$(mktemp -d)"; _pipeline_mk "$D5B" single-tier NetNerd-Ventures
rc=0
OUT5B="$(bash forge/scripts/pipeline-github.sh "$D5B" 2>&1)" || rc=$?
assert_eq "1" "$rc" "a rulesets-step failure exits 1"
assert_contains "$OUT5B" "pipeline: rulesets step failed — fix and re-run (nothing marked done)" "the rulesets failure prints the remediation message"
assert_eq "0" "$(printf '%s' "$(jq -r '.provisioned.pipeline // "false"' "$D5B/.forge/config.json")" | grep -c '^true$')" ".provisioned.pipeline is NOT true after a rulesets failure"
unset FAKE_GH_FAIL

: > "$FAKE_GH_LOG"
rc=0
OUT5C="$(bash forge/scripts/pipeline-github.sh "$D5B" 2>&1)" || rc=$?
assert_eq "0" "$rc" "re-running after clearing the rulesets failure succeeds"
assert_eq "0" "$(grep -c 'rulesets step failed' <<< "$OUT5C")" "the cleared re-run no longer reports the rulesets failure"
assert_eq "1" "$(grep -c 'contents/scripts/apply-rulesets.sh' "$FAKE_GH_LOG")" "the re-run actually fetches/applies the rulesets"
assert_eq "true" "$(jq -r '.provisioned.pipeline' "$D5B/.forge/config.json")" ".provisioned.pipeline is true once the rulesets step succeeds"
unset FAKE_GH_ORG_SECRETS

# a private repo under another owner exits 1 naming transfer-repo.sh
_pipeline_env
export FAKE_GH_VISIBILITY=PRIVATE
D6="$(mktemp -d)"; _pipeline_mk "$D6" single-tier someone-else
rc=0
OUT6="$(bash forge/scripts/pipeline-github.sh "$D6" 2>&1)" || rc=$?
assert_eq "1" "$rc" "a private repo under another owner exits 1"
assert_contains "$OUT6" "transfer-repo.sh" "the private-owner case names transfer-repo.sh as the next step"
# The ownership check runs FIRST: a refused repo must have nothing written to it.
assert_eq "0" "$(grep -c 'environments/' "$FAKE_GH_LOG")" "the refused private repo gets no environments PUT"
assert_eq "0" "$(grep -cE '^repo edit|^variable set' "$FAKE_GH_LOG")" "the refused private repo gets no auto-merge edit or PIPELINE_ENABLED write"
assert_eq "0" "$(grep -c 'environments/' <<< "$OUT6")" "the refusal output announces no environment step"
unset FAKE_GH_VISIBILITY

# a private repo under another owner with a two-tier config from the repo template
# (github.owner=someone) is refused the same way
_pipeline_env
export FAKE_GH_VISIBILITY=PRIVATE
D6B="$(mktemp -d)"; mkdir -p "$D6B/.forge"
cp forge/templates/repo/.forge/config.json "$D6B/.forge/config.json"
jq '.project="acme" | .github.owner="someone" | .github.repo="acme" | .supabase.staging="stg"' "$D6B/.forge/config.json" > "$D6B/t" && mv "$D6B/t" "$D6B/.forge/config.json"
rc=0
OUT6B="$(bash forge/scripts/pipeline-github.sh "$D6B" 2>&1)" || rc=$?
assert_eq "1" "$rc" "template config with github.owner=someone (private) exits 1"
assert_contains "$OUT6B" "transfer-repo.sh" "template config with github.owner=someone: names transfer-repo.sh"
assert_eq "0" "$(grep -c 'environments/' "$FAKE_GH_LOG")" "template config with github.owner=someone: fake-gh log has no environments/ PUT"
unset FAKE_GH_VISIBILITY

# a repo that does not exist yet (visibility unreadable) is an error, not public
_pipeline_env
export FAKE_GH_FAIL=repo-view
D6C="$(mktemp -d)"; _pipeline_mk "$D6C" single-tier someone-else
rc=0
OUT6C="$(bash forge/scripts/pipeline-github.sh "$D6C" --dry-run 2>&1)" || rc=$?
assert_eq "1" "$rc" "an unreadable visibility exits 1"
assert_contains "$OUT6C" "error: cannot read visibility of someone-else/acme (does it exist yet?)" "an unreadable visibility is named, not treated as public"
assert_eq "0" "$(grep -c 'per-repo' <<< "$OUT6C")" "an unreadable visibility never falls back to per-repo secrets"
unset FAKE_GH_FAIL

# a public repo under another owner prints the per-repo fallback and records the deviation
_pipeline_env
export FAKE_GH_VISIBILITY=PUBLIC
D7="$(mktemp -d)"; _pipeline_mk "$D7" single-tier someone-else
OUT7="$(bash forge/scripts/pipeline-github.sh "$D7" 2>&1)"
assert_eq "5" "$(grep -c '^gh secret set .* -R someone-else/acme$' <<< "$OUT7")" "public repo under another owner prints five per-repo secret fallback lines"
assert_eq "per-repo" "$(jq -r '.deviations[0].secrets' "$D7/.forge/config.json")" "the per-repo secrets fallback is recorded as a deviation"
# ... recorded ONCE: a re-run must not append a second identical entry
jq 'del(.provisioned.pipeline)' "$D7/.forge/config.json" > "$D7/t" && mv "$D7/t" "$D7/.forge/config.json"
bash forge/scripts/pipeline-github.sh "$D7" >/dev/null 2>&1
assert_eq "1" "$(jq -r '.deviations | length' "$D7/.forge/config.json")" "re-running does not duplicate the per-repo deviation"
unset FAKE_GH_VISIBILITY

# any organization owner scopes the org secrets in its own org
_pipeline_env
export FAKE_GH_OWNER_TYPE=Organization FAKE_GH_ORG_SECRETS=200
DO1="$(mktemp -d)"; _pipeline_mk "$DO1" single-tier fsmgmt
rc=0
OUTO1="$(bash forge/scripts/pipeline-github.sh "$DO1" 2>&1)" || rc=$?
assert_eq "0" "$rc" "other org: pipeline succeeds"
assert_eq "5" "$(grep -c 'orgs/fsmgmt/actions/secrets/FORGE_' <<< "$OUTO1")" "other org: five secrets scoped in its own org"
assert_eq "0" "$(grep -c 'NetNerd-Ventures' <<< "$OUTO1")" "other org: NetNerd-Ventures never named"
assert_eq "0" "$(jq '(.deviations // []) | length' "$DO1/.forge/config.json")" "other org: no per-repo deviation"

# ... one review key is enough: the missing ones are not scoped
_pipeline_env
export FAKE_GH_OWNER_TYPE=Organization FAKE_GH_ORG_SECRETS=200 FAKE_GH_MISSING_SECRETS=FORGE_REVIEW_XAI_API_KEY,FORGE_REVIEW_OPENAI_API_KEY
DO2="$(mktemp -d)"; _pipeline_mk "$DO2" single-tier fsmgmt
rc=0
OUTO2="$(bash forge/scripts/pipeline-github.sh "$DO2" 2>&1)" || rc=$?
assert_eq "0" "$rc" "other org, one review key: pipeline succeeds"
assert_contains "$OUTO2" "review keys on fsmgmt: FORGE_REVIEW_ANTHROPIC_API_KEY (one vendor: it reviews its own changes)" "other org, one review key: says the review is same-vendor"
assert_eq "0" "$(grep -cE 'FORGE_REVIEW_(XAI|OPENAI)_API_KEY/repositories/' "$FAKE_GH_LOG")" "other org, one review key: missing keys are not scoped"
assert_eq "3" "$(grep -c 'orgs/fsmgmt/actions/secrets/FORGE_[A-Z_]*/repositories/' "$FAKE_GH_LOG")" "other org, one review key: App secrets and the one key are scoped"

# ... two review keys: no same-vendor line
_pipeline_env
export FAKE_GH_OWNER_TYPE=Organization FAKE_GH_ORG_SECRETS=200 FAKE_GH_MISSING_SECRETS=FORGE_REVIEW_XAI_API_KEY
DO2B="$(mktemp -d)"; _pipeline_mk "$DO2B" single-tier fsmgmt
rc=0
OUTO2B="$(bash forge/scripts/pipeline-github.sh "$DO2B" 2>&1)" || rc=$?
assert_eq "0" "$rc" "other org, two review keys: pipeline succeeds"
assert_eq "0" "$(grep -c 'one vendor' <<< "$OUTO2B")" "other org, two review keys: no same-vendor warning"

# ... no review key at all stops, naming the org and the three names
_pipeline_env
export FAKE_GH_OWNER_TYPE=Organization FAKE_GH_ORG_SECRETS=200 FAKE_GH_MISSING_SECRETS=FORGE_REVIEW_XAI_API_KEY,FORGE_REVIEW_OPENAI_API_KEY,FORGE_REVIEW_ANTHROPIC_API_KEY
DO2C="$(mktemp -d)"; _pipeline_mk "$DO2C" single-tier fsmgmt
rc=0
OUTO2C="$(bash forge/scripts/pipeline-github.sh "$DO2C" 2>&1)" || rc=$?
assert_eq "1" "$rc" "other org, no review key: exits 1"
assert_contains "$OUTO2C" "no review key on fsmgmt: create at least one of FORGE_REVIEW_OPENAI_API_KEY FORGE_REVIEW_XAI_API_KEY FORGE_REVIEW_ANTHROPIC_API_KEY" "other org, no review key: names the org and the three keys"
assert_contains "$OUTO2C" "--org fsmgmt" "other org, no review key: the create command targets that org"
assert_eq "0" "$(grep -c 'repositories/' "$FAKE_GH_LOG")" "other org, no review key: nothing scoped"

# ... and needs admin:org in that org
_pipeline_env
export FAKE_GH_OWNER_TYPE=Organization FAKE_GH_ORG_SECRETS=403
DO3="$(mktemp -d)"; _pipeline_mk "$DO3" single-tier fsmgmt
rc=0
OUTO3="$(bash forge/scripts/pipeline-github.sh "$DO3" 2>&1)" || rc=$?
assert_eq "1" "$rc" "other org, 403: exits 1"
assert_contains "$OUTO3" "needs admin:org" "other org, 403: admin:org remediation"
assert_contains "$OUTO3" "needs admin:org on fsmgmt" "other org, 403: names the org"

# a private repo owned by a personal account: refused, transfer to an org of your choice
_pipeline_env
export FAKE_GH_OWNER_TYPE=User FAKE_GH_VISIBILITY=PRIVATE
DO4="$(mktemp -d)"; _pipeline_mk "$DO4" single-tier someone-else
rc=0
OUTO4="$(bash forge/scripts/pipeline-github.sh "$DO4" 2>&1)" || rc=$?
assert_eq "1" "$rc" "personal owner, private: exits 1"
assert_contains "$OUTO4" "transfer-repo.sh" "personal owner, private: names transfer-repo.sh"
assert_contains "$OUTO4" "<org>" "personal owner, private: transfer target is a placeholder, not NetNerd-Ventures"
assert_eq "0" "$(grep -c 'environments/' "$FAKE_GH_LOG")" "personal owner, private: nothing written"

# an owner whose type cannot be read is an error with nothing written
_pipeline_env
export FAKE_GH_OWNER_TYPE=missing
DO5="$(mktemp -d)"; _pipeline_mk "$DO5" single-tier no-such-owner
rc=0
OUTO5="$(bash forge/scripts/pipeline-github.sh "$DO5" 2>&1)" || rc=$?
assert_eq "1" "$rc" "unknown owner: exits 1"
assert_contains "$OUTO5" "cannot read owner type of no-such-owner" "unknown owner: named"
assert_eq "0" "$(grep -cE 'environments/|^repo edit' "$FAKE_GH_LOG")" "unknown owner: nothing written"
_pipeline_env

# --dry-run never mutates config: three dry-runs on a public foreign-owned repo leave
# zero deviations
_pipeline_env
export FAKE_GH_VISIBILITY=PUBLIC
D7B="$(mktemp -d)"; _pipeline_mk "$D7B" single-tier someone-else
BEFORE7B="$(cksum < "$D7B/.forge/config.json")"
for _ in 1 2 3; do bash forge/scripts/pipeline-github.sh "$D7B" --dry-run >/dev/null 2>&1; done
assert_eq "0" "$(jq -r '.deviations // [] | length' "$D7B/.forge/config.json")" "three dry-runs record zero deviations"
assert_eq "$BEFORE7B" "$(cksum < "$D7B/.forge/config.json")" "three dry-runs leave .forge/config.json byte-identical"
unset FAKE_GH_VISIBILITY

# --- resumability: a pipeline-step failure must not be masked by .provisioned.github ---
# (a) the org-secrets probe answers 403 -> provision-github.sh exits 1 and does NOT
#     mark .provisioned.pipeline true, even though the repo itself was created.
_pipeline_env
DR="$(mktemp -d)"; mkdir -p "$DR/.forge"
jq -n '{project: "acme", branches: {integration: "main", production: "main"},
  supabase: {staging: "", prod: ""}, vercel: {project: "", org: ""},
  github: {owner: "NetNerd-Ventures", repo: "acme"},
  provisioned: {github: false, supabase: false, vercel: false},
  pipeline: {mode: "single-tier", forgeCi: "v1", reviewRequired: false, packageManager: "npm",
    migrationsDir: "supabase/migrations", vercel: {teamId: "", projects: []}, extraGates: []}
}' > "$DR/.forge/config.json"
rc=0
FORGE_ASSUME_YES=1 FAKE_GH_ORG_SECRETS=403 bash forge/scripts/provision-github.sh "$DR" > /dev/null 2>&1 || rc=$?
assert_eq "1" "$rc" "a 403 on the org-secrets probe fails provision-github.sh"
assert_eq "true" "$(jq -r '.provisioned.github' "$DR/.forge/config.json")" "the repo itself is still marked provisioned"
assert_eq "0" "$(printf '%s' "$(jq -r '.provisioned.pipeline // "false"' "$DR/.forge/config.json")" | grep -c '^true$')" ".provisioned.pipeline is NOT true after the pipeline step fails"

# (b) re-running with the probe now answering 200 resumes the pipeline step (it does not
#     re-create the repo, but it does scope the five org secrets) and marks it done.
: > "$FAKE_GH_LOG"
rc=0
FORGE_ASSUME_YES=1 FAKE_GH_ORG_SECRETS=200 bash forge/scripts/provision-github.sh "$DR" > /tmp/forge-test-resume-b.$$ 2>&1 || rc=$?
assert_eq "0" "$rc" "re-running with the probe passing succeeds"
assert_eq "5" "$(grep -c 'actions/secrets/FORGE_' /tmp/forge-test-resume-b.$$)" "resuming provision-github.sh applies the five org-secret PUTs"
assert_eq "true" "$(jq -r '.provisioned.pipeline' "$DR/.forge/config.json")" ".provisioned.pipeline is true once the pipeline step succeeds"
rm -f /tmp/forge-test-resume-b.$$

# (c) a third run is a full skip — no gh calls logged at all.
: > "$FAKE_GH_LOG"
OUT_RESUME_C="$(FORGE_ASSUME_YES=1 bash forge/scripts/provision-github.sh "$DR" 2>&1)"
assert_contains "$OUT_RESUME_C" "already provisioned" "a third run reports it is already fully provisioned"
assert_eq "0" "$(wc -l < "$FAKE_GH_LOG" | tr -d ' ')" "a third, fully-provisioned run makes no gh calls at all"
rm -rf "$DR"

# single-tier provision-github.sh creates no staging branch (checked via its dry-run plan)
D8="$(mktemp -d)"; mkdir -p "$D8/.forge"
cp forge/templates/repo/.forge/config.json "$D8/.forge/config.json"
jq '.project="acme" | .pipeline.mode="single-tier"' "$D8/.forge/config.json" > "$D8/t" && mv "$D8/t" "$D8/.forge/config.json"
OUT8="$(FORGE_DRY_RUN=1 bash forge/scripts/provision-github.sh "$D8" 2>&1)"
assert_eq "0" "$(grep -c 'staging' <<< "$OUT8")" "single-tier provision-github.sh plan mentions no staging branch"
rm -rf "$D8"

# provision-supabase.sh (dry-run): DATABASE_URL is announced without a value, and no
# SUPABASE_*_REF secret lines remain (those are gone — only DATABASE_URL is set now)
D9="$(mktemp -d)"; mkdir -p "$D9/.forge"
cp forge/templates/repo/.forge/config.json "$D9/.forge/config.json"
jq '.project="acme"' "$D9/.forge/config.json" > "$D9/t" && mv "$D9/t" "$D9/.forge/config.json"
OUT9="$(FORGE_DRY_RUN=1 bash forge/scripts/provision-supabase.sh "$D9" 2>&1)"
assert_contains "$OUT9" "gh secret set DATABASE_URL --env production-db" "supabase dry-run announces DATABASE_URL for production-db"
assert_eq "0" "$(grep -c 'postgresql://' <<< "$OUT9")" "the DATABASE_URL dry-run line never carries a constructed URL"
assert_eq "0" "$(grep -cE 'SUPABASE_(STAGING|PROD)_REF|SUPABASE_ACCESS_TOKEN' <<< "$OUT9")" "supabase dry-run no longer mentions the removed SUPABASE_*_REF/ACCESS_TOKEN secrets"
assert_contains "$OUT9" "supabase projects create acme-staging" "two-tier supabase dry-run creates the staging project"
assert_contains "$OUT9" "verify: DATABASE_URL in environment production-db matches the Supabase dashboard's transaction-pooler string (host may be aws-0 or aws-1)" "supabase dry-run asks the human to verify the constructed pooler host"
assert_contains "$OUT9" "verify: DATABASE_URL in environment staging-db" "two-tier supabase dry-run asks to verify staging-db too"
rm -rf "$D9"

# single-tier: provision-supabase.sh creates ONE project — no staging create, no staging-db
D9S="$(mktemp -d)"; mkdir -p "$D9S/.forge"
cp forge/templates/repo/.forge/config.json "$D9S/.forge/config.json"
jq '.project="acme" | .pipeline.mode="single-tier" | .branches.integration="main"' "$D9S/.forge/config.json" > "$D9S/t" && mv "$D9S/t" "$D9S/.forge/config.json"
OUT9S="$(FORGE_DRY_RUN=1 bash forge/scripts/provision-supabase.sh "$D9S" 2>&1)"
assert_eq "0" "$(grep -c 'supabase projects create acme-staging' <<< "$OUT9S")" "single-tier supabase dry-run prints no staging create"
assert_contains "$OUT9S" "supabase projects create acme-prod" "single-tier supabase dry-run still creates the production project"
assert_eq "0" "$(grep -c 'staging-db' <<< "$OUT9S")" "single-tier supabase dry-run never names staging-db"
assert_contains "$OUT9S" "ONE project" "single-tier supabase plan says one project"
# (source) the staging create sits inside the STAGING_ENV guard, not beside it
# shellcheck disable=SC2016  # the sed range is a literal source pattern
assert_contains "$(sed -n '/^if \[ -n "\$STAGING_ENV" \]; then$/,/^fi$/p' forge/scripts/provision-supabase.sh)" "create_one staging" "the staging create_one is inside the STAGING_ENV guard"
rm -rf "$D9S"

# pipeline-github.sh's human list carries the same verify line
_pipeline_env
D12="$(mktemp -d)"; _pipeline_mk "$D12" two-tier NetNerd-Ventures
OUT12="$(bash forge/scripts/pipeline-github.sh "$D12" --dry-run 2>&1)"
assert_contains "$OUT12" "verify: DATABASE_URL in environment production-db matches the Supabase dashboard's transaction-pooler string (host may be aws-0 or aws-1)" "pipeline-github's human list asks to verify production-db's pooler host"
assert_contains "$OUT12" "verify: DATABASE_URL in environment staging-db" "pipeline-github's human list asks to verify staging-db in two-tier"

# DATABASE_URL must never be passed as a `gh secret set --body` argument (that would put
# it in argv, visible to `ps`/`/proc`) — the real write pipes it on stdin instead, same
# as the old code did for the raw password.
assert_eq "0" "$(grep -c -- '--body' forge/scripts/provision-supabase.sh)" "provision-supabase.sh never passes a secret via --body (argv exposure)"
# shellcheck disable=SC2016  # the single-quoted needle is a literal source snippet, not meant to expand
assert_contains "$(cat forge/scripts/provision-supabase.sh)" 'printf '"'"'%s'"'"' "$url" | gh secret set DATABASE_URL' "DATABASE_URL is piped to gh secret set on stdin, not passed as an argument"

# provision-vercel.sh (dry-run): announces the projects[0].id write
D10="$(mktemp -d)"; mkdir -p "$D10/.forge"
cp forge/templates/repo/.forge/config.json "$D10/.forge/config.json"
jq '.project="acme"' "$D10/.forge/config.json" > "$D10/t" && mv "$D10/t" "$D10/.forge/config.json"
OUT10="$(FORGE_DRY_RUN=1 bash forge/scripts/provision-vercel.sh "$D10" 2>&1)"
assert_contains "$OUT10" "pipeline.vercel.projects[0].id" "vercel dry-run announces the pipeline.vercel.projects[0].id write"
rm -rf "$D10"

# transfer-repo.sh without --yes and "no" on stdin exits 1 and calls nothing
_pipeline_env
D11="$(mktemp -d)"; mkdir -p "$D11/.forge"
jq -n '{project: "acme", github: {owner: "someone", repo: "acme"}}' > "$D11/.forge/config.json"
rc=0
OUT11="$(printf 'no\n' | bash forge/scripts/transfer-repo.sh "$D11" NetNerd-Ventures 2>&1)" || rc=$?
assert_eq "1" "$rc" "declining the transfer confirmation exits 1"
assert_contains "$OUT11" "declined — nothing was transferred" "declining says nothing was transferred"
assert_eq "0" "$(wc -l < "$FAKE_GH_LOG" | tr -d ' ')" "declining the transfer calls gh nothing at all"
assert_eq "someone" "$(jq -r '.github.owner' "$D11/.forge/config.json")" "declining the transfer leaves github.owner unchanged"

# Environment booleans go typed (-F): -f sends strings and the API returns 422.
assert_eq "0" "$(grep -c -- '-f deployment_branch_policy' forge/scripts/pipeline-github.sh)" "environment policy booleans are not sent with -f"
assert_eq "2" "$(grep -c -- "-F 'deployment_branch_policy" forge/scripts/pipeline-github.sh)" "environment policy booleans are sent with -F"

# Missing org secrets stop the pipeline step with their names (a PUT would 404 silently).
_pipeline_env
M="$(mktemp -d)"; _pipeline_mk "$M" two-tier NetNerd-Ventures
out="$(FAKE_GH_VISIBILITY=PRIVATE FAKE_GH_MISSING_SECRETS=FORGE_CI_APP_ID,FORGE_REVIEW_XAI_API_KEY bash forge/scripts/pipeline-github.sh "$M" 2>&1)"; rc=$?
assert_eq "1" "$rc" "missing org secrets -> exit 1"
assert_contains "$out" "missing org secrets on NetNerd-Ventures: FORGE_CI_APP_ID" "missing App secret is named"
assert_eq "0" "$(grep -c 'missing org secrets.*FORGE_REVIEW' <<< "$out")" "a missing review key is not a missing org secret while another exists"
assert_eq "0" "$(grep -c 'repositories/' "$FAKE_GH_LOG")" "no scoping PUT when a secret is missing"
assert_eq "unset" "$(jq -r '.provisioned.pipeline // "unset"' "$M/.forge/config.json")" "pipeline not marked done"
