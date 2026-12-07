#!/usr/bin/env bash
# First look at existing instruction files (J5): nsit audit finds look-alikes, possible contradictions,
# stale references, secrets and one-folder lines; the first session offers a cleanup and changes nothing.
. "$(dirname "$0")/lib.sh"

P="$(new_project)"
cd "$P" || exit 1
GH='ghp'; TOK="${GH}_aB3dE5fG7hI9jK1lM3nO5pQ7rS9tU1vW3xY5"
mkdir -p src/api src/web docs .claude/rules
echo '{"scripts":{"test":"vitest","build":"tsc"}}' > package.json
echo x > src/api/a.ts; echo y > src/web/b.ts; echo z > docs/arch.md; echo w > src/web/notes.md
cat > CLAUDE.md <<'EOF'
# Project

See @docs/arch.md and @docs/old-setup.md for background.

## Conventions
- Use npm for installing packages.
- Indent with 2 spaces.
- Always run `npm run lint` before committing.
- Tests live in __tests__ folders.
- Handlers in src/api/ must validate input with zod.
- The legacy code is in src/legacy/, don't touch it.
- Use npm for installing packages!

```
npm install
```
EOF
printf -- '- Web pages read @notes.md first.\n- Web code calls @missing.md helpers.\n' > src/web/CLAUDE.md
git add -A && GIT_AUTHOR_DATE=2025-01-10T10:00:00 GIT_COMMITTER_DATE=2025-01-10T10:00:00 git commit -qm init
printf -- '- Indent with tabs.\n- Deploy key: %s\n' "$TOK" >> CLAUDE.md
git -c user.name="Second Person" commit -qam more
printf -- '---\npaths: src/**\n---\n- Put tests next to the source files.\n' > .claude/rules/tests.md
before="$(cat CLAUDE.md)"

out="$("$NSIT" audit)"; code=$?
assert_eq "audit runs" "$code" "0"
assert_contains "lists the files" "$out" "CLAUDE.md (19 lines, 10 instructions), .claude/rules/tests.md (5 lines, 1 instructions), src/web/CLAUDE.md (3 lines, 2 instructions)"
assert_contains "same text twice" "$out" "  - same text"
assert_contains "the twin" "$out" "CLAUDE.md:12 (Test Person, 2025-01-10): Use npm for installing packages!"
assert_contains "contradiction candidate: tabs" "$out" "CLAUDE.md:17 (Second Person,"
assert_contains "contradiction candidate: 2 spaces" "$out" "CLAUDE.md:7 (Test Person, 2025-01-10): Indent with 2 spaces."
assert_contains "contradiction across files" "$out" ".claude/rules/tests.md:4: Put tests next to the source files."
assert_contains "stale import" "$out" "imports docs/old-setup.md, which doesn't exist"
assert_contains "stale folder" "$out" "src/legacy/ doesn't exist"
assert_contains "stale script" "$out" "package.json has no lint script"
assert_contains "nested import, relative to its file" "$out" "imports missing.md, which doesn't exist"
assert_not_contains "existing nested import not stale" "$out" "imports notes.md"
assert_not_contains "existing import not stale" "$out" "imports docs/arch.md"
assert_contains "secret found" "$out" "CLAUDE.md:18 (Second Person,"
assert_contains "secret redacted" "$out" "Deploy key: [REDACTED]"
assert_not_contains "secret value never shown" "$out" "$TOK"
assert_contains "one-folder line" "$out" "-> src/api/CLAUDE.md"
assert_not_contains "missing folder is not a scope" "$out" "-> src/CLAUDE.md"

json="$("$NSIT" audit --json)"
assert_eq "twin pair not repeated as related" "$(jq '[.related[] | select(.a == "CLAUDE.md:8" or .b == "CLAUDE.md:8")] | length' <<<"$json")" "1"
assert_eq "counts" "$(jq -c '[.lookalike, .related, .stale, .secrets, .scoped] | map(length)' <<<"$json")" "[1,3,4,1,1]"
assert_not_contains "json has no secret" "$json" "$TOK"
assert_eq "code block not read as instructions" "$(jq '[.items | keys[] | select(. == "CLAUDE.md:15")] | length' <<<"$json")" "0"

# it only reads
assert_eq "CLAUDE.md untouched" "$(cat CLAUDE.md)" "$before"
assert_eq "nothing created" "$([ -e .claude/nsit ] && echo yes || echo no)" "no"

# a remembered rule that repeats a hand-written line is found too
"$NSIT" add --text "Validate every request body with zod" --force >/dev/null
"$NSIT" add --text "Indent with 2 spaces" --force >/dev/null
out="$("$NSIT" audit)"
assert_contains "rule vs line" "$out" "R2 (rule, Test Person,"

# first session: the first look is offered once, and nothing is changed or remembered
start() { printf '{"session_id":"%s","source":"%s","cwd":"%s"}' "$2" "$3" "$1" | CLAUDE_PROJECT_DIR="$1" bash "$RUN" session-start; }
Q="$(new_project)"
cp -R "$P/." "$Q/"; rm -rf "$Q/.claude/nsit"; ( cd "$Q" && git add -A && git commit -qm copy )
qbefore="$(cat "$Q/CLAUDE.md")"
o="$(start "$Q" s1 resume)"
assert_not_contains "not on resume" "$(jq -r '.systemMessage // ""' <<<"$o")" "first look"
o="$(start "$Q" s1 startup)"
assert_contains "user is told" "$(jq -r '.systemMessage' <<<"$o")" "first look at your CLAUDE.md: 10 possible issue(s), run /never-say-it-twice:audit"
ctx="$(jq -r '.hookSpecificOutput.additionalContext' <<<"$o")"
assert_contains "Claude gets the summary" "$ctx" "1 look-alike pair(s), 3 pair(s) on the same subject that may contradict, 1 line(s) that look like a secret, 1 line(s) about one folder only, and the stale lines above."
assert_contains "Claude is told to offer, not change" "$ctx" "Change nothing in those files unless the user agrees, and don't turn their lines into remembered rules."
assert_contains "first-session header" "$ctx" "Found at session start:"
assert_not_contains "no secret in context" "$o" "$TOK"
assert_eq "CLAUDE.md untouched by the hook" "$(cat "$Q/CLAUDE.md")" "$qbefore"
assert_eq "no rule store created" "$([ -f "$Q/.claude/nsit/rules.json" ] && echo yes || echo no)" "no"
assert_eq "marker is local" "$([ -f "$Q/.claude/nsit/local/first-look" ] && echo yes || echo no)" "yes"
assert_contains "local/ is ignored" "$(cat "$Q/.claude/nsit/.gitignore")" "local/"
o="$(start "$Q" s2 startup)"
assert_not_contains "only once" "$(jq -r '.systemMessage // ""' <<<"$o")" "first look"
assert_contains "stale lines still reported" "$(jq -r '.systemMessage // ""' <<<"$o")" "CLAUDE.md line(s) may be stale"

# not when the plugin already has rules here, and quiet when there is nothing to clean
o="$(start "$P" s3 startup)"
assert_not_contains "not with a rule store" "$(jq -r '.systemMessage // ""' <<<"$o")" "first look"
C="$(new_project)"
printf '# Clean\n\n- Use pnpm for installing packages.\n- Commit messages follow Conventional Commits.\n' > "$C/CLAUDE.md"
o="$(start "$C" s4 startup)"
assert_not_contains "quiet when clean" "$(jq -r '.systemMessage // ""' <<<"$o")" "first look"
E="$(new_project)"
o="$(start "$E" s5 startup)"
assert_eq "no instruction files: nothing created" "$([ -e "$E/.claude/nsit" ] && echo yes || echo no)" "no"

finish
