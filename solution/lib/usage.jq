# usage.jq: when each rule last mattered (per machine, .claude/nsit/local/usage.json), and which rules
# never matter: learned rules retire on their own, people's rules are suggested for retiring.
#
# usage.json: {sessions: N, rules: {R7: {last: ISO, at_session: N, count, suggested_at: N}}}
# A rule matters when it fires (blocks or reminds), is shown for a file, task or command, or, for a rule
# learned from failures, when its command runs. Rules with none of these (plain project-wide text)
# can't be observed, and are never judged by use.
include "render";

def observable:
  .enforce != null
  or ((.scope.paths // []) | length) > 0
  or ((.scope.tasks // []) | length) > 0
  or ((.scope.commands // []) | length) > 0
  or (.source.failed_command // null) != null;

def learned: (.author // "") | startswith("never-say-it-twice");

# Session start: count a new session, and start the clock for rules this machine hasn't seen yet.
def usage_start($s; $now_iso; $new_session):
  (.sessions // 0) as $n0
  | (if $new_session then $n0 + 1 else $n0 end) as $n
  | .sessions = $n
  | .rules = ((.rules // {}) as $u
      | reduce ($s.rules[]? | select(.status == "active") | .id) as $id ($u;
          if .[$id] == null then .[$id] = {last: $now_iso, at_session: $n, count: 0} else . end));

# A rule mattered now.
def usage_mark($ids; $now_iso):
  (.sessions // 0) as $n
  | .rules = (reduce $ids[] as $id ((.rules // {});
      .[$id] = ((.[$id] // {count: 0}) | .last = $now_iso | .at_session = $n | .count = ((.count // 0) + 1))));

# "Keep it": start the clock again.
def usage_keep($id; $now_iso):
  (.sessions // 0) as $n
  | .rules[$id] = (((.rules // {})[$id] // {count: 0}) | .last = $now_iso | .at_session = $n | del(.suggested_at));

# Active, observable rules that haven't mattered for $ms sessions and $md days on this machine.
# Output: [{id, text, sessions, days, learned, suggest}]; suggest: a person's rule not suggested
# in the last $ms sessions (so the question doesn't come back every session).
def unused_rules($u; $now; $ms; $md):
  ($u.sessions // 0) as $n
  | [ .rules[]? | select(.status == "active" and observable and session_of == null)
      | . as $r | (($u.rules // {})[$r.id]) as $e
      | select($e != null)
      | ($n - ($e.at_session // $n)) as $sessions
      | ((($now - ($e.last | fromdateiso8601)) / 86400) | floor) as $days
      | select($sessions >= $ms and $days >= $md)
      | {id, text, sessions: $sessions, days: $days, learned: ($r | learned),
         suggest: (($r | learned | not) and ($e.suggested_at == null or ($n - $e.suggested_at) >= $ms))} ];

def retire_unused($ids; $why; $now_iso):
  .rules |= map(if (.id | IN($ids[])) and .status == "active" then
                  .status = "retired" | .status_reason = $why | .ended = $now_iso | .retired_unused = true
                else . end);

def restore_rule($id; $now_iso):
  if any(.rules[]; .id == $id and .status == "retired") | not then
    {ok: false, error: "\($id) isn't retired (see: nsit list --all); only retired rules can be restored"}
  else
    {ok: true, store: (.rules |= map(if .id == $id then
        .history = ((.history // []) + [{at: $now_iso, event: "restored", was: .status_reason}])
        | .status = "active" | .status_reason = null | .ended = null | del(.retired_unused)
      else . end))}
  end;
