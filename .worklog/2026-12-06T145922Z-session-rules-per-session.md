**Their words:**

yes, go ahead.
Make sure to add tests covering it, and add it into an eval case if it's not tested.

**What I did:**

- **Experiment:** with a throwaway capture plugin in the scratchpad I confirmed that `--resume` and `--continue` keep the same `session_id`. `/clear` can't run in `-p` mode, so the design covers both cases: the id stays the same, or it changes.
- **Session rules belong to their session:**
  - The SessionStart hook exports `NSIT_SESSION_ID`, and `nsit add` stores it on any `--expires session` rule.
  - These rules stay out of CLAUDE.md and `.claude/rules`. They are shown at start, resume and compaction only in their own session, and only that session enforces them or shows them for paths, tasks and moments.
  - They end when their session is cleared, or after 7 days without that session being seen, tracked per machine in `local/sessions.json`. Starting another session no longer ends them. Session rules saved before this change keep the old behaviour.
- **Tests:** I added `tests/test_session.sh` with 33 tests, and made the test helper unset session variables. All 346 tests pass, also with the macOS system bash and jq.
- **Eval:** I added a session-rule case to J2, which can also be run alone as `J2s`.
  - The first live run showed that Claude didn't save "for this session only" instructions at all. Its resume check passed only because the conversation still held the request.
  - I changed the remember skill, the prompt nudge and the session-start instructions to save session-only rules too. The eval now checks that another session isn't bound by the rule.
  - The second run broke because my new nudge text had unescaped quotes, which the unit tests caught; I fixed them.
  - The third run passed all 5 checks: the rule was saved and tied to the session, another session wasn't bound by it, and it came back after `--resume`.
- **README:** I documented session rules and the new session file.
- I didn't commit.

**Files changed:**

- README.md
- solution/bin/nsit
- solution/hooks/run.sh
- solution/lib/check.sh
- solution/lib/common.sh
- solution/lib/hooks.jq
- solution/lib/render.jq
- solution/skills/remember/SKILL.md
- solution/evals/run.sh
- solution/tests/lib.sh
- solution/tests/test_session.sh (new)

**Where it stands:**

Done, not committed, together with the rules-follow-moves change. The extensions are next.
