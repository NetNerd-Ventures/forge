# shellcheck shell=bash
# shellcheck source=forge/lib/recall.sh
. forge/lib/recall.sh

mkrepo() {  # mkrepo <dir> — a git repo with one commit
  git -C "$1" init -q -b main
  echo seed > "$1/seed.txt"
  git -C "$1" add -A
  git -C "$1" -c user.email=t@t -c user.name=t commit -q -m "add the seed file"
}
val() { printf '%s' "$1" | grep "^$2=" | head -1 | cut -d= -f2-; }
vals() { printf '%s' "$1" | grep "^$2=" | cut -d= -f2-; }

# ── 1. plain git repo, clean tree, commits only ───────────────────────────────
R1="$(cd "$(mktemp -d)" && pwd)"; mkrepo "$R1"
O1="$(forge_recall "$R1")"
assert_eq "main" "$(val "$O1" branch)" "reports the branch in a plain repo"
assert_eq "commit" "$(val "$O1" last_kind)" "clean tree: the last thing done is the last commit"
assert_contains "$O1" "add the seed file" "names the commit subject"
assert_eq "none" "$(val "$O1" next_kind)" "a plain repo with nothing recorded says so"

# ── 2. dirty tree beats the last commit ───────────────────────────────────────
echo "work in progress" > "$R1/wip.ts"
O2="$(forge_recall "$R1")"
assert_eq "in_progress" "$(val "$O2" last_kind)" "dirty tree: uncommitted work is the last thing done"
assert_contains "$O2" "wip.ts" "names the most recently touched file"
assert_eq "1" "$(val "$O2" dirty)" "counts the dirty files"

# ── 3. docs/plans but no brain ────────────────────────────────────────────────
R2="$(cd "$(mktemp -d)" && pwd)"; mkrepo "$R2"
mkdir -p "$R2/docs/plans"
printf -- '### Task 1\n- [x] done thing\n- [ ] the next real task\n- [ ] a later task\n' \
  > "$R2/docs/plans/2026-01-01-feature-thing.md"
O3="$(forge_recall "$R2")"
assert_eq "plan" "$(val "$O3" next_kind)" "falls back to the plan when there is no brain"
assert_contains "$O3" "the next real task" "names the next unticked task"
assert_eq "1/3" "$(val "$O3" plan_progress)" "reports plan progress"

# ── 4. forge repo with a brain: STATE.md wins over the plan ───────────────────
R3="$(cd "$(mktemp -d)" && pwd)"; mkrepo "$R3"
mkdir -p "$R3/.forge" "$R3/brain" "$R3/docs/plans"
jq -n '{project:"acme"}' > "$R3/.forge/config.json"
printf '# State\n\n- [ ] rate limiting is unbounded\n- [ ] decide soft vs hard delete\n- [x] closed one\n' \
  > "$R3/brain/STATE.md"
printf -- '- [ ] plan task\n' > "$R3/docs/plans/2026-01-01-x.md"
O4="$(forge_recall "$R3")"
assert_eq "state" "$(val "$O4" next_kind)" "STATE.md takes priority over the plan"
assert_contains "$O4" "rate limiting is unbounded" "lists open items from STATE.md"
assert_eq "0" "$(vals "$O4" next | grep -c 'closed one' || true)" "ticked STATE items are not listed as open"
assert_eq "2" "$(vals "$O4" next | grep -c . || true)" "lists both open items"

# ── 5. unwrapped detection ────────────────────────────────────────────────────
VAULT="$(cd "$(mktemp -d)" && pwd)"; mkdir -p "$VAULT/Sessions"
jq -n --arg v "$VAULT" '{vault:$v}' > "$R3/.forge/local.json"
printf '# Session: an old session\n' > "$VAULT/Sessions/2020-01-01-old.md"
# Give it an mtime that matches its name. Unwrapped compares TIMESTAMPS, so a
# 2020-named note with a 2026 mtime is a fixture that cannot happen in reality.
touch -t 202001010900 "$VAULT/Sessions/2020-01-01-old.md"
O5="$(forge_recall "$R3")"
assert_eq "yes" "$(val "$O5" unwrapped)" "commits newer than the last session note means unwrapped"
assert_contains "$O5" "an old session" "reports the last session title"
printf '# Session: a fresh session\n' > "$VAULT/Sessions/2099-01-01-fresh.md"
O6="$(forge_recall "$R3")"
assert_eq "no" "$(val "$O6" unwrapped)" "a session note newer than the last commit means wrapped"

# ── 6. degenerate inputs must not error ───────────────────────────────────────
EMPTY="$(cd "$(mktemp -d)" && pwd)"; git -C "$EMPTY" init -q -b main
O7="$(forge_recall "$EMPTY"; echo "exit=$?")"
assert_contains "$O7" "exit=0" "a repo with no commits exits 0"
assert_eq "none" "$(val "$O7" last_kind)" "no commits means nothing done yet"

NOGIT="$(cd "$(mktemp -d)" && pwd)"
O8="$(forge_recall "$NOGIT"; echo "exit=$?")"
assert_contains "$O8" "exit=0" "a non-git directory exits 0"

O9="$(forge_recall /nonexistent; echo "exit=$?")"
assert_contains "$O9" "exit=0" "a missing directory exits 0"

rm -rf "$R1" "$R2" "$R3" "$VAULT" "$EMPTY" "$NOGIT"

# ── 7. STATE.md as the TEMPLATE actually writes it: sections + plain bullets ───
# forge's own templates/STATE.md has no checkboxes at all. Reading only `- [ ]` meant
# the SessionStart hook could never show open items from a real STATE.md — it passed
# only because the fixtures above were written with checkboxes.
R4="$(cd "$(mktemp -d)" && pwd)"; mkrepo "$R4"
mkdir -p "$R4/brain"
cat > "$R4/brain/STATE.md" <<'STATE'
# STATE — open threads

**Last pruned:** 2026-09-01 (closed the auth thread)

## Act now

- `chore/forge-adopt` is local only. Push it and open the PR against `main`.
- The working tree has 187 untracked paths. Triage: commit, gitignore, or delete.

## In flight

- **CI on `main` has not been green in its last 60 runs.** Fix billing first.
  This continuation line must not become its own item.

## Waiting on someone

- [x] this one is closed and must not be listed
STATE
O10="$(forge_recall "$R4")"
assert_eq "state" "$(val "$O10" next_kind)" "plain-bullet STATE.md is recognised as open items"
assert_contains "$O10" "chore/forge-adopt" "reads a plain bullet"
assert_contains "$O10" "187 untracked paths" "reads a second plain bullet"
assert_eq "0" "$(vals "$O10" next | grep -c 'continuation line' || true)" "an indented continuation is not a separate item"
assert_eq "0" "$(vals "$O10" next | grep -c 'this one is closed' || true)" "a ticked checkbox is not listed as open"
assert_eq "3" "$(vals "$O10" next | grep -c . || true)" "caps the list at three items"
rm -rf "$R4"

# ── 8. unwrapped must work at TIMESTAMP granularity, not date granularity ─────
# Comparing YYYY-MM-DD meant the marker could only fire when you committed on a later
# DAY than your last session note — never same-day, which is when you most want it.
R5="$(cd "$(mktemp -d)" && pwd)"; mkrepo "$R5"
mkdir -p "$R5/.forge"
jq -n '{project:"x"}' > "$R5/.forge/config.json"
V5="$(cd "$(mktemp -d)" && pwd)"; mkdir -p "$V5/Sessions"
jq -n --arg v "$V5" '{vault:$v}' > "$R5/.forge/local.json"
TODAY="$(date +%Y-%m-%d)"
# Session note written, THEN a commit — same day, minutes apart.
printf '# Session: wrapped earlier today\n' > "$V5/Sessions/${TODAY}-earlier.md"
touch -t "$(date -v-2H '+%Y%m%d%H%M' 2>/dev/null || date -d '2 hours ago' '+%Y%m%d%H%M')" "$V5/Sessions/${TODAY}-earlier.md"
echo more > "$R5/later.txt"; git -C "$R5" add -A
git -C "$R5" -c user.email=t@t -c user.name=t commit -q -m "work done after the note"
assert_eq "yes" "$(forge_recall "$R5" | grep '^unwrapped=' | cut -d= -f2-)" \
  "a commit made after a same-day session note counts as unwrapped"

# Touch the note to now: it is newer than the commit, so the work IS wrapped.
touch "$V5/Sessions/${TODAY}-earlier.md"
assert_eq "no" "$(forge_recall "$R5" | grep '^unwrapped=' | cut -d= -f2-)" \
  "a session note newer than the last commit means wrapped, same day"
rm -rf "$R5" "$V5"

# ── 9. sourced without its sibling libs, it must degrade LOUDLY not silently ───
# BASH_SOURCE is empty under zsh, so the sibling libs failed to load and the vault
# block produced no output at all — indistinguishable from "you have no session notes".
R6="$(cd "$(mktemp -d)" && pwd)"; mkrepo "$R6"
mkdir -p "$R6/.forge"; jq -n '{project:"z"}' > "$R6/.forge/config.json"
V6="$(cd "$(mktemp -d)" && pwd)"; mkdir -p "$V6/Sessions"
jq -n --arg v "$V6" '{vault:$v}' > "$R6/.forge/local.json"
printf '# Session: it loaded\n' > "$V6/Sessions/2026-01-01-a.md"
ISOLATED="$(bash -c 'unset -f forge_plan_for forge_plan_progress forge_local_get 2>/dev/null
  BASH_SOURCE=()
  . forge/lib/recall.sh 2>/dev/null
  unset -f forge_plan_for forge_local_get 2>/dev/null
  forge_recall "'"$R6"'"')"
assert_contains "$ISOLATED" "it loaded" "the vault read works without forge_local_get"
assert_contains "$ISOLATED" "next_kind=unknown" "a missing project.sh is reported, not silently 'nothing recorded'"
rm -rf "$R6" "$V6"
