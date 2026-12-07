---
name: remember
description: Save a project decision, convention, constraint, correction or lesson from a failure as a remembered rule, with who said it, when, why, where it applies and when it ends. Use it right away, without asking first, whenever the user says something like "from now on...", "always/never...", "don't...", "we use X because...", "leave X alone until...", "when you release...", "remember that...", or corrects how you did something; and after a failed command once you have found how the project really works.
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

Pick the narrowest scope that fits what the user said. A scoped rule stays out of CLAUDE.md and is shown only where it applies.

- A folder or kind of file: `--path "src/api/**"` or `--path "**/*.test.ts"`. Shown when you read, search or change matching files.
- A task: `--task release` (repeatable: `--task release --task deploy`). Shown when the user's message mentions that task. Use one-word task names the user would say: release, deploy, migration, onboarding, review.
- A moment, before a kind of command: `--command '^git commit'` or `--command '^(pnpm|npm) run migrate'`. Shown every time a matching command is about to run. Use it for "before you commit...", "whenever you run migrations...".
- Project-wide: none of these. The rule goes into CLAUDE.md.

## 3. Say when it ends

Add `--expires` when the user names an end, or when the rule plainly can't be forever. If the end is your inference, add `--guessed expires`. Any one condition ends the rule.

| The user says | Use |
|---|---|
| "for this session only", "for today", "for now" | `session` (save it too, see below) |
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

Save session-only instructions as well, with `--expires session`; don't just keep them in mind. The rule is tied to this session: it's still there after compaction and after `--resume`, it's enforced if it forbids something, other sessions never see it, and it ends when this session is cleared or abandoned. It never goes into CLAUDE.md.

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

- If `nsit` says a similar rule exists, or lists related ones after saving, follow 5b.
- If the user corrects a saved rule ("no, only in src/api"), save the corrected version with `--supersedes <id>`.
- If the user says "forget R7", run `nsit forget R7`.

## 5b. Replace, don't contradict

Before saving, compare the new rule with what you already have in context: the remembered rules and every CLAUDE.md you've seen. Does it change something one of them says, even in other words? For example, "use yarn" against "use pnpm, not npm", or "tabs" against "2 spaces". If so, save it with `--supersedes <id>`. A hand-written line goes as `FILE:LINE`, e.g. `CLAUDE.md:12`, `src/api/CLAUDE.md:3` or `.claude/rules/style.md:5`. That line is taken out of its file and the new rule takes its place.

`nsit` checks this too, against every instruction file: CLAUDE.md, nested CLAUDE.md files, CLAUDE.local.md and `.claude/rules/*.md`.
- If the wording is close, it refuses to save and names the rule or line. Re-run with `--supersedes <id>`, or with `--force` if it really is a different rule.
- After saving, it may list "Related" rules and lines: same subject in other words, or the same paths. Read each one.
  - If the new rule changes what one says, run `nsit supersede <new id> <id>`.
  - If it only repeats one, run `nsit forget <new id>`.
  - If none conflicts, carry on.

Never leave two instructions that say opposite things, and tell the user in one line what you replaced.

## 5c. Lessons from failures

When a command failed and you then found how the project really works (the right command, a setup step, a service to start, an env var that must be set), save it as a fact:

```bash
nsit add --fixes "npm test" --needs "docker compose up -d" \
  --text "Start the database first (docker compose up -d), then run npm test" \
  --reason "tests need Postgres on port 5432; without it they fail with ECONNREFUSED"
```

`--fixes` takes the command that failed. It makes the rule a fact learned from a failure, shows it whenever that command is about to run, and lists it in CLAUDE.md under "How this project really works". `--needs` names a step the command needs first: if that step hasn't run in a session, the plugin stops the command once and says so. Name env vars, never their values. Don't save typos or one-off mistakes.

The plugin also learns on its own. When a command that keeps failing works after a clear fix, it saves the fact itself and tells you; pass that on to the user in one line. When the fix isn't clear, it gives you a draft and the `nsit add` command: correct the wording if a step wasn't needed, and save it only if it's really how the project works. If it stops a command because a step is missing, run that step first (or run the command again if the step is already done).

## 5d. Stale and ended rules

Rules follow folders and files that move: after an `mv` or `git mv`, and at session start for moves git can see, the plugin rewrites the rules that pointed there and tells you. Pass that on to the user in one line. If a folder moved in a way the plugin couldn't follow (it was split, or replaced), move the rule yourself with `nsit move <old> <new>` once the user confirms where it belongs.

At session start you may be told a rule ended, a rule may be stale (a file or script it depends on is gone), or a CLAUDE.md line points at something that no longer exists. Tell the user in a line. For a stale rule, ask whether to update it (`--supersedes`) or forget it. For a stale CLAUDE.md line, offer to correct it, and change it only if they agree. `nsit tidy` lists look-alike rules to merge.

A rule that never matters is handled at session start too. A rule the plugin learned itself is retired on its own: tell the user in one line, with `nsit restore <id>` to bring it back. For a rule a person stated, ask once whether to retire it (`nsit forget <id> --reason "never mattered"`) or keep it (`nsit keep <id>`), and change nothing without their answer.

## 6. Tell the user

Show the announcement `nsit` prints as it is, as its own short block. For example:

> Remembered R7: Don't edit src/legacy/checkout/ until the redesign is merged.
> Why: the redesign rewrites this folder · Lasts: until feature/redesign is merged into the main branch
> Not what you meant? Say "forget R7", or tell me what to change.

Then carry on with what the user asked for.

Other commands: `nsit list` (active rules), `nsit show R7` (who, when, why, history), `nsit tidy` (look-alike, stale and unused rules), `nsit restore R7`, `nsit keep R7`, `nsit check` (end rules whose condition is met now), `nsit --help`.
