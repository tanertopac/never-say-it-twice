**Their words:**

go ahead

**What I did:**

I made rules follow folders and files that are renamed or moved.

- **Move operation:** a store function rewrites every active rule that points at the old path: its scope globs, blocked paths, anchors, and the path where it appears in the rule's text. It keeps the old path and wording in a `moves` history and clears any stale flag. `nsit show` lists the moves, and `nsit move <old> <new>` does it by hand.
- **Claude's own moves:** after a successful `mv` or `git mv`, the PostToolUse hook works out from the disk whether it was a rename or a move into a folder. It updates the rules and regenerates the scoped files, then tells both Claude and the user.
- **Moves made outside Claude:** at session start, for each rule whose folder or file is gone, the plugin asks git where it went:
  - renames committed since the rule was made;
  - staged renames;
  - unstaged moves, by matching deleted files to new files by content.

  It follows the move only when all the files agree on one existing place. Otherwise the rule stays flagged as stale and Claude asks the user.
- **Empty folders:** a folder with no files left now counts as gone, because `git mv` leaves empty folders behind. A test showed this.
- **Tests:** I added `tests/test_moves.sh` with 30 tests. All 313 tests pass, also with the macOS system bash and jq.
- **Eval:** I added a move step to the J3 eval and ran it live. Claude moved `src/api` with `git mv`, the rule followed to `src/server/api/**`, and Claude told the user. All 6 J3 checks passed.
- **Docs:** I documented this in the README and the remember skill.
- I didn't commit.

**Files changed:**

- README.md
- solution/bin/nsit
- solution/hooks/run.sh
- solution/lib/check.sh
- solution/lib/hooks.jq
- solution/lib/render.jq
- solution/lib/store.jq
- solution/skills/remember/SKILL.md
- solution/evals/run.sh
- solution/tests/test_moves.sh (new)

**Where it stands:**

Done, not committed. The extensions are still next.
