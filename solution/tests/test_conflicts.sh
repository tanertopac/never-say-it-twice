#!/usr/bin/env bash
# Contradictions in other words (J5): related rules and lines are listed after a save, across every
# instruction file, and nsit supersede replaces them afterwards.
. "$(dirname "$0")/lib.sh"

P="$(new_project)"
cd "$P" || exit 1
mkdir -p src/api src/components .claude/rules
cat > CLAUDE.md <<'EOF'
# Proj

- Use npm for installing packages.
- Indent with 2 spaces.
- Tests live in __tests__ folders.
EOF
printf -- '---\npaths: src/**\n---\n- Prefer named exports over default exports.\n' > .claude/rules/style.md
printf -- '- API handlers return JSON errors with a code field.\n' > src/api/CLAUDE.md
printf -- '- Run the dev server on port 3000.\n' > CLAUDE.local.md

# the instruction files nsit reads
files="$(NSIT_LIB="$NSIT_SOLUTION/lib"; . "$NSIT_SOLUTION/lib/common.sh"; nsit_md_files "$P" | sort | tr '\n' ' ')"
assert_eq "reads every instruction file" "$files" ".claude/rules/style.md CLAUDE.local.md CLAUDE.md src/api/CLAUDE.md "

# stems: the same subject in other words
r() { jql -n -c --arg t "$1" --arg l "$2" 'include "store"; {rules: []} | related_to($t; {}; [{file: "CLAUDE.md", text: $l}]; []; 5) | map(.id)'; }
assert_eq "yarn vs npm (install/installing)" "$(r 'Use yarn for installs' '- Use npm for installing packages.')" '["CLAUDE.md:1"]'
assert_eq "4-space indentation vs indent with 2 spaces" "$(r 'Use 4-space indentation' '- Indent with 2 spaces.')" '["CLAUDE.md:1"]'
assert_eq "tests next to source vs __tests__ folders" "$(r 'Put tests next to the source files' '- Tests live in __tests__ folders.')" '["CLAUDE.md:1"]'
assert_eq "unrelated is not listed" "$(r 'Commit messages are in English' '- Indent with 2 spaces.')" '[]'

# front matter of a rules file is not an instruction
assert_eq "front matter skipped" "$(jql -R -s -c 'include "store"; md_lines("x.md") | map(.line)' .claude/rules/style.md)" '[4]'

# after a save, related lines from every file are listed, with what to do
out="$("$NSIT" add --text "Indent with tabs")"; code=$?
assert_eq "related doesn't block the save" "$code" "0"
assert_contains "saved" "$out" "Remembered R1: Indent with tabs"
assert_contains "lists the CLAUDE.md line" "$out" "  CLAUDE.md:4: Indent with 2 spaces."
assert_contains "tells how to replace" "$out" "nsit supersede R1 <id>"
assert_contains "tells how to drop a repeat" "$out" "nsit forget R1"

out="$("$NSIT" add --text "Use default exports in components" --path src/components)"
assert_contains "lists a .claude/rules line" "$out" ".claude/rules/style.md:4: Prefer named exports over default exports."
out="$("$NSIT" add --text "API errors are plain text")"
assert_contains "lists a nested CLAUDE.md line" "$out" "src/api/CLAUDE.md:1: API handlers return JSON errors"
out="$("$NSIT" add --text "Start the dev server on port 8080")"
assert_contains "lists a CLAUDE.local.md line" "$out" "CLAUDE.local.md:1: Run the dev server on port 3000."
out="$("$NSIT" add --text "Commit messages are in English")"
assert_not_contains "nothing related, nothing listed" "$out" "Related"

# rules on the same paths are related even in different words
out="$("$NSIT" add --text "Only call the v2 client here" --path src/api)"
out="$("$NSIT" add --text "Handlers must be async" --path 'src/api/**')"
assert_contains "same paths listed" "$out" "R6: Only call the v2 client here"

# close wording in a nested file still refuses, and --supersedes FILE:LINE takes that line out
out="$("$NSIT" add --text "API handlers return XML errors with a code field" 2>&1)"; code=$?
assert_eq "look-alike in nested file refused" "$code" "3"
assert_contains "names the nested line" "$out" "--supersedes src/api/CLAUDE.md:1 (that line is taken out of src/api/CLAUDE.md"
"$NSIT" add --text "API handlers return XML errors with a code field" --supersedes src/api/CLAUDE.md:1 >/dev/null
assert_not_contains "nested line taken out" "$(cat src/api/CLAUDE.md)" "JSON errors"

# nsit supersede: replace a hand-written line after the save
out="$("$NSIT" supersede R1 CLAUDE.md:4)"
assert_contains "says which line went" "$out" 'Took line 4 out of CLAUDE.md (R1 takes its place): "Indent with 2 spaces."'
assert_not_contains "line gone from CLAUDE.md" "$(cat CLAUDE.md)" "Indent with 2 spaces."
assert_contains "other lines kept" "$(cat CLAUDE.md)" "- Tests live in __tests__ folders."
assert_contains "rule in the block" "$(cat CLAUDE.md)" "- Indent with tabs. (R1"
assert_contains "history on the rule" "$("$NSIT" show R1)" "Indent with 2 spaces."

# ... a line in a rules file with front matter
"$NSIT" supersede R2 .claude/rules/style.md:4 >/dev/null
assert_eq "rules-file line gone, front matter kept" "$(cat .claude/rules/style.md)" "$(printf -- '---\npaths: src/**\n---')"

# ... and an older rule
"$NSIT" add --text "Use 4-space indentation" >/dev/null   # R9
out="$("$NSIT" supersede R9 R1)"
assert_contains "says which rule went" "$out" "R1 is replaced by R9 (no longer used): Indent with tabs"
assert_eq "old rule superseded" "$(jq -r '.rules[] | select(.id == "R1") | .status + " " + .superseded_by' .claude/nsit/rules.json)" "superseded R9"
assert_eq "new rule records it" "$(jq -c '.rules[] | select(.id == "R9") | .supersedes' .claude/nsit/rules.json)" '["R1"]'
assert_not_contains "old rule out of CLAUDE.md" "$(cat CLAUDE.md)" "Indent with tabs"

# refusals
out="$("$NSIT" supersede R99 R2 2>&1)"; code=$?
assert_eq "unknown new rule refused" "$code" "2"
out="$("$NSIT" supersede R9 R1 2>&1)"; code=$?
assert_contains "already superseded refused" "$out" "can't replace R1"
out="$("$NSIT" supersede R9 R9 2>&1)"; code=$?
assert_contains "self refused" "$out" "can't replace itself"
out="$("$NSIT" supersede R9 CLAUDE.md:99 2>&1)"; code=$?
assert_eq "missing line refused" "$code" "2"
assert_contains "missing line explained" "$out" "no hand-written instruction on that line"
before="$(cat CLAUDE.md)"
"$NSIT" supersede R9 CLAUDE.md:99 >/dev/null 2>&1
assert_eq "nothing changed on refusal" "$(cat CLAUDE.md)" "$before"

finish
