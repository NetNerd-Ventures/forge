---
description: Promote staging to production — six-check preflight, deploy and migration verdicts, then open the PR. Does not apply the production migration; CI does that after a human approves.
---

Invoke the `promote` skill.

If any preflight check fails, stop and report. Do not skip a check, and do not proceed
because a failure looks unrelated to what changed.
