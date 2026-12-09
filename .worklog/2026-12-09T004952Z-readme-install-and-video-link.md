**Their words:**

We have our demo now, we can add the url to the demo video.
And also we should have plugin install instructions in our README

**What I did:**

- The README already had a short Install section. I expanded it to cover installing from GitHub (with `/plugin` in Claude Code or `claude plugin` in a shell), how to check that it loaded, a one-session run from a clone with `--plugin-dir` or `./try-plugin`, and how to update, disable and uninstall. I checked these subcommands against `claude plugin --help`.
- They didn't paste the video URL, so I haven't added it. I asked them for it.
- I ran ./check: no FAIL, and one WARN about a work log entry that isn't committed yet.

**Files changed:** README.md

**Where it stands:** The install instructions are done. The video link is waiting for them to send the URL. Nothing is committed.
