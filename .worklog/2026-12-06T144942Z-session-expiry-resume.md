**Their words:**

a rule with a session expiry survives --resume ?

**What I did:**

I checked the code (`lib/check.sh`, the `session` case) and the test that covers it (`tests/test_expiry.sh`). Yes: a session rule ends only when a session starts with source `startup` or `clear`. It survives `resume`, `compact` and `fork`. I explained two gaps:
- starting any new session in the project ends it, even while the original session is still open in another window, or before it is resumed;
- it isn't tied to the session that made it.

I offered a fix that records the session id on the rule and ends it only when that session can't come back. I changed nothing apart from this entry.

**Files changed:**

none (only this entry)

**Where it stands:**

Waiting for them: whether to tie session rules to their own session. The rules-follow-moves change is still uncommitted.
