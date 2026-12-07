# common.sh: shared helpers for the hooks and the nsit CLI.
# Sourced, not run. Bash 3.2 compatible (macOS /bin/bash); no GNU-only options.

NSIT_LIB="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NSIT_HOME="$(dirname "$NSIT_LIB")"
NSIT_LOCKED=""

nsit_jq() { jq -L "$NSIT_LIB" "$@"; }
NSIT_ROOT=""

nsit_now_iso() { date -u +%Y-%m-%dT%H:%M:%SZ; }
nsit_now_epoch() { date -u +%s; }

# The project a hook runs for: an existing store at or above the session folder, else the session folder.
nsit_root_from_hook() {
  local start="$1" d="$1"
  while [ -n "$d" ] && [ "$d" != "/" ]; do
    [ -f "$d/.claude/nsit/rules.json" ] && { printf '%s\n' "$d"; return; }
    d="$(dirname "$d")"
  done
  printf '%s\n' "$start"
}

# The project the nsit CLI works on: NSIT_PROJECT_DIR (set by the SessionStart hook),
# else an existing store at or above the current folder, else the git top level, else here.
nsit_root_from_cli() {
  if [ -n "${NSIT_PROJECT_DIR:-}" ] && [ -d "$NSIT_PROJECT_DIR" ]; then printf '%s\n' "$NSIT_PROJECT_DIR"; return; fi
  local d="$PWD" top
  while [ -n "$d" ] && [ "$d" != "/" ]; do
    [ -f "$d/.claude/nsit/rules.json" ] && { printf '%s\n' "$d"; return; }
    d="$(dirname "$d")"
  done
  if top="$(git rev-parse --show-toplevel 2>/dev/null)" && [ -n "$top" ]; then printf '%s\n' "$top"; return; fi
  printf '%s\n' "$PWD"
}

nsit_store() { printf '%s\n' "$1/.claude/nsit/rules.json"; }

# Create .claude/nsit with an empty store and a .gitignore for per-machine state.
nsit_ensure_store() {
  local d="$1/.claude/nsit"
  mkdir -p "$d/local" || return 1
  [ -f "$d/.gitignore" ] || printf '# never-say-it-twice: per-machine state, not shared\nlocal/\n.lock/\n.tmp.*\n' > "$d/.gitignore"
  [ -f "$d/rules.json" ] || printf '{\n  "version": 1,\n  "next_id": 1,\n  "rules": []\n}\n' > "$d/rules.json"
}

# A lock that works the same on macOS and Linux (mkdir is atomic; no flock needed).
nsit_lock() {
  local d="$1/.claude/nsit" i=0
  mkdir -p "$d" 2>/dev/null || return 1
  while ! mkdir "$d/.lock" 2>/dev/null; do
    i=$((i + 1))
    if [ "$i" -ge 50 ]; then rm -rf "$d/.lock"; i=0; fi   # a lock older than ~5s is stale
    sleep 0.1
  done
  NSIT_LOCKED="$d/.lock"
  trap 'nsit_unlock' EXIT
}
nsit_unlock() {
  [ -n "$NSIT_LOCKED" ] && rmdir "$NSIT_LOCKED" 2>/dev/null
  NSIT_LOCKED=""
}

# The project's .env-style files, concatenated: the values to redact. Never printed elsewhere.
nsit_env_text() {
  local root="$1" f
  find "$root" -maxdepth 3 \( -name node_modules -o -name .git -o -name vendor \) -prune -o -type f -name '.env*' -print 2>/dev/null |
    while IFS= read -r f; do
      case "$f" in *.example|*.sample|*.template|*.dist) continue ;; esac
      cat "$f" 2>/dev/null
      printf '\n'
    done
}

# stdin: a whole store as JSON. Redacts every string, then replaces rules.json atomically.
nsit_store_write() {
  local root="$1" store tmp
  store="$(nsit_store "$root")"
  tmp="$(mktemp "$root/.claude/nsit/.tmp.XXXXXX")" || return 1
  if nsit_jq --rawfile envtext <(nsit_env_text "$root") 'include "redact"; redact_all($envtext)' > "$tmp"; then
    mv "$tmp" "$store"
  else
    rm -f "$tmp"; return 1
  fi
}

# stdin: JSON. Redacts every string, then replaces $2 (a file under the project) atomically.
# Used for per-machine state that still persists, like the failure log.
nsit_json_write() {
  local root="$1" dest="$2" tmp
  mkdir -p "$(dirname "$dest")" || return 1
  tmp="$(mktemp "$root/.claude/nsit/.tmp.XXXXXX")" || return 1
  if nsit_jq --rawfile envtext <(nsit_env_text "$root") 'include "redact"; redact_all($envtext)' > "$tmp"; then
    mv "$tmp" "$dest"
  else
    rm -f "$tmp"; return 1
  fi
}

# Write stdin to a file only if the content changed.
nsit_write_if_changed() {
  local dest="$1" tmp
  tmp="$(mktemp "${dest}.tmp.XXXXXX")" || return 1
  cat > "$tmp"
  if [ -f "$dest" ] && cmp -s "$tmp" "$dest"; then rm -f "$tmp"; else mv "$tmp" "$dest"; fi
}

# The project's hand-written instruction files, relative to the root: CLAUDE.md, .claude/CLAUDE.md,
# CLAUDE.local.md, nested CLAUDE.md files and .claude/rules/*.md (not the ones we render).
nsit_md_files() {
  local root="$1" f
  {
    for f in CLAUDE.md .claude/CLAUDE.md CLAUDE.local.md; do [ -f "$root/$f" ] && printf '%s\n' "$f"; done
    if git -C "$root" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
      git -C "$root" ls-files -co --exclude-standard -- '*CLAUDE.md' '*CLAUDE.local.md' '.claude/rules/*.md' 2>/dev/null
    else
      (cd "$root" && find . \( -name node_modules -o -name .git \) -prune -o \
        \( -name CLAUDE.md -o -name CLAUDE.local.md -o -path './.claude/rules/*.md' \) -type f -print 2>/dev/null) | sed 's|^\./||'
    fi
  } | grep -v '^\.claude/rules/nsit/' | awk '!seen[$0]++' | head -n 50 |
    while IFS= read -r f; do [ -f "$root/$f" ] && printf '%s\n' "$f"; done
}

# Those files as JSON: [{file, text}]
nsit_md_json() {
  local root="$1" f out='[]'
  while IFS= read -r f; do
    out="$(printf '%s' "$out" | jq -c --arg f "$f" --rawfile t "$root/$f" '. + [{file: $f, text: $t}]')"
  done < <(nsit_md_files "$root")
  printf '%s\n' "$out"
}

# Regenerate CLAUDE.md's managed block and .claude/rules/nsit/*.md from the store. Caller holds the lock.
nsit_render() {
  local root="$1" store md dir id name keep
  store="$(nsit_store "$root")"
  [ -f "$store" ] || return 0

  md="$root/CLAUDE.md"
  [ ! -f "$md" ] && [ -f "$root/.claude/CLAUDE.md" ] && md="$root/.claude/CLAUDE.md"
  if [ -f "$md" ]; then
    nsit_jq -j --slurpfile s "$store" -R -s 'include "render"; splice_block($s[0] | claude_block)' "$md" | nsit_write_if_changed "$md"
    # don't leave behind a CLAUDE.md that is only whitespace
    if ! grep -q '[^[:space:]]' "$md" 2>/dev/null; then rm -f "$md"; fi
  else
    block="$(nsit_jq -r 'include "render"; claude_block' "$store")"
    [ -n "$block" ] && printf '%s\n' "$block" > "$md"
  fi

  dir="$root/.claude/rules/nsit"
  keep=" "
  for id in $(nsit_jq -r 'include "render"; active_rules[] | select(((.scope.paths // []) | length) > 0 and session_of == null) | .id' "$store"); do
    mkdir -p "$dir"
    name="$(nsit_jq -r --arg id "$id" 'include "render"; .rules[] | select(.id == $id) | scoped_file_name' "$store")"
    nsit_jq -j --arg id "$id" 'include "render"; .rules[] | select(.id == $id) | scoped_file_content' "$store" | nsit_write_if_changed "$dir/$name"
    keep="$keep$name "
  done
  if [ -d "$dir" ]; then
    for f in "$dir"/R*.md; do
      [ -f "$f" ] || continue
      case "$keep" in *" $(basename "$f") "*) ;; *) rm -f "$f" ;; esac
    done
    rmdir "$dir" 2>/dev/null
    rmdir "$root/.claude/rules" 2>/dev/null
  fi
  return 0
}

. "$NSIT_LIB/check.sh"
