**Their words:**

yes, go ahead

Record this functionality as our first extension, we'll demonstrate this in the video.

**What I did:**

- **Audit skill:** I changed it to ask for one confirmation. Once the developer agrees to a cleanup, Claude:
  - fixes the clear problems right away (duplicates, stale lines, secret values);
  - then asks, in one message, only about real choices: which side of a contradiction holds, and the optional moves to a folder's CLAUDE.md;
  - reports what changed and how to undo it.

  It still asks first if a file isn't committed in git. I updated the session-start instruction to match.
- **Eval:** I reworked J5a. After a single "Yes, please clean it up.", the checks are that the duplicate, the secret and the stale lines were fixed straight away, and that the contradiction was asked about, not decided. "Keep the newer one." then resolves it. The live run passed 9 of 9, and Claude's question showed both indentation lines with who wrote them and when.
- **Extension 1:** I recorded the first look as extension 1:
  - a new "Extensions" section in the README, describing it and how to try it for the demo;
  - my memory notes, which now say it is the first extension and will be shown in the video.
- **Checks:** all 421 unit tests pass, and `./check` shows no FAIL.
- I didn't commit.

**Files changed:**

- solution/skills/audit/SKILL.md
- solution/lib/hooks.jq
- solution/evals/run.sh
- README.md

**Where it stands:**

Done, not committed: extension 1 (first look) with its single-confirmation flow. The four README extensions are next.
