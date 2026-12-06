---
name: forget
description: Stop using a remembered project rule. It leaves CLAUDE.md, .claude/rules and enforcement, and stays in .claude/nsit/rules.json as retired, for the record.
argument-hint: "<rule id> [reason]"
disable-model-invocation: true
---

The user wants to forget a rule: $ARGUMENTS

1. The first word is the rule id (like R7). If there is no id, run `nsit list` and ask which rule.
2. Run `nsit forget <id>`, adding `--reason "<the rest of their words>"` if they gave a reason.
3. Show what `nsit` prints, in one or two lines.

If the user really wants the rule changed rather than dropped, save the new version with the remember skill and `--supersedes <id>` instead.
