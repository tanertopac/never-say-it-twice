**Their words:**

yes, but that will only cover package managers

**What I did:**

I agreed that a topic table only covers the subjects written into it, so I dropped that idea and built a check that works for any subject:
- **Related search:** `nsit add` now lists, after saving, the rules and hand-written lines that share a word stem with the new rule ("indent" and "indentation", "install" and "installs") or cover the same paths, task or command. Claude reads the list and decides whether the new rule contradicts or repeats one of them. The close-wording check still refuses the save, as before.
- **Every instruction file:** the checks now read CLAUDE.md, .claude/CLAUDE.md, CLAUDE.local.md, nested CLAUDE.md files and hand-written `.claude/rules/*.md` (skipping their front matter). `--supersedes FILE:LINE` takes a line out of any of them.
- **New command:** `nsit supersede <new> <old>...` replaces older rules or lines after the save.
- **Skills:** the remember skill now tells Claude to compare a new rule with what it already has in context, even when the wording differs, and to act on the "Related" list. I also updated the tidy skill, the session-start instructions and the help text.
- **Tests:** I added `tests/test_conflicts.sh` with 35 tests. All 381 tests pass, also with the macOS system bash and jq.
- **Eval:** I added a J5w case to the J5 eval: "tabs" against "Indent with 2 spaces", and plain-text errors against a line in a nested `src/api/CLAUDE.md`. The live run passed 6 of 6 J5 checks, and Claude replaced both lines.
- **README:** I updated it.
- **Gap:** two rules with no words in common ("Use yarn" against "Use pnpm, not npm") are still not listed. That case is left to Claude reading the rules it was shown, as the skill now asks.
- `./check` shows no FAIL. I didn't commit.

**Files changed:**

- README.md
- solution/bin/nsit
- solution/lib/common.sh
- solution/lib/store.jq
- solution/lib/hooks.jq
- solution/skills/remember/SKILL.md
- solution/skills/tidy/SKILL.md
- solution/evals/run.sh
- solution/tests/test_conflicts.sh (new)

**Where it stands:**

Done, not committed. The extensions are next.
