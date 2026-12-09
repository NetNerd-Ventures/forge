---
name: wrap
description: End a working session in the repo — prune brain/STATE.md, prepend a Session-Log entry, and promote real decisions to dated ADRs. Use when the user says "wrap up", "/wrap", or "end of session".
disable-model-invocation: true
---

# wrap

**The one rule that matters: never invent.** A decision nobody made, written into a
dated note, will be trusted later. If the session made no decisions, say so.

1. **Check there is something to record.** If the working tree is clean and nothing
   was committed since the newest `brain/Project/Session-Log.md` entry, say so and stop.

2. **Prune `brain/STATE.md`.** It is what is open **right now**. Delete lines that
   closed this session, add lines that opened, bump `Last pruned:`. Never append a
   "done" list: that is what the Session-Log and git history are for. Print the diff so
   the user sees what left the working list.

3. **Prepend a Session-Log entry** to `brain/Project/Session-Log.md`, directly under the
   `# Session Log` title (create the file with that title if it is missing):

   ```markdown
   ## YYYY-MM-DD — <tool and model> — `<branch>` (PR #n if any)

   - What changed: <from the diff and the transcript, not the plan>
   - Next: <the single next action>
   ```

   `/catchup`, the SessionStart summary and the status line read the newest `## `
   heading, so keep it on one line.

4. **Promote real decisions.** A decision has the shape **"we chose X over Y because
   Z"**; a preference or an event is not one. For each, write
   `brain/Decisions/YYYY-MM-DD-<slug>.md` with context, options, the choice and the
   consequences. Dated notes are never edited: if a later decision overturns one,
   write a new note that links back.

5. **Do not commit.** These updates belong in **the same PR as the work they
   describe**, not a separate commit made behind the user's back. Leave them staged at
   most. Report what you pruned, the Session-Log heading, and each ADR path.
