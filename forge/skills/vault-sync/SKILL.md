---
name: vault-sync
description: End a working session by turning it into durable notes — a session note in the Obsidian vault, real decisions promoted to dated ADRs, STATE.md pruned, and the project MOC refreshed. Use when the user says "wrap up", "/wrap", "end of session", or "write the session note".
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

4. **Show the result**: the session note path, the decisions promoted, and the
   `STATE.md` diff — actually print the diff, so the user can see what was removed
   before it is gone from the working list.

5. **Do not commit.** The vault is not in git. `brain/STATE.md` updates belong in
   **the same PR as the work they describe**, not a separate commit made behind the
   user's back. Leave them staged at most.
