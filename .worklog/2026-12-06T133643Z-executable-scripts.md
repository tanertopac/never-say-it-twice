**Their words:**

ls ./solution/evals shows that run.sh is not executable. Let's fix it.

**What I did:**

I made `solution/evals/run.sh` executable. `solution/tests/run.sh` and the seven `test_*.sh` files had the same problem, a shebang but no execute bit, so I fixed those too. `tests/lib.sh` is only sourced, so I left it as it is. Only the file modes changed. Running `solution/tests/run.sh` directly works and all tests pass. I didn't commit.

**Files changed:**

- solution/evals/run.sh (mode only)
- solution/tests/run.sh (mode only)
- solution/tests/test_clean.sh, test_expiry.sh, test_failures.sh, test_hooks.sh, test_match.sh, test_redact.sh, test_store.sh (mode only)

**Where it stands:**

Done, not committed.
