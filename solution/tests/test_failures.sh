#!/usr/bin/env bash
# Learning from failures (J4).
. "$(dirname "$0")/lib.sh"

P="$(new_project)"
cd "$P" || exit 1
SK='sk'; KEY="${SK}-$(printf 'b%.0s' $(seq 1 40))"
printf 'API_TOKEN=%s\n' "$KEY" > .env

fail() {  # command, error, session
  jq -n --arg c "$1" --arg e "$2" --arg sid "${3:-s1}" --arg cwd "$P" \
    '{hook_event_name: "PostToolUseFailure", tool_name: "Bash", tool_input: {command: $c}, error: $e, is_interrupt: false, session_id: $sid, cwd: $cwd}' |
    CLAUDE_PROJECT_DIR="$P" bash "$RUN" post-tool-failure
}
works() {  # command, session
  jq -n --arg c "$1" --arg sid "${2:-s1}" --arg cwd "$P" \
    '{hook_event_name: "PostToolUse", tool_name: "Bash", tool_input: {command: $c}, tool_response: {stdout: "ok", stderr: ""}, session_id: $sid, cwd: $cwd}' |
    CLAUDE_PROJECT_DIR="$P" bash "$RUN" post-tool-use
}
before() {  # command, session
  jq -n --arg c "$1" --arg sid "${2:-s1}" --arg cwd "$P" '{tool_name: "Bash", tool_input: {command: $c}, session_id: $sid, cwd: $cwd}' |
    CLAUDE_PROJECT_DIR="$P" bash "$RUN" pre-tool-use
}
F=.claude/nsit/local/failures.json

# the signature is the last meaningful command of the line
assert_eq "sig skips a lookup before it" "$(jql -n -r 'include "match"; "cat test.js .gitignore; npm test" | command_sig')" "npm test"
assert_eq "sig skips a pipe consumer" "$(jql -n -r 'include "match"; "cd app && pnpm run build 2>&1 | tail -20" | command_sig')" "pnpm run build"

# noise is ignored
assert_eq "grep miss ignored" "$(fail 'grep -r foo src' 'Exit code 1')" ""
assert_eq "git status ignored" "$(fail 'git status' 'Exit code 128')" ""
assert_eq "interrupt ignored" "$(jq -n --arg cwd "$P" '{tool_name: "Bash", tool_input: {command: "npm test"}, error: "x", is_interrupt: true, cwd: $cwd}' | CLAUDE_PROJECT_DIR="$P" bash "$RUN" post-tool-failure)" ""
[ ! -f "$F" ] && ok || bad "nothing logged for noise"

# first failure: advice, logged without secrets
out="$(fail 'cd app && npm test -- --watch' "Exit code 1
Error: connect ECONNREFUSED 127.0.0.1:5432 token=$KEY")"
assert_contains "first failure advice" "$(jq -r '.hookSpecificOutput.additionalContext' <<<"$out")" '`npm test` failed'
assert_contains "save hint" "$out" 'nsit add --kind fact --source failure --fixes \"npm test\"'
assert_eq "event name" "$(jq -r '.hookSpecificOutput.hookEventName' <<<"$out")" "PostToolUseFailure"
assert_eq "logged once" "$(jq -r '."npm test".count' "$F")" "1"
assert_contains "error kept" "$(jq -r '."npm test".error' "$F")" "ECONNREFUSED"
assert_not_contains "secret not in log" "$(cat "$F")" "$KEY"
assert_eq "exit code kept" "$(jq -r '."npm test".exit' "$F")" "1"

# it works after a setup step: suggest saving what worked, once
works 'docker compose up -d' >/dev/null
out="$(works 'npm test')"
ctxo="$(jq -r '.hookSpecificOutput.additionalContext' <<<"$out")"
assert_contains "recovery noticed" "$ctxo" "failed earlier and works now"
assert_contains "names what was needed" "$ctxo" 'Drafted from what you ran in between: "Before `npm test`, run `docker compose up -d`"'
assert_contains "draft command is shell-safe" "$ctxo" "--text 'Before \`npm test\`, run \`docker compose up -d\`'"
assert_eq "suggested only once" "$(works 'npm test')" ""

# a related command worked instead
fail 'npm run build' 'Exit code 1
npm ERR! missing script: build' s2 >/dev/null
out="$(works 'pnpm run build' s2)"
assert_contains "alternative noticed" "$out" 'Use `pnpm run build`, not `npm run build`'
assert_eq "unrelated success quiet" "$(fail 'make lint' 'Exit code 2' s3 >/dev/null; works 'ls -la' s3)" ""

# repeated failure across sessions: stronger advice, heads-up before running it, session-start note
out="$(fail 'npm test' 'Exit code 1
Error: connect ECONNREFUSED 127.0.0.1:5432' s4)"
assert_contains "repeat noticed" "$out" "has now failed 2 times in this project"
out="$(before 'npm test' s5)"
assert_contains "heads-up before rerun" "$(jq -r '.hookSpecificOutput.additionalContext' <<<"$out")" "has failed 2 times in this project before"
assert_eq "heads-up once per session" "$(before 'npm test' s5)" ""
out="$(printf '{"source":"startup"}' | CLAUDE_PROJECT_DIR="$P" bash "$RUN" session-start)"
assert_contains "session start lists it" "$(jq -r '.hookSpecificOutput.additionalContext' <<<"$out")" '`npm test` has failed 2 times here'
assert_contains "user sees it" "$(jq -r '.systemMessage' <<<"$out")" "1 command(s) keep failing"

# saving the fact links it; then the rule is what Claude sees
out="$("$NSIT" add --fixes "npm test --watch" --text "Start the database first: docker compose up -d, then npm test" --reason "tests need Postgres on 5432")"
assert_contains "fact saved" "$out" "Remembered R1"
assert_eq "kind fact" "$(jq -r '.rules[0].kind' .claude/nsit/rules.json)" "fact"
assert_eq "source failure" "$(jq -r '.rules[0].source.type' .claude/nsit/rules.json)" "failure"
assert_eq "failed command kept" "$(jq -r '.rules[0].source.failed_command' .claude/nsit/rules.json)" "npm test"
assert_eq "failure linked" "$(jq -r '."npm test".resolved_by' "$F")" "R1"
assert_contains "in CLAUDE.md as learned" "$(cat CLAUDE.md)" "How this project really works"
out="$(before 'npm test' s6)"
assert_contains "rule shown before the command" "$(jq -r '.hookSpecificOutput.additionalContext' <<<"$out")" "Rule R1 says: Start the database first"
out="$(fail 'npm test' 'Exit code 1' s6)"
assert_contains "failing again points at the rule" "$out" "Rule R1 already says how this project does it"
out="$(printf '{"source":"startup"}' | CLAUDE_PROJECT_DIR="$P" bash "$RUN" session-start)"
assert_not_contains "explained failure not listed" "$(jq -r '.hookSpecificOutput.additionalContext' <<<"$out")" '`npm test` has failed'

rm -rf "$P"
finish
