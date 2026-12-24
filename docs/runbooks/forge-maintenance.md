# Runbook: maintaining forge

Who runs this: you, on your own machine.

## Releasing a new version

```bash
cd <your clone of NetNerd-Ventures/forge>
make verify                                   # must be green before anything else
jq '.version="X.Y.Z"' forge/.claude-plugin/plugin.json > /tmp/p && mv /tmp/p forge/.claude-plugin/plugin.json
# update the version assertion in test/test_manifests.sh to match
make verify
git add -A && git commit -m "release X.Y.Z" && git push
git tag -a vX.Y.Z -m "forge X.Y.Z" && git push --tags
```

## Installing the new version — the two-level cache

**This is the one that will catch you out.** There are two caches, not one:

```
~/.claude/plugins/marketplaces/netnerd-forge/   ← a git CLONE of your repo
~/.claude/plugins/cache/netnerd-forge/forge/<version>/   ← the installed plugin
```

`/plugin update forge` installs **from the clone**, not from GitHub. If the clone is
behind, the update faithfully reinstalls the old version and reports success. This
happened on 2026-09-05: three phases were pushed, `/plugin update forge` reported
"Installed forge", and the installed copy had no `hooks/` directory at all.

So the order is:

```
/plugin marketplace update netnerd-forge     # fetches the clone
/plugin update forge                          # installs from it
```

then **restart Claude Code**.

### Verifying what is actually installed

Do not trust the "Installed" message. Check:

```bash
PD=$(ls -d ~/.claude/plugins/cache/*/forge/*/ | tail -1)
echo "$PD"
jq -r '.version' "$PD/.claude-plugin/plugin.json"
ls "$PD"                                      # expect: agents commands hooks lib scripts skills statusline templates
jq -r '.hooks | keys | join(", ")' "$PD/hooks/hooks.json"
```

If the clone is stuck, fast-forward it by hand — it is an ordinary git clone of your
own repo:

```bash
M=~/.claude/plugins/marketplaces/netnerd-forge
git -C "$M" fetch origin && git -C "$M" merge --ff-only origin/main
```

### Project-scope installs stay on their old version

Before 2.1.1 the repo template listed forge under `enabledPlugins`, so a project can have its
own install, which `/plugin update forge` at user scope does not touch. List every install:

```bash
jq -r '.plugins["forge@netnerd-forge"][] | [.scope, .version, .projectPath // "-"] | @tsv' \
  ~/.claude/plugins/installed_plugins.json
```

For each old one, run `claude plugin update forge@netnerd-forge --scope project` in that
project, then restart Claude Code there. Projects created from 2.1.1 on use the user-scope
install.

## forge-vault (the 2.0.0 split)

Since forge 2.0.0 the Obsidian vault layer is a separate plugin in the same marketplace.
forge alone **stops archiving prompts** and no longer writes session notes or MOCs; on a
machine that wants the vault, install it next to forge:

```
/plugin marketplace update netnerd-forge
/plugin update forge
/plugin install forge-vault@netnerd-forge
```

Restart Claude Code. Existing projects keep `.vault` in `.forge/local.json`, so capture
resumes without re-running the bootstrap. `/wrap` is now repo-only; `/vault-wrap` writes
the vault note. Verify with
`jq -r .version ~/.claude/plugins/cache/netnerd-forge/forge-vault/<ver>/.claude-plugin/plugin.json`.

## Re-running the status line installer

The status line is a **copy** at `~/.claude/statusline/`, not a reference into the
plugin — see `brain/Decisions/2026-09-05-statusline-installed-to-stable-path.md` for
why. A plugin upgrade does **not** update it.

After any release that changes `forge/statusline/` or `forge/lib/`:

```bash
bash forge/statusline/install.sh
```

Check the installed copy is current:

```bash
diff ~/.claude/statusline/lib/stage.sh forge/lib/stage.sh && echo "status line is current"
```

## Debugging a hook that is not firing

1. **Is the plugin actually installed with hooks?** See the verification above. A
   missing `hooks/` directory is the most likely cause by a wide margin.
2. **Is the project a forge project?** Every hook exits 0 immediately without
   `.forge/config.json` at or above the working directory. That is deliberate — plugin
   hooks fire in every repo.
3. **Run the hook by hand** with a realistic payload:
   ```bash
   PD=$(ls -d ~/.claude/plugins/cache/*/forge/*/ | tail -1)
   jq -n --arg c "$PWD" '{cwd:$c,session_id:"t",hook_event_name:"PreToolUse",
     tool_name:"Bash",tool_input:{command:"git push --force"}}' \
     | bash "$PD/hooks/scripts/guard.sh"
   ```
   A deny prints JSON; an allow prints nothing. Both exit 0.
4. **Check the harness sees it:** `/hooks` in Claude Code, and `claude --debug` for
   hook execution traces.
5. **Did you restart?** Hook registration is read at startup.

## Rolling back a bad version

```bash
cd <your clone of NetNerd-Ventures/forge>
git revert <sha> && git push
# then bump, push, and reinstall through the two-level dance above
```

There is no downgrade command — reinstalling is how you roll back, so the fastest
route is a revert commit plus a new version number.

## When a guard rail is wrong

If `guard.sh` blocks something legitimate, that is a bug and it is urgent: a guard
that fires on ordinary work gets switched off, and then it protects nothing.

1. Reproduce it as a `deny`/`allow` assertion in `test/test_guard.sh`.
2. Watch it fail.
3. Fix `forge/lib/guardrules.sh`.
4. `make verify`, release, reinstall.

Do not work around it by disabling the hook.

## Migrating from the old marketplace name

forge 1.7.0 renamed the marketplace from `andybass-forge` to `netnerd-forge` (plugin id
`forge@netnerd-forge`). An install made under the old name does not follow the rename.
Migrate the **projects first, then the machine**: a project still listing the old
marketplace re-adds it when opened, and forge then loads twice (hooks and guard run twice).

**1. Each existing project** whose settings were rendered before 1.7.0 (`.claude/settings.json`,
and `.claude/settings.local.json` if it has one), before opening it again:

- under `extraKnownMarketplaces`, rename the `andybass-forge` key to `netnerd-forge` and set
  its `source.repo` to `NetNerd-Ventures/forge`;
- under `enabledPlugins`, replace `forge@andybass-forge` with `forge@netnerd-forge`;
- in `AGENTS.md`, replace `forge@andybass-forge` (and `andybass/forge`) the same way.

Commit that in the project's next PR.

**2. Each machine**, in Claude Code:

```
/plugin marketplace remove andybass-forge
/plugin marketplace add NetNerd-Ventures/forge
/plugin install forge@netnerd-forge
```

Then restart Claude Code. If `~/.claude/settings.json` or `~/.claude/settings.local.json`
still lists `forge@andybass-forge` under `enabledPlugins`, replace it with
`forge@netnerd-forge`.

**3. Check.** `/plugin` must show one forge, `forge@netnerd-forge`; two forge entries mean a
project or settings file still names the old marketplace. Find what is left (replace
`<projects-root>` with the folder that holds your repos and worktrees):

```bash
grep -rl --include='settings*.json' andybass-forge ~/.claude <projects-root> 2>/dev/null
```
