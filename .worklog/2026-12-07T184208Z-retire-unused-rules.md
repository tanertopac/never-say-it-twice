**Their words:**

I have more to say:
For learned rules, retire automatically, suggest restore while retiring of after auto retire.
People's rules suggestion takes care of awareness.
These guards and these rule-matters matrix is accepted.
Go ahead.

**What I did:**

I built "instructions that never matter are retired" (extension 3), as option 3 with the guards and the "matters" table they accepted:
- **Usage tracking:** a new `lib/usage.jq` and `local/usage.json` (per machine) record when each rule last mattered. Sessions are counted at startup and clear, not at resume. A rule counts as mattering when:
  - an enforced rule fires;
  - a path-scoped rule is shown for a file;
  - a task rule is shown;
  - a moment rule's command runs;
  - for a learned rule, its command runs or the rule stops it.
- **At session start:** an observable rule unused for 20 sessions and 30 days is handled:
  - a learned rule is retired on its own, with the reason recorded, and the user and Claude are told `nsit restore <id>`;
  - a person's rule is suggested once, and Claude asks before retiring it. The suggestion isn't repeated for another 20 sessions.

  Plain global rules and session rules are never judged by use.
- **New commands:** `nsit restore <id>` (it keeps a history entry and restarts the clock) and `nsit keep <id>`. `nsit tidy` lists unused rules.
- **Skills and docs:** I updated the remember and tidy skills, added a README section, and added the decision to my memory notes.
- **Tests:** a new `tests/test_unused.sh` with 32 tests. All unit tests pass, and the new file also passes with the macOS system bash and jq.
- **Eval:** a new J5u eval case. The live run passed 4 of 4:
  - the learned rule was retired, and Claude told the user `nsit restore R2`;
  - the person's rule stayed, and Claude asked "keep or retire";
  - after "Yes, retire R1", it was retired.
- `./check` shows no FAIL. I didn't commit.

**Files changed:**

- README.md
- solution/bin/nsit
- solution/hooks/run.sh
- solution/lib/check.sh
- solution/lib/hooks.jq
- solution/lib/usage.jq (new)
- solution/skills/remember/SKILL.md
- solution/skills/tidy/SKILL.md
- solution/evals/run.sh
- solution/tests/lib.sh
- solution/tests/test_unused.sh (new)

**Where it stands:**

Done, not committed. Of the README extensions, "replay a corrected moment" and "back an instruction with a check" are left.
