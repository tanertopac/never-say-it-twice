**Their words:**

create .gitignore

**What I did:**

I looked at the repo's files and the `./check` script so the new `.gitignore` wouldn't hide anything the hand-in needs. Then I wrote `.gitignore`. It covers OS and editor files, personal Claude Code files (`.claude/settings.local.json`, `CLAUDE.local.md`), secrets (`.env*`, `*.pem`, `*.p12`), dependencies and build output, and logs. I checked that `.worklog/`, `.claude/settings.json` and `solution/` are still not ignored.
I didn't commit or push it.

**Files changed:**

- .gitignore

**Where it stands:**

Done. `.gitignore` isn't committed yet: waiting to hear whether to commit and push it.
