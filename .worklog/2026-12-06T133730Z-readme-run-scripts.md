**Their words:**

update README if needed.

**What I did:**

Now that the scripts are executable, I changed the README to run them directly, without `bash`: the two lines in "How it works" and the three commands under "Testing". I made the same change to the usage comment at the top of `solution/evals/run.sh`, and its execute bit stayed set. `./check` shows no FAIL; its one warning is about the uncommitted work-log entries. I didn't commit.

**Files changed:**

- README.md
- solution/evals/run.sh (usage comment)

**Where it stands:**

Done, not committed (together with the earlier file-mode change).
