#!/usr/bin/env bash
# Extension: a command that keeps failing becomes an instruction. What ran between the failure and the
# first success is the fix; when the command keeps failing and the fix is clear, the plugin saves it.
. "$(dirname "$0")/lib.sh"

P="$(new_project)"
cd "$P" || exit 1
SK='sk'; KEY="${SK}-$(printf 'c%.0s' $(seq 1 40))"
printf 'DB_PASSWORD=%s\n' "$KEY" > .env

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
before() {  # tool, command or path, session
  if [ "$1" = Bash ]; then
    jq -n --arg c "$2" --arg sid "${3:-s1}" --arg cwd "$P" '{tool_name: "Bash", tool_input: {command: $c}, session_id: $sid, cwd: $cwd}'
  else
    jq -n --arg t "$1" --arg f "$P/$2" --arg sid "${3:-s1}" --arg cwd "$P" '{tool_name: $t, tool_input: {file_path: $f}, session_id: $sid, cwd: $cwd}'
  fi | CLAUDE_PROJECT_DIR="$P" bash "$RUN" pre-tool-use
}
F=.claude/nsit/local/failures.json
S=.claude/nsit/rules.json
ERR='Exit code 1
Error: connect ECONNREFUSED 127.0.0.1:5432'

# steps: what counts, and what doesn't
st() { jql -n -c --arg c "$1" 'include "hooks"; $c | line_steps("npm test")'; }
assert_eq "a setup step" "$(st 'docker compose up -d')" '["docker compose up -d"]'
assert_eq "chained before the command" "$(st 'docker compose up -d && npm test')" '["docker compose up -d"]'
assert_eq "npx kept as typed" "$(st 'npx prisma migrate dev')" '["npx prisma migrate dev"]'
assert_eq "lookups and probes are not steps" "$(st 'ls; cat package.json; node -v; git status; pwd')" '[]'
assert_eq "export keeps the name, not the value" "$(st "export DB_PASSWORD=$KEY")" '["export DB_PASSWORD"]'
assert_eq "assignments masked" "$(st 'make seed DB=db.local:5432')" '["make seed DB=…"]'
assert_eq "source kept" "$(st 'source .env')" '["source .env"]'

# 1. it keeps failing, and works after a setup step: saved on its own
fail 'npm test' "$ERR" s0 >/dev/null              # an earlier session
fail 'npm test' "$ERR" s1 >/dev/null
works 'ls -la' >/dev/null
works 'docker compose up -d' >/dev/null
works 'cat package.json' >/dev/null
assert_eq "steps kept, lookups not" "$(jq -c '."npm test".steps' $F)" '["docker compose up -d"]'
out="$(works 'npm test')"
assert_contains "user is told" "$(jq -r '.systemMessage' <<<"$out")" "never-say-it-twice learned from failures: R1 Before \`npm test\`, run \`docker compose up -d\`"
assert_contains "Claude is told, with the undo" "$(jq -r '.hookSpecificOutput.additionalContext' <<<"$out")" "nsit forget R1"
assert_eq "saved as a fact from a failure" "$(jq -c '.rules[0] | [.kind, .source.type, .source.failed_command]' $S)" '["fact","failure","npm test"]'
assert_eq "the instruction" "$(jq -r '.rules[0].text' $S)" 'Before `npm test`, run `docker compose up -d`'
assert_contains "why: the failures" "$(jq -r '.rules[0].reason' $S)" '`npm test` failed 2 time(s) in this project (Error: connect ECONNREFUSED 127.0.0.1:5432)'
assert_eq "why marked as a guess" "$(jq -c '.rules[0].guessed' $S)" '["reason"]'
assert_eq "who: the plugin, from the failures" "$(jq -r '.rules[0].author' $S)" "never-say-it-twice (from 2 failures of npm test)"
assert_eq "failure linked to the rule" "$(jq -r '."npm test".resolved_by' $F)" "R1"
assert_contains "in CLAUDE.md under learned facts" "$(cat CLAUDE.md)" "Before \`npm test\`, run \`docker compose up -d\`"
assert_contains "shown the next time npm test runs" "$(before Bash 'npm test' s2)" "R1"
assert_eq "not saved twice" "$(works 'npm test')" ""

# the step it needs is kept, and the command is stopped once per session until that step has run
assert_eq "needs the step" "$(jq -c '.rules[0].needs' $S)" '["docker compose"]'
o="$(before Bash 'npm test' s20)"
assert_eq "stopped in a new session" "$(jq -r '.hookSpecificOutput.permissionDecision' <<<"$o")" "deny"
assert_contains "says what to run first" "$(jq -r '.hookSpecificOutput.permissionDecisionReason' <<<"$o")" 'Run `docker compose` first; if it is already done, run the command again'
assert_contains "user sees it" "$(jq -r '.systemMessage' <<<"$o")" "R1 asks for docker compose before npm test"
assert_not_contains "only once per session" "$(before Bash 'npm test' s20)" "deny"
works 'docker compose up -d' s21 >/dev/null
assert_not_contains "not stopped once the step ran" "$(before Bash 'npm test' s21)" "deny"
assert_not_contains "not stopped when the line runs the step" "$(before Bash 'docker compose up -d && npm test' s22)" "deny"
assert_not_contains "other commands not stopped" "$(before Bash 'npm run lint' s23)" "deny"
out="$("$NSIT" add --text "x needs y" --needs "make y" 2>&1)"
assert_contains "--needs goes with --fixes" "$out" "--needs goes with --fixes"

# 2. env var given inline (value never stored)
fail 'npm run migrate' "Exit code 1
DB_PASSWORD is not set" s3 >/dev/null
fail 'npm run migrate' "Exit code 1
DB_PASSWORD is not set" s3 >/dev/null
out="$(works "DB_PASSWORD=$KEY npm run migrate" s3)"
assert_eq "how to run it" "$(jq -r '.rules[1].text' $S)" 'Run `npm run migrate` as `DB_PASSWORD=… npm run migrate` here; `npm run migrate` fails'
assert_not_contains "no secret in the store" "$(cat $S)" "$KEY"
assert_not_contains "no secret in the log" "$(cat $F)" "$KEY"
assert_not_contains "no secret in the reply" "$out" "$KEY"

# 3. a different command works instead
fail 'npm run build' "Exit code 1
npm ERR! missing script: build" s4 >/dev/null
fail 'npm run build' "Exit code 1
npm ERR! missing script: build" s4 >/dev/null
works 'pnpm run build' s4 >/dev/null
assert_eq "replacement saved" "$(jq -r '.rules[2].text' $S)" 'Use `pnpm run build`, not `npm run build`'

# 4. drafts only, not saved: first failure, an edit in between, too many steps, an existing look-alike
n() { jq '.rules | length' $S; }
fail 'make e2e' "$ERR" s5 >/dev/null
works 'docker compose up -d' s5 >/dev/null
out="$(works 'make e2e' s5)"
assert_eq "first failure: not saved" "$(n)" "3"
assert_contains "first failure: drafted for Claude" "$out" "Drafted from what you ran in between: \\\"Before \`make e2e\`, run \`docker compose up -d\`\\\""
assert_contains "draft command is ready to run" "$out" "nsit add --kind fact --source failure --fixes 'make e2e' --text 'Before \`make e2e\`, run \`docker compose up -d\`'"
assert_not_contains "first failure: no user message" "$out" "systemMessage"

fail 'cargo test' "$ERR" s6 >/dev/null; fail 'cargo test' "$ERR" s6 >/dev/null
before Edit src/lib.rs s6 >/dev/null
assert_eq "edit noted" "$(jq -r '."cargo test".edited' $F)" "true"
works 'docker compose up -d' s6 >/dev/null
out="$(works 'cargo test' s6)"
assert_eq "edited in between: not saved" "$(n)" "3"
assert_contains "edited in between: drafted" "$out" "Drafted from what you ran in between"

fail 'go test' "$ERR" s7 >/dev/null; fail 'go test' "$ERR" s7 >/dev/null
for c in 'docker compose up -d' 'make seed' 'go mod download' 'go generate'; do works "$c" s7 >/dev/null; done
out="$(works 'go test' s7)"
assert_eq "four steps: not saved" "$(n)" "3"
assert_contains "four steps: drafted with all of them" "$out" '`docker compose up -d`, `make seed`, `go mod download`, then `go generate`'

"$NSIT" add --text "Before pytest, start the database with docker compose up -d" --force >/dev/null   # R4
fail 'pytest' "$ERR" s8 >/dev/null; fail 'pytest' "$ERR" s8 >/dev/null
works 'docker compose up -d' s8 >/dev/null
out="$(works 'pytest' s8)"
assert_eq "look-alike exists: not saved again" "$(n)" "4"
assert_contains "look-alike exists: drafted" "$out" "Drafted from what you ran in between"

# 5. it just works again (flaky, or fixed by an edit): no lesson, only the old nudge
fail 'npm run lint' "Exit code 1
lint error" s9 >/dev/null; fail 'npm run lint' "Exit code 1
lint error" s9 >/dev/null
out="$(works 'npm run lint' s9)"
assert_eq "nothing to learn: not saved" "$(n)" "4"
assert_contains "nothing to learn: nudge" "$out" "failed earlier in this session"

# 6. steps start again at each failure
fail 'make deploy' "$ERR" s10 >/dev/null
works 'make clean-cache' s10 >/dev/null
fail 'make deploy' "$ERR" s10 >/dev/null
assert_eq "steps reset by a new failure" "$(jq -c '."make deploy".steps' $F)" '[]'
works 'aws sso login' s10 >/dev/null
works 'make deploy' s10 >/dev/null
assert_eq "only the step after the last failure" "$(jq -r '.rules[-1].text' $S)" 'Before `make deploy`, run `aws sso login`'

# steps of another session don't count
fail 'make docs' "$ERR" s11 >/dev/null
works 'pip install mkdocs' s12 >/dev/null
assert_eq "other session's commands not steps" "$(jq -c '."make docs".steps' $F)" '[]'

# 7. a failure hidden by a pipe ("make test 2>&1 | tail") still counts
piped() {  # command, output, session
  jq -n --arg c "$1" --arg o "$2" --arg sid "${3:-s1}" --arg cwd "$P" \
    '{hook_event_name: "PostToolUse", tool_name: "Bash", tool_input: {command: $c}, tool_response: {stdout: $o, stderr: ""}, session_id: $sid, cwd: $cwd}' |
    CLAUDE_PROJECT_DIR="$P" bash "$RUN" post-tool-use
}
out="$(piped 'make check 2>&1 | tail -20' 'Error: connect ECONNREFUSED 127.0.0.1:5432
make: *** [check] Error 1' s13)"
assert_eq "piped failure logged" "$(jq -r '."make check".count' $F)" "1"
assert_eq "its error kept" "$(jq -r '."make check".error' $F)" 'Error: connect ECONNREFUSED 127.0.0.1:5432
make: *** [check] Error 1'
assert_contains "Claude told it failed" "$out" '`make check` failed'
piped 'make check 2>&1 | tail -20' 'make: *** [check] Error 1' s13 >/dev/null
works 'make db-up' s13 >/dev/null
out="$(piped 'make check 2>&1 | tail -20' 'all checks passed' s13)"
assert_eq "piped success closes it, and the lesson is saved" "$(jq -r '.rules[-1].text' $S)" 'Before `make check`, run `make db-up`'
assert_eq "piped output that is fine is not a failure" "$(jq -r '."make check".count' $F)" "2"
piped 'grep -rn Error src | head' 'src/a.js: throw new Error("x")' s13 >/dev/null
assert_eq "a search for errors is not a failure" "$(jq -r 'has("grep")' $F)" "false"

finish
