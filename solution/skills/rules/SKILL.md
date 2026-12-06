---
name: rules
description: List the project rules never-say-it-twice remembers, with who set each one, when, why, where it applies and when it ends.
argument-hint: "[--all]"
disable-model-invocation: true
---

Run `nsit list $ARGUMENTS` and show its output to the user as it is, in a code block. (`--all` also lists rules that ended, were replaced or forgotten.)

If `nsit` isn't found, the plugin's `bin/` folder isn't on your PATH: tell the user, and that the rules are also in CLAUDE.md under "Remembered project rules" and in `.claude/nsit/rules.json`.

Below the list, say in one line that `/never-say-it-twice:why <id>` explains a rule and `/never-say-it-twice:forget <id>` drops one.
