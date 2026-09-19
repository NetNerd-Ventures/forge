#!/usr/bin/env bash
# Parses check-migration-drift.cjs's `--check-db` summary lines into forge's
# `ledger <env>: N applied, M unapplied, K orphans` fact line.
#
# check-migration-drift.cjs always prints these two lines to stdout before it
# exits — even on a non-zero exit (an unapplied file without --strict is a
# warning, not an error, but a real DB failure still prints the "Checked ..."
# line first):
#   Checked <N> migration files (highest number: <n>).
#   Ledger <table>: <O> orphans, <U> unapplied.

# forge_ledger_summary <env> — reads check-migration-drift.cjs's stdout on
# stdin, prints the `ledger <env>: ...` fact line. Prints
# `ledger <env>: unavailable (unexpected check-migration-drift output)` and
# returns 1 when the two summary lines are not both found.
forge_ledger_summary() {
  local env="$1" text files orphans unapplied
  text="$(cat)"
  files="$(printf '%s\n' "$text" | sed -nE 's/^Checked ([0-9]+) migration files.*/\1/p' | head -1)"
  read -r orphans unapplied <<<"$(printf '%s\n' "$text" \
    | sed -nE 's/^Ledger [^:]+: ([0-9]+) orphans, ([0-9]+) unapplied\.?$/\1 \2/p' | head -1)"
  if [ -z "$files" ] || [ -z "$orphans" ] || [ -z "$unapplied" ]; then
    printf 'ledger %s: unavailable (unexpected check-migration-drift output)\n' "$env"
    return 1
  fi
  printf 'ledger %s: %d applied, %d unapplied, %d orphans\n' \
    "$env" "$((files - unapplied))" "$unapplied" "$orphans"
}
