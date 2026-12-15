# The harness creates `/factory` item worktrees

**Date:** 2026-12-14
**Status:** Accepted (brief approved by Andy 2026-12-14); one leg unverified, see Consequences
**Amends:** `docs/specs/2026-11-19-factory-design.md` (worktree per item)

## Context

With the Bash sandbox on (the default), `/factory` step 5 failed at
`git worktree add`: `could not create directory of '.git/worktrees/<name>': Operation not
permitted`. Reproduced 2026-12-14 in a session whose settings already carried
`~/Development/**/.git/worktrees` in `sandbox.filesystem.allowWrite`; a plain `mkdir` there
fails the same way. The harness keeps a repository's `.git/worktrees` read-only apart from
worktrees it created for the session, so that grant does nothing.

Measured in that session (forge repo, macOS, git 2.54):

| Probe | Result |
|---|---|
| `git worktree add` / `mkdir` under `.git/worktrees` | refused |
| Agent with `isolation: "worktree"`: `git checkout --no-track -b factory/…`, `git commit` | works; worktree at `<repo>/.claude/worktrees/agent-<id>` |
| That worktree's metadata after the agent ended | still writable to the session, lock released |
| Same, but no commit (branch switch only) | harness deleted the worktree when the agent ended; branch kept |
| An isolated agent entering another agent's worktree (`EnterWorktree` `path`) | refused |
| `git worktree remove` on such a worktree | refused: the entry under `.git/worktrees` cannot be unlinked |
| Local clone under the repo instead of a worktree | refused: the sandbox protects nested `.git/hooks` and `.git/config` |
| Local clone under `~/worktrees` | create and commit work; an agent-side `rm -rf` outside the repo is blocked by the autonomy guard |

## Decision

- The factory skill creates each item worktree by starting one agent with
  `isolation: "worktree"` that checks out `factory/<issue>-<slug>` from `origin/<base>` and
  makes one empty commit (`chore(factory): start <ref>`), then reads the path back from
  `git worktree list --porcelain` by branch. The empty commit is what stops the harness
  deleting the worktree.
- `cleanup` finds item worktrees by their `factory/*` branch, not by path.
- Removal stays `git worktree remove`. Where the sandbox refuses it, the skill does not work
  around it: it finishes the labels and gives the user `git worktree remove <path>` and
  `git worktree prune` to run in their own terminal.
- `factory-machine-setup.sh` no longer adds the `.git/worktrees` sandbox grant and removes
  the one an earlier version wrote.

`EnterWorktree` from the main session would avoid the empty commit and give a predictable
path, but it could not be tested: the investigating session was itself inside a worktree,
where creating another is refused. Left as a follow-up.

## Consequences

- Every factory PR carries one empty first commit.
- Item worktrees live under `<repo>/.claude/worktrees/`; repos should gitignore it (forge
  projects do). Stage comment files moved there too, so `~/worktrees` is no longer needed.
- Each item leaves a `worktree-agent-<id>` branch the harness created; harmless, deletable.
- Finished worktrees pile up until the user runs the removal commands.
- **Not verified:** later, non-isolated workflow agents committing into the item worktree
  from a main-checkout session. The metadata is writable and the tree is inside the session's
  working directory, but the investigating session could not run git outside its own
  worktree. A live `/factory` run on `NetNerd-Ventures/factory-sandbox` with the sandbox on
  settles it.
