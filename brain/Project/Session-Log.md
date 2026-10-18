# Session Log

Newest first. One entry per working session. Keep entries short — detail belongs in
the dated decision notes this links to.

## Session 2026-10-18

**Focus:** Make `gates` (forge-ci@v1) lint + unit tests pass on the ubuntu-24.04 runner (run 39129454095: 7× SC2015, 97/843 failed).
**Shipped:**

- `test/run.sh` unsets `CI` (runner's `CI=true` hit the guard's CI bypass — 84 failures).
- GNU/BSD-portable `stat` mtime, `sed -i.bak`, `cksum` in tests; `rulesets.sh` back to bash 3.2 (no `mapfile` / `declare -A`); SC2015 guards → `if`.
- Verified: Linux container (CI=true) and macOS `/bin/bash` 3.2 — 820/820 with actionlint on PATH; PR #2 merged on top — 846/846.
  **Decisions:** None (no ADR — mechanical portability fixes).
  **Open:** gitleaks historical finding; actionlint missing on runner; STATE.md / scaffold.sh overlap with PR #2 — all in [[STATE]].
