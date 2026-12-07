# hooks.jq: what each hook tells Claude Code. jq 1.6+.
include "match";
include "render";
include "store";

# SessionStart

def _protocol($cli; $root):
  "When the user states a decision, convention, constraint or correction, even in passing (\"from now on...\", \"always/never...\", \"don't...\", \"we use X because...\", \"leave X alone until...\"), save it right away with the remember skill, without asking first, and show the user the announcement nsit prints. "
  + "Save session-only instructions too, with --expires session: they're tied to this session, survive compaction and resume, and stay out of CLAUDE.md. "
  + "Scope a rule to where it applies (a folder, a task, or a moment before a command) so it stays out of CLAUDE.md otherwise. "
  + "After a failed command, once you find how the project really works, save it as a fact with --fixes \"<failed command>\". "
  + "If the user says \"forget R7\", run `nsit forget R7`. To change a rule, save the corrected one with `--supersedes R7`; to update a hand-written line in any CLAUDE.md or .claude/rules file, use `--supersedes <file>:<line>`. Before saving, check that the new rule doesn't contradict one you already have, even in other words; if nsit lists related rules after saving, replace the one it overrides with `nsit supersede <new> <old>`. "
  + "Never put secret values (keys, tokens, passwords, .env values) into a rule: describe them instead. "
  + "`nsit` is on your PATH; if it isn't found, use \"\($cli)\". The project root is \($root).";

# What changed since the last session: {ended, stale, docs} from nsit_check -> plain lines, or "".
def moved_line: "\(.id) now applies to \(.paths | join(", ")): \(.from)/ was moved to \(.to)/. The rule: \(.text | sub("[.]+$"; ""))";

def notes_text:
  [ (.moved[]? | "- " + moved_line + "."),
    (.ended[]? | "- \(.id) has ended (\(.why)): \(.text | sub("[.]+$"; "")). It is no longer in CLAUDE.md and no longer enforced."),
    (.stale[]? | "- \(.id) may be stale: \(.missing | join(", ")) no longer exists. The rule: \(.text | sub("[.]+$"; ""))."),
    (.failures[]? | "- `\(.sig)` has failed \(.count) times here (last on \(.last): \(.error)), and no rule explains it yet."),
    (.docs[]? | "- \(.file) line \(.line) may be stale: it mentions "
        + (if .kind == "script" then "the \(.token) script, which package.json no longer has"
           elif .kind == "make" then "make \(.token), which the Makefile no longer has"
           elif .kind == "import" then "an import of \(.token), which doesn't exist"
           else "\(.token), which no longer exists" end) + "."),
    (.retired[]? | "- \(.id) was retired on its own: \(.text | sub("[.]+$"; "")). It was learned from failures and never mattered since: its command hasn't run in \(.sessions) sessions over \(.days) days here. To bring it back: nsit restore \(.id)"),
    (.unused[]? | "- \(.id) hasn't mattered in \(.sessions) sessions over \(.days) days here (it never fired and was never shown): \(.text | sub("[.]+$"; ""))."),
    (.first_look | select(. != null and .count > 0)
      | "- First look at this project's hand-written instructions (CLAUDE.md, .claude/rules): "
        + ([ (if .lookalike > 0 then "\(.lookalike) look-alike pair(s)" else empty end),
             (if .related > 0 then "\(.related) pair(s) on the same subject that may contradict" else empty end),
             (if .secrets > 0 then "\(.secrets) line(s) that look like a secret" else empty end),
             (if .scoped > 0 then "\(.scoped) line(s) about one folder only" else empty end) ] | join(", "))
        + (if (.stale // 0) > 0 then ", and the stale lines above" else "" end) + ".") ]
  | join("\n");

def _notes_advice($n):
  [ (if (($n.moved // []) | length) > 0 then "Tell the user in one line which rules followed a moved folder; if that's wrong they can say \"forget <id>\" or tell you the right place." else empty end),
    (if (($n.ended // []) | length) > 0 then "Tell the user in one line which rules ended and why." else empty end),
    (if (($n.stale // []) | length) > 0 then "For a stale rule, ask the user whether to update it (save the corrected rule with --supersedes <id>) or forget it (nsit forget <id>)." else empty end),
    (if (($n.failures // []) | length) > 0 then "For a command that keeps failing, find out how this project runs it before using it, and save that as a fact (nsit add --kind fact --source failure --fixes \"<command>\" ...)." else empty end),
    (if (($n.retired // []) | length) > 0 then "Tell the user in one line which learned rule was retired and that `nsit restore <id>` brings it back if it is still needed." else empty end),
    (if (($n.unused // []) | length) > 0 then "For a rule that hasn't mattered in a long time, ask the user once whether to retire it (nsit forget <id> --reason \"never mattered\") or keep it (nsit keep <id>). Don't retire it without their yes." else empty end),
    (if (($n.first_look.count // 0) > 0) then "This is the first session with never-say-it-twice in this project. Tell the user in one or two lines what the first look found, and offer to clean up their instruction files. If they agree, follow the never-say-it-twice audit skill (`nsit audit` lists the findings): fix the clear problems right away, and ask only about real choices. Change nothing in those files unless the user agrees, and don't turn their lines into remembered rules."
     elif (($n.docs // []) | length) > 0 then "For a stale CLAUDE.md line, point it out and offer to correct or remove that line; change it only if the user agrees." else empty end) ]
  | join(" ");

def session_start_output($s; $root; $cli; $notes):
  .session_id as $sid
  | [$s.rules[]? | select(.status == "active" and in_session($sid))] as $act
  | [$act[] | select(session_of != null)] as $mine
  | ($act | map(select(is_global)) | length) as $global
  | ($act | map(select(((.scope.paths // []) | length) > 0)) | length) as $scoped
  | ($act | map(select(.enforce != null)) | length) as $enforced
  | [$act[] | select(((.scope.tasks // []) | length) > 0) | "\(.scope.tasks | join("/")) (\(.id))"] as $tasks
  | ($s | similar_pairs) as $pairs
  | ($notes | notes_text) as $nt
  | {
      hookSpecificOutput: {
        hookEventName: "SessionStart",
        additionalContext: (
          "never-say-it-twice gives this project a memory. Remembered rules are kept in .claude/nsit/rules.json: "
          + "global ones appear in CLAUDE.md under \"Remembered project rules\", path-scoped ones in .claude/rules/nsit/ and shown to you the first time you read or change a matching file, "
          + "task and moment rules are shown when that task comes up or a matching command runs, and enforced ones are checked before tool calls. "
          + (if ($act | length) == 0 then "No rules are remembered yet. "
             else "Active now: \($act | length) rule(s): \($global) global, \($scoped) path-scoped, \($enforced) enforced. " end)
          + (if ($tasks | length) > 0 then "Task rules: \($tasks | join(", ")). " else "" end)
          + (if ($mine | length) > 0 then "\n\nRules for this session only (kept out of CLAUDE.md; other sessions don't see them):\n" + ([$mine[] | rule_line] | join("\n")) else "" end)
          + (if $nt != "" then "\n\n" + (if $notes.first_look then "Found at session start:\n" else "Since the last session:\n" end) + $nt + "\n" + _notes_advice($notes) else "" end)
          + (if ($pairs | length) > 0 then "\n\nThese rules look alike (duplicates, or one contradicting the other): "
               + ([$pairs[] | "\(.a) and \(.b)"] | join("; "))
               + ". When it fits the conversation, ask the user which wording to keep, then save it once with --supersedes for the others (run nsit tidy to see them)." else "" end)
          + "\n\n" + _protocol($cli; $root))
      }
    }
  + ( [ (if ($act | length) > 0 then "\($act | length) remembered rule(s) active" else empty end),
        (($notes.moved // [])[] | "\(.id) followed \(.from) -> \(.to)"),
        (($notes.ended // [])[] | "\(.id) ended (\(.why))"),
        (if (($notes.stale // []) | length) > 0 then "may be stale: " + ([$notes.stale[].id] | join(", ")) else empty end),
        (if (($notes.docs // []) | length) > 0 then "\($notes.docs | length) CLAUDE.md line(s) may be stale" else empty end),
        (($notes.retired // [])[] | "\(.id) retired (never mattered in \(.sessions) sessions), nsit restore \(.id) brings it back"),
        (if (($notes.unused // []) | length) > 0 then "unused for a long time: " + ([$notes.unused[].id] | join(", ")) else empty end),
        (if (($notes.first_look.count // 0) > 0) then "first look at your CLAUDE.md: \($notes.first_look.count) possible issue(s), run /never-say-it-twice:audit to review" else empty end),
        (if (($notes.failures // []) | length) > 0 then "\($notes.failures | length) command(s) keep failing" else empty end) ] as $m
      | if ($m | length) > 0 then {systemMessage: ("never-say-it-twice: " + ($m | join(" · ")))} else {} end );

# PreToolUse

def _who: "\(.author // "the user") on \((.created // "")[:10])";
def _why: if .reason then "; why: \(.reason | sub("[.]+$"; ""))" else "" end;
def _instead: if .enforce.alternative then " Instead: \(.enforce.alternative | sub("[.]+$"; ""))." else "" end;
def _text: .text | sub("[.]+$"; "");

def deny_text:
  "Blocked by project rule \(.id): \(_text) (set by \(_who)\(_why))."
  + _instead
  + (if .enforce.mode == "escalate" then " It has been broken \(._n) time(s) before, so it is now blocked." else "" end)
  + " If it no longer applies, ask the user; they can say \"forget \(.id)\".";

def remind_text:
  "Project rule \(.id): \(_text) (set by \(_who)\(_why)). This action breaks it."
  + _instead
  + (if .enforce.mode == "escalate" then " It is let through this once; the next time it will be blocked." else "" end);

# Failures (J4)

# The last $n characters, safe for multi-byte text in jq 1.6.
def _clip($n): explode | if length > $n then ([8230] + .[-$n:]) else . end | implode;
def _err: (.error // "") | sub("^Exit code [0-9?]+\\s*"; "") | sub("\\s+$"; "") | _clip(400);
def _first_line: split("\n") | map(select(test("\\S"))) | (.[0] // "") | _clip(160);
def _active_rule($s; $id): if $id == null then null else first($s.rules[]? | select(.id == $id and .status == "active")) // null end;
def _save_hint($sig): "nsit add --kind fact --source failure --fixes \"\($sig)\" --text \"...\" --reason \"...\"";

# PostToolUseFailure. Output: {record: {sig, command, error, exit, session} or null, out}
def post_tool_failure($f; $s):
  . as $in
  | (($in.tool_input.command // "") | command_sig) as $sig
  | if ($in.tool_name != "Bash") or ($in.is_interrupt == true) or $sig == null or ($sig | noise_sig) then {record: null, out: null}
    else
      ($f[$sig] // {}) as $old
      | (($old.count // 0) + 1) as $n
      | ($in | _err) as $e
      | _active_rule($s; $old.resolved_by) as $known
      | { record: {sig: $sig, command: (($in.tool_input.command // "") | _clip(300)), error: $e,
                   exit: (($in.error // "") | (capture("^Exit code (?<c>[0-9]+)") // {c: null}) | .c), session: ($in.session_id // "")},
          out: {hookSpecificOutput: {hookEventName: "PostToolUseFailure", additionalContext: (
            if $known != null then
              "never-say-it-twice: `\($sig)` failed again. Rule \($known.id) already says how this project does it: \($known | rule_line | ltrimstr("- ")) Follow it."
            elif $n >= 2 then
              "never-say-it-twice: `\($sig)` has now failed \($n) times in this project (first on \(($old.first // "")[:10])). "
              + "Find out how this project really does it (package.json scripts, README, Makefile, CI config, the error itself). "
              + "Once something works, save it so the next session doesn't fail the same way: " + _save_hint($sig) + ". Never put secret values in it."
            else
              "never-say-it-twice: `\($sig)` failed. If the fix turns out to be how this project really works (another command, a setup step, a service to start, an env var to set, never its value), "
              + "save it once it works: " + _save_hint($sig) + ". Skip typos and one-off mistakes."
            end)}} }
    end;

# $b does what $a was for: the same command, the same subcommand with another tool (npm run build ->
# pnpm run build), or a variant of it with the same tool (npm test -> npm run test:unit).
# Not just the same tool: "go mod download" after "go test" failed is a step, not a replacement.
def _related($a; $b):
  ($a | split(" ")) as $x | ($b | split(" ")) as $y
  | $a == $b
    or (($x | length) > 1 and $x[1:] == $y[1:])
    or ($x[0] == $y[0] and ($x | length) > 1 and ($y | length) > 1 and ($y[-1] | startswith($x[-1])));

# Recovery steps: what ran between a failure and the first success, to turn into an instruction.
def _mask_assign: gsub("(?<k>\\b[A-Za-z_][A-Za-z0-9_]*)=(?:\"[^\"]*\"|'[^']*'|[^\\s;&|)]+)"; "\(.k)=…");
def _skip_step:
  (.argv[0] | IN("cd", "pushd", "popd", "echo", "printf", "sleep", "true", "false", "pwd", "env", "printenv", "whoami",
                 "uname", "date", "clear", "nsit", "set", "unset", "exit", "history"))
  or any(.argv[1:][]; IN("--version", "-v", "-V", "--help", "-h", "version"))
  or (.argv[0] != "export" and .argv[0] != "source" and .argv[0] != "." and (_sig1 | noise_sig));
def _step_text:
  if .argv[0] == "export" then "export " + ([.argv[1:][] | sub("=.*$"; "")] | join(" "))
  elif .argv[0] == "source" or .argv[0] == "." then "source " + (.argv[1] // "")
  else .argv | join(" ") | _mask_assign end
  | _clip(160);
# The steps in one command line, leaving out the command whose signature is $not.
def line_steps($not):
  reduce (simple_commands | select((.argv | length) > 0)) as $c ({prev: null, out: []};
      # "npx prisma migrate" is also parsed as "prisma migrate": keep the form as typed
      if .prev != null and (.prev | length) > ($c.argv | length) and (.prev[-($c.argv | length):] == $c.argv) then .
      else .prev = $c.argv
        | if ($c | _skip_step) or (($c | _sig1) == $not) then . else .out += [$c | _step_text] end
      end)
  | .out;

def _steps_list: map("`\(.)`") | if length <= 1 then join("") else (.[:-1] | join(", ")) + ", then " + .[-1] end;

# A command that failed before has now worked: what did it take? Output {text, reason, auto} or null.
# auto: it keeps failing (2 times or more) and the evidence is clear (1-3 steps, no file edited in between).
def failure_lesson($e; $in; $sig):
  (($in.tool_input.command // "") | _clip(300)) as $line
  | (($e.steps // []) + ($line | line_steps($sig))) as $steps
  | ($line | _mask_assign) as $now
  | (($e.command // "") | _mask_assign) as $then
  | ($e.error | _first_line | _clip(120)) as $err
  | ( if $sig == $e.sig and ($steps | length) > 0 then
        {text: "Before `\($e.sig)`, run \($steps | _steps_list)", n: ($steps | length)}
      elif $sig == $e.sig and $now != $then and ($now | test("^\\s*$") | not) then
        {text: "Run `\($e.sig)` as `\($now)` here; `\($then)` fails", n: 1}
      elif $sig != $e.sig then
        {text: ("Use `\($now)`, not `\($e.sig)`" + (if ($steps | length) > 0 then " (after \($steps | _steps_list))" else "" end)), n: (1 + ($steps | length))}
      else null end ) as $l
  | if $l == null then null
    else {sig: $e.sig, count: ($e.count // 1), text: $l.text,
          needs: (if $sig == $e.sig then [$steps[] | command_sig | select(. != null)] | unique else [] end),
          reason: "`\($e.sig)` failed \($e.count // 1) time(s) in this project (\($err)) and worked after this",
          auto: ((($e.count // 1) >= 2) and $l.n <= 3 and (($e.edited // false) | not))}
    end;

# PostToolUse on Bash: a command worked. For commands that failed earlier in this session:
# a related one working closes them (with a lesson when one can be drawn); anything else is a step.
# Output: {close: [sigs], lessons: [...], step: {sigs, text} or null, out}
def post_tool_success($f):
  . as $in
  | (($in.tool_input.command // "") | command_sig) as $sig
  | [ $f | to_entries[] | .value | select(.open_in != null and .open_in == $in.session_id and .resolved_by == null) ] as $openall
  | ([$openall[] | select($sig != null and (($sig | noise_sig) | not) and _related(.sig; $sig))]) as $open
  | (($in.tool_input.command // "") | line_steps(null)) as $mysteps
  | {close: [$open[].sig],
     lessons: [$open[] | failure_lesson(.; $in; $sig) | select(. != null)],
     step: (if ($open | length) == 0 and ($mysteps | length) > 0 and ($openall | length) > 0
            then {sigs: [$openall[].sig], text: $mysteps} else null end)}
  | . as $r
  | .out = (
      [ $open[] | . as $o | select(any($r.lessons[]; .sig == $o.sig) | not) |
        (if .sig == $sig then
          "never-say-it-twice: `\(.sig)` failed earlier in this session (\(.error | _first_line)) and works now. If something you did in between was needed (a setup step, a service, an env var, a flag), that is how this project works: save it with " + _save_hint(.sig) + "."
         else
          "never-say-it-twice: `\(.sig)` failed earlier in this session (\(.error | _first_line)); `\($sig)` just worked. If that is how this project does it, save it with " + _save_hint(.sig) + "."
         end) ] as $msgs
      | if ($msgs | length) == 0 then null
        else {hookSpecificOutput: {hookEventName: "PostToolUse", additionalContext: ($msgs | join("\n") + " Skip it if it was a one-off.")}} end);

# A failure hidden by a pipe ("make test 2>&1 | tail -20" exits 0): the command is piped into a lookup,
# and its output says it failed. Output: the PostToolUseFailure-like error text, or null.
def masked_failure:
  (.tool_input.command // "") as $line
  | (((.tool_response.stdout // "") + "\n" + (.tool_response.stderr // "")) | tostring) as $o
  | ($line | command_sig) as $sig
  | if .tool_name != "Bash" or $sig == null or ($sig | noise_sig) then null
    elif ($line | test("[^|]\\|[^|]") | not) then null
    elif ([$line | simple_commands | .argv | select(length > 0) | {argv: .} | _sig1] | (index($sig) // -1) as $i
          | $i >= 0 and ($i + 1) < length and all(.[$i + 1:][]; noise_sig)) | not then null
    else
      # only the lines that say it failed: the rest may be another command's output
      [$o | split("\n")[] | select(test("^\\s*(npm ERR!|ERR_PNPM|error(\\[E[0-9]+\\])?:|Error:|ERROR\\b|FAIL(ED)?\\b|Traceback \\(most recent call last\\)|make(\\[[0-9]+\\])?: \\*\\*\\* |fatal:)")) | sub("^\\s+"; "")] as $bad
      | if ($bad | length) == 0 then null else "Exit code ?\n" + ($bad | .[:4] | join("\n")) end
    end;

# What the plugin learned from failures, after the shell saved the clear ones.
# $saved: [{sig, id, text}]; $drafts: lessons not saved on their own.
def lessons_out($saved; $drafts):
  ( [ ($saved[] | "never-say-it-twice learned \(.id) from a command that kept failing: \(.text). It is saved as a fact and shown whenever `\(.sig)` runs. Tell the user in one line; if it's wrong, run `nsit forget \(.id)` or save a corrected one with --supersedes \(.id)."),
      ($drafts[] | "never-say-it-twice: `\(.sig)` failed earlier and works now. Drafted from what you ran in between: \"\(.text)\". If that is how this project works, save it: nsit add --kind fact --source failure --fixes \(.sig | @sh) --text \(.text | @sh) --reason \(.reason | @sh). Correct the wording first if a step wasn't needed; skip it if it was a one-off.") ]
    | join("\n") ) as $ctx
  | if $ctx == "" then null
    else {hookSpecificOutput: {hookEventName: "PostToolUse", additionalContext: $ctx}}
      + (if ($saved | length) > 0 then {systemMessage: ("never-say-it-twice learned from failures: " + ([$saved[] | "\(.id) \(.text)"] | join("; ")))} else {} end)
    end;

# Moves a Bash command makes: mv and git mv. Output: [{src, dest}] as project-relative paths;
# the shell checks the disk to tell "renamed to dest" from "moved into dest/".
def moves_in_command($root; $cwd):
  [ (.tool_input.command // "") | simple_commands
    | (if .argv[0] == "mv" then .argv[1:] elif .argv[0] == "git" and (.argv[1] // "") == "mv" then .argv[2:] else null end) as $args
    | select($args != null)
    | [$args[] | select(startswith("-") | not)] as $p
    | select(($p | length) >= 2)
    | ($p | last | rel_to($root; $cwd)) as $dest
    | $p[:-1][] | rel_to($root; $cwd) as $src
    | select($src != null and $dest != null and $src != "" and $dest != "")
    | {src: $src, dest: $dest} ];

# Before a command that has failed here before: a heads-up once per session.
def failure_heads_up($f; $s; $seen):
  ((.tool_input.command // "") | command_sig) as $sig
  | if (.tool_name != "Bash") or $sig == null or ($f[$sig] == null) or any($seen[]; . == "F:" + $sig) then null
    else $f[$sig] as $e
      | _active_rule($s; $e.resolved_by) as $known
      | if $known != null then {sig: $sig, text: "`\($sig)` failed in this project before. Rule \($known.id) says: \($known | rule_line | ltrimstr("- "))"}
        elif ($e.count // 0) >= 2 then {sig: $sig, text: "`\($sig)` has failed \($e.count) times in this project before (last error: \($e.error | _first_line)). Check how this project runs it first."}
        else null end
    end;

# Commands that keep failing and that no rule explains yet, for the session start.
def repeated_failures($f; $s):
  [ $f | to_entries[] | .value | select((.count // 0) >= 2 and _active_rule($s; .resolved_by) == null)
    | {sig, count, last: ((.last // "")[:10]), error: (.error | _first_line)} ] | sort_by(.last) | reverse | .[:5];

def _seen($ctx; $in): if $ctx.session != null and $ctx.session == $in.session_id then ($ctx.shown // []) else [] end;

# A path, or a folder given as a path, matches a scope glob.
def _in_scope($g): glob_match($g) or ((. + "/x") | glob_match($g));

def re_escape: gsub("(?<c>[.*+?^${}()|\\[\\]\\\\/])"; "\\\(.c)");

# Input: the PreToolUse payload. $ctx: {session, shown: [rule ids already shown this session]}.
# Output: {hits: [enforced rule ids that matched], shown: [path-scoped rule ids shown now], out: hook JSON or null}.
def pre_tool_use($s; $v; $ctx; $root; $f):
  . as $in
  | ($in.cwd // $root) as $cwd
  | ($in.tool_name // "") as $tool
  | _seen($ctx; $in) as $seen
  | (if $tool == "Bash" then [($in.tool_input.command // "") | simple_commands] else [] end) as $cmds
  | (if $tool == "Bash" then [$cmds[] | write_targets | rel_to($root; $cwd) | select(. != null)]
     elif ($tool | IN("Grep", "Glob")) then []
     else [($in.tool_input.file_path // $in.tool_input.notebook_path // empty) | rel_to($root; $cwd) | select(. != null)]
     end) as $paths
  # what this call reads or touches, for showing path-scoped rules
  | (if $tool == "Bash" then [$cmds[] | touched_paths | rel_to($root; $cwd) | select(. != null and . != "")]
     elif ($tool | IN("Grep", "Glob")) then [($in.tool_input.path // empty) | rel_to($root; $cwd) | select(. != null and . != "")]
     else $paths end | unique) as $touched
  | [ $s.rules[]?
      | select(.status == "active" and .enforce != null and in_session($in.session_id))
      | select(any((.enforce.tools // [])[]; . == $tool))
      | . as $r
      | select(
          ($tool == "Bash" and any(($r.enforce.command_patterns // [])[] as $p | $cmds[] | command_text | (try test($p) catch false); .))
          or any(($r.enforce.path_globs // [])[] as $g | $paths[] | glob_match($g); .))
      | ($v[$r.id].count // 0) as $n
      | . + {_n: $n, _deny: (.enforce.mode == "block" or (.enforce.mode == "escalate" and $n >= 1))} ] as $hits
  | [$hits[].id] as $hit_ids
  # path-scoped rules for the files this call touches, once per session (enforced hits already say it)
  | [ $s.rules[]?
      | select(.status == "active" and ((.scope.paths // []) | length) > 0 and in_session($in.session_id))
      | .id as $id
      | select(any($hit_ids[], $seen[]; . == $id) | not)
      | select(any(.scope.paths[] as $g | $touched[] | _in_scope($g); .)) ] as $scoped
  # moment rules: shown every time a matching command is about to run
  | [ $s.rules[]?
      | select(.status == "active" and ((.scope.commands // []) | length) > 0 and $tool == "Bash" and in_session($in.session_id))
      | .id as $id
      | select(any($hit_ids[]; . == $id) | not)
      | . as $r
      | select(any($r.scope.commands[] as $p | $cmds[] | command_text | (try test($p) catch false); .)) ] as $moments
  | ($in | failure_heads_up($f; $s; $seen)) as $heads
  # facts learned from failures that need a step first ("Before make test, run make db-up"): if that step
  # hasn't run in this session, stop the command once and say so (a second try goes through)
  | (if $ctx.session != null and $ctx.session == $in.session_id then ($ctx.ran // []) else [] end) as $ran
  | [$cmds[] | select((.argv | length) > 0) | _sig1] as $line_sigs
  | [ $s.rules[]?
      | select($tool == "Bash" and .status == "active" and in_session($in.session_id) and ((.needs // []) | length) > 0)
      | select(.source.failed_command as $fc | $fc != null and any($line_sigs[]; . == $fc))
      | select(any(.needs[]; IN($ran[], $line_sigs[])) | not)
      | select(("N:" + .id) | IN($seen[]) | not) ] as $guards
  | ($hits | map(select(._deny))) as $deny
  | ($hits | map(select(._deny | not))) as $remind
  | ([ (if $heads != null then "never-say-it-twice: " + $heads.text else empty end),
       (if ($moments | length) > 0 then "Project rules for this command (never-say-it-twice):\n" + ([$moments[] | rule_line] | join("\n")) else empty end),
       (if ($scoped | length) > 0 then "Project rules for " + ([$touched[] | select(. as $p | any($scoped[].scope.paths[]; . as $g | $p | _in_scope($g)))] | join(", ")) + " (never-say-it-twice):\n" + ([$scoped[] | rule_line] | join("\n")) else empty end) ]) as $ctx_text
  # rules that mattered in this call (for retiring the ones that never do)
  | [ $hit_ids[], $scoped[].id, $moments[].id, $guards[].id,
      ($s.rules[]? | select(.status == "active" and $tool == "Bash" and (.source.failed_command // null) != null)
        | select(.source.failed_command as $fc | any($line_sigs[]; . == $fc)) | .id) ] as $used
  | {
      hits: $hit_ids,
      used: ($used | unique),
      shown: ((if ($deny | length) > 0 then [] else [$scoped[].id] + (if $heads != null then ["F:" + $heads.sig] else [] end) end)
             + [$guards[] | "N:" + .id]),
      out: (
        if ($deny | length) == 0 and ($guards | length) > 0 then
          { hookSpecificOutput: {
              hookEventName: "PreToolUse",
              permissionDecision: "deny",
              permissionDecisionReason: ([$guards[] | "never-say-it-twice: \(.id): \(_text). `\(.source.failed_command)` failed here without it (\(.reason // "learned from failures" | sub("[.]+$"; ""))). Run \(.needs | map("`\(.)`") | join(" or ")) first; if it is already done, run the command again and it will go through."] | join("\n")) },
            systemMessage: ("never-say-it-twice: " + ([$guards[] | "\(.id) asks for \(.needs | join(" or ")) before \(.source.failed_command)"] | join("; "))) }
        elif ($deny | length) > 0 then
          { hookSpecificOutput: {
              hookEventName: "PreToolUse",
              permissionDecision: "deny",
              permissionDecisionReason: ([$deny[] | deny_text] + [$remind[] | remind_text] + [$moments[] | "Also: " + rule_line] | join("\n")) },
            systemMessage: ("never-say-it-twice blocked this: " + ([$deny[] | "\(.id) (\(_text))"] | join(", "))) }
        elif ($remind | length) > 0 or ($ctx_text | length) > 0 then
          { hookSpecificOutput: {
              hookEventName: "PreToolUse",
              additionalContext: ([$remind[] | remind_text] + $ctx_text | join("\n\n")) } }
        else null end)
    };

# Phrases that usually mean the user is stating a lasting decision, convention or correction.
def _decision_cues: [
  "from now on", "going forward", "moving forward", "from here on", "in (the )?future",
  "\\balways\\b", "\\bnever\\b",
  "\\b(don'?t|do not|stop|quit) (ever |again |anymore )?(use|using|run|running|touch|touching|edit|editing|change|changing|commit|push|add|call|import|install|delete|modify)\\b",
  "\\bleave [^.?!]{1,60} alone\\b", "\\b(freeze|frozen|hands off)\\b",
  "\\b(keep|leave|don'?t|do not)\\b[^.?!]{0,80}\\buntil\\b",
  "\\bwe (use|prefer|don'?t use|do not use|switched to|moved to|decided|agreed|standardi[sz]ed on)\\b",
  "\\b(our|the) (convention|rule|policy|standard) (is|says)\\b",
  "\\bremember (that|to)\\b", "\\bmake sure (to|you)\\b[^.?!]{0,60}\\b(every|each|whenever)\\b",
  "\\bthe reason (we|is)\\b", "\\bbecause we\\b",
  "\\b(that'?s|this is) (wrong|not how|not what)\\b", "\\bi (told|asked) you\\b", "\\byou keep\\b",
  "^\\s*(no|nope)[,.!]\\s"
];

# The first decision cue in a prompt, or null.
def decision_cue:
  . as $p
  | first(_decision_cues[] as $c | $p | match($c; "i") | .string) // null;

# UserPromptSubmit: task rules whose task the prompt mentions, once per session; and a nudge
# to save a decision, or to forget a rule, when the prompt looks like one.
# Output: {shown: [ids], out: hook JSON or null}
def prompt_rules($s; $ctx):
  . as $in
  | ($in.prompt // "") as $p
  | _seen($ctx; $in) as $seen
  | [ $s.rules[]?
      | select(.status == "active" and ((.scope.tasks // []) | length) > 0 and in_session($in.session_id))
      | .id as $id
      | select(any($seen[]; . == $id) | not)
      | select(any(.scope.tasks[]; . as $t | $p | test("(^|[^A-Za-z0-9])" + ($t | re_escape); "i"))) ] as $rules
  | (if ($p | test("^\\s*/")) then null else ($p | decision_cue) end) as $cue
  | ([$p | scan("(?i)\\bforget\\s+(?:rule\\s+)?(R[0-9]+)\\b") | .[0] | ascii_upcase] | unique) as $forget
  | [ (if ($forget | length) > 0 then
         "never-say-it-twice: the user asks to forget \($forget | join(", ")). Run `nsit forget <id>` for each (add --reason with their reason, if they gave one) and confirm in one line."
       elif $cue != null then
         "never-say-it-twice: this message may state a decision, convention or correction (\"\($cue)\"). If it sets something that should hold beyond this one task, even only for this session (\"for this session only\", \"for today\": save those with --expires session), save it now with the remember skill (who, why, where it applies, when it ends) and show the announcement, then carry on. If it is only about the task at hand, ignore this."
       else empty end),
      (if ($rules | length) > 0 then
         "Project rules for this task (never-say-it-twice):\n" + ([$rules[] | "- [task: \(.scope.tasks | join(", "))] " + (rule_line | ltrimstr("- "))] | join("\n"))
       else empty end) ] as $parts
  | { shown: [$rules[].id],
      out: (if ($parts | length) == 0 then null else
        { hookSpecificOutput: { hookEventName: "UserPromptSubmit", additionalContext: ($parts | join("\n\n")) } } end) };
