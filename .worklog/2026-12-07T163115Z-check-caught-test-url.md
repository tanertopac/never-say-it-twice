**Their words:**

(none since my last entry; this is still the reply to "commit extension 2 first")

**What I did:**

My previous entry was written before committing. Then `./check` failed with "no secrets" on `solution/tests/test_learn.sh`, so nothing was committed at that point. The cause was a fake database URL with a `user:password@` part (`[removed]`) in one test. It was a made-up value, but it has the shape of a credential.

I replaced it with `db.local:5432`, which tests the same masking. The test file still passes (55 tests), and `./check` shows no FAIL. Then I committed and pushed, as the earlier entry describes.

**Files changed:**

- solution/tests/test_learn.sh

**Where it stands:**

Done if the push worked; my reply says whether it did. Waiting for them: which option to use for retiring instructions that never matter.
