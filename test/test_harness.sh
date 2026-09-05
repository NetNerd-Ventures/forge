# shellcheck shell=bash
assert_eq "a" "a" "assert_eq matches identical strings"
assert_contains "hello world" "lo wo" "assert_contains finds a substring"
