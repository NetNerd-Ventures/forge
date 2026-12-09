---
name: vault-sync
description: Write the session into the Obsidian vault — a session note and a refreshed project MOC. Use when the user says "/vault-wrap" or "write the session note". The repo side (STATE.md, Session-Log, ADRs) is forge's /wrap.
disable-model-invocation: true
---

# vault-sync

1. **Resolve the vault.** Read `.forge/local.json` for `.vault`. If it is missing, say
   so plainly and stop — offer to run `vault-bootstrap.sh`. Do not guess a path and do
   not write notes into the repo instead.

2. **Check there is something to record.** If the working tree is clean and there are
   no commits since the last session note, say so and stop rather than writing an
   empty note.

3. **Delegate to `vault-librarian`** with the project root and the vault folder.

4. **Show the result**: the session note path, the MOC changes, and any broken links.

5. **Point at the repo side.** If `brain/STATE.md` or `brain/Project/Session-Log.md`
   has not been updated this session, tell the user to run `/wrap`. Do not do it here.

6. **Do not commit.** The vault is not in git.
