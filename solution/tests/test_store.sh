#!/usr/bin/env bash
# The nsit CLI end to end: add, duplicates, supersede, forget, render, redaction on write.
. "$(dirname "$0")/lib.sh"

P="$(new_project)"
cd "$P" || exit 1
mkdir -p src/legacy
printf '# My project\n\nKeep this line.\n' > CLAUDE.md
printf 'API_KEY=abcd1234efgh5678\n' > .env

out="$("$NSIT" add --text "Use pnpm, not npm." --reason "the lockfile is pnpm-lock.yaml" \
  --block-command '^npm (install|i|ci)( |$)' --alternative "pnpm install")"
assert_contains "announce id" "$out" "Remembered R1: Use pnpm, not npm."
assert_contains "announce why" "$out" "Why: the lockfile is pnpm-lock.yaml"
assert_contains "announce undo" "$out" 'Say "forget R1"'
assert_contains "CLAUDE.md block" "$(cat CLAUDE.md)" "- Use pnpm, not npm. (R1 · Test Person · "
assert_contains "user text kept" "$(cat CLAUDE.md)" "Keep this line."
assert_eq "author from git" "$(jq -r '.rules[0].author' .claude/nsit/rules.json)" "Test Person"
assert_eq "kind inferred" "$(jq -r '.rules[0].kind' .claude/nsit/rules.json)" "prohibition"
assert_eq "gitignore for local state" "$(head -2 .claude/nsit/.gitignore | tail -1)" "local/"

# duplicates and contradictions are refused until resolved
out="$("$NSIT" add --text "Always use npm, never pnpm" 2>&1)"; code=$?
assert_eq "similar refused" "$code" "3"
assert_contains "similar names R1" "$out" "R1"
out="$("$NSIT" add --text "Always use npm, never pnpm" --reason "we moved back" --supersedes R1)"
assert_contains "superseding saves R2" "$out" "Remembered R2"
assert_eq "R1 superseded" "$(jq -r '.rules[0].status + " " + .rules[0].superseded_by' .claude/nsit/rules.json)" "superseded R2"
assert_not_contains "old rule left CLAUDE.md" "$(cat CLAUDE.md)" "Use pnpm, not npm."
assert_contains "new rule in CLAUDE.md" "$(cat CLAUDE.md)" "Always use npm, never pnpm"
assert_eq "one block only" "$(grep -c 'nsit:begin' CLAUDE.md)" "1"

# path-scoped rule -> .claude/rules/nsit, with secrets redacted everywhere
out="$("$NSIT" add --text "Don't edit src/legacy; key abcd1234efgh5678 is in .env" --path src/legacy \
  --expires branch_merged:feature/redesign@main --guessed expires)"
assert_contains "lasts guessed" "$out" "Lasts (my guess): until feature/redesign is merged into main"
assert_contains "applies to" "$out" "Applies to: src/legacy/**"
f="$(ls .claude/rules/nsit/R3-*.md)"
assert_contains "paths frontmatter" "$(cat "$f")" '  - "src/legacy/**"'
assert_not_contains "scoped rule not in CLAUDE.md" "$(cat CLAUDE.md)" "src/legacy"
assert_eq "secret not in store" "$(grep -c abcd1234efgh5678 .claude/nsit/rules.json)" "0"
assert_eq "secret not in rule file" "$(grep -c abcd1234efgh5678 "$f")" "0"
assert_not_contains "secret not in announcement" "$out" "abcd1234efgh5678"

# expiry parsing
"$NSIT" add --text "Freeze the public API" --expires ttl_days:3 --expires 'tag_exists:v2.*' >/dev/null
assert_eq "ttl becomes a date" "$(jq -r '.rules[3].expires[0].type' .claude/nsit/rules.json)" "date"
assert_eq "tag kept" "$(jq -r '.rules[3].expires[1].value' .claude/nsit/rules.json)" "v2.*"
out="$("$NSIT" add --text "Something else entirely" --expires nonsense:1 2>&1)"; code=$?
assert_eq "bad expiry refused" "$code" "2"
assert_contains "bad expiry explained" "$out" "unknown expiry type"
"$NSIT" add --text "Keep the old checkout flag" --expires '{"type":"all","of":[{"type":"tag_exists","value":"v3"},{"type":"path_missing","value":"src/old/"}]}' >/dev/null
assert_contains "all expiry rendered" "$(cat CLAUDE.md)" "until tag v3 exists and src/old/ is gone"
out="$("$NSIT" add --text "Pin the React version for now" --expires dependency_gte:react@19.0.0)"
assert_contains "dependency expiry" "$out" "until react is at 19.0.0 or later"
out="$("$NSIT" add --text "Bad regex rule" --block-command '([' 2>&1)"; code=$?
assert_eq "bad regex refused" "$code" "2"

# forget
out="$("$NSIT" forget R2)"
assert_contains "forget confirms" "$out" "Forgot R2"
assert_eq "R2 retired" "$(jq -r '.rules[] | select(.id == "R2") | .status' .claude/nsit/rules.json)" "retired"
assert_not_contains "forgotten rule left CLAUDE.md" "$(cat CLAUDE.md)" "Always use npm"
out="$("$NSIT" forget R2 2>&1)"; code=$?
assert_eq "forget twice refused" "$code" "2"

# list and show
assert_contains "list active" "$("$NSIT" list)" "R3  Don't edit src/legacy"
assert_not_contains "list hides retired" "$("$NSIT" list)" "R2 "
assert_contains "list --all shows retired" "$("$NSIT" list --all)" "[retired]"
assert_contains "show history" "$("$NSIT" show R1)" "replaced by: R2"

# removing every rule removes the block but keeps the user's text
for id in R3 R4 R5 R6; do "$NSIT" forget "$id" >/dev/null; done
assert_eq "block gone" "$(grep -c 'nsit:begin' CLAUDE.md)" "0"
assert_contains "user text still there" "$(cat CLAUDE.md)" "Keep this line."
[ ! -d .claude/rules/nsit ] && ok || bad "empty rules folder removed"

# a project with no CLAUDE.md gets one only when there is a global rule
P2="$(new_project)"; cd "$P2" || exit 1
"$NSIT" add --text "Only touches src" --path src >/dev/null
[ ! -f CLAUDE.md ] && ok || bad "no CLAUDE.md for scoped-only rules"
"$NSIT" add --text "Write commit messages in English" >/dev/null
assert_contains "CLAUDE.md created" "$(cat CLAUDE.md)" "Write commit messages in English"

rm -rf "$P" "$P2"
finish
