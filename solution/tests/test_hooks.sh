#!/usr/bin/env bash
# The hooks, fed payloads the way Claude Code sends them.
. "$(dirname "$0")/lib.sh"

P="$(new_project)"
cd "$P" || exit 1
mkdir -p src/legacy

bash_call() { jq -n --arg c "$1" --arg cwd "$P" '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: $c}, cwd: $cwd}' | CLAUDE_PROJECT_DIR="$P" bash "$RUN" pre-tool-use; }
edit_call() { jq -n --arg f "$1" --arg cwd "$P" '{hook_event_name: "PreToolUse", tool_name: "Edit", tool_input: {file_path: $f}, cwd: $cwd}' | CLAUDE_PROJECT_DIR="$P" bash "$RUN" pre-tool-use; }
read_call() { jq -n --arg f "$1" --arg cwd "$P" --arg sid "${2:-s1}" '{hook_event_name: "PreToolUse", tool_name: "Read", tool_input: {file_path: $f}, cwd: $cwd, session_id: $sid}' | CLAUDE_PROJECT_DIR="$P" bash "$RUN" pre-tool-use; }
session() { printf '{"hook_event_name":"SessionStart","source":"%s"}' "$1" | CLAUDE_PROJECT_DIR="$P" bash "$RUN" session-start; }

# no store yet: hooks stay quiet, session start still teaches the protocol
assert_eq "no store: no output" "$(bash_call 'npm install')" ""
out="$(session startup)"
assert_eq "session JSON valid" "$(jq -r '.hookSpecificOutput.hookEventName' <<<"$out")" "SessionStart"
assert_contains "protocol taught" "$out" "remember skill"
assert_contains "no rules yet" "$out" "No rules are remembered yet"
[ ! -d .claude/nsit ] && ok || bad "session start must not create files"

"$NSIT" add --text "Use pnpm, not npm" --block-command '^npm (install|i|ci)( |$)' --alternative "pnpm install" >/dev/null
"$NSIT" add --text "Never force-push" --block-command '^git push.*(--force|-f)( |$)' --mode block >/dev/null
"$NSIT" add --text "Leave src/legacy alone" --path src/legacy --block-path src/legacy --mode remind >/dev/null

# escalate: remind once, then deny
out="$(bash_call 'npm install')"
assert_contains "first slip reminds" "$(jq -r '.hookSpecificOutput.additionalContext' <<<"$out")" "let through this once"
assert_eq "first slip not denied" "$(jq -r '.hookSpecificOutput.permissionDecision // "none"' <<<"$out")" "none"
out="$(bash_call 'cd app && FOO=1 npm i left-pad')"
assert_eq "second slip denied" "$(jq -r '.hookSpecificOutput.permissionDecision' <<<"$out")" "deny"
assert_contains "deny names rule, author, alternative" "$(jq -r '.hookSpecificOutput.permissionDecisionReason' <<<"$out")" "R1: Use pnpm, not npm (set by Test Person on"
assert_contains "deny gives alternative" "$(jq -r '.hookSpecificOutput.permissionDecisionReason' <<<"$out")" "Instead: pnpm install."
assert_contains "user sees block" "$(jq -r '.systemMessage' <<<"$out")" "blocked this: R1"
assert_eq "violations counted" "$(jq -r '.R1.count' .claude/nsit/local/violations.json)" "2"
assert_eq "allowed command untouched" "$(bash_call 'pnpm install')" ""

# block mode: denied the first time
out="$(bash_call 'git push origin main --force')"
assert_eq "block mode denies first time" "$(jq -r '.hookSpecificOutput.permissionDecision' <<<"$out")" "deny"
assert_eq "normal push allowed" "$(bash_call 'git push origin main')" ""

# remind mode: never denied
out="$(edit_call "$P/src/legacy/a.ts")"
assert_contains "edit reminded" "$(jq -r '.hookSpecificOutput.additionalContext' <<<"$out")" "R3"
out="$(edit_call "$P/src/legacy/a.ts")"
assert_eq "remind mode never denies" "$(jq -r '.hookSpecificOutput.permissionDecision // "none"' <<<"$out")" "none"
assert_eq "edit elsewhere untouched" "$(edit_call "$P/src/new.ts")" ""
out="$(bash_call 'rm -rf src/legacy/old')"
assert_contains "bash write to scoped path reminded" "$out" "R3"
assert_eq "bash read of scoped path untouched" "$(bash_call 'cat src/legacy/a.ts')" ""

# path-scoped rules reach Claude when it reads a matching file, once per session
"$NSIT" add --text "Prices in src/shop are integers in cents" --reason "float rounding bugs" --path "src/shop/**" >/dev/null
out="$(read_call "$P/src/shop/cart.js")"
ctx_text="$(jq -r '.hookSpecificOutput.additionalContext' <<<"$out")"
assert_contains "read shows scoped rule" "$ctx_text" "R4"
assert_contains "scoped rule keeps its why" "$ctx_text" "why: float rounding bugs"
assert_contains "scoped rule names the file" "$ctx_text" "Project rules for src/shop/cart.js"
assert_eq "read is never denied" "$(jq -r '.hookSpecificOutput.permissionDecision // "none"' <<<"$out")" "none"
assert_eq "shown once per session" "$(read_call "$P/src/shop/other.js")" ""
assert_eq "edit in same session stays quiet" "$(jq -n --arg f "$P/src/shop/cart.js" --arg cwd "$P" '{tool_name: "Edit", tool_input: {file_path: $f}, cwd: $cwd, session_id: "s1"}' | CLAUDE_PROJECT_DIR="$P" bash "$RUN" pre-tool-use)" ""
assert_contains "new session shows it again" "$(read_call "$P/src/shop/cart.js" s2)" "R4"
assert_eq "read elsewhere untouched" "$(read_call "$P/src/other/x.js" s2)" ""
assert_eq "enforced scoped rule not repeated as context" "$(read_call "$P/src/legacy/a.ts" s3 | jq -r '.hookSpecificOutput.additionalContext' | grep -c 'R3')" "1"
session compact >/dev/null
assert_contains "after compaction it is shown again" "$(read_call "$P/src/shop/cart.js" s2)" "R4"
assert_contains "bash write to scoped path shows rule" "$(jq -n --arg cwd "$P" '{tool_name: "Bash", tool_input: {command: "touch src/shop/new.js"}, cwd: $cwd, session_id: "s9"}' | CLAUDE_PROJECT_DIR="$P" bash "$RUN" pre-tool-use)" "R4"
"$NSIT" forget R4 >/dev/null

# session start with rules
out="$(session startup)"
assert_contains "session counts rules" "$out" "Active now: 3 rule(s): 2 global, 1 path-scoped, 3 enforced"
assert_contains "session tells the user" "$(jq -r '.systemMessage' <<<"$out")" "3 remembered rule(s) active"

# a broken store never blocks Claude
printf 'not json' > .claude/nsit/rules.json
assert_eq "broken store: no output" "$(bash_call 'npm install')" ""
bash_call 'npm install' >/dev/null; assert_eq "broken store: exit 0" "$?" "0"

rm -rf "$P"
finish
