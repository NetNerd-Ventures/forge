#!/usr/bin/env bash
# Pure guard-rail matching. No I/O, no git, no filesystem — so every rule and every
# near-miss is unit-testable in milliseconds.
#
# forge_guard_check <tool_name> <payload> <prod_ref> <branch> [protected] [integration] [pipeline] [commit_hook]
#   payload is the Bash command string, or the file path for Read/Write/Edit.
#   pipeline is 1 when the repo is on the forge-ci pipeline (rule 6 applies) and
#   0 (the default) otherwise — an un-adopted project still uses gh pr by hand.
#   commit_hook is 1 when forge's pre-commit hook is installed (lib/githook.sh).
#   Git then enforces the protected-branch rule itself, in whichever worktree the
#   commit lands, so rule 3 stands down and rule 3b guards the hook instead.
#   Prints a reason and returns 1 when the action must be blocked.
#   Prints nothing and returns 0 otherwise.
#
# Design note: these rules match on WORD BOUNDARIES, not substrings. The permission
# globs in .claude/settings.json are prefix matches and miss `git push origin main
# --force` entirely; this is the layer that actually inspects the command. Equally,
# a guard that blocks `pnpm verify` gets switched off within a day and then protects
# nothing — the near-miss tests matter as much as the blocking ones.

# Matches a real `git … push` invocation: git, optional flags or -C <path>, then push.
# `git commit -m "do not force push"` must NOT match — commit is not a flag, so the
# token after the flags is not `push`.
_forge_is_git_subcommand() {
  printf '%s' "$1" | grep -qE \
    "(^|[;&|[:space:]])git(([[:space:]]+-[Cc][[:space:]]+[^[:space:]]+)|([[:space:]]+-[^[:space:]]+))*[[:space:]]+$2([[:space:]]|$)"
}

_forge_has_force_flag() {
  printf '%s' "$1" | grep -qE "(^|[[:space:]])(--force|--force-with-lease|--mirror|-f)([[:space:]]|=|$)"
}

# _forge_strip_quotes <payload> — removes single- and double-quoted phrases, so a
# verb or phrase mentioned inside a commit message, grep pattern, or echoed string
# never matches a guard rule (`git commit -m "gh pr create is banned"`,
# `grep -n "supabase db push" docs/x.md`).
#
# This is a rail, not a security boundary: `bash -c "supabase db push"` evades every
# rule below, because stripping the quoted string removes the entire command,
# leaving nothing outside the quotes to match against. That is an accepted,
# documented gap — the same class as the pre-existing force-push rule, which a
# command built from a shell variable also evades. So do a command substitution inside
# double quotes (`"$(cmd)"`), which is stripped with its quotes. A quoted plain word
# (`gh pr "merge" 12`) is the same word to the shell, so it keeps its text and loses only
# the quotes (2026-12-24). The guard exists to catch
# commands typed by hand, not to be adversarial-proof; see
# `known limitation: shell wrapper evades the rail` in test/test_guard.sh.
#
# A small shell-aware scanner, not a regex: a quoted commit message may span lines, so
# quotes must pair across newlines, but a stray quote character must not open a span
# that hides later commands. So: a `#` comment (at a word start) is dropped to the end
# of its line; a backslash-escaped quote is literal; a heredoc body is kept as plain text
# (its quotes do not pair); and an unclosed quote strips nothing.
_forge_strip_quotes() {
  # Fail closed: if awk errors, return the payload unstripped rather than nothing,
  # which would let every rule below pass.
  local out
  if out="$(printf '%s' "$1" | _forge_strip_quotes_awk)"; then printf '%s' "$out"; else printf '%s' "$1"; fi
}

_forge_strip_quotes_awk() {
  awk '
    # The text of a quoted plain word; nothing for a phrase or anything with shell characters.
    function word(b) {
      sub(/^\$?["\047]/, "", b); b = substr(b, 1, length(b) - 1)
      return b ~ /^[A-Za-z0-9_.,:=@%+\/-]+$/ ? b : ""
    }
    BEGIN {
      st = "out"; buf = ""; np = 0; cont = 0
      # Only simple delimiter words; anything else (E"O"F, \EOF, $X) fails closed below.
      # Inside "..." bash applies backslash rules, so only plain word characters there.
      hre = "^<<-?[ \t]*(\047[^\047]+\047|\"[A-Za-z0-9_.-]+\"|[A-Za-z0-9_.-]+)"
    }
    # raw: something the scanner cannot parse; from here on nothing is stripped.
    st == "raw" { print; next }
    {
      line = $0
      if (st == "here") {
        t = line; if (dash[hd]) sub(/^\t+/, "", t)
        print line
        if (t == q[hd]) { hd++; if (hd >= np) { st = "out"; np = 0 } }
        next
      }
      o = ""; n = length(line); i = 1; esc = 0; eb = 0; ep = 0
      while (i <= n) {
        c = substr(line, i, 1)
        if (st == "sq") { buf = buf c; if (c == "\047") { st = "out"; o = o word(buf); buf = "" } i++; continue }
        if (st == "dq" || st == "ansi") {
          buf = buf c
          if (c == "\\") { buf = buf substr(line, i + 1, 1); i += 2; continue }
          if ((st == "dq" && c == "\"") || (st == "ansi" && c == "\047")) { st = "out"; o = o word(buf); buf = "" }
          i++; continue
        }
        if (c == "\\") {
          # At end of line this is a continuation: the next line joins this word only if
          # the backslash itself started at a word boundary (`echo \` then `#x` is a comment).
          if (i == n) { esc = 1; eb = ((i == 1 && !cont) || (i > 1 && i - 1 != ep && substr(line, i - 1, 1) ~ /[ \t;&|()]/)) }
          o = o substr(line, i, 2); ep = i + 1; i += 2; continue
        }
        if (substr(line, i, 2) == "$\047") { st = "ansi"; buf = "$\047"; i += 2; continue }
        if (c == "\047") { st = "sq"; buf = c; i++; continue }
        if (c == "\"") { st = "dq"; buf = c; i++; continue }
        # A backslash-newline joins the lines, so a leading # continues a word.
        # An escaped space or operator before # is part of the word, not a boundary.
        if (c == "#" && ((i == 1 && !cont) || (i > 1 && i - 1 != ep && substr(line, i - 1, 1) ~ /[ \t;&|()]/))) break
        if (substr(line, i, 3) == "<<<") { o = o "<<<"; i += 3; continue }
        if (substr(line, i, 2) == "<<") {
          # Fail closed: a delimiter the pattern cannot read leaves the rest unstripped.
          ok = match(substr(line, i), hre)
          if (ok) { nx = substr(line, i + RLENGTH, 1); ok = (nx == "" || nx ~ /[ \t;&|()<>]/) }
          if (!ok) {
            print o substr(line, i); st = "raw"; next
          }
          h = substr(line, i, RLENGTH); dash[np] = (h ~ /^<<-/)
          gsub(/^<<-?[ \t]*/, "", h); gsub(/[\047"]/, "", h); q[np++] = h
          o = o substr(line, i, RLENGTH); i += RLENGTH; continue
        }
        o = o c; i++
      }
      cont = esc && !eb
      if (st != "out") { buf = buf "\n"; printf "%s", o; next }
      print o
      if (np > 0) { hd = 0; st = "here" }
    }
    END { if (st == "sq" || st == "dq" || st == "ansi") printf "%s", buf }'
}

# _forge_is_gh_pr_verb <payload> <verb> — matches a real `gh pr <verb>` invocation
# against the quote-stripped payload.
_forge_is_gh_pr_verb() {
  _forge_strip_quotes "$1" | grep -qE "(^|[;&|[:space:]])gh[[:space:]]+pr[[:space:]]+$2([[:space:]]|$)"
}

# _forge_is_factory_merge <payload> — the RAW payload (no quote stripping) is exactly one
# standalone, unquoted `gh pr merge factory/<name>` with only --squash/--merge/--rebase/
# --delete-branch flags and a required `--match-head-commit <40-hex sha>` (the factory pins
# merges to the reviewed commit). No quotes, `$`, separators or other flags can pass; `..` rejected.
# ponytail: branch-name scoping, not authentication — anyone can name a factory/ branch;
# real gates are the Approver and required checks. Upgrade path: verify the PR's head ref
# via gh before allowing. Factory agents must run the merge as a standalone command.
_forge_is_factory_merge() {
  # Space and tab only: [[:space:]] would also admit \n \r \v \f, which bash treats as
  # separators or as part of a word, so the command would run differently than it reads.
  local re=$'^[ \t]*gh[ \t]+pr[ \t]+merge[ \t]+factory/[A-Za-z0-9._-]+(/[A-Za-z0-9._-]+)*([ \t]+(--(squash|merge|rebase|delete-branch)|--match-head-commit[ \t]+[0-9a-f]{40}))*[ \t]*$'
  # The pin is mandatory: an unpinned merge could land a head no review saw. Token-anchored
  # (leading space/tab), so pin text inside the branch name does not count.
  local pin=$'[ \t]--match-head-commit[ \t]+[0-9a-f]{40}([ \t]|$)'
  [[ "$1" != *..* ]] && [[ "$1" =~ $re ]] && [[ "$1" =~ $pin ]]
}

# forge_ship_approved <payload> <origin-url> <ship-dir> [owner-uid] — a maintainer approved
# this merge. The RAW payload is exactly one standalone `gh pr merge <n>` with only --squash/
# --merge/--rebase/--delete-branch and exactly one `--match-head-commit <40-hex sha>`, and
# <ship-dir>/<owner>__<repo>__<n> (repo from the origin URL) holds that same SHA. An empty
# file approves nothing: the pin is what stops a later push from riding on an old approval.
# The boundary is file ownership, not text: the file and <ship-dir> must belong to
# <owner-uid> (default 0, root) and be unwritable by the caller, so an agent running as the
# user cannot forge one however it spells the path. ADR 2026-12-08-ship-approval-merge.
# _forge_uid <path> — the owner's numeric uid, exactly (GNU stat, then BSD stat). Only a
# successful call's output counts: GNU `stat -f` is filesystem status and prints a block
# before failing, and BSD `stat -c` fails with nothing on stdout.
_forge_uid() {
  local u
  u="$(stat -c %u -- "$1" 2>/dev/null)" || u="$(stat -f %u -- "$1" 2>/dev/null)" || return 1
  printf '%s\n' "$u"
}

forge_ship_approved() {
  local payload="$1" url="$2" dir="$3" uid="${4:-0}" n sha owner repo pinned f
  # Space and tab only, as in _forge_is_factory_merge.
  local re=$'^[ \t]*gh[ \t]+pr[ \t]+merge[ \t]+([1-9][0-9]*)([ \t]+(--(squash|merge|rebase|delete-branch)|--match-head-commit[ \t]+[0-9a-f]{40}))*[ \t]*$'
  [[ "$payload" =~ $re ]] || return 1
  n="${BASH_REMATCH[1]}"
  local pin=$'[ \t]--match-head-commit[ \t]+([0-9a-f]{40})([ \t]|$)'
  [[ "$payload" =~ $pin ]] || return 1
  sha="${BASH_REMATCH[1]}"
  # Exactly one pin: gh takes the last --match-head-commit, this check the first.
  [[ "${payload#*--match-head-commit}" != *--match-head-commit* ]] || return 1
  local slug='^(https://|ssh://git@|git@)github\.com[:/]([A-Za-z0-9._-]+)/([A-Za-z0-9._-]+)$'
  [[ "${url%.git}" =~ $slug ]] || return 1
  owner="${BASH_REMATCH[2]}" repo="${BASH_REMATCH[3]}"
  f="$dir/${owner}__${repo}__${n}"
  [ -f "$f" ] && [ ! -L "$f" ] && [ ! -w "$f" ] && [ ! -w "$dir" ] || return 1
  [ "$(_forge_uid "$f")" = "$uid" ] && [ "$(_forge_uid "$dir")" = "$uid" ] || return 1
  pinned="$(tr -d '[:space:]' < "$f")"
  [ -n "$pinned" ] && [ "$pinned" = "$sha" ]
}

# forge_chat_ship_request <payload> — prints "github.com/<owner>/<repo>#<n> at <sha>" when the RAW payload
# is exactly one standalone `gh pr merge <n> --repo github.com/<owner>/<repo>` with one
# `--match-head-commit <40-hex sha>` and only --squash/--merge/--rebase/--delete-branch. The
# target must be in the command: --repo beats GH_REPO, GH_HOST and remotes, which a hook
# cannot see reliably. ADR 2026-12-24-chat-merge-approval.
forge_chat_ship_request() {
  local n repo sha flags
  local re=$'^[ \t]*gh[ \t]+pr[ \t]+merge[ \t]+([1-9][0-9]*)[ \t]+--repo[ \t]+github\\.com/([A-Za-z0-9._-]+/[A-Za-z0-9._-]+)(([ \t]+(--(squash|merge|rebase|delete-branch)|--match-head-commit[ \t]+[0-9a-f]{40}))*)[ \t]*$'
  [[ "$1" != *..* ]] && [[ "$1" =~ $re ]] || return 1
  n="${BASH_REMATCH[1]}" repo="${BASH_REMATCH[2]}" flags="${BASH_REMATCH[3]}"
  # Exactly one pin: gh takes the last one.
  [[ "$flags" =~ ([0-9a-f]{40}) ]] || return 1
  sha="${BASH_REMATCH[1]}"
  [[ "${flags#*--match-head-commit}" != *--match-head-commit* ]] || return 1
  printf 'github.com/%s#%s at %s\n' "$repo" "$n" "$sha"
}

# _forge_has_word <payload> <regex> — word-boundary containment check. The boundary
# is "not an identifier character" rather than whitespace-only, so it still matches
# a path like `scripts/migrate.sh production` (preceded by `/`) or a flag glued to
# a path suffix like `rulesets/42` (followed by `/`).
_forge_has_word() {
  printf '%s' "$1" | grep -qE "(^|[^a-zA-Z0-9_])$2([^a-zA-Z0-9_]|$)"
}

# _forge_is_protected <branch> <comma-separated list>
_forge_is_protected() {
  local branch="$1" list="$2" item
  local IFS=','
  for item in $list; do
    [ "$branch" = "$item" ] && return 0
  done
  return 1
}

_forge_is_env_path() {
  local base="${1##*/}"
  case "$base" in
    .env.example | .env.sample | .env.template) return 1 ;;
    .env | .env.*) return 0 ;;
    *) return 1 ;;
  esac
}

forge_guard_check() {
  local tool="$1" payload="$2" prod="$3" branch="$4"
  # Branch model comes from .forge/config.json, not from a hardcoded pair. An adopted
  # repo may be trunk-based (main only) or use develop; telling someone to open a PR
  # into a branch that does not exist is worse than saying nothing.
  local protected="${5:-main,staging}" integration="${6:-staging}" pipeline="${7:-0}"
  local commit_hook="${8:-0}" ship="${9:-0}" stripped="" dequoted seg

  # CI is where production migrations legitimately run, behind the GitHub
  # environment approval. Nothing below applies there.
  [ -n "${CI:-}" ] && return 0

  case "$tool" in
    Bash)
      # 1. Anything naming the production Supabase ref.
      #    Guarded on non-empty: an unset ref would otherwise match every command.
      if [ -n "$prod" ] && printf '%s' "$payload" | grep -qF -- "$prod"; then
        echo "This command names the production Supabase project ($prod). Migrations reach production through CI, behind the GitHub 'production' environment approval — see docs/runbooks/promote-to-production.md."
        return 1
      fi

      # 2. Force / mirror push, in any argument order.
      if _forge_is_git_subcommand "$payload" push && _forge_has_force_flag "$payload"; then
        echo "Force-pushing rewrites history others may have pulled. If you genuinely need it, do it yourself outside this session."
        return 1
      fi

      # 3. Committing directly to a protected branch. Judged by the session's branch,
      #    which is wrong when the commit lands in another worktree, so this only
      #    applies until the pre-commit hook is installed; after that git knows
      #    exactly where each commit lands and rejects it there.
      if [ "$commit_hook" != "1" ] && _forge_is_protected "$branch" "$protected" \
        && _forge_is_git_subcommand "$payload" commit; then
        echo "You are on '$branch', which is protected. Cut a feature branch and open a PR into ${integration}."
        return 1
      fi

      # 3b. Getting around the pre-commit hook. Always on: these are denies, so
      #     over-matching costs a rephrase, never a protection. Covers skipping it
      #     (--no-verify and its abbreviations, commit -n), pointing git at other
      #     hooks or another repository (hooksPath, include.path, GIT_CONFIG_*,
      #     --git-dir, --work-tree, GIT_DIR, GIT_COMMON_DIR, GIT_INDEX_FILE), touching
      #     the hook or git's config, and writing commits or refs without it
      #     (commit-tree, update-ref).
      #
      #     Matched on the command with quote characters and backslashes DELETED but
      #     their contents KEPT. The shell passes `"--no-verify"` and `--no-ver\ify` to
      #     git as --no-verify; stripping quoted strings (as rules 7-9 do) would hide
      #     them. The cost is that a message mentioning one of these is refused too.
      #
      #     Threat model: this catches the shortcuts an agent reaches for, not an
      #     adversary. A flag assembled from variables (`${a}-verify`), a $'\x2d'
      #     escape, or a config file written by other means still gets past it, as
      #     `bash -c` gets past every rule here (see _forge_strip_quotes). The boundary
      #     for protected branches is the remote's ruleset: a local commit on main
      #     cannot reach origin without a PR. Do not grow this list chasing that.
      dequoted="$(printf '%s' "$payload" | tr -d "\\\\'\"")"
      if printf '%s' "$dequoted" | grep -qiE -- '--no-veri|hookspath|include\.path|includeif|GIT_CONFIG|GIT_DIR|GIT_COMMON_DIR|GIT_INDEX_FILE|GIT_WORK_TREE|--git-dir|--work-tree|CLAUDECODE|\.git/hooks|\.git/config|config\.worktree|hooks/pre-commit|\.gitconfig|\.config/git|(^|[[:space:]])(HOME|XDG_CONFIG_HOME)=' \
        || _forge_is_git_subcommand "$dequoted" commit-tree \
        || _forge_is_git_subcommand "$dequoted" update-ref; then
        echo "That would get around forge's pre-commit hook, which keeps commits off protected branches. Commit on a feature branch without skipping or changing hooks."
        return 1
      fi
      seg="${dequoted//&&/$'\n'}"
      seg="${seg//||/$'\n'}"
      seg="${seg//;/$'\n'}"
      seg="${seg//|/$'\n'}"
      if printf '%s\n' "$seg" | grep -E '(^|[[:space:]])git([[:space:]].*)?[[:space:]]commit([[:space:]]|$)' \
        | grep -qE '[[:space:]]-[a-zA-Z]*n[a-zA-Z]*([[:space:]]|$)'; then
        echo "git commit -n is --no-verify, which skips forge's pre-commit hook. Commit without it."
        return 1
      fi

      # 4. Reading a .env through a shell tool, which the Read deny rules never see.
      if printf '%s' "$payload" | grep -qE "(^|[;&|[:space:]])(cat|less|more|head|tail|bat|xxd|od|grep|sed|awk|strings|nl)([[:space:]]|$)" \
        && printf '%s' "$payload" | grep -qE "\.env(\.[a-zA-Z0-9_-]+)?([^a-zA-Z0-9._-]|$)" \
        && ! printf '%s' "$payload" | grep -qE "\.env\.(example|sample|template)"; then
        echo "That reads a .env file. Secrets never enter this session — .env.example documents the shape."
        return 1
      fi

      # 5. (removed 2026-12-05) Opening a PR is allowed everywhere: factory repos open
      #    their own PRs (ADR 2026-12-05-factory-repos-open-and-merge-prs).

      # 6. Merging by hand. Humans merge in the GitHub UI after checks and approval.
      # factory/* exception: docs/specs/2026-11-19-factory-design.md (2026-11-19).
      # ship=1: a maintainer approved this exact merge (forge_ship_approved, guard.sh).
      # guard.sh turns this refusal into a prompt for a pinned merge (forge_chat_ship_request).
      if [ "$pipeline" = "1" ] && [ "$ship" != "1" ] && ! _forge_is_factory_merge "$payload" \
        && _forge_is_gh_pr_verb "$payload" merge; then
        echo "Merging happens in the GitHub UI after the required checks and approval. Do not gh pr merge."
        return 1
      fi

      # Rules 7-9 match against the quote-stripped payload, so a phrase inside a
      # commit message or grep pattern never trips them (see _forge_strip_quotes).
      stripped="$(_forge_strip_quotes "$payload")"

      # 7. supabase db push — migrations reach every remote database through
      #    migrate.yml on merge, never from a session, regardless of ref.
      if _forge_has_word "$stripped" "supabase[[:space:]]+db[[:space:]]+push"; then
        echo "Migrations reach every remote database through migrate.yml on merge. supabase db push is never run from a session."
        return 1
      fi

      # 8. migrate.sh production — allowed only when --dry-run is in the SAME
      #    command segment. The payload is split on ; && || | so a later segment's
      #    --dry-run cannot excuse an earlier, unqualified production run, e.g.
      #    `migrate.sh production --yes; echo --dry-run` still blocks.
      while IFS= read -r seg; do
        if _forge_has_word "$seg" "migrate\.sh[[:space:]]+production" \
          && ! _forge_has_word "$seg" "--dry-run"; then
          echo "migrate.sh production applies to production. Only CI runs it; use --dry-run here."
          return 1
        fi
      done < <(printf '%s\n' "$stripped" | sed -E 's/(;|&&|\|\||\|)/\n/g')

      # 9. Deleting a GitHub ruleset removes the merge gate. -X/DELETE are matched
      #    case-insensitively — curl-style flags and verbs are often lowercased.
      if printf '%s' "$stripped" | grep -qiE "(^|[^a-zA-Z0-9_])gh[[:space:]]+api.*-x[[:space:]]+delete.*rulesets([^a-zA-Z0-9_]|$)"; then
        echo "Rulesets are managed by forge (scripts/rulesets.sh). Deleting one removes the merge gate."
        return 1
      fi

      # 10. Merge approvals are written by a maintainer with root, never from a session.
      #     A hint, not the boundary (root ownership is, see forge_ship_approved): any
      #     mention of /etc/forge gets an early, clear refusal.
      if printf '%s' "$payload" | grep -qiF 'etc/forge'; then
        echo "Merge approvals are written by a maintainer outside the session. Ask for one."
        return 1
      fi
      ;;

    mcp__*Supabase__apply_migration | mcp__*Supabase__execute_sql)
      if [ -n "$prod" ] && printf '%s' "$payload" | grep -qF -- "$prod"; then
        echo "This command names the production Supabase project ($prod). Migrations reach production through CI, behind the GitHub 'production' environment approval — see docs/runbooks/promote-to-production.md."
        return 1
      fi
      ;;

    Read | Write | Edit)
      if _forge_is_env_path "$payload"; then
        echo "That is a .env file. Secrets never enter this session — .env.example documents the shape."
        return 1
      fi
      # Anything under a .git directory, or a worktree's .git pointer file: hooks,
      # config (core.hooksPath, include.path), config.worktree, gitdir redirection.
      # Also the global and XDG git config, which can set core.hooksPath for every repo.
      if [ "$tool" != "Read" ]; then
        case "/$payload/" in
          */.git/* | */.gitconfig/* | */.config/git/*)
            echo "Files under .git and git's config hold forge's protected-branch hook. They are not edited from a session."
            return 1
            ;;
        esac
        # The approvals directory: on the path as given and on its nearest existing ancestor
        # resolved, so a symlink cannot hide it. Lowercased: macOS paths ignore case.
        local real dir
        dir="$(dirname -- "$payload")"
        while [ ! -d "$dir" ] && [ "$dir" != "/" ] && [ "$dir" != "." ]; do dir="$(dirname -- "$dir")"; done
        real="$(cd "$dir" 2>/dev/null && pwd -P)" || real=""
        case "$(printf '%s\n%s' "/$payload/" "$real/" | tr '[:upper:]' '[:lower:]')" in
          */etc/forge/*)
            echo "Merge approvals are written by a maintainer outside the session. Ask for one."
            return 1
            ;;
        esac
      fi
      ;;
  esac

  return 0
}
