#!/usr/bin/env bash
# Dependency-free assertions. Sourced by test/run.sh before each test file.

FORGE_TESTS_RUN=0
FORGE_TESTS_FAILED=0

assert_eq() {
  local expected="$1" actual="$2" msg="${3:-}"
  FORGE_TESTS_RUN=$((FORGE_TESTS_RUN + 1))
  if [ "$expected" = "$actual" ]; then
    printf '  ok   %s\n' "$msg"
  else
    FORGE_TESTS_FAILED=$((FORGE_TESTS_FAILED + 1))
    printf '  FAIL %s\n       expected: [%s]\n       actual:   [%s]\n' "$msg" "$expected" "$actual"
  fi
}

assert_contains() {
  local haystack="$1" needle="$2" msg="${3:-}"
  FORGE_TESTS_RUN=$((FORGE_TESTS_RUN + 1))
  case "$haystack" in
    *"$needle"*) printf '  ok   %s\n' "$msg" ;;
    *)
      FORGE_TESTS_FAILED=$((FORGE_TESTS_FAILED + 1))
      printf '  FAIL %s\n       [%s] does not contain [%s]\n' "$msg" "$haystack" "$needle"
      ;;
  esac
}
