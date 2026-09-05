---
description: Scaffold and provision a new AI development project — Next.js on Vercel, two Supabase environments, a GitHub repo with staging and production, the project brain, and an Obsidian vault folder.
argument-hint: "[project-name]"
---

Invoke the `forge-init` skill with `$ARGUMENTS` as the project name.

Follow the skill exactly. In particular: confirm the interview answers as one block
before touching anything, verify the project builds before provisioning any cloud
resource, state the Supabase free-tier cost before creating projects, and stop rather
than continue if a provisioning step fails.

Never ask the user to paste a secret into the conversation. The provisioning scripts
read passwords and tokens from the terminal directly.
