**Their words:**

We'll implement the following 2 in the same order:
- turn a command that keeps failing into an instruction;
- retire instructions that never matter;

**What I did:**

I built the first one, "a command that keeps failing becomes an instruction":
- **Recovery steps:** after a failure, the plugin keeps every command that runs in that session, ignoring lookups and probes like `ls`, `cat`, `git status` and `node -v`. Values of assignments and exports are dropped.
- **Lesson:** when the failed command works again, the plugin drafts what fixed it:
  - a step first ("Before `make test`, run `make db-up`");
  - another way to run it ("Run `npm run migrate` as `DB_PASSWORD=… npm run migrate`");
  - a replacement ("Use `pnpm run build`, not `npm run build`").
- **Saved on its own when clear:** when the command has failed 2 or more times and the fix is clear (at most 3 steps, no file edited in between), the plugin saves the lesson itself through `nsit add`. It is saved as a fact with the failures as its guessed reason and the plugin as its author, and the user is told with the undo. Otherwise Claude gets the draft with a shell-safe `nsit add` command. If a look-alike rule already exists, it also falls back to a draft.
- **`--needs`:** new option on `nsit add`. For a lesson that needs a step first, the PreToolUse hook stops the command once per session if that step hasn't run, then lets it through. To support this, the hook now records which commands ran in each session.
- **Piped failures:** a failure hidden by a pipe (`make test 2>&1 | tail`) is now caught from its output. Only the lines that say it failed are kept.
- **Matching:** I made the match between a failed command and its replacement stricter (`go mod download` is no longer taken as a replacement for `go test`).

Bugs found along the way and fixed:
- the drafted command put backticks inside double quotes, so running it would have executed `npm test`;
- a piped failure's error text picked up `ls` output, including a local username;
- Claude sometimes hid failures with pipes, so the plugin never saw them;
- even with the saved rule, the next session ran `make test` first and failed again, which led to the once-per-session stop.

Tests and docs:
- **Unit tests:** new `tests/test_learn.sh` (55 tests); I updated 3 expectations in `test_failures.sh` to the new messages. All 477 unit tests pass.
- **Eval:** new J4a eval. The live J4 run passed 7 of 7: the plugin saved "Before `make test`, run `make db-up`" on its own, the user was told, and the next session didn't fail again.
- **README:** documented it as extension 2. I also updated the remember skill.

I didn't start "retire instructions that never matter" yet: it needs a decision from them first. I didn't commit.

**Files changed:**

- README.md
- solution/bin/nsit
- solution/hooks/run.sh
- solution/lib/hooks.jq
- solution/lib/store.jq
- solution/skills/remember/SKILL.md
- solution/evals/run.sh
- solution/tests/test_failures.sh
- solution/tests/test_learn.sh (new)

**Where it stands:**

The first extension is done, not committed. Waiting for them: a design decision for "retire instructions that never matter".
