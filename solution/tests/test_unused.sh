#!/usr/bin/env bash
# Extension: retire instructions that never matter. Learned rules retire on their own (with the undo);
# people's rules are suggested once in a while; rules that can't be observed are never judged.
. "$(dirname "$0")/lib.sh"
export NSIT_UNUSED_SESSIONS=3 NSIT_UNUSED_DAYS=30

P="$(new_project)"
cd "$P" || exit 1
mkdir -p src/legacy && echo x > src/legacy/a.js && git add -A && git commit -qm init

"$NSIT" add --text "Don't run make clean, it wipes the cache" --block-command '^make clean' >/dev/null       # R1 person, enforced
"$NSIT" add --text "Don't change the legacy checkout code" --path src/legacy >/dev/null                    # R2 person, scoped
"$NSIT" add --text "Write commit messages in English" >/dev/null                                            # R3 person, can't be observed
"$NSIT" add --kind fact --source failure --fixes "make e2e" --text "Before make e2e, run make db-up" \
  --author "never-say-it-twice (from 2 failures of make e2e)" >/dev/null                                   # R4 learned
"$NSIT" add --text "For releases, bump the version in package.json first" --task release >/dev/null       # R5 person, task
"$NSIT" add --kind fact --source failure --fixes "make docs" --text "Before make docs, run make deps" \
  --author "never-say-it-twice (from 3 failures of make docs)" >/dev/null                                  # R6 learned

start() { jq -n --arg sid "$1" --arg src "${2:-startup}" --arg cwd "$P" '{session_id: $sid, source: $src, cwd: $cwd}' |
  CLAUDE_PROJECT_DIR="$P" bash "$RUN" session-start; }
before() {  # tool, command or path, session
  if [ "$1" = Bash ]; then jq -n --arg c "$2" --arg sid "$3" --arg cwd "$P" '{tool_name: "Bash", tool_input: {command: $c}, session_id: $sid, cwd: $cwd}'
  else jq -n --arg t "$1" --arg f "$P/$2" --arg sid "$3" --arg cwd "$P" '{tool_name: $t, tool_input: {file_path: $f}, session_id: $sid, cwd: $cwd}'
  fi | CLAUDE_PROJECT_DIR="$P" bash "$RUN" pre-tool-use; }
prompt() { jq -n --arg p "$1" --arg sid "$2" --arg cwd "$P" '{prompt: $p, session_id: $sid, cwd: $cwd}' |
  CLAUDE_PROJECT_DIR="$P" bash "$RUN" user-prompt-submit; }
U=.claude/nsit/local/usage.json
S=.claude/nsit/rules.json
backdate() { jq --arg d "$(date -u -v-40d +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d '40 days ago' +%Y-%m-%dT%H:%M:%SZ)" \
  '.rules |= map_values(.last = $d)' $U > $U.t && mv $U.t $U; }

# the clock starts for every active rule the first time this machine sees it
start s1 >/dev/null
assert_eq "a session counted" "$(jq '.sessions' $U)" "1"
assert_eq "every rule has a clock" "$(jq -c '.rules | keys' $U)" '["R1","R2","R3","R4","R5","R6"]'
start s1 resume >/dev/null
assert_eq "a resume is not a new session" "$(jq '.sessions' $U)" "1"
backdate

# what counts as mattering
start s2 >/dev/null
before Bash 'make clean' s2 >/dev/null
assert_eq "enforced rule that fired" "$(jq '.rules.R1.count' $U)" "1"
prompt "Let's prepare the release" s2 >/dev/null
assert_eq "task rule shown" "$(jq '.rules.R5.count' $U)" "1"
before Bash 'make docs' s2 >/dev/null
assert_eq "learned rule whose command ran" "$(jq '.rules.R6.count' $U)" "1"
assert_eq "nothing else marked" "$(jq -c '[.rules.R2.count, .rules.R3.count, .rules.R4.count]' $U)" "[0,0,0]"

# two more sessions, nothing else used: 3 sessions since the clock started
start s3 >/dev/null
o="$(start s4)"
ctx="$(jq -r '.hookSpecificOutput.additionalContext' <<<"$o")"
msg="$(jq -r '.systemMessage' <<<"$o")"
assert_eq "learned rule retired on its own" "$(jq -r '.rules[] | select(.id == "R4") | .status' $S)" "retired"
assert_contains "why it was retired" "$(jq -r '.rules[] | select(.id == "R4") | .status_reason' $S)" "never mattered: its command hasn't run in 3 sessions over 40 days"
assert_contains "user told, with the restore" "$msg" "R4 retired (never mattered in 3 sessions), nsit restore R4 brings it back"
assert_contains "Claude told, with the restore" "$ctx" "To bring it back: nsit restore R4"
assert_not_contains "retired rule out of CLAUDE.md" "$(cat CLAUDE.md)" "make db-up"
assert_contains "person's rule suggested" "$ctx" "R2 hasn't mattered in 3 sessions over 40 days here"
assert_contains "ask, don't retire" "$ctx" "Don't retire it without their yes."
assert_eq "person's rule not retired" "$(jq -r '.rules[] | select(.id == "R2") | .status' $S)" "active"
assert_contains "user sees the suggestion" "$msg" "unused for a long time: R2"
assert_not_contains "rule that can't be observed is never judged" "$ctx" "R3"
assert_not_contains "used rules left alone" "$ctx" "R1 hasn't"
assert_eq "learned rule that mattered stays" "$(jq -r '.rules[] | select(.id == "R6") | .status' $S)" "active"

# a suggestion isn't repeated every session
o="$(start s5)"
assert_not_contains "not suggested again right away" "$(jq -r '.hookSpecificOutput.additionalContext' <<<"$o")" "R2 hasn't mattered"
assert_contains "tidy still lists it" "$("$NSIT" tidy)" "R2: Don't change the legacy checkout code"

# keep: the clock starts over
out="$("$NSIT" keep R2)"
assert_contains "keep explained" "$out" "Keeping R2"
assert_not_contains "kept rule not listed" "$("$NSIT" tidy)" "R2:"
assert_contains "keep needs an active rule" "$("$NSIT" keep R4 2>&1)" "no active rule R4"

# restore: back, with its clock reset
out="$("$NSIT" restore R4)"
assert_contains "restored" "$out" "Restored R4: Before make e2e, run make db-up"
assert_eq "active again" "$(jq -r '.rules[] | select(.id == "R4") | .status' $S)" "active"
assert_contains "history kept" "$(jq -c '.rules[] | select(.id == "R4") | .history' $S)" '"event":"restored"'
assert_contains "back in CLAUDE.md" "$(cat CLAUDE.md)" "make db-up"
o="$(start s7)"
assert_eq "not retired again at once" "$(jq -r '.rules[] | select(.id == "R4") | .status' $S)" "active"
assert_contains "only retired rules can be restored" "$("$NSIT" restore R1 2>&1)" "isn't retired"

# a scoped rule shown for a file mattered
backdate
start s8 >/dev/null
before Read src/legacy/a.js s8 >/dev/null
assert_eq "scoped rule shown for a file" "$(jq '.rules.R2.count' $U)" "1"

# session rules end with their session; they are not judged by use
NSIT_SESSION_ID=s9 "$NSIT" add --text "Don't touch src/legacy today" --path src/legacy --expires session >/dev/null
assert_eq "session rule not judged" "$(jql -c --slurpfile u $U --argjson now "$(date -u +%s)" 'include "usage"; [unused_rules($u[0] | .rules.R7 = {last: "2020-01-01T00:00:00Z", at_session: 0}; $now; 3; 30)[].id] | index("R7")' $S)" "null"

finish
