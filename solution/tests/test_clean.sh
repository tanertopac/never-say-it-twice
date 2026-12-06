#!/usr/bin/env bash
# Keeping instructions clean (J5): replace, don't contradict; no duplicates; short files.
. "$(dirname "$0")/lib.sh"

P="$(new_project)"
cd "$P" || exit 1
GH='ghp'; TOK="${GH}_$(printf 'a%.0s' $(seq 1 36))"
cat > CLAUDE.md <<EOF
# Shop

Some intro the user wrote.

## Conventions
- Use npm for installing packages.
- Write tests with vitest.
- Deploy with the token $TOK in the release script.

\`\`\`
npm install
\`\`\`
EOF

# a new rule that contradicts a hand-written line is caught
out="$("$NSIT" add --text "Use pnpm for installing packages, not npm" 2>&1)"; code=$?
assert_eq "contradiction with CLAUDE.md line refused" "$code" "3"
assert_contains "names the line" "$out" "CLAUDE.md:6"
assert_contains "explains replacing" "$out" "--supersedes CLAUDE.md:6 (that line is taken out"

# replacing it takes the line out and puts the rule in the block
out="$("$NSIT" add --text "Use pnpm for installing packages, not npm" --supersedes CLAUDE.md:6)"
assert_contains "says what it replaced" "$out" "It replaces line 6 of CLAUDE.md"
md="$(cat CLAUDE.md)"
assert_not_contains "old line gone" "$md" "Use npm for installing packages."
assert_contains "new rule in block" "$md" "- Use pnpm for installing packages, not npm. (R1"
assert_contains "user text kept" "$md" "Some intro the user wrote."
assert_contains "other lines kept" "$md" "- Write tests with vitest."
assert_contains "code block untouched" "$md" "npm install"
assert_contains "show keeps the old line" "$("$NSIT" show R1)" "replaced:   a line of CLAUDE.md: - Use npm for installing packages."

# a replaced line holding a secret is redacted in the store, and in what is printed
out="$("$NSIT" add --text "Deploy with the release script and the CI token" 2>&1)"
assert_contains "secret line offered" "$out" "CLAUDE.md:7"
assert_not_contains "secret not printed in the offer" "$out" "$TOK"
out="$("$NSIT" add --text "Deploys use the release script with the CI secret" --supersedes CLAUDE.md:7)"
assert_contains "line 7 replaced" "$out" "It replaces line 7"
assert_not_contains "secret not printed" "$out" "$TOK"
assert_not_contains "secret not stored" "$(cat .claude/nsit/rules.json)" "$TOK"
assert_not_contains "secret line removed" "$(cat CLAUDE.md)" "$TOK"

# bad line references
out="$("$NSIT" add --text "Something else entirely here" --supersedes CLAUDE.md:1 2>&1)"
assert_contains "heading is not an instruction" "$out" "no hand-written instruction on that line"
out="$("$NSIT" add --text "Something else entirely here" --supersedes CLAUDE.md:99 2>&1)"
assert_contains "missing line refused" "$out" "can't replace CLAUDE.md:99"

# rules in the block aren't offered as hand-written lines
out="$("$NSIT" add --text "Use pnpm for installing packages always" 2>&1)"
assert_contains "similar rule found by id" "$out" "R1 ("
assert_not_contains "block line not offered" "$out" "CLAUDE.md:"

# duplicates: forced copies render once
"$NSIT" add --text "Run the linter before committing" >/dev/null
"$NSIT" add --text "Run the linter before committing." --force >/dev/null
assert_eq "duplicate rendered once" "$(grep -c 'Run the linter before committing' CLAUDE.md)" "1"

# tidy lists look-alikes; session start mentions them
out="$("$NSIT" tidy)"
assert_contains "tidy pairs" "$out" "R3 and R4"
out="$(printf '{"source":"startup"}' | CLAUDE_PROJECT_DIR="$P" bash "$RUN" session-start | jq -r '.hookSpecificOutput.additionalContext')"
assert_contains "session start flags look-alikes" "$out" "These rules look alike"
"$NSIT" add --text "Run the linter before every commit" --supersedes R3 --supersedes R4 >/dev/null
assert_contains "tidy clean after merge" "$("$NSIT" tidy)" "Nothing to tidy"
assert_eq "merged rule rendered once" "$(grep -c 'Run the linter' CLAUDE.md)" "1"

# facts get their own heading
"$NSIT" add --kind fact --source failure --text "Tests need the DB container: run docker compose up -d first" >/dev/null
assert_contains "facts heading" "$(cat CLAUDE.md)" "### How this project really works (learned from failures)"

rm -rf "$P"
finish
