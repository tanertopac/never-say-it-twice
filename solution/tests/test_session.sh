#!/usr/bin/env bash
# "For this session only" rules belong to the session that made them.
. "$(dirname "$0")/lib.sh"

P="$(new_project)"
cd "$P" || exit 1
mkdir -p src/legacy
A="sess-aaaa"; B="sess-bbbb"

start() {  # source, session id -> session-start output
  jq -n --arg src "$1" --arg sid "$2" '{hook_event_name: "SessionStart", source: $src, session_id: $sid}' |
    CLAUDE_PROJECT_DIR="$P" bash "$RUN" session-start
}
ctx() { jq -r '.hookSpecificOutput.additionalContext'; }
bash_call() { jq -n --arg c "$1" --arg sid "$2" --arg cwd "$P" '{tool_name: "Bash", tool_input: {command: $c}, session_id: $sid, cwd: $cwd}' | CLAUDE_PROJECT_DIR="$P" bash "$RUN" pre-tool-use; }
read_call() { jq -n --arg f "$P/$1" --arg sid "$2" --arg cwd "$P" '{tool_name: "Read", tool_input: {file_path: $f}, session_id: $sid, cwd: $cwd}' | CLAUDE_PROJECT_DIR="$P" bash "$RUN" pre-tool-use; }
prompt() { jq -n --arg p "$1" --arg sid "$2" '{prompt: $p, session_id: $sid}' | CLAUDE_PROJECT_DIR="$P" bash "$RUN" user-prompt-submit; }
state() { jq -r --arg id "$1" '.rules[] | select(.id == $id) | .status' .claude/nsit/rules.json; }

# the SessionStart hook exports the session id for nsit
envf="$(mktemp "${TMPDIR:-/tmp}/nsit-env.XXXXXX")"
jq -n --arg sid "$A" '{source: "startup", session_id: $sid}' | CLAUDE_PROJECT_DIR="$P" CLAUDE_ENV_FILE="$envf" bash "$RUN" session-start >/dev/null
assert_contains "session id exported" "$(cat "$envf")" "export NSIT_SESSION_ID=$A"
rm -f "$envf"

# session A saves session-only rules: a global one, an enforced one, a path one, a task one
export NSIT_SESSION_ID="$A"
"$NSIT" add --text "Skip the slow e2e tests today" --expires session >/dev/null                                              # R1
"$NSIT" add --text "Don't run the deploy script this session" --block-command '^make deploy' --mode block --expires session >/dev/null  # R2
"$NSIT" add --text "Only read src/legacy, no edits for now" --path src/legacy --expires session >/dev/null                  # R3
"$NSIT" add --text "Release notes stay in draft for now" --task release --expires session >/dev/null                        # R4
unset NSIT_SESSION_ID
"$NSIT" add --text "Use pnpm, not npm" >/dev/null                                                                            # R5, lasting
assert_eq "tied to session A" "$(jq -r '.rules[0].expires[0].value' .claude/nsit/rules.json)" "$A"
assert_not_contains "session rules kept out of CLAUDE.md" "$(cat CLAUDE.md)" "e2e"
assert_contains "lasting rule in CLAUDE.md" "$(cat CLAUDE.md)" "Use pnpm"
[ ! -d .claude/rules/nsit ] && ok || bad "no shared scoped file for a session rule"

# session A sees them; a new session B doesn't, and B starting doesn't end them
out="$(start resume "$A" | ctx)"
assert_contains "A sees its session rules" "$out" "Rules for this session only"
assert_contains "A sees R1" "$out" "Skip the slow e2e tests today"
out="$(start startup "$B" | ctx)"
assert_not_contains "B doesn't see A's rules" "$out" "e2e"
assert_contains "B counts only its rules" "$out" "Active now: 1 rule(s)"
for id in R1 R2 R3 R4; do assert_eq "$id survives another session starting" "$(state $id)" "active"; done

# enforcement, path and task rules apply only in session A
assert_eq "blocked in A" "$(bash_call 'make deploy' "$A" | jq -r '.hookSpecificOutput.permissionDecision')" "deny"
assert_eq "not blocked in B" "$(bash_call 'make deploy' "$B")" ""
assert_contains "path rule in A" "$(read_call src/legacy/x.js "$A")" "R3"
assert_eq "no path rule in B" "$(read_call src/legacy/x.js "$B")" ""
assert_contains "task rule in A" "$(prompt "prepare the release" "$A")" "R4"
assert_eq "no task rule in B" "$(prompt "prepare the release" "$B")" ""

# resuming A after B started: still there
out="$(start resume "$A" | ctx)"
assert_contains "A resumed after B: rules back" "$out" "Skip the slow e2e tests today"
out="$(start compact "$A" | ctx)"
assert_contains "after compaction: rules back" "$out" "Skip the slow e2e tests today"

# /clear in session A ends them; a clear in B doesn't
start clear "$B" >/dev/null
assert_eq "clear in B keeps A's rule" "$(state R1)" "active"
out="$(start clear "$A")"
for id in R1 R2 R3 R4; do assert_eq "$id ends when A is cleared" "$(state $id)" "expired"; done
assert_contains "clear reported" "$(ctx <<<"$out")" "the session it was made for has ended"
assert_eq "lasting rule untouched" "$(state R5)" "active"

# a session that is never seen again: its rules end after NSIT_SESSION_DAYS
export NSIT_SESSION_ID="sess-old"
"$NSIT" add --text "Temporary: keep debug logging on" --expires session >/dev/null                                         # R6
unset NSIT_SESSION_ID
jq '.["sess-old"] = "2026-01-01T00:00:00Z"' .claude/nsit/local/sessions.json > s && mv s .claude/nsit/local/sessions.json
start startup "$B" >/dev/null
assert_eq "abandoned session's rule ends" "$(state R6)" "expired"
export NSIT_SESSION_ID="sess-recent"
"$NSIT" add --text "Temporary: verbose builds" --expires session >/dev/null                                                 # R7
unset NSIT_SESSION_ID
start startup "$B" >/dev/null
assert_eq "recently made session rule kept" "$(state R7)" "active"

# old session rules with no session id keep the old behaviour: any fresh start ends them
"$NSIT" add --text "Old-style session rule" --expires session >/dev/null                                                    # R8
assert_eq "no id without NSIT_SESSION_ID" "$(jq -r '.rules[] | select(.id == "R8") | .expires[0].value // "none"' .claude/nsit/rules.json)" "none"
start resume "$B" >/dev/null; assert_eq "old-style survives resume" "$(state R8)" "active"
start startup "$B" >/dev/null; assert_eq "old-style ends at startup" "$(state R8)" "expired"

rm -rf "$P"
finish
