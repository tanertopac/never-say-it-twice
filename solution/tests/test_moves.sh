#!/usr/bin/env bash
# Rules follow folders and files that are moved or renamed (J3 keeps working, J2 doesn't cry stale).
. "$(dirname "$0")/lib.sh"

P="$(new_project)"
cd "$P" || exit 1
git config user.email "t@example.invalid"
g() { git -c commit.gpgsign=false "$@" >/dev/null 2>&1; }
mkdir -p src/legacy src/web config
echo 'export const cart = 1;' > src/legacy/cart.js
echo 'export const pay = 2;' > src/legacy/pay.js
echo '{"newCheckout": true}' > config/flags.json
echo 'export const nav = 1;' > src/web/nav.js
g add -A; g commit -m init

ran() {  # a Bash command Claude ran successfully (we run it first, like Claude would)
  ( eval "$1" ) >/dev/null 2>&1
  jq -n --arg c "$1" --arg cwd "$P" '{hook_event_name: "PostToolUse", tool_name: "Bash", tool_input: {command: $c}, tool_response: {stdout: ""}, session_id: "m1", cwd: $cwd}' |
    CLAUDE_PROJECT_DIR="$P" bash "$RUN" post-tool-use
}
edit_call() { jq -n --arg f "$1" --arg cwd "$P" '{tool_name: "Edit", tool_input: {file_path: $f}, cwd: $cwd}' | CLAUDE_PROJECT_DIR="$P" bash "$RUN" pre-tool-use; }
rule() { jq -c --arg id "$1" ".rules[] | select(.id == \$id) | $2" .claude/nsit/rules.json; }
session() { printf '{"source":"startup"}' | CLAUDE_PROJECT_DIR="$P" bash "$RUN" session-start; }

"$NSIT" add --text "Don't edit src/legacy/ until the redesign is merged" --path src/legacy --block-path src/legacy --mode block >/dev/null   # R1
"$NSIT" add --text "Feature flags in config/flags.json are read at boot only" >/dev/null                                                   # R2
"$NSIT" add --text "Web components use Tailwind" --path src/web >/dev/null                                                                 # R3
assert_eq "anchors recorded" "$(rule R1 .anchors)" '["src/legacy/"]'

# Claude renames the folder: the rule follows right away
out="$(ran 'mv src/legacy src/old')"
assert_contains "Claude is told" "$(jq -r '.hookSpecificOutput.additionalContext' <<<"$out")" "R1 now applies to src/old/**"
assert_contains "user is told" "$(jq -r '.systemMessage' <<<"$out")" "R1 now applies to src/old/**"
assert_eq "scope moved" "$(rule R1 .scope.paths)" '["src/old/**"]'
assert_eq "block moved" "$(rule R1 .enforce.path_globs)" '["src/old/**"]'
assert_eq "anchor moved" "$(rule R1 .anchors)" '["src/old/"]'
assert_eq "text moved" "$(rule R1 .text)" "\"Don't edit src/old/ until the redesign is merged\""
assert_eq "history kept" "$(rule R1 '.moves[0] | [.from, .to] | join(" -> ")')" '"src/legacy -> src/old"'
assert_eq "still active, not stale" "$(rule R1 '[.status, (.stale // "fresh")] | join(" ")')" '"active fresh"'
assert_eq "enforced at the new place" "$(edit_call "$P/src/old/cart.js" | jq -r '.hookSpecificOutput.permissionDecision')" "deny"
ls .claude/rules/nsit/R1-*.md >/dev/null 2>&1 && grep -q 'src/old/\*\*' .claude/rules/nsit/R1-*.md && ok || bad "scoped file regenerated with new paths"
assert_eq "one scoped file per rule" "$(ls .claude/rules/nsit/R1-*.md | wc -l | tr -d ' ')" "1"
assert_eq "other rules untouched" "$(rule R3 .scope.paths)" '["src/web/**"]'
assert_contains "show tells the story" "$("$NSIT" show R1)" "moved:      src/legacy -> src/old"

# moved into an existing folder
mkdir -p archive
ran 'mv src/old archive/' >/dev/null
assert_eq "moved into a folder" "$(rule R1 .scope.paths)" '["archive/old/**"]'

# git mv of a file the rule mentions
out="$(ran 'git mv config/flags.json config/feature-flags.json')"
assert_contains "file rename followed" "$out" "R2"
assert_eq "file anchor follows" "$(rule R2 .anchors)" '["config/feature-flags.json"]'
assert_contains "file text follows" "$(rule R2 .text)" "config/feature-flags.json are read"

# moves nothing points at stay quiet
mkdir -p tmpdir; echo x > tmpdir/a
assert_eq "unrelated move quiet" "$(ran 'mv tmpdir tmpdir2')" ""
assert_eq "failed move quiet" "$(ran 'mv nope elsewhere')" ""
g add -A; g commit -m "moves so far"

# moved outside Claude, committed: found at session start through git's rename detection
g mv src/web src/frontend; g commit -m "rename web to frontend"
out="$(session)"
assert_eq "committed rename followed" "$(rule R3 .scope.paths)" '["src/frontend/**"]'
assert_contains "session start says so" "$(jq -r '.hookSpecificOutput.additionalContext' <<<"$out")" "R3 now applies to src/frontend/**"
assert_contains "user sees it" "$(jq -r '.systemMessage' <<<"$out")" "R3 followed src/web -> src/frontend"
assert_not_contains "not called stale" "$out" "R3 may be stale"

# moved outside Claude with a plain mv, not committed: matched by content
mkdir -p src/ui; mv src/frontend/* src/ui/ 2>/dev/null; mkdir -p src/frontend; echo 'export const b = 1;' > src/frontend/button.js
"$NSIT" add --text "Admin pages need a permission check" --path src/admin >/dev/null 2>&1   # no folder yet: no anchor
mkdir -p src/payments; printf 'export const p = 1;\n' > src/payments/stripe.js; printf 'export const q = 2;\n' > src/payments/paypal.js
"$NSIT" add --text "Payments code needs two reviewers" --path src/payments >/dev/null      # R5
g add -A; g commit -m payments
mkdir -p lib/billing; mv src/payments/* lib/billing/; rmdir src/payments
session >/dev/null
assert_eq "unstaged move found by content" "$(rule R5 .scope.paths)" '["lib/billing/**"]'

# split across two places: unclear, so it stays stale and the user is asked
mkdir -p src/legacy2; echo 'a1' > src/legacy2/a.js; echo 'b1' > src/legacy2/b.js
"$NSIT" add --text "Keep src/legacy2 frozen" --path src/legacy2 >/dev/null              # R6
g add -A; g commit -m legacy2
mkdir -p one two; g mv src/legacy2/a.js one/a.js; g mv src/legacy2/b.js two/b.js; g commit -m split
out="$(session)"
assert_eq "split move not guessed" "$(rule R6 .scope.paths)" '["src/legacy2/**"]'
assert_contains "split move flagged stale" "$(jq -r '.hookSpecificOutput.additionalContext' <<<"$out")" "R6 may be stale"

# by hand
out="$("$NSIT" move src/legacy2 src/frozen 2>/dev/null)"
assert_contains "nsit move" "$out" "R6 now applies to src/frozen/**"
assert_eq "manual move applied" "$(rule R6 .scope.paths)" '["src/frozen/**"]'
assert_contains "nothing to move" "$("$NSIT" move nowhere somewhere 2>/dev/null)" "No active rule points at that path."

rm -rf "$P"
finish
