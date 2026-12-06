# hooks.jq: what each hook tells Claude Code. jq 1.6+.
include "match";
include "render";

# SessionStart

def _protocol($cli; $root):
  "When the user states a decision, convention, constraint or correction, even in passing (\"from now on...\", \"always/never...\", \"don't...\", \"we use X because...\", \"leave X alone until...\"), save it right away with the remember skill, without asking first, and show the user the announcement nsit prints. "
  + "If the user says \"forget R7\", run `nsit forget R7`. To change a rule, save the corrected one with `--supersedes R7`. "
  + "Never put secret values (keys, tokens, passwords, .env values) into a rule: describe them instead. "
  + "`nsit` is on your PATH; if it isn't found, use \"\($cli)\". The project root is \($root).";

def session_start_output($s; $root; $cli):
  [$s.rules[]? | select(.status == "active")] as $act
  | ($act | map(select(is_global)) | length) as $global
  | ($act | map(select(((.scope.paths // []) | length) > 0)) | length) as $scoped
  | ($act | map(select(.enforce != null)) | length) as $enforced
  | {
      hookSpecificOutput: {
        hookEventName: "SessionStart",
        additionalContext: (
          "never-say-it-twice gives this project a memory. Remembered rules are kept in .claude/nsit/rules.json: "
          + "global ones appear in CLAUDE.md under \"Remembered project rules\", path-scoped ones in .claude/rules/nsit/ and shown to you the first time you read or change a matching file, and enforced ones are checked before tool calls. "
          + (if ($act | length) == 0 then "No rules are remembered yet. "
             else "Active now: \($act | length) rule(s): \($global) global, \($scoped) path-scoped, \($enforced) enforced. " end)
          + "\n\n" + _protocol($cli; $root))
      }
    }
  + (if ($act | length) > 0 then {systemMessage: "never-say-it-twice: \($act | length) remembered rule(s) active"} else {} end);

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

# Input: the PreToolUse payload. $ctx: {session, shown: [rule ids already shown this session]}.
# Output: {hits: [enforced rule ids that matched], shown: [path-scoped rule ids shown now], out: hook JSON or null}.
def pre_tool_use($s; $v; $ctx; $root):
  . as $in
  | ($in.cwd // $root) as $cwd
  | ($in.tool_name // "") as $tool
  | (if $ctx.session != null and $ctx.session == $in.session_id then ($ctx.shown // []) else [] end) as $seen
  | (if $tool == "Bash" then [($in.tool_input.command // "") | simple_commands] else [] end) as $cmds
  | (if $tool == "Bash" then [$cmds[] | write_targets | rel_to($root; $cwd) | select(. != null)]
     else [($in.tool_input.file_path // $in.tool_input.notebook_path // empty) | rel_to($root; $cwd) | select(. != null)]
     end) as $paths
  | [ $s.rules[]?
      | select(.status == "active" and .enforce != null)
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
      | select(.status == "active" and ((.scope.paths // []) | length) > 0)
      | .id as $id
      | select(any($hit_ids[], $seen[]; . == $id) | not)
      | select(any(.scope.paths[] as $g | $paths[] | glob_match($g); .)) ] as $scoped
  | ($hits | map(select(._deny))) as $deny
  | ($hits | map(select(._deny | not))) as $remind
  | (if ($scoped | length) > 0 then
       "Project rules for " + ($paths | unique | join(", ")) + " (never-say-it-twice):\n"
       + ([$scoped[] | rule_line] | join("\n"))
     else null end) as $scoped_text
  | {
      hits: $hit_ids,
      shown: (if ($deny | length) > 0 then [] else [$scoped[].id] end),
      out: (
        if ($deny | length) > 0 then
          { hookSpecificOutput: {
              hookEventName: "PreToolUse",
              permissionDecision: "deny",
              permissionDecisionReason: ([$deny[] | deny_text] + [$remind[] | remind_text] | join("\n")) },
            systemMessage: ("never-say-it-twice blocked this: " + ([$deny[] | "\(.id) (\(_text))"] | join(", "))) }
        elif ($remind | length) > 0 or $scoped_text != null then
          { hookSpecificOutput: {
              hookEventName: "PreToolUse",
              additionalContext: ([$remind[] | remind_text] + [$scoped_text | select(. != null)] | join("\n\n")) } }
        else null end)
    };
