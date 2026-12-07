**Their words:**

how do we check if a rule is about the same issue with an instruction?

**What I did:**

I read the similarity code in `solution/lib/store.jq` (`_stopwords`, `_words`, `similarity`, `similar_rules`, `similar_with_md`) and explained it:
- both texts are lowercased and split into words of 3 or more letters, leaving out a fixed list of stopwords such as "always", "never", "use" and "not";
- the score is the number of shared words divided by the number of distinct words in both texts (Jaccard similarity);
- a score of 0.5 or more counts as "the same issue", both for active rules and for hand-written CLAUDE.md lines.

I worked through two examples to show what the check catches and what it misses, and why it can't tell agreement from contradiction. I changed nothing apart from this entry.

**Files changed:**

none (only this entry)

**Where it stands:**

Waiting for them: whether to build the contradiction fix (a topic table, plus Claude judging the related rules that `nsit add` lists) before the extensions.
