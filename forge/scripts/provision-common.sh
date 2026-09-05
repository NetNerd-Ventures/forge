#!/usr/bin/env bash
# Shared helpers for the provisioning scripts.
#
# Every provisioning script is resumable: it records completion in
# .forge/config.json and skips work already done, so a failure at Vercel never
# forces re-creating the GitHub repo.

# forge_prov_init <root> — validates the target and sets ROOT / PROJECT / DRY.
# Sets globals rather than printing, because callers need all three.
forge_prov_init() {
  local root="${1:-}"
  if [ -z "$root" ] || [ ! -f "$root/.forge/config.json" ]; then
    echo "not a forge project: ${root:-<none>} (no .forge/config.json)" >&2
    return 1
  fi
  ROOT="$(cd "$root" && pwd)"
  PROJECT="$(forge_config_get "$ROOT" '.project')"
  # shellcheck disable=SC2034  # consumed by the provision-*.sh scripts that source this
  DRY="${FORGE_DRY_RUN:-}"
  if [ -z "$PROJECT" ]; then
    echo "config has no .project — run scaffold.sh first" >&2
    return 1
  fi
  return 0
}

# forge_prov_done <root> <service> — true if already provisioned
forge_prov_done() {
  [ "$(forge_config_get "$1" ".provisioned.$2")" = "true" ]
}

# forge_prov_skip <service> — the standard already-provisioned message
forge_prov_skip() {
  echo "$1 is already provisioned for $PROJECT — skipping"
}

# forge_confirm <prompt> — asks on the terminal. Never auto-yes in a pipeline:
# an unattended run must not create billable resources by default.
forge_confirm() {
  local prompt="$1" reply=""

  if [ "${FORGE_ASSUME_YES:-}" = "1" ]; then
    echo "$prompt  [assumed yes]"
    return 0
  fi

  # `[ -r /dev/tty ]` is not enough: the node can exist and be readable while the
  # device is not connected, and the write then fails at runtime. Actually opening
  # it is the only reliable test. Without a terminal we decline — an unattended run
  # must never create billable resources by default.
  # FORGE_NO_TTY=1 forces this path so the decline behaviour is testable on any
  # machine. It can only ever make confirmation stricter, never skip it.
  if [ "${FORGE_NO_TTY:-}" = "1" ] || ! { exec 3<>/dev/tty; } 2>/dev/null; then
    echo "no terminal available to confirm: $prompt" >&2
    echo "declined — nothing was created" >&2
    return 1
  fi

  printf '%s [y/N] ' "$prompt" >&3
  if ! read -r reply <&3; then
    exec 3>&-
    echo "declined — nothing was created" >&2
    return 1
  fi
  exec 3>&-

  case "$reply" in
    y | Y | yes | YES) return 0 ;;
    *)
      echo "declined — nothing was created"
      return 1
      ;;
  esac
}
