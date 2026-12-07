---
name: tidy
description: Clean up the remembered project rules - merge look-alike or contradicting rules, deal with stale and unused ones, and check which have ended.
disable-model-invocation: true
---

1. Run `nsit check`, then `nsit tidy`, and show the user both outputs.
2. For each pair of look-alike rules, propose one merged wording. When the user agrees, save it once with the remember skill, passing `--supersedes` for every rule it replaces. Or, if one of the pair already says it right, keep it with `nsit supersede <keep> <drop>`.
3. For each stale rule, ask whether to update it (save a corrected rule with `--supersedes <id>`) or drop it (`nsit forget <id>`).
4. For each rule that hasn't mattered in a long time, ask whether to retire it (`nsit forget <id> --reason "never mattered"`) or keep it (`nsit keep <id>`).
5. For each stale CLAUDE.md line `nsit check` reports, propose the corrected line and change it only if the user agrees.

Change nothing the user hasn't agreed to. Finish with a one-line summary of what changed.
