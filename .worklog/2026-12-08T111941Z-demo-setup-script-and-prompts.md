**Their words:**

Create .local/setup.sh <clip> that builds a fresh project at /tmp/nsit-demo/<clip>
exactly like the matching scenario in solution/evals/run.sh (same files, git init,
traps, seeded state, git user "Demo User"), but runs no Claude sessions.
Clips: j1 j2 j3 j4 j5 j6 j5a j4a j5u.
- j4a: seed one earlier failure, so the next failure triggers the auto-saved instruction.
- j5u: seed usage.json so one learned rule and one stated rule count as unused
  (20 sessions and 30 days).
- j5a: a messy CLAUDE.md with a duplicate, a contradiction, a stale path and a fake
  token. Build the fake token at runtime from pieces, so ./check finds no secret
  in the repo.
Also create .local/prompts.md: for each clip, the prompts to paste in session 1 and
session 2, the slash command that shows what was kept, and any command to run between
the two sessions (e.g. the git merge for j2). Running setup.sh again must delete and
rebuild the project. Run ./check afterwards.

**What I did:**

- I read solution/evals/run.sh and wrote .local/setup.sh, copying each scenario's setup (files, git init, commits, traps, seeded failures/usage/violations) with git user "Demo User" and no Claude sessions. It also takes `all`.
- j5u seeds 20 sessions and dates 31 days back. I checked it by running the plugin's session-start hook on a throwaway copy: R2 (learned) retired on its own and R1 (stated) was only suggested.
- The j5a token is assembled at runtime as in the eval. The full token appears in neither file.
- I wrote .local/prompts.md with the eval prompts for each clip, the steps between sessions, and the command that shows what was kept.
- I built every clip twice to confirm a rebuild wipes the old one, then ran ./check: all PASS. .local/ is gitignored, so these files are not part of the hand-in.

**Files changed:** .local/setup.sh, .local/prompts.md (both gitignored); demo projects under /tmp/nsit-demo/

**Where it stands:** Done. All clips build. No Claude sessions were run on them.
