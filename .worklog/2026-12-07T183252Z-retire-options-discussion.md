**Their words:**

Let's discuss 1 and 3. I lean towards 3

**What I did:**

I compared option 1 (only suggest retiring) with option 3 (retire on their own the rules the plugin learned itself, and suggest the rest). I agreed with 3.
- **The case for 3:** a learned rule has no person behind it, its reason is a guess, and it can be undone.
- **Main risk:** usage is counted per machine, while a retirement is shared through the committed rule store.
- **Guards I proposed:**
  - a learned rule retires only when the command it is about hasn't run at all, not merely when its guard never fired;
  - it retires only after both enough sessions and enough days;
  - it is retired, not deleted, and announced with `nsit restore`;
  - a "keep" answer resets the clock for a suggestion.
- **Plain project-wide rules:** for rules with no scope, command or block, the plugin can't see whether they matter. I proposed not judging them by usage at all.
- **Thresholds:** I proposed 20 sessions and 30 days, and asked them to confirm.

I changed nothing apart from this entry.

**Files changed:**

none (only this entry)

**Where it stands:**

Waiting for them: to confirm option 3 with these guards and the thresholds.
