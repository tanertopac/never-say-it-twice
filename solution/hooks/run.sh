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
  if [ -n "${CLAUDE_ENV_FILE:-}" ]; then
    printf 'export NSIT_PROJECT_DIR=%q\n' "$root" >> "$CLAUDE_ENV_FILE" 2>/dev/null
  fi
  # a new session, or a compacted one, has not seen any path-scoped rule yet
  rm -f "$ctx" 2>/dev/null
  local source notes
  source="$(printf '%s' "$input" | jq -r '.source // "startup"' 2>/dev/null)"
  if [ -f "$store" ]; then
    nsit_lock "$root"
    notes="$(nsit_check "$root" "$source")"
    nsit_render "$root"
    nsit_unlock
  else
    notes="$(nsit_check "$root" "$source")"
  fi
  [ -n "$notes" ] || notes='{}'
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
  result="$(printf '%s' "$input" | nsit_jq -c \
    --slurpfile s <(cat "$store" 2>/dev/null || echo '{"rules":[]}') \
    --slurpfile c <(cat "$ctx" 2>/dev/null || echo '{}') \
    'include "hooks"; prompt_rules($s[0]; $c[0])' 2>/dev/null)" || return 0
  mark_shown "$result"
  jq -c '.out // empty' <<<"$result"
}

pre_tool_use() {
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
        | .open_in = (if $r.session == "" then null else $r.session end))
      | to_entries | sort_by(.value.last) | .[-50:] | from_entries' |
    nsit_json_write "$root" "$fails"
  nsit_unlock
  jq -c '.out // empty' <<<"$result"
}

# A command worked: if a related one failed earlier this session, suggest saving what worked.
post_tool_use() {
  [ -f "$fails" ] || return 0
  local result
  result="$(printf '%s' "$input" | nsit_jq -c \
    --slurpfile f "$fails" \
    'include "hooks"; post_tool_success($f[0])' 2>/dev/null)" || return 0
  [ "$(jq -r '.close | length' <<<"$result")" = "0" ] && return 0
  nsit_lock "$root"
  jq --argjson c "$(jq -c '.close' <<<"$result")" 'reduce $c[] as $k (.; .[$k].open_in = null)' "$fails" | nsit_json_write "$root" "$fails"
  nsit_unlock
  jq -c '.out // empty' <<<"$result"
}

case "$event" in
  session-start) session_start ;;
  pre-tool-use) pre_tool_use ;;
  user-prompt-submit) user_prompt_submit ;;
  post-tool-failure) post_tool_failure ;;
  post-tool-use) post_tool_use ;;
esac
exit 0
