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
  if [ -f "$store" ]; then
    nsit_lock "$root" && nsit_render "$root"
    nsit_unlock
  fi
  printf '%s' "$input" | nsit_jq -c \
    --slurpfile s <(cat "$store" 2>/dev/null || echo '{"rules":[]}') \
    --arg root "$root" --arg cli "$NSIT_HOME/bin/nsit" \
    'include "hooks"; session_start_output($s[0]; $root; $cli)' 2>/dev/null
}

pre_tool_use() {
  [ -f "$store" ] || return 0
  local viol="$root/.claude/nsit/local/violations.json" result hits tmp
  result="$(printf '%s' "$input" | nsit_jq -c \
    --slurpfile s "$store" \
    --slurpfile v <(cat "$viol" 2>/dev/null || echo '{}') \
    --arg root "$root" \
    'include "hooks"; pre_tool_use($s[0]; $v[0]; $root)' 2>/dev/null)" || return 0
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

case "$event" in
  session-start) session_start ;;
  pre-tool-use) pre_tool_use ;;
esac
exit 0
