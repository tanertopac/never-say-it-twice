**Their words:**

MIT, go ahead with 1 and 2

**What I did:**

- Item 1, rules for one folder not reaching Claude: the before-tool hook now also runs on Read. When Claude reads or changes a file, the hook finds the active path-scoped rules that match it and passes them to Claude, each once per session. The record of what was shown lives in `.claude/nsit/local/context.json`, which is gitignored. It is cleared at every session start, including after compaction. The generated `.claude/rules/nsit/` files stay as a backup.
- Item 2, block mode too eager: I reworded the remember skill. The default, escalate, is used almost always. Block is only for absolute words like "never" or "must not", or a repeated correction. Remind is for preferences.
- License: I added an MIT `solution/LICENSE` and `"license": "MIT"` in plugin.json. `claude plugin validate` no longer warns about it. It still warns that there's no author, and that claude.ai refuses plugins with files in `bin/`, though Claude Code loads them.
- Tests: I added 11 hook tests. All 143 pass, also with the macOS system bash and jq. `./check` passes "no secrets"; the only FAIL is README.md, a phase 3 task.
- Live trial with try-plugin's flags in a scratch project:
  - Session 1: both rules were saved in escalate mode.
  - Session 2: Claude read `src/legacy/cart.js` and quoted rule R2 word for word.
- I replaced my memory note on the open items with one listing the user's decisions, since the items are now done.
- I didn't commit.

**Files changed:**

- solution/.claude-plugin/plugin.json
- solution/LICENSE
- solution/hooks/hooks.json
- solution/hooks/run.sh
- solution/lib/hooks.jq
- solution/skills/remember/SKILL.md
- solution/tests/test_hooks.sh
- outside the repo: my memory files for this project

**Where it stands:**

Done, not committed. Phase 2 is next when they ask.
