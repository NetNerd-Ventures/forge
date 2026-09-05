# shellcheck shell=bash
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
# A plan file with zero checkboxes is NOT a finished plan — it is a document that is
# not a /plan-execute plan at all. Reading it as "complete" told council to go review
# work that had never been started. Both of these used to render REVIEW/SHIP.
assert_eq "PLAN"      "$(label feature/x  0 1 1 0 0 1)" "a plan with no checkboxes falls through to PLAN"
assert_eq "SPEC"      "$(label feature/x  0 0 1 0 0 1)" "no checkboxes and no spec falls through to SPEC"
assert_eq "PLAN"      "$(label feature/x  9 1 1 0 0 1)" "a dirty tree does not make a checkbox-less plan look reviewable"
assert_contains "$(nudge feature/x 0 1 1 0 0 1)" "writing-plans" "it nudges toward writing a real plan"
assert_eq "PROD"      "$(label main       9 0 0 0 0 0)" "main wins over every other condition"
assert_contains "$(nudge feature/x 2 1 1 3 7 1)" "/plan-execute" "BUILD nudges to /plan-execute"
assert_contains "$(nudge main 0 1 1 3 3 1)" "branch first" "PROD nudges to branch first"
