#!/usr/bin/env bash
# End conditions, stale rules and stale CLAUDE.md lines (J2).
. "$(dirname "$0")/lib.sh"

P="$(new_project)"
cd "$P" || exit 1
git config user.email "t@example.invalid"
g() { git -c commit.gpgsign=false "$@" >/dev/null 2>&1; }
mkdir -p src/legacy src/api
echo 'x' > src/legacy/cart.js
printf '{"name":"shop","version":"1.4.0","scripts":{"build":"tsc","lint":"eslint ."},"dependencies":{"react":"^18.2.0"}}\n' > package.json
printf 'requests==2.31.0\n' > requirements.txt
printf '# Changelog\n\n## 1.4.0\n- things\n' > CHANGELOG.md
printf '{"newCheckout": true}\n' > flags.json
g add -A; g commit -m init
g branch -M main

state() { jq -r --arg id "$1" '.rules[] | select(.id == $id) | .status' .claude/nsit/rules.json; }
check() { "$NSIT" check; }
add() { "$NSIT" add "$@" >/dev/null 2>&1; }

# conditions that are already met are refused, unless forced
out="$("$NSIT" add --text "Freeze the API" --expires date:2020-01-01 2>&1)"
assert_contains "past date refused" "$out" "already met"
out="$("$NSIT" add --text "Keep legacy" --expires path_exists:src 2>&1)"
assert_contains "met path condition refused" "$out" "already met"
[ ! -f .claude/nsit/rules.json ] || [ "$(jq '.rules | length' .claude/nsit/rules.json)" = "0" ] && ok || bad "refused rule must not be saved"

add --text "Old date rule" --expires date:2020-01-01 --force                                   # R1
add --text "Until next year" --expires date:2099-01-01                                         # R2
add --text "Only today" --expires session                                                      # R3
add --text "Leave src/legacy alone" --path src/legacy --expires branch_merged:feature/redesign   # R4
add --text "Hold releases" --expires version_tag_gte:2.0.0                                     # R5
add --text "Pin the old build" --expires version_gte:2.0.0                                     # R6
add --text "Keep the v1 docs" --expires changelog_has:2.0.0                                    # R7
add --text "Avoid the new JSX transform" --expires dependency_gte:react@19.0.0                 # R8
add --text "Old checkout flow is live" --expires '{"type":"file_lacks","file":"flags.json","pattern":"newCheckout"}'  # R9
add --text "Python client stays on 2.x" --expires dependency_gte:requests@3.0.0               # R10
add --text "Both" --expires '{"type":"all","of":[{"type":"tag_exists","value":"v9*"},{"type":"path_missing","value":"src/legacy/"}]}'  # R11
add --text "Until release branch" --expires branch_exists:release/2.0                          # R12
add --text "Run npm run build before pushing" --reason "CI has no build step"                 # R13, anchors the build script
add --text "API handlers live in src/api/handlers.ts" --force                                  # R14 (handlers.ts doesn't exist: no anchor)

assert_eq "branch_merged pinned to main's tip" "$(jq -r '.rules[] | select(.id == "R4") | .expires[0].into_at' .claude/nsit/rules.json)" "$(git rev-parse main)"
assert_eq "anchor from glob" "$(jq -c '.rules[] | select(.id == "R4") | .anchors' .claude/nsit/rules.json)" '["src/legacy/"]'
assert_eq "anchor from script" "$(jq -c '.rules[] | select(.id == "R13") | .anchors' .claude/nsit/rules.json)" '["script:build"]'
assert_eq "no anchor for missing path" "$(jq -c '.rules[] | select(.id == "R14") | .anchors' .claude/nsit/rules.json)" '[]'

out="$(check)"
assert_contains "date passed" "$out" "R1 has ended (until 2020-01-01)"
assert_eq "R1 expired" "$(state R1)" "expired"
assert_eq "future date active" "$(state R2)" "active"
assert_eq "session rule kept by nsit check" "$(state R3)" "active"
for id in R4 R5 R6 R7 R8 R9 R10 R11 R12 R13; do assert_eq "$id still active" "$(state $id)" "active"; done
assert_not_contains "expired rule not in CLAUDE.md" "$(cat CLAUDE.md)" "Old date rule"

# session: ends at a fresh start, survives resume
printf '{"source":"resume"}' | CLAUDE_PROJECT_DIR="$P" bash "$RUN" session-start >/dev/null
assert_eq "session rule survives resume" "$(state R3)" "active"
out="$(printf '{"source":"startup"}' | CLAUDE_PROJECT_DIR="$P" bash "$RUN" session-start)"
assert_eq "session rule ends at startup" "$(state R3)" "expired"
assert_contains "session start reports it" "$(jq -r '.hookSpecificOutput.additionalContext' <<<"$out")" "R3 has ended"
assert_contains "user sees it" "$(jq -r '.systemMessage' <<<"$out")" "R3 ended"

# branch merged: a branch with no own work isn't "merged"; real work merged is
g checkout -b feature/redesign
check >/dev/null
assert_eq "empty branch is not merged" "$(state R4)" "active"
echo y > src/new.js; g add -A; g commit -m "redesign work"
check >/dev/null
assert_eq "unmerged branch keeps rule" "$(state R4)" "active"
g checkout main; g merge --no-ff -m "Merge branch 'feature/redesign'" feature/redesign
out="$(check)"
assert_eq "merged branch ends rule" "$(state R4)" "expired"
assert_contains "merge named" "$out" "feature/redesign is merged into main"
[ ! -d .claude/rules/nsit ] && ok || bad "scoped file of ended rule removed"

# tags, versions, changelog, dependencies, files, combos, branches
g tag v1.9.0; check >/dev/null; assert_eq "lower tag keeps rule" "$(state R5)" "active"
g tag v2.0.1; check >/dev/null; assert_eq "v2.0.1 >= 2.0.0" "$(state R5)" "expired"
jq '.version = "2.0.0"' package.json > p && mv p package.json; check >/dev/null
assert_eq "version reached" "$(state R6)" "expired"
printf '# Changelog\n\n## 2.0.0\n- big\n\n## 1.4.0\n' > CHANGELOG.md; check >/dev/null
assert_eq "changelog lists version" "$(state R7)" "expired"
assert_eq "react 18 keeps rule" "$(state R8)" "active"
jq '.dependencies.react = "~19.1.0"' package.json > p && mv p package.json; check >/dev/null
assert_eq "react 19 ends rule" "$(state R8)" "expired"
printf '{}\n' > flags.json; check >/dev/null
assert_eq "flag removed ends rule" "$(state R9)" "expired"
printf 'requests>=3.1\n' > requirements.txt; check >/dev/null
assert_eq "python dependency upgraded" "$(state R10)" "expired"
g tag v9.0.0; check >/dev/null
assert_eq "all: one of two met keeps rule" "$(state R11)" "active"
g branch release/2.0; check >/dev/null
assert_eq "branch exists ends rule" "$(state R12)" "expired"

# PRs, commit messages, deleted branches
add --text "Wait for the auth PR" --expires pr_merged:42                                       # R15
add --text "Until payments land" --expires 'commit_matches:payments v2'                        # R16
g branch spike/old
add --text "Keep the spike around" --expires branch_deleted:spike/old                          # R17
echo z > z.txt; g add -A; g commit -m "Add login (#41)"; check >/dev/null
assert_eq "other PR keeps rule" "$(state R15)" "active"
echo z2 > z.txt; g add -A; g commit -m "Add auth (#42)"; check >/dev/null
assert_eq "squash-merged PR ends rule" "$(state R15)" "expired"
echo z3 > z.txt; g add -A; g commit -m "feat: Payments V2 checkout"; check >/dev/null
assert_eq "matching commit ends rule" "$(state R16)" "expired"
check >/dev/null; assert_eq "branch still there" "$(state R17)" "active"
g branch -D spike/old; check >/dev/null
assert_eq "deleted branch ends rule" "$(state R17)" "expired"

# stale: anchored script removed, then restored
jq 'del(.scripts.build)' package.json > p && mv p package.json
out="$(check)"
assert_contains "stale script flagged" "$out" "R13 may be stale: the build script no longer exists"
assert_eq "stale rule stays active" "$(state R13)" "active"
assert_contains "CLAUDE.md marks it" "$(cat CLAUDE.md)" "may be stale: the build script no longer exists"
assert_contains "list marks it" "$("$NSIT" list)" "[stale?]"
jq '.scripts.build = "tsc"' package.json > p && mv p package.json; check >/dev/null
assert_eq "restored script unflags" "$(jq -r '.rules[] | select(.id == "R13") | .stale // "none"' .claude/nsit/rules.json)" "none"

# hand-written CLAUDE.md lines that went stale
cat > CLAUDE.md <<'EOF'
# Shop
- Components live in src/components/ and API code in src/api/.
- Lint with `npm run lint`, test with `npm run e2e`.
- Use and/or carefully; see https://example.com/docs/guide.
EOF
out="$(check)"
assert_contains "missing folder found" "$out" "CLAUDE.md line 2 may be stale: it mentions src/components/"
assert_not_contains "existing folder fine" "$out" "src/api/"
assert_contains "missing script found" "$out" "the e2e script, which package.json no longer has"
assert_not_contains "existing script fine" "$out" "lint script"
assert_not_contains "prose ignored" "$out" "and/or"
assert_not_contains "urls ignored" "$out" "example.com"
out="$(printf '{"source":"startup"}' | CLAUDE_PROJECT_DIR="$P" bash "$RUN" session-start)"
assert_contains "session start asks to fix the line" "$(jq -r '.hookSpecificOutput.additionalContext' <<<"$out")" "offer to correct or remove that line"
assert_contains "session start tells the user" "$(jq -r '.systemMessage' <<<"$out")" "2 CLAUDE.md line(s) may be stale"

assert_contains "show tells the story" "$("$NSIT" show R4)" "its end condition was met: until feature/redesign is merged into main"

rm -rf "$P"
finish
