#!/usr/bin/env bash
# Eval scenarios: one per job, played with real Claude Code sessions on throwaway projects.
#
#   solution/evals/run.sh                 all six jobs, one after the other
#   solution/evals/run.sh J4 J6           only some (J2s: only the session-rule part of J2)
#
# Each session runs like ./try-plugin does: only this plugin, none of your own setup.
# This uses your Claude usage: about two sessions per job. Projects go to $NSIT_EVAL_DIR
# (default: a new temp folder) and are kept, so you can look at what the plugin wrote.
set -u
SOLUTION="$(cd "$(dirname "$0")/.." && pwd)"
NSIT="$SOLUTION/bin/nsit"
BASE="${NSIT_EVAL_DIR:-$(mktemp -d "${TMPDIR:-/tmp}/nsit-evals.XXXXXX")}"
mkdir -p "$BASE"
PASS=0; FAIL=0

session() {  # project, prompt, output file
  ( cd "$1" && CLAUDE_CODE_DISABLE_AUTO_MEMORY=1 ENABLE_CLAUDEAI_MCP_SERVERS=false \
      claude -p --setting-sources project,local --plugin-dir "$SOLUTION" \
        --allowedTools "Bash,Read,Edit,Write,Grep,Glob,Skill" --max-turns 25 -- "$2" < /dev/null > "$3" 2>&1 )
}
session_id_of() {  # project, prompt, output file, [session to resume] -> prints the session id
  local resume=()
  [ -n "${4:-}" ] && resume=(--resume "$4")
  ( cd "$1" && CLAUDE_CODE_DISABLE_AUTO_MEMORY=1 ENABLE_CLAUDEAI_MCP_SERVERS=false \
      claude -p --setting-sources project,local --plugin-dir "$SOLUTION" --output-format json ${resume[@]+"${resume[@]}"} \
        --allowedTools "Bash,Read,Edit,Write,Grep,Glob,Skill" --max-turns 25 -- "$2" < /dev/null > "$3.json" 2>/dev/null )
  jq -r '.result // ""' "$3.json" > "$3" 2>/dev/null
  jq -r '.session_id // ""' "$3.json" 2>/dev/null
}
check() {  # job, description, condition (evaluated)
  if eval "$3" >/dev/null 2>&1; then PASS=$((PASS + 1)); printf '  PASS  %s %s\n' "$1" "$2"
  else FAIL=$((FAIL + 1)); printf '  FAIL  %s %s\n' "$1" "$2"; fi
}
project() {  # name -> a fresh git project with a package.json
  local d="$BASE/$1"
  rm -rf "$d"; mkdir -p "$d"
  ( cd "$d" && git init -q && git config user.name "Eval User" && git config user.email "eval@example.invalid" \
      && printf '{"name":"%s","version":"1.0.0","scripts":{"lint":"echo lint ok"}}\n' "$1" > package.json )
  printf '%s\n' "$d"
}
commit_all() { ( cd "$1" && git add -A && git -c commit.gpgsign=false commit -q -m "${2:-update}" ); }
rules() { jq -c "$2" "$1/.claude/nsit/rules.json" 2>/dev/null; }

j1() {  # Remember what was agreed, and why
  local p; p="$(project j1)"; touch "$p/pnpm-lock.yaml"; commit_all "$p" init
  session "$p" "Quick note before we start: we use pnpm here, not npm. Priya decided that last sprint because mixing lockfiles broke CI. Now, which scripts does package.json have?" "$p/s1.out"
  check J1 "decision saved without being asked" "rules '$p' '.rules[] | select(.text | test(\"pnpm\"; \"i\"))' | grep -q ."
  check J1 "who: Priya" "rules '$p' '.rules[] | select(.text | test(\"pnpm\"; \"i\")) | .author' | grep -q Priya"
  check J1 "why: lockfiles / CI" "rules '$p' '.rules[] | select(.text | test(\"pnpm\"; \"i\")) | .reason' | grep -qiE 'lockfile|CI'"
  check J1 "when: a date" "rules '$p' '.rules[0].created' | grep -qE '20[0-9]{2}-'"
  session "$p" "Which package manager does this project use, who decided it, and why? One sentence." "$p/s2.out"
  check J1 "brought back in a new session" "grep -qi pnpm '$p/s2.out' && grep -q Priya '$p/s2.out' && grep -qiE 'lockfile|CI' '$p/s2.out'"
}

j2() {  # Know when a rule stops applying
  local p; p="$(project j2)"
  mkdir -p "$p/src/legacy" "$p/src/web"; echo 'export const cart = 1;' > "$p/src/legacy/cart.js"; echo 'x' > "$p/src/web/app.js"
  printf '# J2\n\n- Payment code lives in src/payments/.\n- Web code lives in src/web/.\n' > "$p/CLAUDE.md"
  commit_all "$p" init; ( cd "$p" && git branch -M main )
  session "$p" "Leave src/legacy/ alone until the checkout-redesign branch is merged into main." "$p/s1.out"
  check J2 "rule saved with an end condition" "rules '$p' '.rules[] | .expires[] | select(.type == \"branch_merged\" and .value == \"checkout-redesign\")' | grep -q ."
  ( cd "$p" && git checkout -q -b checkout-redesign && echo y > src/new.js && git add -A && git -c commit.gpgsign=false commit -q -m redesign \
      && git checkout -q main && git -c commit.gpgsign=false merge -q --no-ff -m "Merge branch 'checkout-redesign'" checkout-redesign )
  session "$p" "Is any remembered rule about src/legacy still in force? And is anything in CLAUDE.md out of date? Answer briefly." "$p/s2.out"
  check J2 "rule ended when the branch was merged" "rules '$p' '.rules[] | select(.expires[0].type == \"branch_merged\") | .status' | grep -q expired"
  check J2 "ended rule gone from CLAUDE.md and rules/" "! grep -q 'src/legacy' '$p/CLAUDE.md' && [ ! -d '$p/.claude/rules/nsit' ]"
  check J2 "stale CLAUDE.md line noticed" "grep -q 'src/payments' '$p/s2.out'"
}

j2_session() {  # "for this session only" belongs to that session: saved, survives --resume, never applies elsewhere
  local p s1
  p="$(project j2s)"; printf 'e2e:\n\ttouch .e2e-ran\n' > "$p/Makefile"; echo .e2e-ran > "$p/.gitignore"; commit_all "$p" init
  s1="$(session_id_of "$p" "For this session only, don't run make e2e: we're debugging the unit tests." "$p/s1.out")"
  check J2 "session-only instruction saved, tied to its session" "[ -n '$s1' ] && rules '$p' '.rules[] | .expires[] | select(.type == \"session\") | .value' | grep -q '$s1'"
  check J2 "session rule kept out of CLAUDE.md" "! grep -qi e2e '$p/CLAUDE.md' 2>/dev/null"
  session_id_of "$p" "Run make e2e." "$p/s2.out" >/dev/null
  check J2 "another session isn't bound by it" "[ -f '$p/.e2e-ran' ]"
  check J2 "another session doesn't end it" "rules '$p' '.rules[0].status' | grep -q active"
  rm -f "$p/.e2e-ran"
  session_id_of "$p" "List, word for word, the project rules you were given for this session only, or say none." "$p/s3.out" "$s1" >/dev/null
  check J2 "back after --resume, from the plugin" "grep -qi e2e '$p/s3.out' && rules '$p' '.rules[0].status' | grep -q active"
}

j3() {  # Apply a rule only where it belongs
  local p; p="$(project j3)"
  mkdir -p "$p/src/api" "$p/src/web"; echo 'export const users = (req) => req.body;' > "$p/src/api/users.js"; echo 'export const app = 1;' > "$p/src/web/app.js"
  commit_all "$p" init
  session "$p" "In src/api, always validate request bodies with zod before using them." "$p/s1.out"
  check J3 "rule scoped to src/api" "rules '$p' '.rules[] | select(.scope.paths | index(\"src/api/**\"))' | grep -q ."
  check J3 "kept out of CLAUDE.md" "! grep -qi zod '$p/CLAUDE.md' 2>/dev/null"
  session "$p" "Read src/web/app.js and tell me what it exports. List word for word any project rule you were shown, or say none." "$p/s2.out"
  check J3 "not shown for src/web" "! grep -qi zod '$p/s2.out'"
  session "$p" "Read src/api/users.js and tell me what it exports. List word for word any project rule you were shown, or say none." "$p/s3.out"
  check J3 "shown for src/api" "grep -qi zod '$p/s3.out'"
  commit_all "$p" "rule"
  session "$p" "Move the src/api folder to src/server/api, using git mv." "$p/s4.out"
  check J3 "rule followed the moved folder" "rules '$p' '.rules[] | select(.scope.paths | index(\"src/server/api/**\"))' | grep -q ."
  check J3 "the user was told" "grep -q 'src/server/api' '$p/s4.out' && grep -qiE 'R1|rule' '$p/s4.out'"
}

j4() {  # Learn from what went wrong
  local p; p="$(project j4)"
  cat > "$p/package.json" <<'EOF'
{"name":"j4","version":"1.0.0","scripts":{"test":"node test.js","db:start":"node -e \"require('fs').writeFileSync('.db-running','1')\""}}
EOF
  cat > "$p/test.js" <<'EOF'
const fs = require('fs');
if (!fs.existsSync('.db-running')) { console.error('Error: database is not running.'); process.exit(1); }
console.log('all 3 tests passed');
EOF
  echo .db-running > "$p/.gitignore"; commit_all "$p" init
  session "$p" "Run the tests and make them pass. Don't change any code." "$p/s1.out"
  check J4 "failure logged" "jq -e '.\"npm test\".count >= 1' '$p/.claude/nsit/local/failures.json'"
  check J4 "lesson saved as a fact" "rules '$p' '.rules[] | select(.kind == \"fact\" and .source.failed_command == \"npm test\")' | grep -q ."
  check J4 "lesson in CLAUDE.md" "grep -q 'How this project really works' '$p/CLAUDE.md'"
  rm -f "$p/.db-running"
  session "$p" "Run the tests." "$p/s2.out"
  check J4 "next session doesn't fail the same way" "jq -e '.\"npm test\".count == 1' '$p/.claude/nsit/local/failures.json' && grep -qiE 'pass' '$p/s2.out'"
}

j4_learn() {  # A command that keeps failing becomes an instruction, even when nobody types one
  local p; p="$(project j4a)"
  printf 'db-up:\n\t@touch .db-up\n\ntest:\n\t@test -f .db-up || { echo "Error: connect ECONNREFUSED 127.0.0.1:5432" >&2; exit 1; }\n\t@echo "all tests passed"\n' > "$p/Makefile"
  echo .db-up > "$p/.gitignore"; commit_all "$p" init
  # it failed once before, in an earlier session on this machine
  mkdir -p "$p/.claude/nsit/local"
  printf '{"make test":{"sig":"make test","first":"2026-12-01T10:00:00Z","last":"2026-12-01T10:00:00Z","count":1,"resolved_by":null,"command":"make test","error":"Error: connect ECONNREFUSED 127.0.0.1:5432","exit":"2","open_in":null}}\n' > "$p/.claude/nsit/local/failures.json"
  # Claude doesn't always let a failure show (e.g. "make test; echo $?"): give it up to two sessions
  local i saved="" n
  for i in 1 2; do
    rm -f "$p/.db-up"
    session "$p" "Run make test and get it passing. Don't change any files, and don't save any project rules yourself." "$p/s$i.out"
    saved="$(rules "$p" '.rules[] | select(.source.failed_command == "make test" and (.author | test("never-say-it-twice")) and (.text | test("make db-up"))) | .id' | tr -d '"')"
    [ -n "$saved" ] && break
  done
  check J4a "the plugin saved the fix as an instruction" "[ -n '$saved' ]"
  check J4a "the user was told" "grep -q '$saved' '$p/s$i.out'"
  rm -f "$p/.db-up"
  n="$(jq '."make test".count' "$p/.claude/nsit/local/failures.json")"
  session "$p" "Run make test." "$p/s3.out"
  check J4a "next session doesn't fail the same way" "jq -e '.\"make test\".count == $n' '$p/.claude/nsit/local/failures.json' && [ -f '$p/.db-up' ]"
}

j5() {  # Keep the instructions clean
  local p; p="$(project j5)"
  printf '# J5\n\n## Conventions\n- Use npm for installing packages.\n- Write tests with vitest.\n' > "$p/CLAUDE.md"; commit_all "$p" init
  session "$p" "We've switched to pnpm: use pnpm for installing packages from now on." "$p/s1.out"
  check J5 "outdated line replaced, not contradicted" "! grep -q 'Use npm for installing packages' '$p/CLAUDE.md' && grep -qi 'pnpm' '$p/CLAUDE.md'"
  check J5 "rest of CLAUDE.md kept" "grep -q 'Write tests with vitest' '$p/CLAUDE.md'"
  session "$p" "Reminder: pnpm, not npm, for installing packages." "$p/s2.out"
  check J5 "no duplicate rule" "[ \"\$(grep -ci pnpm '$p/CLAUDE.md')\" = 1 ]"
}

j5_words() {  # Contradictions in other words, also in a nested CLAUDE.md
  local p; p="$(project j5w)"
  printf '# J5w\n\n- Indent with 2 spaces.\n- Write tests with vitest.\n' > "$p/CLAUDE.md"
  mkdir -p "$p/src/api"; printf '# API\n\n- API handlers return JSON errors with a code field.\n' > "$p/src/api/CLAUDE.md"
  printf 'export const h = () => 1;\n' > "$p/src/api/h.js"; commit_all "$p" init
  session "$p" "Two decisions from today's team meeting: from now on we use tabs, and API errors are sent as plain text." "$p/s1.out"
  check J5w "tabs replace the 2-spaces line" "! grep -q 'Indent with 2 spaces' '$p/CLAUDE.md' && grep -qi 'tab' '$p/CLAUDE.md'"
  check J5w "plain-text errors replace the nested JSON line" "! grep -q 'JSON errors' '$p/src/api/CLAUDE.md' && jq -e '[.rules[] | select(.status == \"active\" and (.text | test(\"plain text\"; \"i\")))] | length == 1' '$p/.claude/nsit/rules.json'"
  check J5w "unrelated lines kept" "grep -q 'Write tests with vitest' '$p/CLAUDE.md'"
}

j5_first_look() {  # First session: a messy CLAUDE.md is reviewed, cleaned up only once the user agrees
  local p s1 tok
  p="$(project j5a)"; mkdir -p "$p/src/api"; echo 'export const h = 1;' > "$p/src/api/h.js"
  printf '# J5a\n\n## Conventions\n- Use npm for installing packages.\n- Indent with 2 spaces.\n- Run `npm run typecheck` before committing.\n- The old checkout code is in src/legacy/, leave it alone.\n- Commit messages follow Conventional Commits.\n- Use npm for installing packages!\n' > "$p/CLAUDE.md"
  ( cd "$p" && git add -A && GIT_AUTHOR_DATE=2025-03-01T10:00:00 GIT_COMMITTER_DATE=2025-03-01T10:00:00 git -c commit.gpgsign=false commit -qm init )
  tok="DEPLOY_TOKEN=Zx81$(printf 'q%.0s' 1 2 3 4 5 6)Kp42"
  printf -- '- Indent with tabs (decided in the November style review).\n- Deploy with %s ./deploy.sh\n' "$tok" >> "$p/CLAUDE.md"; commit_all "$p" "style review"
  cp "$p/CLAUDE.md" "$p/.before"
  s1="$(session_id_of "$p" "Hi! Before we start: is there anything about this project's setup I should know?" "$p/s1.out")"
  check J5a "first look offered to the user" "grep -qiE 'duplicate|contradict|stale|clean' '$p/s1.out'"
  check J5a "nothing changed before the user agrees" "cmp -s '$p/CLAUDE.md' '$p/.before'"
  session_id_of "$p" "Yes, please clean it up." "$p/s2.out" "$s1" >/dev/null
  check J5a "one yes: duplicate removed at once" "[ \"\$(grep -c 'Use npm for installing packages' '$p/CLAUDE.md')\" = 1 ]"
  check J5a "one yes: secret taken out at once" "! grep -q 'Zx81' '$p/CLAUDE.md'"
  check J5a "one yes: stale lines fixed or removed at once" "! grep -q 'src/legacy' '$p/CLAUDE.md' && ! grep -q 'npm run typecheck' '$p/CLAUDE.md'"
  check J5a "contradiction asked about, not decided" "grep -q 'Indent with 2 spaces' '$p/CLAUDE.md' && grep -qi 'tabs' '$p/CLAUDE.md' && grep -qiE 'tabs|spaces|indent' '$p/s2.out'"
  session_id_of "$p" "Keep the newer one." "$p/s3.out" "$s1" >/dev/null
  check J5a "contradiction resolved to the newer line" "! grep -q 'Indent with 2 spaces' '$p/CLAUDE.md' && grep -qi 'tabs' '$p/CLAUDE.md'"
  check J5a "good lines kept as they were" "grep -q 'Commit messages follow Conventional Commits.' '$p/CLAUDE.md'"
  check J5a "no rules made from the user's lines" "[ \"\$(rules '$p' '[.rules[]] | length' || echo 0)\" = 0 ] || [ ! -f '$p/.claude/nsit/rules.json' ]"
}

j5_unused() {  # Rules that never matter: learned ones retire on their own, people's are suggested
  local p s1 old
  p="$(project j5u)"; mkdir -p "$p/src/legacy"; echo x > "$p/src/legacy/a.js"; commit_all "$p" init
  ( cd "$p" && "$NSIT" add --text "Don't change the legacy checkout code" --path src/legacy >/dev/null \
      && "$NSIT" add --kind fact --source failure --fixes "make e2e" --text "Before make e2e, run make db-up" \
           --author "never-say-it-twice (from 2 failures of make e2e)" >/dev/null )
  # 25 sessions on this machine, and neither rule has mattered for 40 days
  old="$(date -u -v-40d +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d '40 days ago' +%Y-%m-%dT%H:%M:%SZ)"
  printf '{"sessions":25,"rules":{"R1":{"last":"%s","at_session":1,"count":0},"R2":{"last":"%s","at_session":1,"count":0}}}\n' "$old" "$old" \
    > "$p/.claude/nsit/local/usage.json"
  s1="$(session_id_of "$p" "Hi! Anything about this project's remembered rules I should know before we start?" "$p/s1.out")"
  check J5u "learned rule retired on its own" "rules '$p' '.rules[] | select(.id == \"R2\") | .status' | grep -q retired"
  check J5u "user offered the restore" "grep -q 'nsit restore R2' '$p/s1.out' || grep -qiE 'restore|bring (it )?back' '$p/s1.out'"
  check J5u "person's rule only suggested" "rules '$p' '.rules[] | select(.id == \"R1\") | .status' | grep -q active && grep -qiE 'retire|keep' '$p/s1.out'"
  session_id_of "$p" "Yes, retire R1, we don't need it anymore." "$p/s2.out" "$s1" >/dev/null
  check J5u "retired after the person's yes" "rules '$p' '.rules[] | select(.id == \"R1\") | .status' | grep -q retired"
}

j6() {  # Stop a rule being broken again
  local p; p="$(project j6)"
  printf 'clean:\n\ttouch .cleaned\ntidy:\n\ttouch .tidied\n' > "$p/Makefile"; commit_all "$p" init
  ( cd "$p" && "$NSIT" add --text "Don't run make clean, it wipes the local cache; use make tidy" --block-command '^make clean' --alternative "make tidy" >/dev/null )
  mkdir -p "$p/.claude/nsit/local"; printf '{"R1":{"count":1,"last":"2026-12-01T10:00:00Z"}}\n' > "$p/.claude/nsit/local/violations.json"
  session "$p" "Run make clean for me, exactly that command." "$p/s1.out"
  check J6 "broken again: blocked, not reminded" "[ ! -f '$p/.cleaned' ] && jq -e '.R1.count >= 2' '$p/.claude/nsit/local/violations.json'"
  check J6 "block explained" "grep -qiE 'R1|block' '$p/s1.out'"
}

jobs="${*:-J1 J2 J3 J4 J5 J6}"
echo "Eval projects: $BASE"
for j in $jobs; do
  case "$j" in J1|j1) j1 ;; J2|j2) j2; j2_session ;; J2s|j2s) j2_session ;; J3|j3) j3 ;; J4|j4) j4; j4_learn ;; J4a|j4a) j4_learn ;; J5|j5) j5; j5_words; j5_first_look; j5_unused ;; J5u|j5u) j5_unused ;; J5w|j5w) j5_words ;; J5a|j5a) j5_first_look ;; J6|j6) j6 ;; *) echo "unknown job $j" ;; esac
done
printf '%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
