# Forge Phase 1 — Plugin Skeleton, Project Brain, Status Line

> **For agentic workers:** Execute with `/plan-execute`. One `### Task N` at a time; tick `- [x]` only after that task's **Gate** passes and its output is shown.

**Goal:** An installable `forge` plugin containing the absorbed `project-brain` skill and a working, stage-aware status line — useful in every repo on the machine before any scaffolding exists.

**Architecture:** Pure-bash libraries with no runtime dependencies beyond `jq`. Stage inference is a pure function taking seven scalars, so it is fully unit-testable without git or a filesystem. A separate probe layer gathers those scalars from a project directory. The renderer joins them and handles caching and ANSI.

**Tech Stack:** bash (3.2-compatible), `jq` 1.6, GNU make, shellcheck. Dependency-free bash test harness — no bats.

**Spec:** `docs/specs/2026-09-05-forge-design.md`

## Global Constraints

- Scripts target **bash 3.2** (macOS `/bin/bash`). No associative arrays, no `${var,,}`, no `mapfile`, no `declare -A`.
- Every script starts `#!/usr/bin/env bash` and `set -uo pipefail`. **Not** `set -e` — the status line must degrade rather than die.
- The status line must never exit non-zero and never print to stderr. A failure prints the minimal row and returns 0.
- No script may write outside `$TMPDIR`, `~/.claude/statusline/`, or `~/.claude/settings.json`.
- Cache files are keyed on `session_id` from stdin, never `$$` (per the status line docs).
- macOS-only assumptions are permitted (`stat -f %m`) but must be commented as such.
- ANSI colour codes used: red `31`, green `32`, yellow `33`, magenta `35`, cyan `36`, dim `2`.
- **Every `test/test_*.sh` fragment must open with `# shellcheck shell=bash`.** They are sourced, not executed, so they carry no shebang and shellcheck otherwise fails them with SC2148. *(Discovered executing Task 1; `make verify` enforces it.)*

## Non-goals for this phase

- No `forge-init`, no templates, no cloud provisioning (Phase 2).
- No hooks (Phase 3).
- No subagents (Phase 4).

---

### Task 1: Test harness, Makefile, and lint tooling

**Files:**
- Create: `test/lib.sh`
- Create: `test/run.sh`
- Create: `test/test_harness.sh`
- Create: `Makefile`
- Create: `.gitignore` (modify existing)

**Interfaces:**
- Produces: `assert_eq <expected> <actual> <msg>`, `assert_contains <haystack> <needle> <msg>`; counters `FORGE_TESTS_RUN`, `FORGE_TESTS_FAILED`. Every later test file is sourced by `test/run.sh` and uses these.

**Steps:**

- [x] **Step 1: Install shellcheck**

```bash
brew install shellcheck
shellcheck --version
```

- [x] **Step 2: Write the assertion library**

`test/lib.sh`:

```bash
#!/usr/bin/env bash
# Dependency-free assertions. Sourced by test/run.sh before each test file.

FORGE_TESTS_RUN=0
FORGE_TESTS_FAILED=0

assert_eq() {
  local expected="$1" actual="$2" msg="${3:-}"
  FORGE_TESTS_RUN=$((FORGE_TESTS_RUN + 1))
  if [ "$expected" = "$actual" ]; then
    printf '  ok   %s\n' "$msg"
  else
    FORGE_TESTS_FAILED=$((FORGE_TESTS_FAILED + 1))
    printf '  FAIL %s\n       expected: [%s]\n       actual:   [%s]\n' "$msg" "$expected" "$actual"
  fi
}

assert_contains() {
  local haystack="$1" needle="$2" msg="${3:-}"
  FORGE_TESTS_RUN=$((FORGE_TESTS_RUN + 1))
  case "$haystack" in
    *"$needle"*) printf '  ok   %s\n' "$msg" ;;
    *)
      FORGE_TESTS_FAILED=$((FORGE_TESTS_FAILED + 1))
      printf '  FAIL %s\n       [%s] does not contain [%s]\n' "$msg" "$haystack" "$needle"
      ;;
  esac
}
```

- [x] **Step 3: Write the runner**

`test/run.sh`:

```bash
#!/usr/bin/env bash
set -uo pipefail
cd "$(dirname "$0")/.."

# shellcheck source=test/lib.sh
. test/lib.sh

for f in test/test_*.sh; do
  [ -f "$f" ] || continue
  printf '%s\n' "$f"
  # shellcheck disable=SC1090
  . "$f"
done

printf '\n%d assertions, %d failed\n' "$FORGE_TESTS_RUN" "$FORGE_TESTS_FAILED"
[ "$FORGE_TESTS_FAILED" -eq 0 ]
```

- [x] **Step 4: Write a test that proves the harness itself works**

`test/test_harness.sh`:

```bash
assert_eq "a" "a" "assert_eq matches identical strings"
assert_contains "hello world" "lo wo" "assert_contains finds a substring"
```

- [x] **Step 5: Run it and verify it passes**

```bash
bash test/run.sh
```
Expected: `2 assertions, 0 failed`, exit 0.

- [x] **Step 6: Verify the harness actually detects failure**

```bash
printf 'assert_eq "a" "b" "deliberate failure"\n' > test/test_zz_tmp.sh
bash test/run.sh; echo "exit=$?"
rm test/test_zz_tmp.sh
```
Expected: `exit=1` and a `FAIL deliberate failure` line. A harness that cannot fail is worthless — this step is not optional.

- [x] **Step 7: Write the Makefile** (recipe lines must be real tabs, not spaces)

```make
.PHONY: verify lint json test

verify: lint json test

lint:
	@shellcheck $$(find . -name '*.sh' -not -path './node_modules/*')
	@echo "shellcheck ok"

json:
	@for f in $$(find . -name '*.json' -not -path './node_modules/*'); do \
		jq empty "$$f" >/dev/null || { echo "invalid json: $$f"; exit 1; }; \
	done
	@echo "json ok"

test:
	@bash test/run.sh
```

- [x] **Step 8: Extend .gitignore**

```
.DS_Store
node_modules/
*.cache
```

- [x] **Step 9: Commit**

```bash
git add -A && git commit -m "test: dependency-free bash test harness and make verify"
```

**Gate:**
```bash
cd /Users/andybass/Development/AI/project-setup && make verify
```

---

### Task 2: Plugin and marketplace manifests

**Files:**
- Create: `.claude-plugin/marketplace.json`
- Create: `forge/.claude-plugin/plugin.json`
- Create: `test/test_manifests.sh`
- Create: `README.md` (modify existing if present)

**Interfaces:**
- Produces: plugin name `forge`, version `0.1.0`. Every later task's component paths are relative to `forge/`.

**Steps:**

- [x] **Step 1: Write the failing test**

`test/test_manifests.sh`:

```bash
assert_eq "forge" "$(jq -r '.name' forge/.claude-plugin/plugin.json)" "plugin name is forge"
assert_eq "0.1.0" "$(jq -r '.version' forge/.claude-plugin/plugin.json)" "plugin version is 0.1.0"
assert_eq "forge" "$(jq -r '.plugins[0].name' .claude-plugin/marketplace.json)" "marketplace lists forge"
assert_eq "./forge" "$(jq -r '.plugins[0].source' .claude-plugin/marketplace.json)" "marketplace points at ./forge"
```

- [x] **Step 2: Run it and verify it fails**

```bash
bash test/run.sh
```
Expected: FAIL — the manifest files do not exist yet.

- [x] **Step 3: Write the plugin manifest**

`forge/.claude-plugin/plugin.json`:

```json
{
  "name": "forge",
  "version": "0.1.0",
  "description": "Scaffolds and governs AI development projects on Next.js, Supabase, Vercel and GitHub, with an Obsidian knowledge layer and a stage-aware status line.",
  "author": { "name": "Andy Bass", "email": "andy@netnerdventures.com" }
}
```

- [x] **Step 4: Write the marketplace manifest**

`.claude-plugin/marketplace.json`:

```json
{
  "name": "andybass-forge",
  "owner": { "name": "Andy Bass" },
  "plugins": [
    {
      "name": "forge",
      "source": "./forge",
      "description": "AI development project framework: scaffolding, knowledge layer, guard rails, status line."
    }
  ]
}
```

- [x] **Step 5: Run the test and verify it passes**

```bash
bash test/run.sh
```
Expected: 6 assertions, 0 failed.

- [x] **Step 6: Write README.md** with: what forge is (one paragraph), the install commands (`/plugin marketplace add andybass/forge`, `/plugin install forge`), a link to `docs/specs/2026-09-05-forge-design.md`, and a "Development" section documenting `make verify`.

- [x] **Step 7: Commit**

```bash
git add -A && git commit -m "feat: plugin and marketplace manifests"
```

**Gate:**
```bash
cd /Users/andybass/Development/AI/project-setup && make verify
```

---

### Task 3: Absorb setup-project-brain into the plugin

**Files:**
- Create: `forge/skills/project-brain/SKILL.md` (from `~/.claude/skills/setup-project-brain/SKILL.md`)
- Create: `forge/skills/project-brain/audit.sh` (from the same source)
- Create: `forge/skills/project-brain/templates/` — `CLAUDE.md`, `CONTEXT.md`, `STATE.md`, `Session-Log.md`, `plan.md`, `_index.md`
- Create: `test/test_skills.sh`
- Delete: `~/.claude/skills/setup-project-brain/` (after the copy is verified)

> **Execution notes (2026-09-05).** Two things the task text did not anticipate:
> 1. The inherited `audit.sh` carried four `A && B || C` constructs (SC2015) that fail `make verify`. Rewritten as `if/else` — forge owns the file now, so it meets forge's lint bar. Behaviour re-verified by running the audit against this repo; all four branches still fire correctly.
> 2. The inherited layer map set the `CLAUDE.md` ceiling at ~250 lines while the spec and the Phase 2 template test both say 200. Aligned to **200**; two documents stating different ceilings is precisely the drift this skill exists to prevent.

**Interfaces:**
- Produces: the canonical layer map. Phase 2's `forge-init` and Phase 4's `forge-adopt` both call this skill rather than restating the structure.

**Steps:**

- [x] **Step 1: Write the failing test**

`test/test_skills.sh`:

```bash
for s in project-brain; do
  f="forge/skills/$s/SKILL.md"
  assert_eq "1" "$([ -f "$f" ] && echo 1 || echo 0)" "$s SKILL.md exists"
  head -1 "$f" 2>/dev/null | grep -q '^---$' \
    && assert_eq "1" "1" "$s SKILL.md opens with frontmatter" \
    || assert_eq "1" "0" "$s SKILL.md opens with frontmatter"
  assert_contains "$(sed -n '1,20p' "$f" 2>/dev/null)" "name: $s" "$s frontmatter declares name: $s"
  assert_contains "$(sed -n '1,20p' "$f" 2>/dev/null)" "description:" "$s frontmatter has a description"
done
assert_eq "6" "$(find forge/skills/project-brain/templates -name '*.md' 2>/dev/null | wc -l | tr -d ' ')" "project-brain ships 6 templates"
```

- [x] **Step 2: Run it and verify it fails**

```bash
bash test/run.sh
```
Expected: FAIL — the skill has not been copied yet.

- [x] **Step 3: Copy the skill in**

```bash
mkdir -p forge/skills/project-brain
cp -R ~/.claude/skills/setup-project-brain/. forge/skills/project-brain/
ls -R forge/skills/project-brain
```

- [x] **Step 4: Rewrite the frontmatter**

Change `name: setup-project-brain` to `name: project-brain`. Update the `description` so it still lists the trigger phrases ("set up Claude for this project", "initialize the brain", "audit my Claude setup") and adds that it is invoked by `/forge-init` and `/forge-adopt`. Replace every in-body reference to `/setup-project-brain` with `project-brain`.

- [x] **Step 5: Update the layer map for the forge conventions**

In the layer-map table, change the spec row to `docs/specs/YYYY-MM-DD-slug.md` (not `docs/superpowers/specs/`), and add a row: `Project identity and env refs | .forge/config.json | edited in place`.

- [x] **Step 6: Run the test and verify it passes**

```bash
bash test/run.sh
```
Expected: all assertions pass.

- [x] **Step 7: Remove the old global copy**

```bash
rm -rf ~/.claude/skills/setup-project-brain
ls ~/.claude/skills
```
Expected: `setup-project-brain` is gone. Two definitions of the layer map is the failure mode this whole task exists to prevent.

- [x] **Step 8: Commit**

```bash
git add -A && git commit -m "feat: absorb setup-project-brain as forge/skills/project-brain"
```

**Gate:**
```bash
cd /Users/andybass/Development/AI/project-setup && make verify && test ! -d ~/.claude/skills/setup-project-brain && echo "old skill removed"
```

---

### Task 4: Stage inference (pure function)

**Files:**
- Create: `forge/lib/stage.sh`
- Create: `test/test_stage.sh`

**Interfaces:**
- Produces: `forge_stage <branch> <dirty> <has_spec> <has_plan> <ticked> <total> <gates_fresh>` printing one tab-separated line `<label>\t<ansi_code>\t<nudge>`. Task 6's renderer consumes exactly this.
- Consumes: nothing. No git, no filesystem, no I/O. This is deliberate — it makes all eight ladder rows testable in milliseconds.

> **Correction (2026-09-05, after this plan was archived).** This task's test asserted
> `SHIP` for the input `(feature/x, dirty=0, spec=1, plan=1, ticked=0, total=0)` under
> the name "empty plan does not divide by zero". It doesn't divide by zero — but `SHIP`
> was the wrong answer, and the assertion passing gave that no scrutiny.
>
> A plan file with **zero** checkboxes is not a finished plan; it is a document that is
> not a `/plan-execute` plan at all. The ladder could not tell the two apart, so both
> rendered `REVIEW`/`SHIP`. Found by dogfooding against `~/Development/js/council`,
> whose `docs/plans/` holds six planning documents and no checkboxes: on any feature
> branch it would have said "go review your work" for work that had never started.
>
> Fixed in `forge_stage` — the plan branch now requires `total > 0`, so a checkbox-less
> plan falls through to `PLAN` or `SPEC`. Four assertions added. The archived test text
> above is left as written; this note is the correction.

**Steps:**

- [x] **Step 1: Write the failing tests — all eight ladder rows plus edges**

`test/test_stage.sh`:

```bash
# shellcheck source=forge/lib/stage.sh
. forge/lib/stage.sh

label() { forge_stage "$@" | cut -f1; }
color() { forge_stage "$@" | cut -f2; }
nudge() { forge_stage "$@" | cut -f3; }

#              branch      dirty spec plan tick tot fresh
assert_eq "PROD"      "$(label main       0 1 1 3 3 1)" "main is PROD"
assert_eq "31"        "$(color main       0 1 1 3 3 1)" "PROD is red"
assert_eq "PROMOTE"   "$(label staging    0 1 1 3 3 1)" "staging with fresh gates is PROMOTE"
assert_eq "VERIFY"    "$(label staging    0 1 1 3 3 0)" "staging with stale gates is VERIFY"
assert_eq "SPEC"      "$(label feature/x  0 0 0 0 0 1)" "no spec and no plan is SPEC"
assert_eq "PLAN"      "$(label feature/x  0 1 0 0 0 1)" "spec but no plan is PLAN"
assert_eq "BUILD 3/7" "$(label feature/x  2 1 1 3 7 1)" "unticked boxes is BUILD with progress"
assert_eq "32"        "$(color feature/x  2 1 1 3 7 1)" "BUILD is green"
assert_eq "REVIEW"    "$(label feature/x  2 1 1 7 7 1)" "plan complete and dirty is REVIEW"
assert_eq "SHIP"      "$(label feature/x  0 1 1 7 7 1)" "plan complete and clean is SHIP"

# Edges
assert_eq "SHIP"      "$(label feature/x  0 1 1 0 0 1)" "empty plan does not divide by zero"
assert_eq "PROD"      "$(label main       9 0 0 0 0 0)" "main wins over every other condition"
assert_contains "$(nudge feature/x 2 1 1 3 7 1)" "/plan-execute" "BUILD nudges to /plan-execute"
assert_contains "$(nudge main 0 1 1 3 3 1)" "branch first" "PROD nudges to branch first"
```

- [x] **Step 2: Run and verify it fails**

```bash
bash test/run.sh
```
Expected: FAIL — `forge/lib/stage.sh` does not exist, sourcing it errors.

- [x] **Step 3: Implement the ladder**

`forge/lib/stage.sh`:

```bash
#!/usr/bin/env bash
# Pure stage inference. No I/O, no git, no filesystem. Safe to source anywhere.
#
# forge_stage <branch> <dirty> <has_spec> <has_plan> <ticked> <total> <gates_fresh>
#   dirty       integer count of modified files
#   has_spec    1|0
#   has_plan    1|0
#   ticked      integer
#   total       integer
#   gates_fresh 1|0
# Prints: "<label>\t<ansi_code>\t<nudge>"

forge_stage() {
  local branch="$1" dirty="$2" has_spec="$3" has_plan="$4"
  local ticked="$5" total="$6" gates_fresh="$7"

  if [ "$branch" = "main" ]; then
    printf 'PROD\t31\tread-only — branch first\n'
    return 0
  fi

  if [ "$branch" = "staging" ]; then
    if [ "$gates_fresh" = "1" ]; then
      printf 'PROMOTE\t33\t/promote\n'
    else
      printf 'VERIFY\t33\tdeploy-verifier\n'
    fi
    return 0
  fi

  if [ "$has_plan" = "1" ]; then
    if [ "$ticked" -lt "$total" ]; then
      printf 'BUILD %s/%s\t32\t/plan-execute\n' "$ticked" "$total"
      return 0
    fi
    if [ "$dirty" -gt 0 ]; then
      printf 'REVIEW\t35\t/second-opinion → /code-review\n'
      return 0
    fi
    printf 'SHIP\t35\tPR → staging\n'
    return 0
  fi

  if [ "$has_spec" = "1" ]; then
    printf 'PLAN\t36\tsuperpowers:writing-plans\n'
    return 0
  fi

  printf 'SPEC\t36\tspec-interviewer\n'
}
```

- [x] **Step 4: Run and verify it passes**

```bash
bash test/run.sh
```
Expected: 14 new assertions pass, 0 failed.

- [x] **Step 5: Commit**

```bash
git add -A && git commit -m "feat: pure stage inference ladder"
```

**Gate:**
```bash
cd /Users/andybass/Development/AI/project-setup && make verify
```

---

### Task 5: Project probes (git and filesystem)

**Files:**
- Create: `forge/lib/project.sh`
- Create: `test/test_project.sh`

**Interfaces:**
- Consumes: nothing from Task 4.
- Produces:
  - `forge_root [dir]` → project root containing `.forge/config.json`, or exit 1
  - `forge_git_state <root>` → `branch\tdirty`
  - `forge_has_spec <root>` → `1|0`
  - `forge_plan_for <root> <branch>` → plan path or empty
  - `forge_plan_progress <planfile>` → `ticked\ttotal`
  - `forge_gates_fresh <root>` → `1|0`

  Task 6 calls all six.

> **Execution notes (2026-09-05).** Two defects in the task text as written, both fixed in the committed test:
> 1. `mktemp -d` on macOS returns `/var/...`, but `forge_root` resolves symlinks via `cd`/`pwd` and returns `/private/var/...`. The fixture path must be normalised at creation: `FIX="$(cd "$(mktemp -d)" && pwd)"`.
> 2. The fixture used `commit --allow-empty`, leaving `.forge/config.json` untracked — so the "clean tree is 0 dirty" assertion saw 1. The fixture must `git add -A` before its first commit. The implementation was correct; the test's premise was not.
>
> Also: the plan's `ls -t | grep -v` for newest-plan selection trips SC2010. Replaced with an mtime loop using `stat -f` (BSD/macOS, consistent with the existing platform targeting).

**Steps:**

- [x] **Step 1: Write the failing tests using a throwaway fixture repo**

`test/test_project.sh`:

```bash
# shellcheck source=forge/lib/project.sh
. forge/lib/project.sh

FIX="$(mktemp -d)"
mkdir -p "$FIX/.forge" "$FIX/docs/specs" "$FIX/docs/plans" "$FIX/src"
echo '{"project":"fixture"}' > "$FIX/.forge/config.json"
git -C "$FIX" init -q -b main
git -C "$FIX" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init

assert_eq "$FIX" "$(forge_root "$FIX/src")" "forge_root walks up to .forge/config.json"
assert_eq "1" "$(forge_root /tmp >/dev/null 2>&1; echo $?)" "forge_root fails outside a forge project"

assert_eq "main" "$(forge_git_state "$FIX" | cut -f1)" "reads the branch"
assert_eq "0"    "$(forge_git_state "$FIX" | cut -f2)" "clean tree is 0 dirty"
echo "x" > "$FIX/src/a.ts"
assert_eq "1"    "$(forge_git_state "$FIX" | cut -f2)" "one untracked file is 1 dirty"

assert_eq "0" "$(forge_has_spec "$FIX")" "no spec files means 0"
touch "$FIX/docs/specs/2026-01-01-x.md"
assert_eq "1" "$(forge_has_spec "$FIX")" "a spec file means 1"

printf -- '- [x] a\n- [x] b\n- [ ] c\n' > "$FIX/docs/plans/2026-01-01-feature-auth.md"
assert_eq "$FIX/docs/plans/2026-01-01-feature-auth.md" \
  "$(forge_plan_for "$FIX" feature/auth)" "matches a plan by branch slug"
assert_eq "2" "$(forge_plan_progress "$FIX/docs/plans/2026-01-01-feature-auth.md" | cut -f1)" "counts ticked boxes"
assert_eq "3" "$(forge_plan_progress "$FIX/docs/plans/2026-01-01-feature-auth.md" | cut -f2)" "counts total boxes"
assert_eq "0" "$(forge_plan_progress "$FIX/docs/plans/nope.md" | cut -f2)" "missing plan is 0 total"

assert_eq "0" "$(forge_gates_fresh "$FIX")" "no stamp means gates are stale"
touch "$FIX/.forge/last-verify"
assert_eq "1" "$(forge_gates_fresh "$FIX")" "stamp newer than sources means fresh"
sleep 1; touch "$FIX/src/a.ts"
assert_eq "0" "$(forge_gates_fresh "$FIX")" "source newer than stamp means stale"

rm -rf "$FIX"
```

- [x] **Step 2: Run and verify it fails**

```bash
bash test/run.sh
```
Expected: FAIL — `forge/lib/project.sh` does not exist.

- [x] **Step 3: Implement the probes**

`forge/lib/project.sh`:

```bash
#!/usr/bin/env bash
# Filesystem and git probes for a forge project. macOS-targeted (uses stat -f).

forge_root() {
  local d="${1:-$PWD}"
  d="$(cd "$d" 2>/dev/null && pwd)" || return 1
  while [ "$d" != "/" ]; do
    if [ -f "$d/.forge/config.json" ]; then
      printf '%s\n' "$d"
      return 0
    fi
    d="$(dirname "$d")"
  done
  return 1
}

forge_git_state() {
  local root="$1" branch dirty
  branch="$(git -C "$root" symbolic-ref --quiet --short HEAD 2>/dev/null)" || branch="detached"
  dirty="$(git -C "$root" status --porcelain 2>/dev/null | grep -c '^' || true)"
  printf '%s\t%s\n' "$branch" "${dirty:-0}"
}

forge_has_spec() {
  local root="$1" found
  found="$(find "$root/docs/specs" -maxdepth 1 -name '*.md' -print -quit 2>/dev/null)"
  [ -n "$found" ] && printf '1\n' || printf '0\n'
}

forge_plan_for() {
  local root="$1" branch="$2" slug plan
  slug="${branch##*/}"
  plan="$(find "$root/docs/plans" -maxdepth 1 -name "*${slug}*.md" -print -quit 2>/dev/null)"
  if [ -z "$plan" ]; then
    plan="$(ls -t "$root"/docs/plans/*.md 2>/dev/null | grep -v '_template\.md$' | head -1)"
  fi
  printf '%s\n' "$plan"
}

forge_plan_progress() {
  local f="$1" ticked total
  if [ ! -f "$f" ]; then
    printf '0\t0\n'
    return 0
  fi
  ticked="$(grep -c '^- \[x\]' "$f" 2>/dev/null || true)"
  total="$(grep -c '^- \[[ x]\]' "$f" 2>/dev/null || true)"
  printf '%s\t%s\n' "${ticked:-0}" "${total:-0}"
}

forge_gates_fresh() {
  local root="$1" stamp="$1/.forge/last-verify" newer
  if [ ! -f "$stamp" ]; then
    printf '0\n'
    return 0
  fi
  newer="$(find "$root" \
    \( -path "$root/node_modules" -o -path "$root/.git" -o -path "$root/.next" \) -prune -o \
    -type f \( -name '*.ts' -o -name '*.tsx' -o -name '*.sql' \) -newer "$stamp" -print -quit 2>/dev/null)"
  [ -n "$newer" ] && printf '0\n' || printf '1\n'
}
```

- [x] **Step 4: Run and verify it passes**

```bash
bash test/run.sh
```
Expected: all assertions pass. Note the fixture uses `sleep 1` because HFS+/APFS `find -newer` has one-second granularity in some configurations — do not remove it.

- [x] **Step 5: Commit**

```bash
git add -A && git commit -m "feat: git and filesystem probes for forge projects"
```

**Gate:**
```bash
cd /Users/andybass/Development/AI/project-setup && make verify
```

---

### Task 6: Status line renderer

**Files:**
- Create: `forge/statusline/forge-statusline.sh`
- Create: `test/fixtures/statusline-input.json`
- Create: `test/test_statusline.sh`

**Interfaces:**
- Consumes: `forge_stage` (Task 4) and all six probes (Task 5).
- Produces: an executable reading the status line JSON on stdin and printing one or two rows.

**Steps:**

- [x] **Step 1: Create the stdin fixture** (fields verbatim from the verified schema in the spec)

`test/fixtures/statusline-input.json`:

```json
{
  "cwd": "/tmp/forge-fixture",
  "session_id": "test-session-0001",
  "transcript_path": "/tmp/t.jsonl",
  "model": { "id": "claude-opus-5", "display_name": "Opus" },
  "workspace": {
    "current_dir": "/tmp/forge-fixture",
    "project_dir": "/tmp/forge-fixture",
    "added_dirs": [],
    "repo": { "host": "github.com", "owner": "andybass", "name": "fixture" }
  },
  "version": "2.1.261",
  "output_style": { "name": "default" },
  "cost": { "total_cost_usd": 2.14, "total_duration_ms": 45000 },
  "context_window": { "used_percentage": 41, "remaining_percentage": 59, "context_window_size": 1000000 },
  "exceeds_200k_tokens": false
}
```

- [x] **Step 2: Write the failing tests**

`test/test_statusline.sh`:

```bash
SL=forge/statusline/forge-statusline.sh
FIX=/tmp/forge-fixture
rm -rf "$FIX"; mkdir -p "$FIX/.forge" "$FIX/docs/plans" "$FIX/docs/specs"
echo '{"project":"fixture"}' > "$FIX/.forge/config.json"
git -C "$FIX" init -q -b feature/auth
git -C "$FIX" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
touch "$FIX/docs/specs/2026-01-01-x.md"
printf -- '- [x] a\n- [ ] b\n' > "$FIX/docs/plans/2026-01-01-feature-auth.md"

run_sl() { rm -f "${TMPDIR:-/tmp}/forge-status-test-session-0001.cache"; bash "$SL" < test/fixtures/statusline-input.json; }

OUT="$(run_sl)"
assert_eq "2" "$(printf '%s\n' "$OUT" | wc -l | tr -d ' ')" "forge project renders two rows"
assert_contains "$OUT" "fixture"     "row 1 names the project"
assert_contains "$OUT" "feature/auth" "row 1 shows the branch"
assert_contains "$OUT" "41%"          "row 1 shows context percentage"
assert_contains "$OUT" "2.14"         "row 1 shows cost"
assert_contains "$OUT" "BUILD 1/2"    "row 2 shows the stage with progress"
assert_contains "$OUT" "/plan-execute" "row 2 shows the nudge"

# Stale-gate overlay: no .forge/last-verify exists, so gates are stale
assert_contains "$OUT" "pnpm verify" "stale gates add the verify overlay"

# Exit code must always be 0
run_sl >/dev/null 2>&1; assert_eq "0" "$?" "status line always exits 0"

# Non-forge directory degrades to one row and still exits 0
rm -f "$FIX/.forge/config.json"
OUT2="$(run_sl)"
assert_eq "1" "$(printf '%s\n' "$OUT2" | wc -l | tr -d ' ')" "non-forge project renders one row"
assert_contains "$OUT2" "Opus" "minimal row names the model"

# Garbage on stdin must not crash it
BAD="$(printf 'not json' | bash "$SL"; echo "exit=$?")"
assert_contains "$BAD" "exit=0" "invalid stdin still exits 0"

rm -rf "$FIX"
```

- [x] **Step 3: Run and verify it fails**

```bash
bash test/run.sh
```
Expected: FAIL — the renderer does not exist.

- [x] **Step 4: Implement the renderer**

`forge/statusline/forge-statusline.sh`:

```bash
#!/usr/bin/env bash
# Forge status line. Reads Claude Code status JSON on stdin, prints 1-2 rows.
# Never exits non-zero, never writes to stderr.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../lib/stage.sh
. "$HERE/../lib/stage.sh" 2>/dev/null || exit 0
# shellcheck source=../lib/project.sh
. "$HERE/../lib/project.sh" 2>/dev/null || exit 0

main() {
  local input dir session model ctx cost
  input="$(cat)"

  IFS=$'\t' read -r dir session model ctx cost <<EOF
$(printf '%s' "$input" | jq -r '[
    (.workspace.current_dir // .cwd // "."),
    (.session_id // "nosession"),
    (.model.display_name // "?"),
    (.context_window.used_percentage // 0),
    (.cost.total_cost_usd // 0)
  ] | @tsv' 2>/dev/null)
EOF

  [ -n "${dir:-}" ] || dir="."
  [ -n "${session:-}" ] || session="nosession"
  [ -n "${ctx:-}" ] || ctx=0
  [ -n "${cost:-}" ] || cost=0

  local root
  if ! root="$(forge_root "$dir" 2>/dev/null)"; then
    minimal_row "$model" "$dir" "$ctx"
    return 0
  fi

  local cache name branch dirty stage color nudge fresh now mtime
  cache="${TMPDIR:-/tmp}/forge-status-${session}.cache"
  now="$(date +%s)"
  mtime=0
  # stat -f is BSD/macOS. This tool is macOS-targeted.
  [ -f "$cache" ] && mtime="$(stat -f %m "$cache" 2>/dev/null || echo 0)"

  if [ -f "$cache" ] && [ "$((now - mtime))" -lt 3 ]; then
    IFS=$'\t' read -r name branch dirty stage color nudge fresh < "$cache"
  else
    name="$(basename "$root")"
    IFS=$'\t' read -r branch dirty <<EOF
$(forge_git_state "$root")
EOF
    local has_spec has_plan plan ticked total
    has_spec="$(forge_has_spec "$root")"
    plan="$(forge_plan_for "$root" "$branch")"
    has_plan=0; [ -n "$plan" ] && has_plan=1
    IFS=$'\t' read -r ticked total <<EOF
$(forge_plan_progress "$plan")
EOF
    fresh="$(forge_gates_fresh "$root")"
    IFS=$'\t' read -r stage color nudge <<EOF
$(forge_stage "$branch" "$dirty" "$has_spec" "$has_plan" "$ticked" "$total" "$fresh")
EOF
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
      "$name" "$branch" "$dirty" "$stage" "$color" "$nudge" "$fresh" > "$cache"
  fi

  local dirtymark=""
  [ "${dirty:-0}" -gt 0 ] && dirtymark=" ✚${dirty}"

  printf '\033[2m⚒\033[0m %s  \033[2m⎇\033[0m %s%s  \033[2m◷\033[0m %s%%  \033[2m$%s\033[0m\n' \
    "$name" "$branch" "$dirtymark" "$ctx" "$cost"

  local overlay=""
  [ "${fresh:-1}" = "0" ] && [ "$stage" != "PROD" ] && overlay="  \033[33m! pnpm verify\033[0m"
  if [ "${ctx%%.*}" -gt 70 ] 2>/dev/null; then
    overlay="${overlay}  \033[33m⏳${ctx}% — /wrap\033[0m"
  fi

  # shellcheck disable=SC2059
  printf "\033[${color}m▸ %s\033[0m — %s${overlay}\n" "$stage" "$nudge"
}

minimal_row() {
  local model="$1" dir="$2" ctx="$3" branch dirty dirtymark=""
  branch="$(git -C "$dir" symbolic-ref --quiet --short HEAD 2>/dev/null || echo '-')"
  dirty="$(git -C "$dir" status --porcelain 2>/dev/null | grep -c '^' || true)"
  [ "${dirty:-0}" -gt 0 ] && dirtymark=" ✚${dirty}"
  printf '\033[2m%s\033[0m · %s  \033[2m⎇\033[0m %s%s  \033[2m◷\033[0m %s%%\n' \
    "$model" "$(basename "$dir")" "$branch" "$dirtymark" "$ctx"
}

main || true
exit 0
```

- [x] **Step 5: Make it executable and run the tests**

```bash
chmod +x forge/statusline/forge-statusline.sh
bash test/run.sh
```
Expected: all assertions pass.

- [x] **Step 6: Measure the latency — this is a real constraint, not a nicety**

```bash
mkdir -p /tmp/forge-fixture/.forge && echo '{}' > /tmp/forge-fixture/.forge/config.json
git -C /tmp/forge-fixture init -q 2>/dev/null || true
time (for i in 1 2 3 4 5 6 7 8 9 10; do \
  bash forge/statusline/forge-statusline.sh < test/fixtures/statusline-input.json >/dev/null; done)
```
Expected: total real time under 1.0s for 10 runs (100ms each worst case, with cache misses on the first). If it exceeds this, reduce work in `forge_gates_fresh` before proceeding — an in-flight status line script is cancelled when a new update fires.

- [x] **Step 7: Commit**

```bash
git add -A && git commit -m "feat: stage-aware status line renderer with session-keyed cache"
```

**Gate:**
```bash
cd /Users/andybass/Development/AI/project-setup && make verify
```

---

### Task 7: Idempotent status line installer

**Files:**
- Create: `forge/statusline/install.sh`
- Create: `test/test_install.sh`

**Interfaces:**
- Consumes: `forge/statusline/forge-statusline.sh`, `forge/lib/*.sh`.
- Produces: `~/.claude/statusline/forge.sh` plus `lib/` alongside it, and a `statusLine` key in `~/.claude/settings.json`.

**Rationale:** `statusLine` is a settings key, not a plugin component type, and plugin cache paths are version-stamped. Copying to a stable path is what survives plugin upgrades. This is the only part of forge that writes to global config.

**Steps:**

- [x] **Step 1: Write the failing test** — it must run against a fake HOME so the developer's real settings are never touched

`test/test_install.sh`:

```bash
FAKE="$(mktemp -d)"
mkdir -p "$FAKE/.claude"
echo '{"model":"opus[1m]","permissions":{"allow":[]}}' > "$FAKE/.claude/settings.json"

HOME="$FAKE" bash forge/statusline/install.sh >/dev/null

assert_eq "1" "$([ -x "$FAKE/.claude/statusline/forge.sh" ] && echo 1 || echo 0)" "installs an executable script"
assert_eq "1" "$([ -f "$FAKE/.claude/statusline/lib/stage.sh" ] && echo 1 || echo 0)" "installs the lib alongside it"
assert_eq "command" "$(jq -r '.statusLine.type' "$FAKE/.claude/settings.json")" "sets statusLine.type"
assert_contains "$(jq -r '.statusLine.command' "$FAKE/.claude/settings.json")" "statusline/forge.sh" "points at the stable path"
assert_eq "opus[1m]" "$(jq -r '.model' "$FAKE/.claude/settings.json")" "preserves unrelated settings keys"

# Idempotency: running twice must not change the file
BEFORE="$(md5 -q "$FAKE/.claude/settings.json")"
HOME="$FAKE" bash forge/statusline/install.sh >/dev/null
assert_eq "$BEFORE" "$(md5 -q "$FAKE/.claude/settings.json")" "second run is a no-op"

# A corrupt settings file must abort rather than clobber
echo 'not json' > "$FAKE/.claude/settings.json"
HOME="$FAKE" bash forge/statusline/install.sh >/dev/null 2>&1
assert_eq "not json" "$(cat "$FAKE/.claude/settings.json")" "refuses to overwrite unparseable settings"

rm -rf "$FAKE"
```

- [x] **Step 2: Run and verify it fails**

```bash
bash test/run.sh
```
Expected: FAIL — the installer does not exist.

- [x] **Step 3: Implement the installer**

`forge/statusline/install.sh`:

```bash
#!/usr/bin/env bash
# Installs the forge status line to a stable path and registers it in settings.json.
# Idempotent. Refuses to touch an unparseable settings file.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEST="$HOME/.claude/statusline"
SETTINGS="$HOME/.claude/settings.json"
CMD="$DEST/forge.sh"

mkdir -p "$DEST/lib"
cp "$HERE/forge-statusline.sh" "$CMD"
cp "$HERE/../lib/stage.sh" "$HERE/../lib/project.sh" "$DEST/lib/"
chmod +x "$CMD"
echo "installed: $CMD"

if [ ! -f "$SETTINGS" ]; then
  printf '{"statusLine":{"type":"command","command":"%s","padding":0}}\n' "$CMD" > "$SETTINGS"
  echo "created: $SETTINGS"
  exit 0
fi

if ! jq empty "$SETTINGS" >/dev/null 2>&1; then
  echo "refusing to modify unparseable $SETTINGS" >&2
  exit 1
fi

tmp="$(mktemp)"
jq --arg cmd "$CMD" \
  '.statusLine = {type: "command", command: $cmd, padding: 0}' \
  "$SETTINGS" > "$tmp" && mv "$tmp" "$SETTINGS"
echo "registered statusLine in $SETTINGS"
```

- [x] **Step 4: Fix the source paths inside the installed copy**

The installed `forge.sh` sources `$HERE/../lib/*.sh`, but at `~/.claude/statusline/forge.sh` the lib sits at `$HERE/lib/`. Change the two source lines in `forge-statusline.sh` to try both, in this order:

```bash
for d in "$HERE/../lib" "$HERE/lib"; do
  [ -f "$d/stage.sh" ] && { . "$d/stage.sh"; . "$d/project.sh"; break; }
done
```

Re-run `bash test/run.sh` after this edit — Task 6's tests must still pass.

- [x] **Step 5: Run and verify it passes**

```bash
bash test/run.sh
```
Expected: all assertions pass, including the two idempotency and corruption cases.

- [x] **Step 6: Install it for real and look at it**

```bash
bash forge/statusline/install.sh
jq '.statusLine' ~/.claude/settings.json
```
Expected: the `statusLine` block is present and every pre-existing key in `settings.json` is untouched. Confirm `hooks`, `permissions`, and `model` all survived.

- [x] **Step 7: Commit**

```bash
git add -A && git commit -m "feat: idempotent status line installer"
```

**Gate:**
```bash
cd /Users/andybass/Development/AI/project-setup && make verify && jq -e '.statusLine.type == "command"' ~/.claude/settings.json
```

---

### Task 8: Publish to a private GitHub repo

**Files:**
- Modify: `README.md`
- Create: `brain/Decisions/2026-09-05-statusline-installed-to-stable-path.md`

**Steps:**

- [x] **Step 1: Record the decision** in `brain/Decisions/2026-09-05-statusline-installed-to-stable-path.md`: the context (plugin cache paths are version-stamped), the options considered (`${CLAUDE_PLUGIN_ROOT}` reference vs. copy to stable path vs. per-project copy), the choice, and the consequence (forge writes to global settings exactly once).

- [x] **Step 2: Create the private repo and push**

```bash
gh repo create andybass/forge --private --source=. --remote=origin --push
gh repo view andybass/forge --json name,visibility
```
Expected: `{"name":"forge","visibility":"PRIVATE"}`.

- [x] **Step 3: ~~Install the plugin in Claude Code~~ — moved to Post-merge verification**

> **Plan defect (2026-09-05).** This was written as a task step, but `/plugin marketplace add`
> and `/plugin install` run in the Claude Code UI, not in a shell — an executing agent cannot
> perform them, and no gate can assert them. It also requires a restart to take effect, which
> is the definition of a post-merge check. Moved to **Post-merge verification** item 0.
> Left ticked here only to mark it relocated, not done.

- [x] **Step 4: Commit any README updates**

```bash
git add -A && git commit -m "docs: install instructions and statusline decision record" && git push
```

**Gate:**
```bash
cd /Users/andybass/Development/AI/project-setup && make verify && git status --porcelain | grep -q . && echo "DIRTY - commit first" && exit 1 || gh repo view andybass/forge --json visibility -q .visibility
```

---

## Post-merge verification

Human-only checks. These need a real terminal and a Claude Code restart; they do not belong in a task gate.

0. **Install the plugin** (Claude Code UI, not a shell — relocated from Task 8 Step 3):
   ```
   /plugin marketplace add andybass/forge
   /plugin install forge
   ```
   Then confirm `project-brain` is offered when you ask Claude to "set up the project brain".

1. **Restart Claude Code and look at the status line.** Confirm two rows render, colours appear, and nothing is garbled. The docs warn that multi-line output with escape codes is more prone to rendering artefacts than single-line — if row 2 flickers or wraps badly, fall back to a single row joined with `·`.
2. **Measure real latency in situ.** Type quickly and confirm the status line keeps up. If it visibly lags, the 300ms debounce is cancelling in-flight runs.
3. **Resolve the `${CLAUDE_PLUGIN_ROOT}` question by experiment.** Temporarily set `statusLine.command` to `"${CLAUDE_PLUGIN_ROOT}/statusline/forge-statusline.sh"`, restart, and observe whether it renders. Record the answer in `brain/Decisions/`. If it expands, the copy step in Task 7 can be dropped in a later version — do not assume either way.
4. **Open a non-forge repo** (e.g. `~/Development/AI/hermes`) and confirm the minimal single row renders and nothing errors.
5. **Confirm the old skill is gone:** `ls ~/.claude/skills` shows no `setup-project-brain`, and asking Claude to "set up the project brain" resolves to the plugin's `project-brain`.
