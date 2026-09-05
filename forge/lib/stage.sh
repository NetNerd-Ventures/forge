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

  # A plan file with zero checkboxes is not a finished plan — it is a document that is
  # not a /plan-execute plan at all. Treating it as complete made the status line tell
  # you to review work that had never been started.
  if [ "$has_plan" = "1" ] && [ "$total" -gt 0 ]; then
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
