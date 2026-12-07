**Their words:**

- the instructions you choose become rules, keeping who and when from blame, with "why" marked as unknown; 
We should keep what's currently inside CLAUDE.md as is, and not create a rule in our rule files for that one.

**What I did:**

I took this as: existing lines stay hand-written in their files and never go into the rule store. The cleanup only proposes edits to those files, written after the user agrees. Then I built it:
- **`nsit audit`:** it only reads, and makes no model calls. It covers every instruction file and finds:
  - look-alike lines, with a repeated line shown only once;
  - lines on the same subject that may contradict each other;
  - stale paths, scripts, make targets and `@imports` (imports resolved relative to their own file);
  - lines that look like secrets (shown redacted);
  - lines about one existing folder.

  Each finding shows who wrote the line and when, from git blame.
- **Stale check:** the session-start stale check now covers all instruction files, and `@imports` too.
- **First session in a project:** if there's no rule store yet, the hook runs the audit once and tells the user how many possible issues it found. It tells Claude to offer a cleanup and to change nothing without the user's agreement. A marker in the gitignored `local/` stops it repeating, and no rule store is created.
- **New `audit` skill:**
  - Claude judges the findings and proposes changes per file;
  - for a contradiction, it asks which line holds, and shows who wrote each one and when;
  - it never repeats a secret, and tells the user to rotate it;
  - it applies changes only after the user agrees, and never turns their lines into rules.
- **Tests:** I added `tests/test_audit.sh` with 40 tests. All 421 tests pass, and the new file also passes with the macOS system bash and jq.
- **Eval:** I added J5a. The first session offered the cleanup and changed nothing. After the user agreed on `--resume`, Claude:
  - removed the duplicate;
  - kept the newer of the two contradicting lines;
  - took the token out and warned that it is still in git history;
  - fixed the stale lines;
  - kept the good lines;
  - created no rules.

  8 of 8 checks passed.
- I updated the README. `./check` shows no FAIL. I didn't commit.

**Files changed:**

- README.md
- solution/bin/nsit
- solution/hooks/run.sh
- solution/lib/audit.jq (new)
- solution/lib/check.sh
- solution/lib/expiry.jq
- solution/lib/hooks.jq
- solution/skills/audit/SKILL.md (new)
- solution/evals/run.sh
- solution/tests/test_audit.sh (new)

**Where it stands:**

Done, not committed. The four extensions are next.
