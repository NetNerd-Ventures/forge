# shellcheck shell=bash
# shellcheck source=forge/lib/guardrules.sh
. forge/lib/guardrules.sh

PROD="abcdefghijklmnop"
deny() { forge_guard_check "$1" "$2" "$PROD" "${3:-feature/x}" >/dev/null 2>&1; echo $?; }
why()  { forge_guard_check "$1" "$2" "$PROD" "${3:-feature/x}" 2>&1; }

# ─── must block ────────────────────────────────────────────────────────────────
assert_eq "1" "$(deny Bash "supabase db push --project-ref $PROD")" "blocks a push to the prod ref"
assert_eq "1" "$(deny Bash "supabase link --project-ref $PROD")" "blocks linking to the prod ref"
assert_eq "1" "$(deny Bash "git push --force origin main")" "blocks force push"
assert_eq "1" "$(deny Bash "git push -f")" "blocks the -f form of force push"
assert_eq "1" "$(deny Bash "git push origin main --force")" "blocks force push with the flag last"
assert_eq "1" "$(deny Bash "git -C . push --force")" "blocks force push through -C"
assert_eq "1" "$(deny Bash "git -C a -C b commit -m wip" main)" "blocks a commit on main behind two -C flags"
assert_eq "1" "$(deny Bash "git -c user.name=x commit -m wip" main)" "blocks a commit on main behind -c key=value"
assert_eq "1" "$(deny Bash "git -c x=y push --force")" "blocks force push behind -c key=value"
assert_eq "1" "$(deny Bash "git push --mirror origin")" "blocks a mirror push"
assert_eq "1" "$(deny Bash "cd apps/web && git push --force")" "blocks force push inside a compound command"
assert_eq "1" "$(deny Bash "git commit -m wip" main)" "blocks a direct commit on main"
assert_eq "1" "$(deny Bash "git commit -am wip" staging)" "blocks a direct commit on staging"
assert_eq "1" "$(deny Read ".env.local")" "blocks reading .env.local"
assert_eq "1" "$(deny Write ".env")" "blocks writing .env"
assert_eq "1" "$(deny Edit "apps/web/.env.production")" "blocks editing a nested .env"
assert_eq "1" "$(deny Bash "cat .env")" "blocks catting .env"
assert_eq "1" "$(deny Bash "tail -5 .env.local")" "blocks tailing a .env"

# ─── must NOT block: the near-misses that make a guard unusable ────────────────
assert_eq "1" "$(deny Bash "supabase db push --project-ref qrstuvwxyzabcdef")" "supabase db push is blocked even for a non-prod ref"
assert_eq "0" "$(deny Bash "git commit -m wip")" "allows a commit on a feature branch"
assert_eq "0" "$(deny Bash "git push origin feature/x")" "allows a normal push"
assert_eq "0" "$(deny Bash "git push --follow-tags")" "allows --follow-tags despite containing -f"
assert_eq "0" "$(deny Read ".env.example")" "allows reading .env.example"
assert_eq "0" "$(deny Bash "cat .env.example")" "allows catting .env.example"
assert_eq "0" "$(deny Write "src/environment.ts")" "allows a file merely containing 'environment'"
assert_eq "0" "$(deny Bash "echo 'force push is banned'")" "allows prose mentioning force push"
assert_eq "0" "$(deny Bash "git commit -m 'do not force push'")" "allows a commit message mentioning force push"
assert_eq "0" "$(deny Bash "supabase db reset")" "allows a local reset"
assert_eq "0" "$(deny Bash "pnpm verify")" "allows the gate command"
assert_eq "0" "$(deny Bash "pnpm test:db")" "allows the db test gate"
assert_eq "0" "$(deny Bash "git log --oneline")" "allows reading history"

# ─── an empty prod ref must not deny everything ───────────────────────────────
assert_eq "0" "$(forge_guard_check Bash "pnpm verify" "" feature/x >/dev/null 2>&1; echo $?)" \
  "an unset prod ref does not match every command"
assert_eq "1" "$(forge_guard_check Bash "supabase db push" "" feature/x >/dev/null 2>&1; echo $?)" \
  "supabase db push is blocked even with an unset prod ref"

# ─── CI escape hatch ──────────────────────────────────────────────────────────
assert_eq "0" "$(CI=true forge_guard_check Bash "supabase db push --project-ref $PROD" "$PROD" main >/dev/null 2>&1; echo $?)" \
  "allows the prod push when CI=true"

# ─── reasons are actionable ───────────────────────────────────────────────────
assert_contains "$(why Bash "supabase db push --project-ref $PROD")" "production" "prod deny reason names production"
assert_contains "$(why Bash "git commit -m wip" main)" "staging" "main-commit reason points at the right branch"
assert_contains "$(why Read ".env.local")" ".env" "env deny reason names the file class"

# grep/sed/awk dump a file just as effectively as cat. Found by probing cases the
# original assertions missed.
assert_eq "1" "$(deny Bash "grep SUPABASE .env")" "blocks grepping a .env"
assert_eq "1" "$(deny Bash "sed -n 1p .env.local")" "blocks sed on a .env"
assert_eq "1" "$(deny Bash "awk '{print}' .env")" "blocks awk on a .env"
assert_eq "0" "$(deny Bash "grep -rn TODO src/")" "allows an ordinary grep"
assert_eq "0" "$(deny Bash "grep KEY .env.example")" "allows grepping .env.example"
assert_eq "0" "$(deny Bash "vercel env add NEXT_PUBLIC_X production")" "allows vercel env commands"

# ─── the hook wrapper, driven with real PreToolUse payloads ───────────────────
GFIX="$(cd "$(mktemp -d)" && pwd)"; mkdir -p "$GFIX/.forge"
jq -n '{project:"acme",supabase:{prod:"abcdefghijklmnop"}}' > "$GFIX/.forge/config.json"
git -C "$GFIX" init -q -b main
git -C "$GFIX" add -A >/dev/null 2>&1
git -C "$GFIX" -c user.email=t@t -c user.name=t commit -q -m init

fire() {  # fire <tool> <json-input-object>
  jq -n --arg c "$GFIX" --arg t "$1" --argjson i "$2" \
    '{cwd:$c,session_id:"s1",hook_event_name:"PreToolUse",tool_name:$t,tool_input:$i}' \
    | bash forge/hooks/scripts/guard.sh
}

D="$(fire Bash '{"command":"supabase db push --project-ref abcdefghijklmnop"}')"
assert_eq "deny" "$(printf '%s' "$D" | jq -r '.hookSpecificOutput.permissionDecision')" "wrapper denies a prod migration"
assert_eq "PreToolUse" "$(printf '%s' "$D" | jq -r '.hookSpecificOutput.hookEventName')" "wrapper names the hook event"
assert_contains "$(printf '%s' "$D" | jq -r '.hookSpecificOutput.permissionDecisionReason')" "production" "the reason reaches the model"

assert_eq "" "$(fire Bash '{"command":"pnpm verify"}')" "wrapper stays silent on an allowed command"
assert_eq "0" "$(fire Bash '{"command":"pnpm verify"}' >/dev/null 2>&1; echo $?)" "wrapper exits 0 when allowing"

# On main, a commit is denied; the branch comes from real git state, not the payload
CM="$(fire Bash '{"command":"git commit -m wip"}')"
assert_eq "deny" "$(printf '%s' "$CM" | jq -r '.hookSpecificOutput.permissionDecision')" "wrapper reads the real branch and denies a commit on main"

# forge's pre-commit hook (lib/githook.sh): git judges each commit in the worktree
# it lands in, so the guard leaves rule 3 to git and guards the hook instead.
# shellcheck source=forge/lib/githook.sh
. forge/lib/githook.sh
GWT="$GFIX-wt"
git -C "$GFIX" worktree add -q -b feature/wt "$GWT" main 2>/dev/null
allowed() { [ -z "$(fire Bash "$(jq -n --arg c "$1" '{command:$c}')")" ] && echo allow || echo deny; }
assert_eq "deny" "$(allowed "git -C $GWT commit -m wip")" "without the hook, the session-branch rule still denies from a main session"
forge_install_commit_hook "$GFIX"
assert_eq "0" "$(forge_commit_hook_installed "$GWT"; echo $?)" "one install covers every linked worktree"
assert_eq "allow" "$(allowed "git -C $GWT commit -m wip")" "with the hook, a worktree commit is left to git"
assert_eq "allow" "$(allowed "cd $GWT && git add -A && git commit -m wip 2>&1 | tail -n 2")" "with the hook, cd <worktree> && commit is left to git"

gc() { git -C "$1" -c user.email=t@t -c user.name=t commit -q --allow-empty -m x >/dev/null 2>&1; echo $?; }
assert_eq "1" "$(gc "$GFIX")" "the hook rejects a commit on main"
assert_eq "0" "$(gc "$GWT")" "the hook allows a commit in a feature worktree"
assert_eq "1" "$(env -i PATH="$PATH" HOME="$HOME" git -C "$GFIX" -c user.email=t@t -c user.name=t commit -q --allow-empty -m x >/dev/null 2>&1; echo $?)" "the hook does not depend on the environment (env -i)"
assert_eq "0" "$(git -C "$GFIX" -c user.email=t@t -c user.name=t commit -q --allow-empty --no-verify -m x >/dev/null 2>&1; echo $?)" "a human can still commit on main with --no-verify"
FH="$(forge_commit_hook_path "$GFIX")"
printf '#!/bin/sh\nexit 0\n' > "$FH"
assert_eq "1" "$(forge_install_commit_hook "$GFIX"; echo $?)" "a project's own pre-commit is never overwritten"
assert_eq "exit 0" "$(tail -n 1 "$FH")" "and its content is left as it was"
assert_eq "1" "$(forge_commit_hook_installed "$GFIX"; echo $?)" "and the guard does not treat forge's hook as installed"
rm -f "$FH"
forge_install_commit_hook "$GFIX"
assert_eq "0" "$(forge_install_commit_hook "$GFIX"; echo $?)" "reinstalling forge's own hook is idempotent"

# Rule 3b: the ways around the hook are denied, with or without it installed.
for c in "git commit --no-verify -m x" "git commit -n -m x" "git commit -qnm x" \
  "git -c core.hooksPath=/dev/null commit -m x" "git config core.hooksPath /tmp" \
  "GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hookspath GIT_CONFIG_VALUE_0=/tmp git commit -m x" \
  "CLAUDECODE= git commit -m x" "env -u CLAUDECODE git commit -m x" \
  "rm .git/hooks/pre-commit" "chmod -x $GFIX/.git/hooks/pre-commit" \
  "git commit-tree HEAD^{tree} -m x" "git update-ref refs/heads/main HEAD" \
  "git commit \"--no-verify\" -m x" "git commit '-n' -m x" "git commit --no-ver\\ify -m x" \
  "git commit --no-veri -m x" "git -c include.path=/tmp/h.cfg commit -m x" \
  "git --git-dir=/tmp/fake/.git commit -m x" "GIT_COMMON_DIR=/tmp/x git commit -m x" \
  "echo x >> .git/config" "HOME=/tmp/fakehome git commit -m x" "XDG_CONFIG_HOME=/tmp/x git commit -m x" \
  "printf x >> ~/.gitconfig"; do
  assert_eq "deny" "$(allowed "$c")" "rule 3b denies: $c"
done
# Documented cost: 3b reads quoted text too, so a message naming a bypass is refused.
assert_eq "deny" "$(allowed "git commit -m 'skipping with --no-verify is banned'")" "known cost: a message naming --no-verify is refused"
for c in "git commit -m 'verify the build first'" "git commit --amend --no-edit" \
  "git log -n 3" "cd $GWT && git commit -m x 2>&1 | tail -n 2"; do
  assert_eq "allow" "$(allowed "$c")" "rule 3b allows: $c"
done
for f in "$GFIX/.git/hooks/pre-commit" "$GFIX/.git//hooks/pre-commit" "$GFIX/.git/config" "$GFIX/.git/worktrees/wt/config.worktree" "$GWT/.git" "$HOME/.gitconfig" "$HOME/.config/git/config"; do
  assert_eq "deny" "$(fire Write "$(jq -n --arg p "$f" '{file_path:$p}')" | jq -r '.hookSpecificOutput.permissionDecision')" "writing under .git is denied: ${f#"$GFIX"}"
done
assert_eq "" "$(fire Write "$(jq -n --arg p "$GFIX/.gitignore" '{file_path:$p}')")" "writing .gitignore is allowed"
assert_eq "" "$(fire Read "$(jq -n --arg p "$GFIX/.git/hooks/pre-commit" '{file_path:$p}')")" "reading a git hook is allowed"
git -C "$GFIX" worktree remove --force "$GWT" 2>/dev/null

EN="$(fire Read '{"file_path":".env.local"}')"
assert_eq "deny" "$(printf '%s' "$EN" | jq -r '.hookSpecificOutput.permissionDecision')" "wrapper denies a .env read"

# A tool it does not police must pass through untouched
assert_eq "" "$(fire Glob '{"pattern":"**/*.ts"}')" "wrapper ignores tools it does not police"

# Outside a forge project it must do nothing at all
OUTSIDE="$(jq -n '{cwd:"/tmp",hook_event_name:"PreToolUse",tool_name:"Bash",tool_input:{command:"git push --force"}}' \
  | bash forge/hooks/scripts/guard.sh; echo "exit=$?")"
assert_eq "exit=0" "$OUTSIDE" "no output and exit 0 outside a forge project"

# Malformed input must never block
BADIN="$(printf 'not json' | bash forge/hooks/scripts/guard.sh; echo "exit=$?")"
assert_eq "exit=0" "$BADIN" "malformed hook input never blocks"

rm -rf "$GFIX"

# ─── the branch model comes from config, not from a hardcoded pair ─────────────
# council is trunk-based: main is both production and integration, and there is NO
# staging branch. The guard used to hardcode main|staging, so it told you to "open a
# PR into staging" — a branch that does not exist. Config was decorative.
deny5() { forge_guard_check "$1" "$2" "$PROD" "$3" "$4" "$5" >/dev/null 2>&1; echo $?; }
why5()  { forge_guard_check "$1" "$2" "$PROD" "$3" "$4" "$5" 2>&1; }

# Trunk-based: protected={main}, integration=main
assert_eq "1" "$(deny5 Bash "git commit -m wip" main "main" "main")" "trunk-based: main is still protected"
assert_eq "0" "$(deny5 Bash "git commit -m wip" staging "main" "main")" "trunk-based: a branch named staging is NOT protected"
assert_contains "$(why5 Bash "git commit -m wip" main "main" "main")" "into main" "trunk-based advice names main, not a staging branch that does not exist"

# GitFlow-ish: protected={main,develop}, integration=develop
assert_eq "1" "$(deny5 Bash "git commit -m wip" develop "main,develop" "develop")" "develop is protected when configured"
assert_contains "$(why5 Bash "git commit -m wip" develop "main,develop" "develop")" "into develop" "advice names the configured integration branch"
assert_eq "0" "$(deny5 Bash "git commit -m wip" staging "main,develop" "develop")" "staging is not protected under a develop model"

# Defaults preserved when the extra arguments are absent
assert_eq "1" "$(deny Bash "git commit -m wip" main)" "defaults still protect main"
assert_eq "1" "$(deny Bash "git commit -m wip" staging)" "defaults still protect staging"
assert_eq "0" "$(deny Bash "git commit -m wip" feature/x)" "defaults still allow a feature branch"

# ─── the wrapper must read the branch model from config ───────────────────────
TFIX="$(cd "$(mktemp -d)" && pwd)"; mkdir -p "$TFIX/.forge"
jq -n '{project:"trunk",supabase:{prod:"zzz"},branches:{integration:"main",production:"main"}}' > "$TFIX/.forge/config.json"
git -C "$TFIX" init -q -b main
git -C "$TFIX" add -A; git -C "$TFIX" -c user.email=t@t -c user.name=t commit -q -m init

tfire() {
  jq -n --arg c "$TFIX" --argjson i "$1" \
    '{cwd:$c,session_id:"s",hook_event_name:"PreToolUse",tool_name:"Bash",tool_input:$i}' \
    | bash forge/hooks/scripts/guard.sh
}
R="$(tfire '{"command":"git commit -m wip"}')"
assert_eq "deny" "$(printf '%s' "$R" | jq -r '.hookSpecificOutput.permissionDecision')" "wrapper protects main in a trunk-based repo"
assert_contains "$(printf '%s' "$R" | jq -r '.hookSpecificOutput.permissionDecisionReason')" "into main" \
  "wrapper advice names the configured integration branch, not a phantom staging"
rm -rf "$TFIX"

# ─── Task 5: gh pr / supabase db push / migrate.sh production / MCP writes ────
# The 7th argument is the pipeline flag: rule 6 (gh pr merge) applies only on a repo
# that is on the forge-ci pipeline. An un-adopted 1.1.0 project still merges PRs by
# hand, and a guard that blocks that gets switched off. Opening a PR is never refused
# (rule 5 removed, ADR 2026-12-05-factory-repos-open-and-merge-prs).
assert_eq "0" "$(forge_guard_check Bash 'gh pr create --base staging' prd feat main,staging staging 1 >/dev/null; echo $?)" "gh pr create allowed on a pipeline repo"
assert_eq "1" "$(forge_guard_check Bash 'gh pr merge 12 --merge' prd feat main,staging staging 1 >/dev/null; echo $?)" "gh pr merge blocked"
assert_eq "0" "$(forge_guard_check Bash 'gh pr create --base staging' prd feat main,staging staging 0 >/dev/null; echo $?)" "gh pr create allowed when the repo is not on the pipeline (flag 0)"
assert_eq "0" "$(forge_guard_check Bash 'gh pr merge 12 --merge' prd feat main,staging staging 0 >/dev/null; echo $?)" "gh pr merge allowed when the repo is not on the pipeline (flag 0)"
assert_eq "0" "$(forge_guard_check Bash 'gh pr create --base staging' prd feat main,staging staging >/dev/null; echo $?)" "gh pr create allowed when the pipeline flag is absent (defaults to 0)"
assert_eq "1" "$(forge_guard_check Bash 'supabase db push --linked' prd feat main,staging staging 0 >/dev/null; echo $?)" "supabase db push blocked regardless of the pipeline flag (rule 7 is unconditional)"
assert_eq "1" "$(forge_guard_check Bash 'bash scripts/migrate.sh production --yes' prd feat main,staging staging 0 >/dev/null; echo $?)" "migrate.sh production blocked regardless of the pipeline flag (rule 8 is unconditional)"
assert_eq "1" "$(forge_guard_check Bash 'gh api -X DELETE repos/o/r/rulesets/42' prd feat main,staging staging 0 >/dev/null; echo $?)" "ruleset deletion blocked regardless of the pipeline flag (rule 9 is unconditional)"
assert_eq "0" "$(forge_guard_check Bash 'gh pr list --state open' prd feat main,staging staging 1 >/dev/null; echo $?)" "gh pr list allowed"
assert_eq "0" "$(forge_guard_check Bash 'git commit -m "gh pr create is banned"' prd feat main,staging staging 1 >/dev/null; echo $?)" "commit message mentioning gh pr create allowed"
assert_eq "0" "$(forge_guard_check Bash "git commit -m 'never gh pr create here'" prd feat main,staging staging 1 >/dev/null; echo $?)" "single-quoted commit message allowed (the verb is inside quotes)"

# factory/* exception to rule 6 only (docs/specs/2026-11-19-factory-design.md). 7th arg 1 = pipeline repo.
fg() { forge_guard_check Bash "$1" prd "$2" main,staging staging 1 >/dev/null 2>&1; echo $?; }
assert_eq "1" "$(fg 'gh pr merge factory/12-add-x --merge --delete-branch' feat/x)" "factory: unpinned merge of a factory branch blocked"
assert_eq "1" "$(fg 'gh pr merge factory/x' feat/x)" "factory: bare unpinned merge of a factory branch blocked"
assert_eq "1" "$(fg 'gh pr merge factory/x--match-head-commit --merge' feat/x)" "factory: pin text inside the branch name is not a pin"
assert_eq "0" "$(fg 'gh pr create --draft --head factory/12-add-x --base main' feat/x)" "factory: opening a factory PR is allowed"
assert_eq "1" "$(fg 'gh pr merge 12 --squash' factory/12-add-x)" "factory: a factory session branch is not exempt"
# shellcheck disable=SC2016  # literal payload on purpose
assert_eq "1" "$(fg 'gh pr merge factory/x "$(gh pr merge 99)"' feat/x)" "factory: command substitution in double quotes blocked"
# shellcheck disable=SC2016  # literal payload on purpose
assert_eq "1" "$(fg 'gh pr merge factory/x "`gh pr merge 99`"' feat/x)" "factory: backticks in double quotes blocked"
assert_eq "1" "$(fg "gh pr merge factory/x \"'\" ; gh pr merge 99 ; echo \"'\"" feat/x)" "factory: quote-pair trick hiding a second merge blocked"
assert_eq "1" "$(fg 'gh pr merge factory/x <(gh pr merge 99)' feat/x)" "factory: process substitution blocked"
assert_eq "1" "$(fg 'gh pr merge 12 --squash' feat/x)" "factory: plain merge still blocked"
assert_eq "1" "$(fg 'gh pr merge feature/factory-x --squash' feat/x)" "factory: 'factory' inside another branch name does not match"
assert_eq "1" "$(fg "gh pr merge 12 --body 'see factory/12-add-x'" feat/x)" "factory: factory/ inside a quoted string does not match"
assert_eq "1" "$(fg 'gh api -X DELETE repos/o/r/rulesets/42' factory/12-add-x)" "factory: ruleset deletion still blocked on a factory branch"
assert_eq "1" "$(fg 'git push --force' factory/12-add-x)" "factory: force push still blocked on a factory branch"
assert_eq "1" "$(fg 'gh pr merge 12 ; ls factory/x' feat/x)" "factory: token after ; does not match"
assert_eq "1" "$(fg 'gh pr merge 12 && git log factory/x' feat/x)" "factory: token after && does not match"
assert_eq "1" "$(fg 'gh pr merge 12 # factory/x' feat/x)" "factory: token in a comment does not match"
assert_eq "1" "$(fg 'gh pr merge 12 | cat factory/x' feat/x)" "factory: token after a pipe does not match"
assert_eq "1" "$(fg 'gh pr merge 12 --base factory/x' feat/x)" "factory: --base factory/x does not match"
assert_eq "1" "$(fg 'gh pr merge 12 --body=factory/x' feat/x)" "factory: --body=factory/x does not match"
assert_eq "1" "$(fg 'gh pr merge 12; gh pr view factory/x' feat/x)" "factory: view segment after ; does not excuse merge"
assert_eq "1" "$(fg 'gh pr merge 12 && gh pr checks factory/x' feat/x)" "factory: checks segment after && does not excuse merge"
assert_eq "1" "$(fg 'gh pr merge 12 || gh pr view factory/x' feat/x)" "factory: view segment after || does not excuse merge"
assert_eq "1" "$(fg $'gh pr merge 12\ngh pr view factory/x' feat/x)" "factory: view on next line does not excuse merge"
assert_eq "1" "$(fg 'gh pr view factory/x; gh pr merge 12' feat/x)" "factory: view before ; does not excuse merge"
assert_eq "1" "$(fg 'gh pr merge factory/x; gh pr merge 99' feat/x)" "factory: compound with ; gets no exemption"
assert_eq "1" "$(fg 'gh pr merge factory/x && gh pr merge 99' feat/x)" "factory: compound with && gets no exemption"
assert_eq "1" "$(fg $'gh pr merge factory/x\ngh pr merge 99' feat/x)" "factory: compound with newline gets no exemption"
assert_eq "1" "$(fg 'gh pr merge 12 --head factory/x' feat/x)" "factory: merge has no --head, token does not match"
assert_eq "1" "$(fg 'gh pr merge factory/../x' feat/x)" "factory: .. in token does not match"
assert_eq "1" "$(fg $'gh pr merge\nfactory/x' feat/x)" "factory: newline after merge does not match"
assert_eq "1" "$(fg $'\ngh pr merge factory/x' feat/x)" "factory: leading newline does not match"
# Bash runs this as `gh pr` then `merge factory/x` (no merge), and rule 6 is line-based so
# the guard allows it; assert the whitelist itself rejects it.
assert_eq "1" "$(_forge_is_factory_merge $'gh pr\nmerge factory/x'; echo $?)" "factory: newline inside gh pr merge is not whitelisted"
assert_eq "1" "$(fg $'gh pr merge factory/x --squash\n--delete-branch' feat/x)" "factory: newline between flags does not match"
assert_eq "1" "$(fg $'gh pr merge\rfactory/x' feat/x)" "factory: CR separator does not match"
assert_eq "1" "$(fg $'gh pr merge\ffactory/x' feat/x)" "factory: FF separator does not match"
SHA40=0123456789abcdef0123456789abcdef01234567
assert_eq "0" "$(fg $'gh pr merge\tfactory/x\t--merge\t--match-head-commit\t'"$SHA40" feat/x)" "factory: tab separators still allowed"
assert_eq "0" "$(fg "gh pr merge factory/12-x --squash --delete-branch --match-head-commit $SHA40" feat/x)" "factory: merge pinned to a 40-hex sha allowed"
assert_eq "0" "$(fg "gh pr merge factory/12-x --match-head-commit $SHA40 --squash" feat/x)" "factory: --match-head-commit allowed among other flags"
assert_eq "1" "$(fg "gh pr merge factory/12-x --squash --match-head-commit ${SHA40:0:39}" feat/x)" "factory: 39-char sha rejected"
assert_eq "1" "$(fg "gh pr merge factory/12-x --squash --match-head-commit ${SHA40:0:39}g" feat/x)" "factory: non-hex sha rejected"
assert_eq "1" "$(fg "gh pr merge factory/12-x --squash --match-head-commit $SHA40;" feat/x)" "factory: sha followed by ; rejected"
assert_eq "1" "$(fg 'gh pr merge factory/12-x --squash --match-head-commit' feat/x)" "factory: --match-head-commit without a value rejected"

# ─── the wrapper derives the pipeline flag from config / open-pr.yml ──────────
PFIX="$(cd "$(mktemp -d)" && pwd)"; mkdir -p "$PFIX/.forge"
jq -n '{project:"old",supabase:{prod:"zzz"},branches:{integration:"main",production:"main"}}' > "$PFIX/.forge/config.json"
git -C "$PFIX" init -q -b main
git -C "$PFIX" add -A; git -C "$PFIX" -c user.email=t@t -c user.name=t commit -q -m init
git -C "$PFIX" checkout -q -b feat/x
pfire() {
  jq -n --arg c "$PFIX" --argjson i "$1" \
    '{cwd:$c,session_id:"s",hook_event_name:"PreToolUse",tool_name:"Bash",tool_input:$i}' \
    | bash forge/hooks/scripts/guard.sh
}
assert_eq "" "$(pfire '{"command":"gh pr create --fill"}')" "wrapper allows gh pr create on an un-adopted 1.1.0 project (no pipeline.mode, no open-pr.yml)"
jq '.pipeline={mode:"single-tier"}' "$PFIX/.forge/config.json" > "$PFIX/t" && mv "$PFIX/t" "$PFIX/.forge/config.json"
assert_eq "" "$(pfire '{"command":"gh pr create --fill"}')" "wrapper allows gh pr create once pipeline.mode is set"
assert_eq "deny" "$(pfire '{"command":"gh pr merge 1"}' | jq -r '.hookSpecificOutput.permissionDecision')" "wrapper denies gh pr merge once pipeline.mode is set"
jq 'del(.pipeline)' "$PFIX/.forge/config.json" > "$PFIX/t" && mv "$PFIX/t" "$PFIX/.forge/config.json"
mkdir -p "$PFIX/.github/workflows"; touch "$PFIX/.github/workflows/open-pr.yml"
assert_eq "deny" "$(pfire '{"command":"gh pr merge 1"}' | jq -r '.hookSpecificOutput.permissionDecision')" "wrapper denies gh pr merge when open-pr.yml exists even without pipeline.mode"
# With no root-owned approval in /etc/forge/ship, a pinned merge asks the person at the
# session (ADR 2026-12-24-chat-merge-approval); every other merge is still denied.
pdec() { # <command> [permission_mode]
  jq -n --arg c "$PFIX" --arg k "$1" --arg m "${2:-default}" \
    '{cwd:$c,session_id:"s",hook_event_name:"PreToolUse",permission_mode:$m,tool_name:"Bash",tool_input:{command:$k}}' \
    | bash forge/hooks/scripts/guard.sh
}
pd() { pdec "$@" | jq -r '.hookSpecificOutput.permissionDecision'; }
PM="gh pr merge 987654 --repo github.com/Acme/app --squash --match-head-commit $SHA40"
assert_eq "ask" "$(pd "$PM")" "wrapper asks on a pinned merge with no approval"
assert_eq "ask" "$(pd "$PM" auto)" "wrapper asks on a pinned merge in auto mode"
assert_contains "$(pdec "$PM")" "Merge github.com/Acme/app#987654 at $SHA40" "the prompt names the repo, PR and SHA"
assert_eq "deny" "$(pd "$PM" bypassPermissions)" "wrapper denies when permissions are bypassed"
assert_eq "deny" "$(pd "$PM" dontAsk)" "wrapper denies when nobody is asked"
# The target must be in the command, once, with its host: gh could otherwise act elsewhere.
git -C "$PFIX" remote add origin https://github.com/Acme/app.git
assert_eq "deny" "$(pd "gh pr merge 987654 --squash --match-head-commit $SHA40")" "wrapper denies a pinned merge that names no repo"
assert_eq "deny" "$(pd "${PM/github.com\//}")" "wrapper denies a repo without its host"
assert_eq "deny" "$(pd "${PM/github.com/evil.example}")" "wrapper denies another host"
assert_eq "deny" "$(pd "${PM/github.com/githubxcom}")" "wrapper matches the host dot literally"
assert_eq "deny" "$(pd "$PM --repo github.com/Other/app")" "wrapper denies a second --repo"
assert_eq "deny" "$(pd "$PM -R Other/app")" "wrapper denies -R"
assert_eq "deny" "$(pd "GH_REPO=Other/app $PM")" "wrapper denies an environment prefix"
assert_eq "deny" "$(pd "gh pr merge 987654 --repo github.com/Acme/app --squash")" "wrapper denies an unpinned merge"
assert_eq "deny" "$(pd "$PM --match-head-commit $SHA40")" "wrapper denies a second pin"
assert_eq "deny" "$(pd "$PM --admin")" "wrapper denies --admin"
assert_eq "deny" "$(pd "$PM --auto")" "wrapper denies --auto"
assert_eq "deny" "$(pd "$PM; gh pr merge 5")" "wrapper denies a chained merge"
rm -rf "$PFIX"
assert_eq "1" "$(forge_guard_check Bash 'supabase db push --linked' prd feat main,staging staging >/dev/null; echo $?)" "supabase db push blocked"
assert_eq "0" "$(forge_guard_check Bash 'supabase db reset' prd feat main,staging staging >/dev/null; echo $?)" "supabase db reset allowed"
assert_eq "1" "$(forge_guard_check Bash 'bash scripts/migrate.sh production --yes' prd feat main,staging staging >/dev/null; echo $?)" "migrate.sh production blocked"
assert_eq "0" "$(forge_guard_check Bash './scripts/migrate.sh production --dry-run' prd feat main,staging staging >/dev/null; echo $?)" "migrate.sh production --dry-run allowed"
assert_eq "0" "$(forge_guard_check Bash 'bash .forge-ci/scripts/migrate.sh staging' prd feat main,staging staging >/dev/null; echo $?)" "migrate.sh staging allowed"
assert_eq "1" "$(forge_guard_check mcp__claude_ai_Supabase__apply_migration '{"project_id":"prd","query":"select 1"}' prd feat main,staging staging >/dev/null; echo $?)" "MCP apply_migration on prod blocked"
assert_eq "0" "$(forge_guard_check mcp__claude_ai_Supabase__apply_migration '{"project_id":"stg","query":"select 1"}' prd feat main,staging staging >/dev/null; echo $?)" "MCP apply_migration on staging allowed"
assert_eq "1" "$(forge_guard_check Bash 'gh api -X DELETE repos/o/r/rulesets/42' prd feat main,staging staging >/dev/null; echo $?)" "ruleset deletion blocked"

# ─── fix round 1: quote-stripping applies to every new rule, not just gh pr ───
assert_eq "0" "$(forge_guard_check Bash 'grep -n "supabase db push" docs/x.md' prd feat main,staging staging >/dev/null; echo $?)" "grep for the phrase supabase db push is allowed"
assert_eq "0" "$(forge_guard_check Bash 'git commit -m "feat(guard): block gh pr create/merge, supabase db push, migrate.sh production"' prd feat main,staging staging >/dev/null; echo $?)" "this task's own commit message is allowed"
# ─── a quoted plain word is still that word (2026-12-24) ───────────────────────
for c in 'gh pr "merge" 12' "gh pr 'merge' 12" 'gh "pr" merge 12' '"gh" pr merge 12' 'gh pr mer"ge" 12' "gh pr \$'merge' 12" \
  'ls; gh pr "merge" 12 --squash' 'supabase "db" push' './scripts/migrate.sh "production"' 'gh api -X "DELETE" repos/o/r/rulesets/42'; do
  assert_eq "1" "$(forge_guard_check Bash "$c" prd feat main,staging staging 1 >/dev/null; echo $?)" "quoted word still blocked: $c"
done
for c in 'git commit -m "gh pr merge"' "grep -rn 'gh pr merge' docs" 'git commit -m "merge"' 'gh pr list --search "merge"' \
  'gh pr view 12 --json "state"' './scripts/migrate.sh production "--dry-run"' 'echo "supabase db push"'; do
  assert_eq "0" "$(forge_guard_check Bash "$c" prd feat main,staging staging 1 >/dev/null; echo $?)" "quoted text still allowed: $c"
done

# known limitation: shell wrapper evades the rail — the guard strips quoted
# substrings so a verb inside a commit message never trips it; the same stripping
# means a command hidden entirely inside `bash -c "..."` has nothing left outside
# the quotes to match. Documented, accepted, same class of gap as force-push via a
# shell variable. This pins the CURRENT behaviour, not a goal.
assert_eq "0" "$(forge_guard_check Bash 'bash -c "supabase db push"' prd feat main,staging staging >/dev/null; echo $?)" "known limitation: shell wrapper evades the rail"

# ─── fix round 1: --dry-run exemption is scoped to its own command segment ────
assert_eq "1" "$(forge_guard_check Bash 'migrate.sh production --yes; echo --dry-run' prd feat main,staging staging >/dev/null; echo $?)" "a later segment's --dry-run does not excuse an earlier production run"
assert_eq "0" "$(forge_guard_check Bash './scripts/migrate.sh production --dry-run && echo done' prd feat main,staging staging >/dev/null; echo $?)" "--dry-run in the same segment allows a following segment"
assert_eq "0" "$(forge_guard_check Bash 'bash .forge-ci/scripts/migrate.sh production --dry-run --json' prd feat main,staging staging >/dev/null; echo $?)" "migrate.sh production --dry-run --json allowed"

# ─── fix round 1: ruleset DELETE is case-insensitive ───────────────────────────
assert_eq "1" "$(forge_guard_check Bash 'gh api -x delete repos/o/r/rulesets/42' prd feat main,staging staging >/dev/null; echo $?)" "lowercase -x delete is also blocked"

# ─── multi-line quoted strings are stripped too (2026-12-05) ───────────────────
# A commit message spanning lines named a direct Supabase push in prose and was
# refused: sed stripped quotes line by line, so the opening and closing quote never met.
ML_MSG=$'git commit -qam "chore: deny baseline\n\nAdds env files, force-push,\nsupabase db push. Andy\'s edit."'
assert_eq "0" "$(forge_guard_check Bash "$ML_MSG" prd feat main,staging staging 1 >/dev/null; echo $?)" "multi-line commit message naming supabase db push is allowed"
ML_PR=$'git commit -m "first line\nnever gh pr create from here"'
assert_eq "0" "$(forge_guard_check Bash "$ML_PR" prd feat main,staging staging 1 >/dev/null; echo $?)" "multi-line commit message naming gh pr create is allowed"
ML_APOS="git commit -m \"Andy's fix\"; supabase db push 'arg'"
assert_eq "1" "$(forge_guard_check Bash "$ML_APOS" prd feat main,staging staging 1 >/dev/null; echo $?)" "an apostrophe inside a double-quoted message cannot hide a later real command"
ML_COMMENT=$'# don\'t forget\nsupabase db push --linked\necho \'done\''
assert_eq "1" "$(forge_guard_check Bash "$ML_COMMENT" prd feat main,staging staging 1 >/dev/null; echo $?)" "an apostrophe in a shell comment cannot open a quote that hides the next line"
ML_HEREDOC=$'cat > x.md <<EOF\nAndy\'s notes\nEOF\nsupabase db push\necho \'ok\''
assert_eq "1" "$(forge_guard_check Bash "$ML_HEREDOC" prd feat main,staging staging 1 >/dev/null; echo $?)" "an apostrophe in a heredoc body cannot hide a later command"
ML_ESC=$'echo don\\\'t\nsupabase db push\necho \'x\''
assert_eq "1" "$(forge_guard_check Bash "$ML_ESC" prd feat main,staging staging 1 >/dev/null; echo $?)" "an escaped apostrophe does not open a quote"
ML_OPEN=$'git commit -m "never closed\nsupabase db push'
assert_eq "1" "$(forge_guard_check Bash "$ML_OPEN" prd feat main,staging staging 1 >/dev/null; echo $?)" "an unclosed quote hides nothing"
ML_HASH="git commit -m 'issue #12 notes' && echo a#b"
assert_eq "0" "$(forge_guard_check Bash "$ML_HASH" prd feat main,staging staging 1 >/dev/null; echo $?)" "a # inside quotes or a word is not a comment"
ML_QHEREDOC=$'cat > x.md <<\'EOF\'\nnotes\nEOF\nsupabase db push\necho \'y\''
assert_eq "1" "$(forge_guard_check Bash "$ML_QHEREDOC" prd feat main,staging staging 1 >/dev/null; echo $?)" "a quoted heredoc delimiter does not leave a quote open"
ML_DQHEREDOC=$'cat > x.md <<"EOF"\nnotes\nEOF\nsupabase db push\necho "y"'
assert_eq "1" "$(forge_guard_check Bash "$ML_DQHEREDOC" prd feat main,staging staging 1 >/dev/null; echo $?)" "a double-quoted heredoc delimiter does not leave a quote open"
ML_CONT=$'true\\\n#; supabase db push'
assert_eq "1" "$(forge_guard_check Bash "$ML_CONT" prd feat main,staging staging 1 >/dev/null; echo $?)" "a # joined by backslash-newline is not a comment"
ML_ANSI=$'echo $\'it\\\'s\'; supabase db push; echo \'x\''
assert_eq "1" "$(forge_guard_check Bash "$ML_ANSI" prd feat main,staging staging 1 >/dev/null; echo $?)" "an escaped quote inside \$'...' does not end the string early"
ML_HDOK=$'git commit -q -F - <<\'EOF\'\nfix: never run supabase db push here\nEOF'
assert_eq "1" "$(forge_guard_check Bash "$ML_HDOK" prd feat main,staging staging 1 >/dev/null; echo $?)" "heredoc bodies stay checked as plain text (unchanged behaviour)"
ML_NUMHD=$'cat <<1\nAndy\'s notes\n1\nsupabase db push\necho \'done\''
assert_eq "1" "$(forge_guard_check Bash "$ML_NUMHD" prd feat main,staging staging 1 >/dev/null; echo $?)" "a non-identifier heredoc delimiter cannot hide a later command"
ML_DASHHD=$'cat <<EOF-END\nAndy\'s notes\nEOF-END\nsupabase db push\necho \'done\''
assert_eq "1" "$(forge_guard_check Bash "$ML_DASHHD" prd feat main,staging staging 1 >/dev/null; echo $?)" "a hyphenated heredoc delimiter cannot hide a later command"
ML_TWOHD=$'cat <<EOF <<EOF\nEOF\nAndy\'s notes\nEOF\nsupabase db push\necho \'done\''
assert_eq "1" "$(forge_guard_check Bash "$ML_TWOHD" prd feat main,staging staging 1 >/dev/null; echo $?)" "two heredocs on one line cannot hide a later command"
ML_ESCSP=$'echo \\ #; supabase db push'
assert_eq "1" "$(forge_guard_check Bash "$ML_ESCSP" prd feat main,staging staging 1 >/dev/null; echo $?)" "an escaped space before # is not a word boundary"
ML_HERESTR=$'cat <<< "Andy\'s"\ngit commit -m "a\nb"'
assert_eq "0" "$(forge_guard_check Bash "$ML_HERESTR" prd feat main,staging staging 1 >/dev/null; echo $?)" "a here-string is not a heredoc"
ML_MIXHD=$'cat <<E"O"F\nE\nAndy\'s notes\nEOF\nsupabase db push\necho \'done\''
assert_eq "1" "$(forge_guard_check Bash "$ML_MIXHD" prd feat main,staging staging 1 >/dev/null; echo $?)" "a partly quoted heredoc delimiter fails closed"
ML_EMPTYQ=$'cat <<E\'\'OF\nE\nAndy\'s notes\nEOF\nsupabase db push\necho \'done\''
assert_eq "1" "$(forge_guard_check Bash "$ML_EMPTYQ" prd feat main,staging staging 1 >/dev/null; echo $?)" "an empty-quote heredoc delimiter fails closed"
ML_BSHD=$'cat <<\\EOF\nEOF\nAndy\'s notes\n\\EOF\nsupabase db push\necho \'done\''
assert_eq "1" "$(forge_guard_check Bash "$ML_BSHD" prd feat main,staging staging 1 >/dev/null; echo $?)" "a backslash heredoc delimiter fails closed"
assert_eq "1" "$( (awk() { return 2; }; forge_guard_check Bash "supabase db push" prd feat main,staging staging 1 >/dev/null; echo $?) )" "a failing awk leaves the payload unstripped (fail closed)"
ML_DQBS=$'cat <<"E\\\\OF"\nE\\\\OF\nAndy\'s notes\nE\\OF\nsupabase db push\necho \'done\''
assert_eq "1" "$(forge_guard_check Bash "$ML_DQBS" prd feat main,staging staging 1 >/dev/null; echo $?)" "a double-quoted delimiter with a backslash fails closed"
ML_CONTSP=$'echo \\\n# don\'t\nsupabase db push\n# \''
assert_eq "1" "$(forge_guard_check Bash "$ML_CONTSP" prd feat main,staging staging 1 >/dev/null; echo $?)" "a continuation after whitespace keeps the next line's # a comment"
ML_CONT2=$'foo\\\n\\\n#x; supabase db push'
assert_eq "1" "$(forge_guard_check Bash "$ML_CONT2" prd feat main,staging staging 1 >/dev/null; echo $?)" "chained continuations keep the joined # inside the word"
ML_REAL=$'git commit -m "first\nsecond"\nsupabase db push'
assert_eq "1" "$(forge_guard_check Bash "$ML_REAL" prd feat main,staging staging 1 >/dev/null; echo $?)" "a real supabase db push after a multi-line message still blocks"

# ─── ship approval (ADR 2026-12-08-ship-approval-merge) ─────────────────────────
# A maintainer approves one PR with root: <ship_dir>/<owner>__<repo>__<n> holds the 40-hex
# head SHA, and the file and its directory belong to <owner-uid> and are not writable by the
# caller. forge_ship_approved <payload> <origin-url> <ship-dir> [owner-uid, default 0].
# Tests stand in their own uid for root, with read-only modes.
ME="$(id -u)"
SHIPD="$(mktemp -d)"
SHA=0123456789abcdef0123456789abcdef01234567
OTHER=fedcba9876543210fedcba9876543210fedcba98
URL=https://github.com/Acme/app.git
printf '%s\n' "$SHA" > "$SHIPD/Acme__app__12"
: > "$SHIPD/Acme__app__13"
printf '%s\n' "$SHA" > "$SHIPD/Acme__app__15"
chmod 444 "$SHIPD/Acme__app__12" "$SHIPD/Acme__app__13"; chmod 644 "$SHIPD/Acme__app__15"; chmod 555 "$SHIPD"
sa() { forge_ship_approved "$1" "${2:-$URL}" "$SHIPD" "$ME" >/dev/null 2>&1; echo $?; }
assert_eq "1" "$(forge_ship_approved "gh pr merge 12 --match-head-commit $SHA" "$URL" "$SHIPD" >/dev/null 2>&1; echo $?)" "ship: an approval not owned by root is refused"
assert_eq "1" "$(sa "gh pr merge 15 --match-head-commit $SHA")" "ship: an approval file the caller can write is refused"
WDIR="$(mktemp -d)"; printf '%s\n' "$SHA" > "$WDIR/Acme__app__12"; chmod 444 "$WDIR/Acme__app__12"
assert_eq "1" "$(forge_ship_approved "gh pr merge 12 --match-head-commit $SHA" "$URL" "$WDIR" "$ME" >/dev/null 2>&1; echo $?)" "ship: an approval in a directory the caller can write is refused"
rm -rf "$WDIR"
# GNU stat (Linux CI): -f is filesystem status and %u a file name, so it prints a block and fails.
assert_eq "4242" "$( (stat() { if [ "$1" = -c ]; then echo 4242; else printf 'File: x\nID: 1\n'; return 1; fi; }; _forge_uid /x) )" "ship: _forge_uid prints only the uid under GNU stat"
assert_eq "4242" "$( (stat() { if [ "$1" = -f ]; then echo 4242; else return 1; fi; }; _forge_uid /x) )" "ship: _forge_uid prints only the uid under BSD stat"
assert_eq "0" "$(sa "gh pr merge 12 --squash --delete-branch --match-head-commit $SHA")" "ship: approved PR merged at the approved SHA"
assert_eq "0" "$(sa "gh pr merge 12 --match-head-commit $SHA" git@github.com:Acme/app.git)" "ship: ssh remote resolves the same repo"
assert_eq "1" "$(sa "gh pr merge 12 --squash --match-head-commit $OTHER")" "ship: a different head SHA is refused"
assert_eq "1" "$(sa "gh pr merge 12 --squash")" "ship: an unpinned merge is refused"
assert_eq "1" "$(sa "gh pr merge 12 --match-head-commit $SHA --match-head-commit $OTHER")" "ship: a second pin is refused (gh would use the last one)"
assert_eq "1" "$(sa "gh pr merge 12 --match-head-commit $OTHER --match-head-commit $SHA")" "ship: a second pin is refused in either order"
assert_eq "1" "$(sa "gh pr merge 13 --squash --match-head-commit $SHA")" "ship: an empty approval file approves nothing"
assert_eq "1" "$(sa "gh pr merge 14 --squash --match-head-commit $SHA")" "ship: an unapproved PR is refused"
assert_eq "1" "$(sa "gh pr merge 12 --squash --match-head-commit $SHA" https://github.com/Other/app.git)" "ship: the approval is for one repo only"
assert_eq "1" "$(sa "gh pr merge 12 --admin --match-head-commit $SHA")" "ship: --admin is refused"
assert_eq "1" "$(sa "gh pr merge 12 --auto --match-head-commit $SHA")" "ship: --auto is refused"
assert_eq "1" "$(sa "gh pr merge 12 -R Other/app --match-head-commit $SHA")" "ship: -R is refused"
assert_eq "1" "$(sa "gh pr merge 12 --match-head-commit $SHA; gh pr merge 14")" "ship: a second command after ; is refused"
assert_eq "1" "$(sa "gh pr merge 12 --match-head-commit $SHA && gh pr merge 14")" "ship: a second command after && is refused"
assert_eq "1" "$(sa $'gh pr merge 12 --match-head-commit '"$SHA"$'\ngh pr merge 14')" "ship: a second command on the next line is refused"
assert_eq "1" "$(sa "gh pr merge 12 --match-head-commit $SHA \$(gh pr merge 14)")" "ship: command substitution is refused"
assert_eq "1" "$(sa "gh pr merge ../12 --match-head-commit $SHA")" "ship: a path in the PR number is refused"
assert_eq "1" "$(forge_ship_approved "gh pr merge 12 --match-head-commit $SHA" "" "$SHIPD" "$ME" >/dev/null 2>&1; echo $?)" "ship: no origin remote approves nothing"
assert_eq "1" "$(forge_ship_approved "gh pr merge 12 --match-head-commit $SHA" "$URL" "$SHIPD/missing" "$ME" >/dev/null 2>&1; echo $?)" "ship: a missing approval directory approves nothing"
# Rule 6 honours an approval passed as the 9th argument (guard.sh computes it).
assert_eq "0" "$(forge_guard_check Bash "gh pr merge 12 --squash --match-head-commit $SHA" prd feat/x main,staging staging 1 0 1 >/dev/null 2>&1; echo $?)" "ship: rule 6 allows an approved merge"
assert_eq "1" "$(forge_guard_check Bash "gh pr merge 12 --squash --match-head-commit $SHA" prd feat/x main,staging staging 1 0 0 >/dev/null 2>&1; echo $?)" "ship: rule 6 still blocks without an approval"
# Agents never write approvals.
assert_eq "1" "$(deny Bash "touch /etc/forge/ship/Acme__app__12")" "ship: a shell write to the approval directory is blocked"
assert_eq "1" "$(deny Bash "echo $SHA > /etc/forge/ship/Acme__app__12")" "ship: a redirect into the approval directory is blocked"
assert_eq "1" "$(deny Write "/private/etc/forge/ship/Acme__app__12")" "ship: Write into the approval directory is blocked"
assert_eq "1" "$(deny Edit "/private/etc/forge/ship/Acme__app__12")" "ship: Edit in the approval directory is blocked"
assert_eq "1" "$(deny Bash "ln -s /etc/forge /tmp/g")" "ship: any command naming the approvals directory is blocked (symlink to the parent)"
assert_eq "1" "$(sa "gh pr merge 12 --match-head-commit $SHA" https://evil.example/github.com/Acme/app.git)" "ship: github.com must be the URL host"
SLD="$(cd "$(mktemp -d)" && pwd)"; mkdir -p "$SLD/real/etc/forge/ship"; ln -s "$SLD/real/etc/forge/ship" "$SLD/link"
assert_eq "1" "$(deny Write "$SLD/link/Acme__app__12")" "ship: Write through a symlink into the approval directory is blocked"
assert_eq "1" "$(deny Write "$SLD/link/new/dir/Acme__app__12")" "ship: Write below a symlinked directory that does not exist yet is blocked"
assert_eq "1" "$(deny Bash "touch /ETC/Forge/ship/Acme__app__12")" "ship: a differently cased directory name is blocked (case-insensitive filesystems)"
assert_eq "1" "$(deny Write "/Etc/FORGE/ship/Acme__app__12")" "ship: Write to a differently cased directory is blocked"
rm -rf "$SLD"
chmod 755 "$SHIPD"; rm -rf "$SHIPD"
