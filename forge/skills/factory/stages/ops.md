In repo {{repo}}, issue #{{issue}}, worktree {{worktree}}, branch {{branch}}: {{action}}. Do only that. If any command is denied or fails, do not retry another way; return ok=false with the error.

Return JSON `{ok, detail, url}`: `ok` is true when the action completed, `detail` is a short
result (a check status, a label applied) or, when `ok` is false, the exact error, and `url`
is the PR URL when the action produces one, else an empty string.
