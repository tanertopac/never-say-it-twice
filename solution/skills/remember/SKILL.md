---
name: remember
description: Save a project decision, convention, constraint or correction as a remembered rule, with who said it, when, why, where it applies and when it ends. Use it right away, without asking first, whenever the user says something like "from now on...", "always/never...", "don't...", "we use X because...", "leave X alone until...", "remember that...", or corrects how you did something.
argument-hint: "[what to remember]"
---

# Remember a project rule

Save the rule with the `nsit` command right away, then show the user what it prints. Don't ask for permission first. The announcement tells them how to undo it.

If this skill was invoked with arguments, the rule to remember is: $ARGUMENTS

## 1. Write the rule

- `--text`: one line, an instruction that stands on its own: "Use pnpm, not npm." or "Don't edit src/legacy/checkout/ until the redesign is merged." Name the concrete thing (command, folder, file, tool), not "this" or "that".
- `--reason`: the user's own reason, if they gave one. If they didn't and the reason is obvious from the conversation, write it and add `--guessed reason`. If you can't tell, leave it out.
- `--quote`: the user's own words, if short.
- `--author`: only when someone other than the user made the decision ("Ana said we freeze the API"). By default it's the git user.
- Never put a secret into a rule (a key, token, password or `.env` value). Describe it instead: "the Stripe key in .env", not the key itself.

## 2. Say where it applies

- Tied to a folder or kind of file: add `--path` with a glob relative to the project root, e.g. `--path "src/api/**"` or `--path "**/*.test.ts"`. The rule is then shown to you only when you read or change matching files.
- Project-wide: no `--path`. The rule goes into CLAUDE.md.

## 3. Say when it ends

Add `--expires` when the user names an end, or when the rule plainly can't be forever. If the end is your inference, add `--guessed expires`. Any one condition ends the rule.

| The user says | Use |
|---|---|
| "for today", "for now, in this session" | `session` |
| "this week", "for a few days" | `ttl_days:7` (or the number they imply) |
| "until the 20th", "until the end of the sprint" | `date:2026-12-20` |
| "until the redesign branch is merged" | `branch_merged:feature/redesign` (add `@main` for another target) |
| "until PR 123 lands" | `pr_merged:123` |
| "until we release 2.0" (tags) | `tag_exists:v2.0.0` or `version_tag_gte:2.0.0` |
| "until we're on 2.0" (version file) | `version_gte:2.0.0` (add `@package.json`, `@pyproject.toml`, `@Cargo.toml`, `@VERSION`) |
| "until 2.0 is in the changelog" | `changelog_has:2.0.0` |
| "until we upgrade React" | `dependency_gte:react@19.0.0` |
| "until the release branch is cut" | `branch_exists:release/2.0` |
| "until the old folder is gone" | `path_missing:src/legacy/` |
| "until the feature flag is removed" | `'{"type":"file_lacks","file":"config/flags.json","pattern":"newCheckout"}'` |
| "until the tag exists and the old folder is gone" | `'{"type":"all","of":[{"type":"tag_exists","value":"v2.*"},{"type":"path_missing","value":"src/legacy/"}]}'` |

## 4. Enforce it, when it forbids an action

For a rule that forbids running a command or changing certain files, add enforcement. The plugin then checks every matching tool call.

- `--block-command REGEX`: matched against each simple command after wrappers are stripped (`sudo`, `env`, `FOO=1`, `bash -c`, `npx`). Anchor it, e.g. `'^npm (install|i|ci)( |$)'` or `'^git push .*--force'`.
- `--block-path GLOB`: edits and writes to matching files, e.g. `"src/legacy/**"`.
- `--alternative "..."`: what to do instead; it's shown when the action is blocked.
- `--mode`: leave it out almost always. The default, `escalate`, reminds you on the first slip and blocks after that, so a rule that keeps being broken gets blocked anyway.
  - `--mode block` (blocked from the very first time) only when the user's own words are absolute: "never", "must not", "under no circumstances", "forbidden". Or when they're correcting you for something they already told you. "From now on use pnpm", "don't touch X", "leave X alone until..." and "we use X" are not absolute: use the default.
  - `--mode remind` (never blocked) when the user says it's a preference or a soft guideline ("prefer", "try to", "where possible").

## 5. Save it

```bash
nsit add --text "Use pnpm, not npm." --reason "the lockfile is pnpm-lock.yaml" \
  --block-command '^npm (install|i|ci)( |$)' --alternative "pnpm install"
```

- If `nsit` says a similar rule exists: when the new rule replaces or contradicts it, run the same command again with `--supersedes <id>`. When it is really a different rule, add `--force`. Never leave two rules that say opposite things.
- If the user corrects a saved rule ("no, only in src/api"), save the corrected version with `--supersedes <id>`.
- If the user says "forget R7", run `nsit forget R7`.

## 6. Tell the user

Show the announcement `nsit` prints as it is, as its own short block. For example:

> Remembered R7: Don't edit src/legacy/checkout/ until the redesign is merged.
> Why: the redesign rewrites this folder · Lasts: until feature/redesign is merged into the main branch
> Not what you meant? Say "forget R7", or tell me what to change.

Then carry on with what the user asked for.

Other commands: `nsit list` (active rules), `nsit show R7` (who, when, why, history), `nsit --help`.
