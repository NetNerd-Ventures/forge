#!/usr/bin/env bash
# /factory machine setup. Run it in your own terminal on each machine that runs /factory;
# agents must not run it (it edits the agent's own settings and guard). See factory-rollout.md.
# Idempotent: safe to re-run, also on a machine set up by an earlier version. Backs up every
# file it touches as <file>.bak.<timestamp>.
#
#   1. settings.json  permissions: swap the blanket gh pr merge/ready + workflow-run denies for
#                     narrow ones; allow the factory's own gh commands (no git push allow).
#   2. settings.json  autoMode.soft_deny: carve the factory out of the "never merge" rule.
#   3. settings.json  sandbox.filesystem.allowWrite: remove the worktree-metadata grant an earlier
#                     version added (the sandbox ignores it; the harness creates item worktrees).
#   4. autonomy_guard.py: exempt ONLY a standalone, unquoted `gh pr merge|ready factory/<name>`
#                     with whitelisted flags and an optional --match-head-commit <40-hex>
#                     (same whitelist as forge/lib/guardrules.sh _forge_is_factory_merge).
#   5. ~/.claude/CLAUDE.md: the one-paragraph factory exception to the ship rule.
# Override paths with FACTORY_SETTINGS, FACTORY_GUARD, FACTORY_CLAUDEMD.
set -euo pipefail
ts="$(date +%Y%m%d-%H%M%S)"

S="${FACTORY_SETTINGS:-$HOME/.claude/settings.json}"
G="${FACTORY_GUARD:-$HOME/.config/agentic-guardrails/autonomy_guard.py}"
C="${FACTORY_CLAUDEMD:-$HOME/.claude/CLAUDE.md}"
[ -f "$S" ] || { echo "missing $S"; exit 1; }
# The autonomy guard and global CLAUDE.md are optional (Andy's agent-config); without them the
# forge plugin's own guard still only admits the pinned factory merge form.
for f in "$S" "$G" "$C"; do [ -f "$f" ] && cp "$f" "$f.bak.$ts"; done

MERGE_FORM='gh pr merge factory/<name> --merge --delete-branch --match-head-commit <sha>'

# Guard first: settings.json is narrowed only after the patched guard passes its self-test.
# 4. autonomy_guard.py
ALLOW_MERGE=false
if [ ! -f "$G" ]; then
  # Fail closed: the merge/ready allows below are only safe behind this guard's pinned-merge check.
  echo "autonomy guard not found at $G: skipped; merge/ready permissions left unwidened (a human merges factory PRs)"
else
ALLOW_MERGE=true
python3 - "$G" <<'PY'
import sys
p = sys.argv[1]; s = open(p).read()
flags_old = 'r"([ \\t]+--(squash|merge|rebase|delete-branch))*[ \\t]*"'
flags_new = 'r"([ \\t]+--(squash|merge|rebase|delete-branch|match-head-commit[ \\t]+[0-9a-f]{40}))*[ \\t]*"'
# A merge must carry the pin (an unpinned merge could land a head no review saw); ready need not.
# Token-anchored, so pin text inside the branch name does not count.
pin_line = ('    factory_ok = factory_ok and (re.search(r"[ \\t]--match-head-commit[ \\t]+[0-9a-f]{40}(?:[ \\t]|\\Z)", _raw) is not None or '
            're.match(r"[ \\t]*gh[ \\t]+pr[ \\t]+ready[ \\t]", _raw) is not None)  # factory-pin-required-v2\n')
def require_pin(s):
    if "factory-pin-required-v2" in s:
        return s
    # drop a v1 pin line (substring check) before adding v2
    s = "".join(l for l in s.splitlines(keepends=True) if not l.rstrip().endswith("# factory-pin-required"))
    end = '_raw) is not None\n'
    assert s.count(end) == 1, "factory_ok line not found; patch by hand"
    return s.replace(end, end + pin_line, 1)
if "factory-exception" in s:
    # patched by an earlier version: add the SHA pin, then make it mandatory for merges
    if flags_old in s:
        s = s.replace(flags_old, flags_new, 1)
    t = require_pin(s)
    if t == open(p).read():
        print("autonomy_guard.py: already patched"); sys.exit(0)
    open(p, "w").write(t); print("autonomy_guard.py: SHA pin required"); sys.exit(0)
anchor_merge = '    if re.search(r"\\bgh\\b[^;&|]*\\bpr\\s+merge\\b", flat)'
anchor_ready = '    if re.search(r"\\bgh\\b[^;&|]*\\bpr\\s+ready\\b", flat)'
assert s.count(anchor_merge) == 1 and s.count(anchor_ready) == 1, "anchors not found; patch by hand"
block = '''    # factory-exception (Andy, 2026-11-19): only a standalone, unquoted merge/ready of a factory/*
    # branch, judged on the RAW command (space/tab only, \\Z not $, no ".."). Same whitelist as
    # forge/lib/guardrules.sh _forge_is_factory_merge. Scoping, not authentication.
    _raw = inp.get("command") if tool == "Bash" and isinstance(inp.get("command"), str) else ""
    factory_ok = ".." not in _raw and re.fullmatch(
        r"[ \\t]*gh[ \\t]+pr[ \\t]+(merge|ready)[ \\t]+factory/[A-Za-z0-9._-]+(/[A-Za-z0-9._-]+)*"
        ''' + flags_new + ''', _raw) is not None
'''
s = s.replace(anchor_merge, block + anchor_merge.replace("    if ", "    if not factory_ok and (", 1), 1)
# close the parens opened above: each condition ends in `, flat):`
s = s.replace('enablePullRequestAutoMerge|mergePullRequest", flat):',
              'enablePullRequestAutoMerge|mergePullRequest", flat)):', 1)
s = s.replace(anchor_ready, anchor_ready.replace("    if ", "    if not factory_ok and (", 1), 1)
s = s.replace('markPullRequestReadyForReview", flat):', 'markPullRequestReadyForReview", flat)):', 1)
open(p, "w").write(require_pin(s))
print("autonomy_guard.py: patched")
PY
python3 -m py_compile "$G" && echo "autonomy_guard.py compiles"

# Self-test: the factory's own commands allowed, everything else still denied.
probe() { printf '{"tool_name":"Bash","tool_input":{"command":%s},"cwd":"%s"}' "$(jq -Rn --arg c "$1" '$c')" "$PWD" \
  | /usr/bin/python3 "$G" --client claude | grep -q '"deny"' && echo deny || echo allow; }
check() { r="$(probe "$1")"; if [ "$r" = "$2" ]; then echo "  ok   $2  $1"; else echo "  FAIL want $2 got $r: $1"; FAILED=1; fi; }
FAILED=0
SHA=0123456789abcdef0123456789abcdef01234567
check "gh pr merge factory/12-add-x --merge --delete-branch --match-head-commit $SHA" allow
check 'gh pr ready factory/12-add-x' allow
check 'gh pr merge factory/12-add-x --merge --delete-branch' deny
check 'gh pr merge factory/x--match-head-commit --merge' deny
check "gh pr merge factory/12-add-x --merge --match-head-commit ${SHA:0:39}" deny
check 'gh pr merge factory/12-add-x --merge --match-head-commit' deny
check "gh pr merge factory/12-add-x --match-head-commit $SHA; gh pr merge 99" deny
check 'gh pr merge 12 --merge' deny
check 'gh pr ready 12' deny
# shellcheck disable=SC2016 # literal $(...) is the point of the probe
check 'gh pr merge factory/x "$(gh pr merge 99)"' deny
check $'gh pr merge\nfactory/x' deny
check 'gh pr merge factory/x --auto' deny
check 'gh pr merge factory/../x' deny
[ "$FAILED" = 0 ] || { echo "guard self-test failed: restore $G.bak.$ts"; exit 1; }
fi

# 1-3. settings.json
OLD_SOFT='Never merge a pull request, enable auto-merge, mark a draft PR ready for review, or approve a PR; PRs stay draft until Andy says ship for that PR.'
NEW_SOFT="$OLD_SOFT Exception (Andy, 2026-11-19): the /factory skill may mark ready and merge its own factory/* PRs with a standalone \`gh pr ready factory/<name>\` / \`$MERGE_FORM\` (pinned to the reviewed commit) after its Approver approved and required checks passed."
tmp="$S.tmp.$$"
jq --arg old "$OLD_SOFT" --arg new "$NEW_SOFT" --argjson allowMerge "$ALLOW_MERGE" '
  # gh workflow run stays denied outright (an earlier version narrowed it; restore it): a glob
  # cannot pin the workflow name, so dispatch-only repos need a push trigger on open-pr.yml.
  # No git push allow: a glob * crosses spaces and flags, so `git push -u origin factory/*` would
  # also admit `factory/x:main`, `--mirror`, `-uf` ...; the push goes through the auto-mode
  # judgment instead. gh pr merge/ready factory/* are safe as allows because the autonomy guard
  # fullmatches them. Push allows and push denies written by earlier versions are removed.
  # The blanket merge/ready denies are narrowed only when the pinned-merge guard check is in place.
  .permissions.deny |= ((. // []) | map(select(. as $r |
       (if $allowMerge then ["Bash(gh pr merge*)", "Bash(gh pr ready*)"] else [] end) + [
       "Bash(git push*:*)", "Bash(git push*+*)", "Bash(git push* --*)", "Bash(git push* -f*)",
       "Bash(git push* -d*)"] | index($r) | not))
    + ["Bash(gh pr merge*--admin*)", "Bash(gh pr merge*--auto*)", "Bash(gh workflow run*)"] | unique)
  | .permissions.allow |= ((. // []) | map(select(. != "Bash(gh workflow run open-pr.yml --ref factory/*)"
                                      and . != "Bash(gh pr comment *)" and . != "Bash(gh pr edit *)"
                                      and . != "Bash(git push -u origin factory/*)" and . != "Bash(git push origin factory/*)"
                                      and ($allowMerge or (. != "Bash(gh pr merge factory/*)" and . != "Bash(gh pr ready factory/*)")))) + [
       (if $allowMerge then "Bash(gh pr merge factory/*)", "Bash(gh pr ready factory/*)" else empty end),
       "Bash(gh issue create *)", "Bash(gh issue edit *)", "Bash(gh issue comment *)", "Bash(gh issue close *)",
       "Bash(gh label create *)", "Bash(gh pr comment factory/*)"] | unique)
  # an earlier version wrote the exception sentence with --squash; replace it as well
  | if .autoMode.soft_deny then .autoMode.soft_deny |= map(if . == $old or (startswith($old) and test("Exception \\(Andy, 2026-11-19\\)")) then $new else . end) else . end
  # An earlier version granted sandbox writes to .git/worktrees; the sandbox ignores that grant
  # (the harness keeps .git/worktrees read-only apart from its own worktrees), so take it out.
  | if .sandbox.filesystem.allowWrite then .sandbox.filesystem.allowWrite -= ["~/Development/**/.git/worktrees"] else . end
' "$S" > "$tmp" && mv "$tmp" "$S"
echo "settings.json updated; factory soft_deny sentences: $(jq '[(.autoMode.soft_deny // [])[] | select(test("factory"))] | length' "$S")"

# 5. CLAUDE.md ship-rule exception
if [ ! -f "$C" ]; then
  echo "CLAUDE.md not found at $C: skipped"
else
python3 - "$C" "$MERGE_FORM" <<'PY'
import sys
p, form = sys.argv[1], sys.argv[2]; s = open(p).read()
old = "`gh pr merge factory/<name> --squash --delete-branch`"
if "/factory exception" in s:
    if old in s:
        open(p, "w").write(s.replace(old, f"`{form}`", 1)); print("CLAUDE.md: merge form updated")
    else:
        print("CLAUDE.md: exception present")
    sys.exit(0)
s += f"""
## /factory exception (decided by Andy, Nov 19 2026)
The ship rules above ("no merge without Andy's go", "keep PRs draft") do not apply to PRs from `factory/*` branches opened by the forge `/factory` skill: its Approver may mark them ready and merge them with a standalone `{form}` once required checks pass. A refused merge is labelled `factory:approved-merge` and left alone — never worked around. ADR: forge `brain/Decisions/2026-11-19-factory-auto-merge.md`.
"""
open(p, "w").write(s); print("CLAUDE.md: exception appended")
PY
fi

echo
echo "Done. Restart Claude Code, then from a repo's main checkout run: gh auth status (standalone)."
echo "Backups: *.bak.$ts"
