**Their words:**

Let's check what we do for the contradictions currently. What do we do when an incoming instruction contradicts with an existing rule in:
a. CLAUDE.md
b. Our rules

**What I did:**

I explained the current behaviour from the code: `nsit add` compares the new rule's words with active rules and hand-written CLAUDE.md lines (Jaccard similarity, 50% or more). If one matches, it refuses to save and suggests `--supersedes R7` or `--supersedes CLAUDE.md:N`. I probed it in a scratch project with seven contradicting instructions:
- caught: "Use pnpm for installing packages" against the CLAUDE.md npm line, and "Never use pnpm" / "Always use npm" against the pnpm rule;
- missed: "Use yarn for installs", "Indent with tabs", "Use 4-space indentation", "Put tests next to the source files". All were saved next to the rules they contradict.

I listed the gaps: word overlap misses contradictions worded differently, it flags agreement and contradiction alike, and it only reads the root CLAUDE.md. I proposed a fix in two layers:
- a deterministic topic table (package manager, indentation, quotes, formatter, test location and so on) that flags conflicts within a topic;
- having Claude, which already has CLAUDE.md and the rules in context, judge conflicts, with `nsit add` listing the related rules and lines.

I asked whether to build it. I changed nothing apart from this entry.

**Files changed:**

none (only this entry)

**Where it stands:**

Waiting for them: whether to build the contradiction fix before the extensions.
