---
name: forge-init
description: Scaffold a new AI development project end to end — Next.js on Vercel, two Supabase environments, a GitHub repo with staging and production branches, the project brain, and an Obsidian vault folder. Use when the user says "start a new project", "forge init", "/forge-init", or names a new app to build.
argument-hint: "[project-name]"
disable-model-invocation: true
---

# forge-init

Scaffolds a new project and provisions its environments. **Greenfield only** — it
refuses a directory that is already a forge project.

Two rules govern everything below:

- You must **never print**, echo, or write a secret value. Names and shapes only.
  The provisioning scripts read passwords and tokens from the terminal and pipe them
  straight to the CLI; you never see them, and must never ask the user to paste one
  into the conversation.
- **Nothing external happens without confirmation.** Each provisioning script prints
  its plan and asks. Do not set `FORGE_ASSUME_YES`.

## 1. Interview

Ask for, and then confirm back as one block before touching anything:

| | |
|---|---|
| project name | lowercase, hyphenated — becomes the repo, the Vercel project, and both Supabase project names |
| one-line purpose | goes into `CLAUDE.md` and the vault MOC |
| target directory | default `~/Development/AI/<name>` |
| Supabase organisation | needed to create projects |
| Supabase region | default `us-east-1` |
| Obsidian vault | default `~/Documents/Obsidian Vault` |

Name the directory after the project. `create-next-app` takes `package.json`'s `name`
from the directory, not from any argument, so a mismatch is permanent and confusing.

## 2. Refuse early

Stop if the target directory exists and is non-empty, or already contains
`.forge/config.json`. Say so plainly and stop — do not offer to merge into it.

## 3. Scaffold locally

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/scaffold.sh" <dir> <name>
```

This runs `create-next-app`, `shadcn init` and `supabase init`, overlays the forge
templates, installs the gate tooling, and formats the baseline. Show the summary it
prints. Nothing has reached the network beyond package installs at this point.

## 4. Verify before provisioning

```bash
cd <dir> && pnpm install && pnpm typecheck && pnpm lint && pnpm test
```

Paste the tail of the output. If any of these fail, **stop and report it** — do not
provision cloud resources for a project that does not build. `pnpm test:db` and
`pnpm test:e2e` need Docker and browsers respectively; skip them here and say so.

## 5. Provision, one service at a time

Each script is resumable and skips a service already marked provisioned. Run them in
this order — Supabase needs the repo to exist so it can write GitHub secrets:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/provision-github.sh"   <dir>
bash "${CLAUDE_PLUGIN_ROOT}/scripts/provision-supabase.sh" <dir>
bash "${CLAUDE_PLUGIN_ROOT}/scripts/provision-vercel.sh"   <dir>
```

Before running the Supabase one, state the cost plainly in your own words: it creates
**two** projects, and Supabase caps active projects per organisation on the free tier,
so a second forge project in the same organisation needs a paid plan (~$25/month).
Let the user decline — that is a real answer, not a failure.

Run each with `FORGE_DRY_RUN=1` first and show the plan if the user wants to see
exactly what will be created.

**If any script fails, stop.** Do not continue to the next service. Report which
succeeded — the config records it, so a later re-run picks up where this left off.

## 6. Bootstrap the vault

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/vault-bootstrap.sh" <dir> "<vault>"
```

## 7. Fill the brain

Invoke the `project-brain` skill in **INIT** mode against the new repo. `CONTEXT.md`
and `STATE.md` must describe what was actually created — the real project refs, the
real URLs — not a guess. Read the config and the deploy output first.

## 8. Hand off

Print:

- the repo URL
- the staging and production Supabase project **names** (refs are in `.forge/config.json`)
- the Vercel project and its staging URL
- the vault folder path
- what is still manual: storing both database passwords in a password manager, and
  approving the standing promote PR on the first promotion — after that approval,
  `migrate.yml` applies the production migration

Then say what to do next: cut a branch from `staging` and start the first feature with
the `spec-interviewer` agent.

## Failure modes worth naming

- **Supabase project creation succeeds but the GitHub secret write fails.** The refs
  are recorded in config and the projects exist; only the secrets are missing. Tell
  the user to add them in repo settings rather than re-running provisioning, which
  would try to create the projects again.
- **Branch protection cannot be set.** Protecting `main` on a private repo needs a
  paid GitHub plan. The script notes this and continues; say so rather than letting
  the user believe `main` is protected when it is not.
