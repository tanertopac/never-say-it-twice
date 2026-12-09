# never-say-it-twice

A Claude Code plugin that gives Claude a project memory. Say something once, in passing ("we use pnpm here, Priya decided it because mixing lockfiles broke CI"), and Claude keeps it, with who said it, when and why. It brings the rule back in later sessions, only where it applies, ends it when its condition is met, and blocks the action when the rule keeps being broken.

My entry for the *Never say it twice* challenge.

**Demo video:** [youtu.be/WnQ-DiLxyVk](https://youtu.be/WnQ-DiLxyVk)

## Install

You need Claude Code, `bash`, `git` and [`jq`](https://jqlang.org) (1.6 or later) on macOS or Linux. Without jq the plugin stays out of the way and says so at session start.

**From GitHub, in Claude Code** (this repo is its own marketplace):

```
/plugin marketplace add tanertopac/never-say-it-twice
/plugin install never-say-it-twice@never-say-it-twice
```

Or the same from your shell:

```sh
claude plugin marketplace add tanertopac/never-say-it-twice
claude plugin install never-say-it-twice@never-say-it-twice
```

Restart Claude Code, then talk to it as usual. Check that it's loaded with `/plugin` (it is listed as installed and enabled), or start a session: the plugin says "never-say-it-twice: …" at session start.

**From a clone, for one session only** (nothing is installed):

```sh
git clone https://github.com/tanertopac/never-say-it-twice.git
cd /path/to/your-project
claude --plugin-dir /full/path/to/never-say-it-twice/solution
```

To try it with only this plugin and none of your own setup, the way the challenge runs it, use `./try-plugin /path/to/your-project` from the clone.

**Update or remove:**

```sh
claude plugin marketplace update never-say-it-twice     # fetch the latest catalog
claude plugin update never-say-it-twice@never-say-it-twice   # update to the latest version
claude plugin disable never-say-it-twice                # turn it off, keep it installed
claude plugin uninstall never-say-it-twice              # remove it
```

The plugin's own data stays in each project (see [What it writes, and where](#what-it-writes-and-where)). Removing the plugin doesn't delete it.

## What it does

| Job | How |
|---|---|
| **Remember what was agreed, and why** | When you state a decision, convention or correction ("from now on…", "don't…", "we use X because…", "no, that's wrong…"), a prompt hook flags it and Claude saves it right away with the `remember` skill: the rule, who said it (the git user, or the person you name), when, why, your own words, where it applies and when it ends. Claude shows a three-line note, so you can say "forget R7" if it got it wrong. |
| **Know when a rule stops applying** | A rule can end on a date, with the session it was made in, when a branch is merged or deleted, a PR is merged, a tag or version is reached, a dependency is upgraded, a changelog lists a release, a file changes or a path disappears, or a combination. Every session start checks these against git and the files. A "for this session only" rule belongs to its session. It's kept out of CLAUDE.md and shown, and enforced, only in that session. It survives `--resume` and compaction, and other sessions starting don't end it. It ends when that session is cleared, or after 7 days without that session being seen. Rules also record the files, folders and scripts they mention: if one disappears, the rule is flagged as possibly stale. Hand-written CLAUDE.md lines that point at a missing path or `npm run` script are flagged too, and Claude offers a fix. |
| **Apply a rule only where it belongs** | A rule can be tied to a folder (shown the first time Claude reads, searches or changes a matching file), a task (shown when your message mentions it, like *release*), or a moment (shown before every matching command, like `git commit`). Only project-wide rules go into CLAUDE.md. When a folder or file a rule points at is renamed or moved, the rule follows it: right away for Claude's own `mv` or `git mv`, and at the next session start for moves made outside Claude. Those are found through git's rename detection, or by matching file contents when the move isn't committed yet. The rule's history keeps the old path, and you're told. If the files went to several places, the plugin doesn't guess: the rule is flagged and Claude asks you. |
| **Learn from what went wrong** | When a command fails, the plugin logs it with secrets removed, and tells Claude to save what really works once it finds it. When a related command then works, it reminds Claude. The lesson goes into CLAUDE.md under "How this project really works", and is shown again before that command runs. Commands that keep failing are listed at session start. |
| **Keep the instructions clean** | A new rule is compared with the existing rules and with every hand-written instruction file: CLAUDE.md, nested CLAUDE.md files, CLAUDE.local.md and `.claude/rules/*.md`. A look-alike ("we switched to pnpm" against "Use npm…") stops the save until Claude says which one it replaces. The same subject in other words ("tabs" against "Indent with 2 spaces") or on the same paths is listed after the save, and Claude judges whether the new rule overrides it. Either way, the old one is replaced, not contradicted: an old line is taken out of its file, and an old rule is marked as replaced. Duplicates are shown once, and `/never-say-it-twice:tidy` merges look-alikes. In the first session in a project, the plugin takes a first look at your existing instruction files, finding look-alike lines, possible contradictions, stale paths, scripts and `@imports`, secrets, and lines that only matter in one folder, with who wrote each line and when (from git blame). It offers a cleaned-up version, and `/never-say-it-twice:audit` does the same on request. Your lines stay hand-written in your files: nothing is changed until you agree, and nothing is turned into a rule. |
| **Stop a rule being broken again** | A rule that forbids a command or a change to some files is checked before every matching tool call. The first slip gets a reminder. After that the action is blocked, with the rule, who set it, why and what to do instead. Commands are parsed properly: `&&`, `;`, pipes, `bash -c`, `sudo`, `env FOO=1`, `npx` and the like don't get around a rule. |

### Commands

| Command | What it does |
|---|---|
| `/never-say-it-twice:remember <what>` | Save a rule yourself (Claude also does this on its own) |
| `/never-say-it-twice:rules` | List the active rules (`--all` for ended and replaced ones too) |
| `/never-say-it-twice:why R7` | Who set a rule, when, why, where it applies, when it ends |
| `/never-say-it-twice:forget R7` | Stop using a rule ("forget R7" in plain words works too) |
| `/never-say-it-twice:tidy` | Merge look-alike rules, deal with stale ones |
| `/never-say-it-twice:audit` | Review your CLAUDE.md and `.claude/rules` files, and get a cleaned-up version to approve |

Claude also has an `nsit` command on its PATH while the plugin is on (`nsit --help`). You can run it yourself as `solution/bin/nsit`.

## What it writes, and where

| Path, in your project | What | Commit it? |
|---|---|---|
| `.claude/nsit/rules.json` | All rules, with their history: the source of truth | Yes: it's the team's memory |
| `CLAUDE.md` | A block between `<!-- nsit:begin -->` and `<!-- nsit:end -->` with the project-wide rules and learned lessons. The rest of the file is yours: the plugin only changes it to take out a line a new rule replaces, when Claude runs `nsit add --supersedes CLAUDE.md:<line>` or `nsit supersede R7 CLAUDE.md:<line>`. The same goes for nested CLAUDE.md files, CLAUDE.local.md and your own `.claude/rules/*.md`. If there is no CLAUDE.md, one is created only when there is a project-wide rule. | Yes |
| `.claude/rules/nsit/R7-*.md` | One file per folder-scoped rule, with `paths:` frontmatter, so Claude Code loads it on its own too | Yes |
| `.claude/nsit/local/` | Per-machine state: how often each rule was broken, failed commands (with secrets removed), what each session has been shown, when each session was last seen, when each rule last mattered, and that the first look was done | No: a `.gitignore` there keeps it out |

Nothing is written outside the project. When Claude Code starts, the plugin adds two lines to its own session environment file. `NSIT_PROJECT_DIR` lets `nsit` find the project from any folder, and `NSIT_SESSION_ID` ties session-only rules to the session.

### Secrets

Nothing the plugin persists may hold a secret. Every write of `rules.json` and of the failure log goes through a redaction step, and so does anything `nsit` prints from a CLAUDE.md line. It removes:
- the values in the project's `.env*` files;
- known token formats: API keys, GitHub, GitLab, npm, AWS, Google, Slack and Stripe tokens, JWTs and private keys;
- credentials in URLs, `Bearer`/`Basic` headers, `--password`-style flags and `SECRET=`-style assignments;
- long random-looking strings.

The skill also tells Claude to describe secrets ("the Stripe key in .env") instead of storing them.

### Network and model calls

None. The hooks and `nsit` are plain `bash` and `jq`, and only read git and the project's files. They never fetch or push. The parts that need judgement (wording a rule, picking its scope and end condition, deciding whether a failure taught something) are done by the Claude you're already talking to, through the skill and the hooks' messages. The plugin makes no model calls of its own.

## Extensions

### 1. First look at an existing CLAUDE.md

Most projects already have a CLAUDE.md when the plugin arrives, and it has drifted: lines said twice, lines that contradict each other, paths and scripts that are gone, sometimes a token pasted in. On the first session in a project, the plugin reads every hand-written instruction file (CLAUDE.md, nested CLAUDE.md files, CLAUDE.local.md, `.claude/rules/*.md`) and runs `nsit audit`, which makes no model calls. It looks for:
- look-alike lines;
- lines on the same subject that may contradict each other;
- stale paths, `npm run` scripts, `make` targets and `@imports`;
- secrets (shown redacted);
- lines that only matter in one folder.

Each finding shows who wrote the line and when, from git blame.

The developer sees one line, such as "first look at your CLAUDE.md: 10 possible issue(s)". Claude offers to clean up, and nothing changes until they agree. After one "yes":
- Claude fixes the clear problems right away: it drops duplicates, corrects or removes stale lines, and replaces a secret's value with a description (and says to rotate the secret).
- It then asks only about real choices: which side of a contradiction holds (it shows who wrote each line and when), and whether to move a one-folder line to that folder's CLAUDE.md.
- It reports what changed and how to undo it (`git checkout -- CLAUDE.md`).

The developer's lines stay hand-written in their own files; none of them is turned into a remembered rule. The first look runs once per project and machine, and `/never-say-it-twice:audit` runs it on request.

To try it, run `./try-plugin` on a project with a messy CLAUDE.md, or `solution/evals/run.sh J5a`, which seeds one and checks the whole flow.

### 2. A command that keeps failing becomes an instruction

Lessons shouldn't depend on someone typing them. When a command fails, the plugin keeps every command that runs after it in that session, ignoring lookups like `ls`, `cat` and `git status`. When the failed command finally works, the plugin works out what fixed it:
- **A step first:** "Before `make test`, run `make db-up`".
- **A different way to run it:** "Run `npm run migrate` as `DB_PASSWORD=… npm run migrate`". Values are never kept.
- **A replacement:** "Use `pnpm run build`, not `npm run build`".

If the command has failed twice or more in this project (counted on this machine) and the fix is clear, the plugin saves the instruction on its own:
- as a fact, with the failures as its reason, marked as a guess;
- with the author "never-say-it-twice (from N failures of …)";
- in CLAUDE.md under "How this project really works".

The developer sees one line with the undo (`nsit forget R7`). The fix counts as clear when it took at most 3 steps and no file was edited in between.

Otherwise, for example after a first failure or with an unclear fix, Claude gets the draft and a ready-to-run `nsit add` command, and saves it only if it's really how the project works.

For an instruction that needs a step first, the plugin stops the command once per session if that step hasn't run yet, and names the step. A second try goes through, so a step that is already done never blocks work.

A failure that a pipe hides (`make test 2>&1 | tail`, which exits 0) is still caught from its output. Only the lines that say it failed are kept.

To try it: `solution/evals/run.sh J4a`.

### 3. Instructions that never matter are retired

A rule that never comes up is clutter. The plugin records, on each machine (`.claude/nsit/local/usage.json`), when each rule last mattered:

| Kind of rule | It mattered when… |
|---|---|
| Blocked or reminded | it fired |
| Scoped to paths | it was shown for a file |
| Task rule | its task came up |
| Moment rule | its command ran |
| Learned from failures | its command ran, or the rule stopped it |

A rule counts as unused when it hasn't mattered in 20 sessions **and** 30 days. Then:
- **A rule the plugin learned itself is retired on its own.** The developer is told at once, with `nsit restore R7` to bring it back.
- **A rule a person stated is only suggested.** Claude asks once whether to retire it (`nsit forget R3`) or keep it (`nsit keep R3`, which starts the clock again). It isn't asked again until another 20 sessions pass.

Plain project-wide rules with no scope, command or block are never judged by use, because there's no reliable signal for when they matter. `nsit tidy` lists the unused rules too.

Retired rules stay in `rules.json` with their reason, so a teammate sees the change in review and can restore it.

To try it: `solution/evals/run.sh J5u`.

## How it works

```
solution/
  hooks/hooks.json   SessionStart, UserPromptSubmit, PreToolUse, PostToolUse, PostToolUseFailure -> hooks/run.sh
  hooks/run.sh       one entry point; a hook that breaks always exits 0 and never gets in Claude's way
  bin/nsit           the rule store's command line (add, list, show, forget, tidy, check, render)
  skills/            remember (Claude uses it on its own), rules, why, forget, tidy
  lib/*.jq, *.sh     store, redaction, rendering, command parsing, expiry checks, hook replies
  tests/             unit tests: solution/tests/run.sh
  evals/             one scenario per job, played with real Claude sessions: solution/evals/run.sh
```

- **Session start:** follows folders and files that moved, checks end conditions and anchors, regenerates CLAUDE.md's block and `.claude/rules/nsit/`, and tells Claude what is active and what changed: rules that ended, stale rules and lines, look-alikes, commands that keep failing.
- **Each prompt:** flags decisions and "forget R7", and shows the rules for any task the prompt mentions.
- **Before each tool call:** enforces rules (remind, then block), shows the rules for the files and commands involved, and warns before a command that keeps failing.
- **After each Bash command:** follows `mv` and `git mv` of folders and files rules point at, logs failures, and notices when something worked after a failure.

Works with bash 3.2 (macOS's own) and jq 1.6 or later.

## Testing

```bash
solution/tests/run.sh           # unit tests, no Claude needed
solution/evals/run.sh           # the six jobs with real Claude sessions (uses your Claude usage)
solution/evals/run.sh J4        # one job
./try-plugin ~/some-project     # try it by hand, with only this plugin loaded
```

## Limits

**Matching**
- Rule matching is deterministic: commands and paths by pattern, tasks by keyword, look-alikes by shared words. Related rules are found by shared word stems or shared paths, and Claude judges whether they conflict. Two rules with no word in common ("Use yarn" against "Use pnpm, not npm") are left to Claude's own reading of the rules it was shown. `/never-say-it-twice:tidy` is the backstop.
- Decisions are noticed by cue phrases ("from now on", "always", "we use…") and by Claude following the skill. A decision stated in other words is saved only if Claude recognises it.
- A task rule is shown when your message names the task word ("release"). A task described in other words doesn't trigger it.

**Enforcement**
- Only rules that name a command or files can be blocked. Other rules are reminders.
- Commands are matched as Claude types them, after common wrappers are removed (`sudo`, `env`, `bash -c`, `npx`). A blocked command run inside a script, a Makefile target or an alias isn't seen. File writes through Bash are caught for the usual forms (redirects, `sed -i`, `mv`, `cp`, `rm`, `tee`), not for every program that can write a file.
- Escalation ("remind first, then block") counts slips on each machine, so a teammate starts with a reminder.

**End conditions and moves**
- End conditions that need a hosting service (like "PR merged") are read from git history, so they show up once the merge is fetched.
- `branch_merged` recognises merge commits, fast-forwards and rebase merges. It also recognises squash merges, by a commit with the branch's whole diff, or by a commit message that lists the branch's commit titles (GitHub's squash body). Only titles of 15 or more characters and 3 or more words count, so "wip" never matches. To see a squash merge, the branch must still exist where the check runs, locally or as `origin/…`. If it was deleted before the check could see the merge, add `branch_deleted` as a second condition.
- Rules follow a folder that moved as a whole. If its files went to several places, or were changed in the same uncommitted move, the plugin doesn't guess: the rule is flagged as stale and Claude asks you.
- "For this session only" rules end when the session is cleared, or after 7 days without it being seen on this machine.

**Learning from failures**
- Only Bash commands are watched. A failure hidden by `cmd; echo $?` isn't seen. One hidden by a pipe into `tail`, `grep` and so on is seen only when the output says it failed (`Error:`, `npm ERR!`, `FAIL`, `make: ***`, a traceback).
- A lesson is drawn from what ran between the failure and the success. When the real fix was a code edit, or took more than 3 steps, it is only drafted for Claude, not saved. A saved lesson can still include a step that wasn't needed. It is marked as a guess and announced with its undo.
- Failure counts are per machine: "failed twice" means twice on this machine.

**Retiring unused rules**
- Use is counted per machine, so a rule one developer never needs may still matter to a teammate. Only rules the plugin learned retire on their own; they stay in `rules.json` and `nsit restore` brings them back.
- Plain project-wide rules (no scope, command or block) give no signal of when they matter, so they're never judged by use.

**First look at CLAUDE.md**
- Stale references are found for paths whose top folder exists, `npm run` scripts in package.json, `make` targets and `@imports`. Scripts of other task runners aren't checked.
- Who wrote a line and when comes from `git blame`, so it needs git and committed lines.
- It reads up to 50 instruction files. Only the root CLAUDE.md (or `.claude/CLAUDE.md`) gets the managed block.

**Secrets**
- Redaction is pattern-based: `.env*` values (up to 3 folders deep), known token formats, credentials in URLs and headers, and long random-looking strings. A secret in an unusual format, short and not in a `.env` file, could get through. The skill tells Claude to describe secrets instead of writing them.

**Platform**
- Needs bash and jq, so on Windows it runs only through WSL or Git Bash. That hasn't been tested.

## License

MIT, see [solution/LICENSE](solution/LICENSE).
