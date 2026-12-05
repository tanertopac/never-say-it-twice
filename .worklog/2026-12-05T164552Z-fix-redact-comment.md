**Their words:**

fix the comment now

**What I did:**

I reworded the comment on line 53 of `solution/lib/redact.jq` to "the user and password before the @ in a URL", so it no longer looks like a URL with credentials. All tests still pass, and `./check` no longer flags `redact.jq`.
But `./check` now flags my previous work-log entry (`2026-12-05T164425Z-check-false-positive.md`), because it quoted the same example string. The work-log rules say never to change an earlier entry, so I didn't touch it, and I asked the person how to handle it. I wrote this entry without quoting the string.
I didn't commit anything.

**Files changed:**

- solution/lib/redact.jq

**Where it stands:**

Waiting for them: they need to decide what to do about the earlier entry before it's committed. The comment fix isn't committed yet.
