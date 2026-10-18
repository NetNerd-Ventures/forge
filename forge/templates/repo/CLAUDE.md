@AGENTS.md

Claude-only: plugin hooks in this project are gated on `.forge/config.json`. Permission
denies in `.claude/settings.json` are prefix globs, not a security boundary — the forge
`guard.sh` PreToolUse hook inspects the command.
