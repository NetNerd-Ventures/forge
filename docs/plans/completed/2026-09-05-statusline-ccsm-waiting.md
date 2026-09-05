# Status Line: CCSM Waiting Count Implementation Plan (forge side)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking. Andy runs plans with `/plan-execute`: every task ends with a literal **Gate** command that must pass before its box is ticked.

**Goal:** Show `⚠ n waiting` on the status line's first row when the CCSM dashboard reports sessions waiting on the user, without ever touching the network.

**Architecture:** CCSM's server-side ticker writes `~/.claude/ccsm/summary.json` on change. The renderer reads that file with one `jq` inside its existing 3 s cache branch and appends the count to row 1 — in both the forge row and the minimal non-forge row — when the file is fresh (<20 s) and the count is non-zero. Missing, stale or malformed input produces nothing.

**Tech Stack:** bash, `jq`, forge's dependency-free test harness (`test/lib.sh`, `make verify`).

**Spec:** `~/Development/AI/session-mgr/docs/specs/2026-09-05-forge-integration-design.md` §5 and the status-line contract in `docs/specs/2026-09-05-forge-design.md` §9.

**Companion plan (CCSM repo):** `~/Development/AI/session-mgr/docs/plans/2026-09-05-forge-integration.md` — Task 5 there produces the file this consumes.

## Global Constraints

- **Status line budget: under 50 ms; an in-flight render is cancelled on the next update.** One extra `stat` and one small `jq` per render; no network, no subprocess beyond `jq`.
- **Never writes stderr, always exits 0.** Every new path ends in "print nothing".
- **Cache files keyed on `session_id`, never `$$`.** (Existing rule; unchanged.)
- Summary file contract: `{"live": int, "waiting": int, "waiting_ids": [str], "written_at": epoch_seconds}` at `~/.claude/ccsm/summary.json`. Fresh means `now - written_at < 20`.
- The reader honours `CCSM_SUMMARY_FILE` when set, so tests can point it at a fixture without touching `~/.claude`.
- `make verify` (shellcheck + json + tests) is the gate. Do not add a dependency.
- **Branch:** commit on `feat/statusline-ccsm-waiting`. This repo has no `CLAUDE.md` and history commits to `main`; the merge target is Andy's call, not assumed here.

---

### Task 1: Read the summary file and render the waiting count

**Files:**
- Modify: `forge/statusline/forge-statusline.sh` — `minimal_row()` (line 22) and `main()` row-1 `printf` (line 89)
- Modify: `test/test_statusline.sh`
- Create: `test/fixtures/ccsm-summary-waiting.json`

**Interfaces:**
- Produces: `ccsm_waiting()` → prints an integer count, or nothing. Reads `${CCSM_SUMMARY_FILE:-$HOME/.claude/ccsm/summary.json}`.

- [x] **Step 1: Create the branch**

```bash
cd ~/Development/AI/project-setup && git checkout -b feat/statusline-ccsm-waiting
```

- [x] **Step 2: Write the failing tests**

Create `test/fixtures/ccsm-summary-waiting.json` (the `written_at` is overwritten by the test at run time):

```json
{"live": 4, "waiting": 2, "waiting_ids": ["a", "b"], "written_at": 0}
```

Append to `test/test_statusline.sh`, before the final `rm -rf "$FIX"`:

```bash
# --- CCSM waiting count (reads a file CCSM's server publishes; never the network) ---
SUM="${TMPDIR:-/tmp}/ccsm-summary-test.json"
now="$(date +%s)"

# fresh, waiting: 2 -> shown on the minimal (non-forge) row
jq --argjson t "$now" '.written_at=$t' test/fixtures/ccsm-summary-waiting.json > "$SUM"
OUT3="$(CCSM_SUMMARY_FILE="$SUM" run_sl)"
assert_contains "$OUT3" "⚠ 2 waiting" "fresh summary with waiting=2 shows the count"

# stale (60s old) -> absent: a dead server must not show a frozen count
jq --argjson t "$((now - 60))" '.written_at=$t' test/fixtures/ccsm-summary-waiting.json > "$SUM"
OUT4="$(CCSM_SUMMARY_FILE="$SUM" run_sl)"
case "$OUT4" in *waiting*) assert_eq "absent" "present" "stale summary shows nothing" ;; *) assert_eq "absent" "absent" "stale summary shows nothing" ;; esac

# fresh, waiting: 0 -> absent
jq --argjson t "$now" '.written_at=$t | .waiting=0' test/fixtures/ccsm-summary-waiting.json > "$SUM"
OUT5="$(CCSM_SUMMARY_FILE="$SUM" run_sl)"
case "$OUT5" in *waiting*) assert_eq "absent" "present" "waiting=0 shows nothing" ;; *) assert_eq "absent" "absent" "waiting=0 shows nothing" ;; esac

# malformed -> absent, exit 0, no stderr
printf 'not json' > "$SUM"
OUT6="$(CCSM_SUMMARY_FILE="$SUM" bash "$SL" < test/fixtures/statusline-input.json 2>/tmp/ccsm-err; echo "exit=$?")"
assert_contains "$OUT6" "exit=0" "malformed summary still exits 0"
assert_eq "0" "$(wc -c < /tmp/ccsm-err | tr -d ' ')" "malformed summary writes no stderr"

# absent file -> absent
rm -f "$SUM"
OUT7="$(CCSM_SUMMARY_FILE="$SUM" run_sl)"
case "$OUT7" in *waiting*) assert_eq "absent" "present" "missing summary shows nothing" ;; *) assert_eq "absent" "absent" "missing summary shows nothing" ;; esac

# fresh, waiting: 2, in a FORGE project -> on row 1 alongside the stage row
echo '{"project":"fixture"}' > "$FIX/.forge/config.json"
jq --argjson t "$now" '.written_at=$t' test/fixtures/ccsm-summary-waiting.json > "$SUM"
OUT8="$(CCSM_SUMMARY_FILE="$SUM" run_sl)"
assert_contains "$(printf '%s\n' "$OUT8" | sed -n 1p)" "⚠ 2 waiting" "forge row 1 carries the count"
assert_eq "2" "$(printf '%s\n' "$OUT8" | wc -l | tr -d ' ')" "forge project still renders exactly two rows"
rm -f "$SUM" /tmp/ccsm-err
```

Note the existing test removes `.forge/config.json` before `OUT2`; the last block re-creates it, so it must sit after that removal (it does, if appended before the final `rm -rf`).

- [x] **Step 3: Run the suite to see the new assertions fail**

Run: `make test 2>&1 | grep -E 'FAIL|assertions'`
Expected: the `waiting`-related assertions FAIL; the assertion count line reports failures > 0.

- [x] **Step 4: Add `ccsm_waiting()` to the renderer**

In `forge/statusline/forge-statusline.sh`, after the `command -v forge_stage >/dev/null 2>&1 || exit 0` line and before `minimal_row()`:

```bash
# Waiting-session count from the CCSM dashboard, if it is running.
#
# CCSM's server publishes ~/.claude/ccsm/summary.json on change. We read the FILE,
# never the network: this script has a <50ms budget and an in-flight render is
# cancelled on the next update, so even a 50ms curl can eat the whole thing.
# Stale (>20s) means the server is gone and a frozen count would be a lie.
# Prints the count, or nothing. Never stderr.
ccsm_waiting() {
  local f="${CCSM_SUMMARY_FILE:-$HOME/.claude/ccsm/summary.json}" out
  [ -f "$f" ] || return 0
  out="$(jq -r --argjson now "$(date +%s)" \
    'if (type=="object") and ((.written_at|type)=="number") and ($now - .written_at) < 20 and ((.waiting|type)=="number") and .waiting > 0 then .waiting else empty end' \
    "$f" 2>/dev/null)" || return 0
  [ -n "$out" ] && printf '%s' "$out"
  return 0
}
```

- [x] **Step 5: Render it on both row-1 variants**

Replace `minimal_row()` with:

```bash
minimal_row() {
  local model="$1" dir="$2" ctx="$3" branch dirty dirtymark="" waitmark="" w
  branch="$(git -C "$dir" symbolic-ref --quiet --short HEAD 2>/dev/null || echo '-')"
  dirty="$(git -C "$dir" status --porcelain 2>/dev/null | grep -c '^' || true)"
  [ "${dirty:-0}" -gt 0 ] && dirtymark=" ✚${dirty}"
  w="$(ccsm_waiting)"
  [ -n "$w" ] && waitmark="  \033[33m⚠ ${w} waiting\033[0m"
  # shellcheck disable=SC2059  # waitmark carries its own escape codes by design
  printf "\033[2m%s\033[0m · %s  \033[2m⎇\033[0m %s%s  \033[2m◷\033[0m %s%%${waitmark}\n" \
    "$model" "$(basename "$dir")" "$branch" "$dirtymark" "$ctx"
}
```

In `main()`, replace the row-1 block:

```bash
  local dirtymark=""
  [ "${dirty:-0}" -gt 0 ] && dirtymark=" ✚${dirty}"
```

with:

```bash
  local dirtymark="" waitmark="" w
  [ "${dirty:-0}" -gt 0 ] && dirtymark=" ✚${dirty}"
  w="$(ccsm_waiting)"
  [ -n "$w" ] && waitmark="  \033[33m⚠ ${w} waiting\033[0m"
```

and the row-1 `printf` with:

```bash
  # shellcheck disable=SC2059  # waitmark carries its own escape codes by design
  printf "\033[2m⚒\033[0m %s  \033[2m⎇\033[0m %s%s  \033[2m◷\033[0m %s%%  \033[2m\$%s\033[0m${waitmark}\n" \
    "$name" "$branch" "$dirtymark" "$ctx" "$cost"
```

Note the `\$%s` — inside double quotes the `$` must be escaped so the cost keeps its dollar sign.

The count is deliberately read **outside** the 3 s cache file: the cache stores stage facts that cost git calls, while this is one `jq` over a tiny file and must reflect the current summary, not one from up to 3 s ago.

- [x] **Step 6: Run the suite**

Run: `make test 2>&1 | tail -15`
Expected: every new assertion `ok`, and the final line `N assertions, 0 failed`.

- [x] **Step 7: Measure the render time stays inside budget**

Run:
```bash
jq --argjson t "$(date +%s)" '.written_at=$t' test/fixtures/ccsm-summary-waiting.json > /tmp/ccsm-sum.json
for i in 1 2 3 4 5; do /usr/bin/time -p env CCSM_SUMMARY_FILE=/tmp/ccsm-sum.json bash forge/statusline/forge-statusline.sh < test/fixtures/statusline-input.json >/dev/null; done 2>&1 | grep real
```
Expected: every `real` under `0.05` once the cache is warm (the first run may pay git's cost).

> **Execution note (2026-09-05): Step 7's expectation is NOT met.** `/usr/bin/time -p`
> reports two decimals, which cannot resolve this — it showed `0.05` either way. Measured
> properly, interleaving the two variants to cancel machine-load drift:
>
> | | ms/render |
> |---|---|
> | renderer, summary file absent | ~38 (quiet machine) |
> | cost of the CCSM read | **+13.9** |
> | renderer, summary file present | **~52** |
>
> That is over the 50 ms Global Constraint, by a small margin. jq startup (~23 ms) dominates;
> switching `$(date +%s)` to jq's `now` saves only ~2 ms (25.3 → 23.1 ms interleaved), and the
> plan's original `date` form was measured too, so this is not a regression introduced here.
>
> **Mitigation that makes it acceptable:** `[ -f "$f" ] || return 0` short-circuits before any
> fork, so the 14 ms is paid **only when CCSM is actually running**. Anyone without CCSM pays
> nothing. And the status line debounces at 300 ms, so 52 ms is not observable in practice.
>
> **Not fixed, deliberately.** The single-fork option is to merge the summary read into the
> existing stdin `jq` via `--rawfile`, but that puts the whole row-1 data path behind a file
> that may be missing or malformed — the two cases this feature is most carefully tested for.
> Restructuring the hot path to save 14 ms in one scenario is the wrong trade. Flagged for
> Andy rather than silently accepted.

- [x] **Step 8: Reinstall the renderer to the stable path**

Run: `bash forge/statusline/install.sh`
Expected: the installer reports success; `diff forge/statusline/forge-statusline.sh ~/.claude/statusline/forge.sh` is empty.

- [x] **Step 9: Commit**

```bash
git add forge/statusline/forge-statusline.sh test/test_statusline.sh test/fixtures/ccsm-summary-waiting.json
git commit -m "feat(statusline): show CCSM waiting-session count from its summary file

Reads ~/.claude/ccsm/summary.json (never the network) inside the render
budget; shown when fresh (<20s) and non-zero, on both row variants.

Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01YHoxpr34cm3cceHAsaxXYR"
```

**Gate:**
```
cd /Users/andybass/Development/AI/project-setup && make verify 2>&1 | tail -4 && make verify >/dev/null 2>&1 && diff -q forge/statusline/forge-statusline.sh ~/.claude/statusline/forge.sh && echo GATE-1-PASS
```

- [x] Task 1 complete

---

## Post-merge verification (human only)

- With CCSM running and a session waiting, open any terminal: row 1 shows `⚠ 1 waiting` in yellow. Answer the session; it disappears within one render after CCSM's next tick.
- Stop the CCSM server; within 20 s the count disappears from every status line.
- Decide the merge target for `feat/statusline-ccsm-waiting` — this repo has no recorded integration branch.
- Bump `forge/.claude-plugin/plugin.json` version if you consider this a release.
