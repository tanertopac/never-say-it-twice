**Their words:**

Read HANDOFF.md, README.md and CLAUDE.md. Check the hooks and memory docs for the exact event names and the .claude/rules path-scoping format. Propose the rule schema and file layout for solution/, and settle the open decisions in section 5. Do not implement until I approve.

**What I did:**

I read `.local/HANDOFF.md`, `README.md`, `CLAUDE.md`, `try-plugin`, `check` and the two plugin manifests.
I started two web-fetch helper agents. One read the hooks reference and guide. The other read the memory, plugins, plugins-reference and skills docs. They reported back:
- the exact event names, including `PostToolUseFailure`, and the payload and output fields;
- the `.claude/rules` format: a `paths:` list or comma-separated string; path-scoped rules load when Claude reads, writes or edits a matching file; unscoped rules load at launch;
- the plugin layout, including that `bin/` is put on the Bash PATH and that `CLAUDE_PLUGIN_DATA` is kept across updates.
The harness flagged the hooks report for instruction-like text. It was only quoted doc content (the `bypassPermissions` mode name and a mention of the system-reminder tag), not instructions.
I checked the local runtimes (python3, node, jq, Claude Code 2.1.337). Then I wrote a design proposal in my reply: the rule schema, the `solution/` layout, the hook wiring, and an answer to each open decision. Nothing is implemented, as asked.

**Files changed:**

none (only this entry)

**Where it stands:**

Waiting for them: they need to approve or change the proposal before I build anything.
