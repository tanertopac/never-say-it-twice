#!/usr/bin/env bash
# Entry point for every never-say-it-twice hook: run.sh <event>, with the hook payload on stdin.
# A broken hook must never get in Claude's way, so internal errors end with exit 0 and no output.
# Bash 3.2 compatible.
. "$(cd "$(dirname "$0")/.." && pwd)/lib/common.sh"

event="${1:-}"
input="$(cat)"

if ! command -v jq >/dev/null 2>&1; then
  if [ "$event" = "session-start" ]; then
    echo "never-say-it-twice: jq is not installed, so remembered rules are not checked or enforced this session. Rules already written to CLAUDE.md and .claude/rules still apply. Tell the user to install jq to turn the plugin on."
  fi
  exit 0
fi

start="${CLAUDE_PROJECT_DIR:-$(printf '%s' "$input" | jq -r '.cwd // empty' 2>/dev/null)}"
[ -n "$start" ] || start="$PWD"
root="$(nsit_root_from_hook "$start")"
store="$(nsit_store "$root")"

session_start() {
  # let the nsit CLI find this project from any folder Claude cd's into
  local sid
  sid="$(printf '%s' "$input" | jq -r '.session_id // ""' 2>/dev/null)"
  if [ -n "${CLAUDE_ENV_FILE:-}" ]; then
    printf 'export NSIT_PROJECT_DIR=%q\n' "$root" >> "$CLAUDE_ENV_FILE" 2>/dev/null
    # "for this session only" rules are tied to this id
    [ -n "$sid" ] && printf 'export NSIT_SESSION_ID=%q\n' "$sid" >> "$CLAUDE_ENV_FILE" 2>/dev/null
  fi
  export NSIT_CUR_SESSION="$sid"
  seen_session
  # a new session, or a compacted one, has not seen any path-scoped rule yet
  rm -f "$ctx" 2>/dev/null
  local source notes
  source="$(printf '%s' "$input" | jq -r '.source // "startup"' 2>/dev/null)"
  if [ -f "$store" ]; then
    nsit_lock "$root"
    notes="$(nsit_check "$root" "$source")"
    # rules that never matter: learned ones retire, people's are suggested
    local fresh=false unused
    case "$source" in startup|clear) fresh=true ;; esac
    nsit_usage_start "$root" "$fresh"
    if [ "$fresh" = true ]; then
      unused="$(nsit_retire_unused "$root")"
      [ -n "$notes" ] || notes='{}'
      [ -n "$unused" ] && notes="$(jq -c --argjson u "$unused" '. + $u' <<<"$notes" 2>/dev/null || printf '%s' "$notes")"
    fi
    nsit_render "$root"
    nsit_unlock
  else
    notes="$(nsit_check "$root" "$source")"
  fi
  [ -n "$notes" ] || notes='{}'
  # the first session with the plugin in this project: a first look at the existing instruction files
  local marker="$root/.claude/nsit/local/first-look" look
  if [ ! -f "$store" ] && [ ! -f "$marker" ] && [ "$source" = "startup" ] && [ -n "$(nsit_md_files "$root")" ]; then
    look="$(nsit_audit_json "$root" 2>/dev/null)"
    if [ -n "$look" ]; then
      notes="$(jq -c --argjson a "$look" '. + {first_look: {count: $a.count, lookalike: ($a.lookalike | length),
        related: ($a.related | length), secrets: ($a.secrets | length), scoped: ($a.scoped | length), stale: ($a.stale | length)}}' <<<"$notes" 2>/dev/null || printf '%s' "$notes")"
    fi
    # once per project and machine (local/ is not committed)
    mkdir -p "$root/.claude/nsit/local" 2>/dev/null &&
      { [ -f "$root/.claude/nsit/.gitignore" ] || printf '# never-say-it-twice: per-machine state, not shared\nlocal/\n.lock/\n.tmp.*\n' > "$root/.claude/nsit/.gitignore"; } &&
      nsit_now_iso > "$marker"
  fi
  notes="$(nsit_jq -c --slurpfile f <(cat "$fails" 2>/dev/null || echo '{}') \
    --slurpfile s <(cat "$store" 2>/dev/null || echo '{"rules":[]}') \
    'include "hooks"; . + {failures: repeated_failures($f[0]; $s[0])}' <<<"$notes" 2>/dev/null || printf '%s' "$notes")"
  printf '%s' "$input" | nsit_jq -c \
    --slurpfile s <(cat "$store" 2>/dev/null || echo '{"rules":[]}') \
    --argjson notes "$notes" \
    --arg root "$root" --arg cli "$NSIT_HOME/bin/nsit" \
    'include "hooks"; session_start_output($s[0]; $root; $cli; $notes)' 2>/dev/null
}

ctx="$root/.claude/nsit/local/context.json"
fails="$root/.claude/nsit/local/failures.json"

# When each session was last seen (per machine), so a session rule can end once its session is gone for good.
seen_session() {
  local sid file="$root/.claude/nsit/local/sessions.json" tmp
  sid="$(printf '%s' "$input" | jq -r '.session_id // ""' 2>/dev/null)"
  [ -n "$sid" ] && [ -d "$root/.claude/nsit" ] || return 0
  mkdir -p "$root/.claude/nsit/local"
  nsit_lock "$root"
  tmp="$(mktemp "$root/.claude/nsit/.tmp.XXXXXX")"
  (cat "$file" 2>/dev/null || echo '{}') |
    jq --arg s "$sid" --arg now "$(nsit_now_iso)" '.[$s] = $now | to_entries | sort_by(.value) | .[-200:] | from_entries' > "$tmp" &&
    mv "$tmp" "$file"
  nsit_unlock
}

# Remember which scoped rules this session has been shown, so each is said once. $1: the hook's result.
mark_shown() {
  local shown sid tmp
  shown="$(jq -r '.shown | join("\n")' <<<"$1")"
  sid="$(printf '%s' "$input" | jq -r '.session_id // ""')"
  [ -n "$shown" ] && [ -n "$sid" ] || return 0
  mkdir -p "$root/.claude/nsit/local"
  nsit_lock "$root"
  tmp="$(mktemp "$root/.claude/nsit/.tmp.XXXXXX")"
  (cat "$ctx" 2>/dev/null || echo '{}') |
    jq --arg ids "$shown" --arg sid "$sid" \
      'if .session != $sid then {session: $sid, shown: []} else . end | .shown = (.shown + ($ids | split("\n")) | unique)' > "$tmp" &&
    mv "$tmp" "$ctx"
  nsit_unlock
}

user_prompt_submit() {
  local result
  seen_session
  result="$(printf '%s' "$input" | nsit_jq -c \
    --slurpfile s <(cat "$store" 2>/dev/null || echo '{"rules":[]}') \
    --slurpfile c <(cat "$ctx" 2>/dev/null || echo '{}') \
    'include "hooks"; prompt_rules($s[0]; $c[0])' 2>/dev/null)" || return 0
  mark_shown "$result"
  [ -f "$store" ] && nsit_usage_mark "$root" "$(jq -c '[.shown[]? | select(startswith("R"))]' <<<"$result")"
  jq -c '.out // empty' <<<"$result"
}

pre_tool_use() {
  # a file edited while a command is failing: the edit may be the fix, so steps alone aren't clear evidence
  if [ -f "$fails" ]; then
    local tool sid
    tool="$(printf '%s' "$input" | jq -r '.tool_name // ""' 2>/dev/null)"; sid="$(printf '%s' "$input" | jq -r '.session_id // ""' 2>/dev/null)"
    case "$tool" in Edit|Write|MultiEdit|NotebookEdit)
      if [ -n "$sid" ] && jq -e --arg s "$sid" 'any(.[]; .open_in == $s and .resolved_by == null and (.edited | not))' "$fails" >/dev/null 2>&1; then
        nsit_lock "$root"
        jq --arg s "$sid" 'map_values(if .open_in == $s then .edited = true else . end)' "$fails" | nsit_json_write "$root" "$fails"
        nsit_unlock
      fi ;;
    esac
  fi
  [ -f "$store" ] || return 0
  local viol="$root/.claude/nsit/local/violations.json"
  local result hits tmp
  result="$(printf '%s' "$input" | nsit_jq -c \
    --slurpfile s "$store" \
    --slurpfile v <(cat "$viol" 2>/dev/null || echo '{}') \
    --slurpfile c <(cat "$ctx" 2>/dev/null || echo '{}') \
    --slurpfile f <(cat "$fails" 2>/dev/null || echo '{}') \
    --arg root "$root" \
    'include "hooks"; pre_tool_use($s[0]; $v[0]; $c[0]; $root; $f[0])' 2>/dev/null)" || return 0
  mark_shown "$result"
  nsit_usage_mark "$root" "$(jq -c '.used // []' <<<"$result")"
  hits="$(jq -r '.hits | join(" ")' <<<"$result")"
  if [ -n "$hits" ]; then
    mkdir -p "$root/.claude/nsit/local"
    nsit_lock "$root"
    tmp="$(mktemp "$root/.claude/nsit/.tmp.XXXXXX")"
    (cat "$viol" 2>/dev/null || echo '{}') |
      jq --arg ids "$hits" --arg now "$(nsit_now_iso)" \
        'reduce ($ids | split(" ")[]) as $id (.; .[$id] = {count: ((.[$id].count // 0) + 1), last: $now})' > "$tmp" &&
      mv "$tmp" "$viol"
    nsit_unlock
  fi
  jq -c '.out // empty' <<<"$result"
}

# A command failed: log it (redacted, per machine) and tell Claude how to learn from it.
post_tool_failure() {
  local result
  result="$(printf '%s' "$input" | nsit_jq -c \
    --slurpfile f <(cat "$fails" 2>/dev/null || echo '{}') \
    --slurpfile s <(cat "$store" 2>/dev/null || echo '{"rules":[]}') \
    'include "hooks"; post_tool_failure($f[0]; $s[0])' 2>/dev/null)" || return 0
  [ "$(jq -r '.record != null' <<<"$result")" = "true" ] || return 0
  nsit_ensure_store "$root" >/dev/null 2>&1 || return 0
  nsit_lock "$root"
  (cat "$fails" 2>/dev/null || echo '{}') |
    jq --argjson r "$(jq -c '.record' <<<"$result")" --arg now "$(nsit_now_iso)" '
      .[$r.sig] = ((.[$r.sig] // {sig: $r.sig, first: $now, count: 0, resolved_by: null})
        | .count += 1 | .last = $now | .command = $r.command | .error = $r.error | .exit = $r.exit
        | .open_in = (if $r.session == "" then null else $r.session end)
        # what runs from now until it works is what fixed it
        | .steps = [] | .edited = false)
      | to_entries | sort_by(.value.last) | .[-50:] | from_entries' |
    nsit_json_write "$root" "$fails"
  nsit_unlock
  jq -c '.out // empty' <<<"$result"
}

# A command worked. If it moved a folder or file that rules point at, the rules follow it.
# If a related command failed earlier this session, suggest saving what worked.
post_tool_use() {
  local moved='[]' m src dest to out=""
  if [ -f "$store" ]; then
    while IFS="$US" read -r src dest; do
      [ -n "$src" ] && [ ! -e "$root/$src" ] || continue
      if [ -d "$root/$dest" ] && [ -e "$root/$dest/$(basename "$src")" ]; then to="${dest%/}/$(basename "$src")"
      elif [ -e "$root/$dest" ]; then to="$dest"
      else continue; fi
      nsit_lock "$root"
      m="$(nsit_apply_move "$root" "$src" "$to" "moved by: $(printf '%s' "$input" | jq -r '.tool_input.command // ""' | head -c 200)")"
      [ "$m" != "[]" ] && nsit_render "$root"
      nsit_unlock
      moved="$(jq -c --argjson m "$m" '. + $m' <<<"$moved")"
    done < <(printf '%s' "$input" | nsit_jq -r --arg root "$root" --arg us "$US" \
               'include "hooks"; (.cwd // $root) as $cwd | moves_in_command($root; $cwd)[] | [.src, .dest] | join($us)' 2>/dev/null)
    if [ "$moved" != "[]" ]; then
      out="$(nsit_jq -c --argjson m "$moved" 'include "hooks";
        {hookSpecificOutput: {hookEventName: "PostToolUse", additionalContext:
           ("never-say-it-twice: rules followed the move.\n" + ([$m[] | "- " + moved_line] | join("\n"))
            + "\nTell the user in one line; if a rule should not have moved, they can say \"forget <id>\" or tell you where it belongs.")},
         systemMessage: ("never-say-it-twice: " + ([$m[] | "\(.id) now applies to \(.paths | join(", "))"] | join("; ")))}' -n)"
    fi
  fi
  # a failure hidden by a pipe is a failure
  local masked
  masked="$(printf '%s' "$input" | nsit_jq -r 'include "hooks"; masked_failure // empty' 2>/dev/null)"
  # what ran in this session, for rules that need a step first (only when there are such rules)
  if [ -z "$masked" ] && [ -f "$store" ] && grep -q '"needs"' "$store" 2>/dev/null; then
    local sigs sid tmp
    sid="$(printf '%s' "$input" | jq -r '.session_id // ""')"
    sigs="$(printf '%s' "$input" | nsit_jq -c 'include "match"; [(.tool_input.command // "") | simple_commands | select((.argv | length) > 0) | _sig1] | unique' 2>/dev/null)"
    if [ -n "$sid" ] && [ -n "$sigs" ] && [ "$sigs" != "[]" ]; then
      nsit_lock "$root"
      tmp="$(mktemp "$root/.claude/nsit/.tmp.XXXXXX")"
      (cat "$ctx" 2>/dev/null || echo '{}') |
        jq --argjson r "$sigs" --arg sid "$sid" 'if .session != $sid then {session: $sid, shown: []} else . end | .ran = ((.ran // []) + $r | unique)' > "$tmp" &&
        mv "$tmp" "$ctx"
      nsit_unlock
    fi
  fi
  if [ -n "$masked" ]; then
    input="$(printf '%s' "$input" | jq -c --arg e "$masked" '. + {hook_event_name: "PostToolUseFailure", error: $e, is_interrupt: false}')"
    local fo
    fo="$(post_tool_failure)"
    [ -n "$fo" ] && fo="$(jq -c '.hookSpecificOutput.hookEventName = "PostToolUse"' <<<"$fo")"
    jq -c -n --argjson a "${out:-null}" --argjson b "${fo:-null}" '[$a, $b] | map(select(. != null)) as $all
      | if ($all | length) == 0 then empty else
          {hookSpecificOutput: {hookEventName: "PostToolUse", additionalContext: ([$all[].hookSpecificOutput.additionalContext | select(. != null)] | join("\n\n"))}}
          + ([$all[].systemMessage | select(. != null)] as $m | if ($m | length) > 0 then {systemMessage: ($m | join(" · "))} else {} end)
        end'
    return 0
  fi
  if [ ! -f "$fails" ]; then [ -n "$out" ] && printf '%s\n' "$out"; return 0; fi
  local result
  result="$(printf '%s' "$input" | nsit_jq -c \
    --slurpfile f "$fails" \
    'include "hooks"; post_tool_success($f[0])' 2>/dev/null)" || { [ -n "$out" ] && printf '%s\n' "$out"; return 0; }

  # a command that ran while others were failing: keep it as a possible recovery step
  if [ "$(jq -r '.step != null' <<<"$result")" = "true" ]; then
    nsit_lock "$root"
    jq --argjson st "$(jq -c '.step' <<<"$result")" \
      'reduce $st.sigs[] as $k (.; .[$k].steps = (((.[$k].steps // []) + $st.text) | .[-6:]))' "$fails" | nsit_json_write "$root" "$fails"
    nsit_unlock
  fi
  if [ "$(jq -r '.close | length' <<<"$result")" = "0" ]; then [ -n "$out" ] && printf '%s\n' "$out"; return 0; fi
  nsit_lock "$root"
  jq --argjson c "$(jq -c '.close' <<<"$result")" 'reduce $c[] as $k (.; .[$k].open_in = null | .[$k].steps = [])' "$fails" | nsit_json_write "$root" "$fails"
  nsit_unlock

  # lessons: a command that keeps failing, with a clear fix, is saved on its own (nsit add also links the
  # failure to the rule); the others are drafted for Claude to save
  local saved='[]' drafts='[]' l sig text reason count res id lout
  while IFS= read -r l; do
    [ -n "$l" ] || continue
    if [ "$(jq -r '.auto' <<<"$l")" = "true" ]; then
      sig="$(jq -r '.sig' <<<"$l")"; text="$(jq -r '.text' <<<"$l")"; reason="$(jq -r '.reason' <<<"$l")"; count="$(jq -r '.count' <<<"$l")"
      local needargs=() nn
      while IFS= read -r nn; do [ -n "$nn" ] && needargs+=(--needs "$nn"); done < <(jq -r '.needs[]?' <<<"$l")
      if res="$(NSIT_PROJECT_DIR="$root" NSIT_SESSION_ID="" "$NSIT_HOME/bin/nsit" add --kind fact --source failure --fixes "$sig" \
                 --text "$text" --reason "$reason" --guessed reason ${needargs[@]+"${needargs[@]}"} \
                 --author "never-say-it-twice (from $count failures of $sig)" 2>/dev/null)"; then
        id="$(printf '%s' "$res" | sed -n 's/^Remembered \(R[0-9]*\):.*/\1/p' | head -n 1)"
        if [ -n "$id" ]; then
          saved="$(jq -c --arg id "$id" --slurpfile st "$store" '. + [($st[0].rules[] | select(.id == $id) | {id, sig: .source.failed_command, text: (.text | sub("[.]+$"; ""))})]' <<<"$saved")"
          continue
        fi
      fi
    fi
    drafts="$(jq -c --argjson l "$l" '. + [$l]' <<<"$drafts")"
  done < <(jq -c '.lessons[]' <<<"$result")

  lout="$(nsit_jq -c -n --argjson s "$saved" --argjson d "$drafts" 'include "hooks"; lessons_out($s; $d) // empty')"
  # one reply with every message
  jq -c -n --argjson a "${out:-null}" --argjson b "$(jq -c '.out' <<<"$result")" --argjson c "${lout:-null}" '
    [$a, $b, $c] | map(select(. != null)) as $all
    | if ($all | length) == 0 then empty else
        {hookSpecificOutput: {hookEventName: "PostToolUse",
           additionalContext: ([$all[].hookSpecificOutput.additionalContext | select(. != null)] | join("\n\n"))}}
        + ([$all[].systemMessage | select(. != null)] as $m | if ($m | length) > 0 then {systemMessage: ($m | join(" · "))} else {} end)
      end'
}

case "$event" in
  session-start) session_start ;;
  pre-tool-use) pre_tool_use ;;
  user-prompt-submit) user_prompt_submit ;;
  post-tool-failure) post_tool_failure ;;
  post-tool-use) post_tool_use ;;
esac
exit 0
