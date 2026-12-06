**Their words:**

Let's hold off for that a moment.
Suppose one of the folders having scoped rules are renamed or moved to another location in the project. Do we auto update the rule?

**What I did:**

I answered from how the code works now: no, rules aren't updated automatically. At the next session start the rule is flagged as possibly stale, because the folder it depends on is gone, and Claude asks the user whether to update or forget it. Until then the rule matches nothing at the new location, so it is neither shown nor enforced there. I proposed a way to follow renames: catch `mv`/`git mv` as they happen, plus git's rename detection at session start for moves made outside Claude, then update the rule and announce it. I asked whether to build it. I changed nothing apart from this entry.

**Files changed:**

none (only this entry)

**Where it stands:**

Waiting for them: they decide whether to build rename-following now, before the extensions.
