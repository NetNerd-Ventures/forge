@AGENTS.md

Claude-only: this repo is the forge plugin source (`forge@andybass-forge`). Plugin
hooks no-op here (no `.forge/config.json`). The status line is copied by
`forge/statusline/install.sh` to `~/.claude/statusline/`; never point `settings.json`
into `~/.claude/plugins/cache/` (version-stamped paths break on upgrade).
