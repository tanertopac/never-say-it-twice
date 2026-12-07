---
name: audit
description: Review and clean up the project's hand-written CLAUDE.md and .claude/rules files, covering duplicates, contradictions, stale paths and scripts, and secrets. Use when the user asks to check or clean up their CLAUDE.md, or agrees to the first-look offer made at session start.
---

The user's instruction files are theirs. Change them only after the user agrees to a cleanup, and ask about every choice that is really theirs. Keep their lines as hand-written lines in their files: never turn them into remembered rules (`nsit add`), and never touch the block between `<!-- nsit:begin -->` and `<!-- nsit:end -->`.

## 1. Look

Run `nsit audit`. It lists candidates, with who wrote each line and when (from git blame):
- look-alike lines;
- lines on the same subject that may contradict each other;
- stale references (paths, scripts, make targets and `@imports` that no longer exist);
- lines that look like secrets;
- lines that only matter in one folder.

Then read every file it names in full. The list is a set of candidates found by matching words, so judge each one yourself. Also look for problems it can't see, such as two lines that contradict each other with no word in common.

## 2. Fix

When the user has agreed to a cleanup ("yes", "clean it up"), that agreement covers the fixes that need no judgement. Don't ask again; make them right away with Edit:
- **Duplicate:** keep one line, the clearer one, and drop the other.
- **Stale:** find where the thing went (`git log --follow`, search the code). Correct the path, script or target. If it's gone for good, remove the line.
- **Secret:** take the value out and describe it instead ("the deploy key is in the CI secrets"). Never repeat the value.

First, if a file isn't committed in git (`git status`), tell the user there's no copy to go back to, and ask before changing it.

Leave everything else as it is: the wording, order, headings, code blocks, and lines with no problem.

## 3. Ask only about real choices

- **Contradiction:** don't pick a side on your own. Show both lines with who wrote each and when, say which is newer, and ask which one holds. If the user has already said ("keep the newer one"), apply that without asking.
- **Only about one folder:** offer to move the line to that folder's `CLAUDE.md`, which Claude loads only when it works there. It's optional; move it only if they say yes.

Ask these together, in one message, after the fixes. Apply each answer right away.

## 4. Report

Run `nsit audit` again. Tell the user briefly:
- what you changed, file by file (`git diff` shows it);
- what is still open;
- that `git checkout -- <file>` undoes it;
- that any secret that was in the file should be rotated, since it is still in git history.
