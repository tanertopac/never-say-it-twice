**Their words:**

First, let's discover another extension:
When running for the first time in project, import the existing CLAUDE.md file, analyze, mark duplicate instructions, stale paths and contradictions, and propose a cleaned-up version.

**What I did:**

I looked at what the plugin already has for this:
- the stale-path, stale-script and stale-make-target scan of CLAUDE.md (`nsit_docs_stale`, root CLAUDE.md only);
- the look-alike and related-line search (`similar_pairs`, `related_to`);
- the multi-file instruction reader added in the last change;
- the first-run path in the SessionStart hook, which today only reports stale lines.

I proposed a design:
- an `nsit audit` command that finds duplicates, stale references, likely contradictions, secrets, and lines that only matter for one folder or one command, all without model calls, with who and when from git blame;
- a first-run nudge at session start;
- an import skill in which Claude judges the findings, proposes a cleaned-up version, and writes it only after the user agrees, with a backup.

I listed the decisions that are theirs to make. I changed nothing apart from this entry.

**Files changed:**

none (only this entry)

**Where it stands:**

Waiting for them: the design decisions for the first-run import.
