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


# ── 8. session history comes from brain/Project/Session-Log.md and git ───────
# commit_at <repo> <epoch> <msg> — commit everything with a fixed committer date,
# because two commits in the same second would compare equal.
commit_at() {
  git -C "$1" add -A
  GIT_COMMITTER_DATE="@$2 +0000" GIT_AUTHOR_DATE="@$2 +0000" \
    git -C "$1" -c user.email=t@t -c user.name=t commit -q -m "$3"
}
NOW="$(date +%s)"
R5="$(cd "$(mktemp -d)" && pwd)"; git -C "$R5" init -q -b main
mkdir -p "$R5/brain/Project"
# shellcheck disable=SC2016  # literal backticks, as /wrap writes them
printf '# Session Log\n\n## 2026-12-08 — Claude Code — `feat/x`\n\nwhat changed\n\n## 2026-12-01 — older\n' \
  > "$R5/brain/Project/Session-Log.md"
commit_at "$R5" $((NOW - 7200)) "wrap the session"
O8="$(forge_recall "$R5")"
# shellcheck disable=SC2016  # literal backticks
assert_eq '2026-12-08 — Claude Code — `feat/x`' "$(val "$O8" last_session)" "last_session is the newest Session-Log heading"
assert_eq "no" "$(val "$O8" unwrapped)" "Session-Log in the newest commit means wrapped"

# Same day, an hour later: work committed after the wrap is unwrapped.
echo more > "$R5/later.txt"; commit_at "$R5" $((NOW - 3600)) "work done after the wrap"
assert_eq "yes" "$(val "$(forge_recall "$R5")" unwrapped)" "a commit after the Session-Log commit, same day, is unwrapped"

# /wrap just ran: the Session-Log is edited but not committed yet.
printf '\n## 2026-12-09 — new\n' >> "$R5/brain/Project/Session-Log.md"
assert_eq "no" "$(val "$(forge_recall "$R5")" unwrapped)" "an uncommitted Session-Log edit means wrapped"
rm -rf "$R5"

# No Session-Log: no session keys at all, and nothing on stderr.
R7="$(cd "$(mktemp -d)" && pwd)"; mkrepo "$R7"
assert_eq "0" "$(forge_recall "$R7" | grep -c '^last_session=\|^unwrapped=' || true)" "no Session-Log means no session keys"
assert_eq "" "$(forge_recall "$R7" 2>&1 >/dev/null)" "no Session-Log writes nothing to stderr"
rm -rf "$R7"

# A Session-Log in a repo with no commits: a heading, but no unwrapped verdict.
R8="$(cd "$(mktemp -d)" && pwd)"; git -C "$R8" init -q -b main
mkdir -p "$R8/brain/Project"; printf '## 2026-01-01 — first\n' > "$R8/brain/Project/Session-Log.md"
O9="$(forge_recall "$R8" 2>"$R8.err")"
assert_eq "0" "$(printf '%s' "$O9" | grep -c '^unwrapped=' || true)" "no commits means no unwrapped key"
assert_eq "" "$(cat "$R8.err")" "no commits writes nothing to stderr"
rm -rf "$R8" "$R8.err"

# ── 9. sourced without its sibling libs, it must degrade LOUDLY not silently ───
# BASH_SOURCE is empty under zsh, so the sibling libs fail to load. The session read
# must still work; the plan read must say it is unknown, not "nothing recorded".
R6="$(cd "$(mktemp -d)" && pwd)"; mkrepo "$R6"
mkdir -p "$R6/.forge" "$R6/brain/Project"; jq -n '{project:"z"}' > "$R6/.forge/config.json"
printf '## 2026-01-01 — it loaded\n' > "$R6/brain/Project/Session-Log.md"
ISOLATED="$(bash -c 'unset -f forge_plan_for forge_plan_progress forge_local_get 2>/dev/null
  BASH_SOURCE=()
  . forge/lib/recall.sh 2>/dev/null
  unset -f forge_plan_for forge_local_get 2>/dev/null
  forge_recall "'"$R6"'"')"
assert_contains "$ISOLATED" "it loaded" "the session read works without the sibling libs"
assert_contains "$ISOLATED" "next_kind=unknown" "a missing project.sh is reported, not silently 'nothing recorded'"
rm -rf "$R6"
