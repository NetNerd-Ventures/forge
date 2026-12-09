#!/usr/bin/env bash
# Secret-shape detection for anything forge writes to the vault.
#
# The prompt archive lives in a synced Obsidian vault, so a pasted key would leave
# the machine. This errs toward over-redaction: a wrongly redacted prompt costs you
# one line of history, a leaked key costs rather more.
#
# forge_looks_secret <text> — returns 0 when the text looks like it carries a secret.

forge_looks_secret() {
  printf '%s' "$1" | grep -qE \
    "(^|[^A-Za-z0-9])sk-[A-Za-z0-9_-]{16,}|\
gh[pousr]_[A-Za-z0-9]{20,}|\
eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]+|\
-----BEGIN [A-Z ]*PRIVATE KEY-----|\
service_role|\
(^|[^A-Za-z0-9])(sbp|sbs)_[A-Za-z0-9]{20,}|\
AKIA[0-9A-Z]{16}|\
xox[baprs]-[A-Za-z0-9-]{10,}|\
[A-Za-z][A-Za-z0-9+.-]*://[^[:space:]:@/]+:[^[:space:]@/]+@"
}
