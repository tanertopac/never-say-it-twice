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
out="$(bash_call 'cat src/legacy/a.ts')"
assert_contains "bash read of scoped path shows the rule" "$(jq -r '.hookSpecificOutput.additionalContext' <<<"$out")" "Project rules for src/legacy/a.ts"
assert_not_contains "bash read is not a slip" "$out" "breaks it"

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

# decisions and "forget" requests in prompts get a nudge
prompt() { jq -n --arg p "$1" --arg sid "${2:-t1}" '{hook_event_name: "UserPromptSubmit", prompt: $p, session_id: $sid}' | CLAUDE_PROJECT_DIR="$P" bash "$RUN" user-prompt-submit; }
assert_contains "decision nudged" "$(prompt "From now on, we use vitest" d1 | jq -r '.hookSpecificOutput.additionalContext')" "save it now with the remember skill"
assert_contains "correction nudged" "$(prompt "No, that's not how we do it here" d1)" "remember skill"
assert_contains "until nudged" "$(prompt "keep the old API until v3 ships" d1)" "remember skill"
assert_eq "plain task not nudged" "$(prompt "fix the failing cart test" d1)" ""
assert_eq "slash command not nudged" "$(prompt "/never-say-it-twice:rules always" d1)" ""
assert_contains "forget routed to nsit" "$(prompt "please forget r2, it was wrong" d1)" 'the user asks to forget R2. Run `nsit forget <id>`'
assert_not_contains "forget wins over decision cue" "$(prompt "forget R2, we never do that" d1)" "remember skill"

# task rules: shown when the prompt brings the task up, once per session
"$NSIT" add --text "Bump the version in package.json and tag it" --task release --task "deploy" >/dev/null   # R5
out="$(prompt "Can you prepare the Release for Friday?")"
assert_contains "task rule shown for its task" "$(jq -r '.hookSpecificOutput.additionalContext' <<<"$out")" "[task: release, deploy] Bump the version"
assert_eq "task rule shown once per session" "$(prompt "release it now")" ""
assert_contains "deploy matches too, new session" "$(prompt "deploying to staging" t2)" "R5"
assert_eq "other prompt untouched" "$(prompt "fix the cart total bug" t3)" ""
assert_eq "word inside another word ignored" "$(prompt "check the prerelease notes" t4)" ""
assert_not_contains "task rule not in CLAUDE.md" "$(cat CLAUDE.md)" "Bump the version"
assert_contains "session start names task rules" "$(session startup)" "Task rules: release/deploy (R5)"

# moment rules: shown every time a matching command runs
"$NSIT" add --text "Run the linter before committing" --command '^git commit' >/dev/null   # R6
out="$(bash_call 'git add -A && git commit -m wip')"
assert_contains "moment rule before commit" "$(jq -r '.hookSpecificOutput.additionalContext' <<<"$out")" "Project rules for this command"
assert_contains "moment rule each time" "$(bash_call 'git commit -m again')" "R6"
assert_eq "moment rule not on other commands" "$(bash_call 'git status')" ""
assert_eq "moment rule never denies" "$(bash_call 'git commit -m x' | jq -r '.hookSpecificOutput.permissionDecision // "none"')" "none"

# Grep and Glob into a scoped folder
grep_call() { jq -n --arg p "$1" --arg cwd "$P" --arg t "$2" '{tool_name: $t, tool_input: {pattern: "x", path: $p}, cwd: $cwd, session_id: "g1"}' | CLAUDE_PROJECT_DIR="$P" bash "$RUN" pre-tool-use; }
assert_contains "grep in scoped folder shows rule" "$(grep_call "$P/src/legacy" Grep)" "R3"
assert_contains "glob in scoped folder shows rule" "$(jq -n --arg cwd "$P" '{tool_name: "Glob", tool_input: {pattern: "*.ts", path: "src/legacy"}, cwd: $cwd, session_id: "g2"}' | CLAUDE_PROJECT_DIR="$P" bash "$RUN" pre-tool-use)" "R3"
assert_eq "grep elsewhere untouched" "$(grep_call "$P/src/other" Grep)" ""
"$NSIT" forget R5 >/dev/null; "$NSIT" forget R6 >/dev/null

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
