# check.sh: evaluate rules' end conditions and anchors against the project (git and files),
# and find hand-written CLAUDE.md lines that point at things that no longer exist.
# Sourced after common.sh. Bash 3.2 compatible. Read-only: no network, no git writes.

US=$'\037'

nsit_git() { git -C "$NSIT_ROOT" "$@" 2>/dev/null; }

# The branch a project merges into: origin's HEAD, else main, master, trunk or develop.
nsit_default_branch() {
  local b
  b="$(nsit_git symbolic-ref -q --short refs/remotes/origin/HEAD)" && [ -n "$b" ] && { printf '%s\n' "${b#origin/}"; return; }
  for b in main master trunk develop; do
    nsit_git show-ref --verify -q "refs/heads/$b" && { printf '%s\n' "$b"; return; }
  done
  nsit_git symbolic-ref -q --short HEAD
}

# A branch name -> a ref that exists (local first, then origin), or nothing.
nsit_branch_ref() {
  local r
  for r in "refs/heads/$1" "refs/remotes/origin/$1"; do
    nsit_git show-ref --verify -q "$r" && { printf '%s\n' "$r"; return 0; }
  done
  return 1
}

# The version a project file declares: package.json, pyproject.toml, Cargo.toml, VERSION, ...
nsit_file_version() {
  local f="$NSIT_ROOT/$1"
  [ -f "$f" ] || return 1
  case "$1" in
    *.json) jq -r '.version // empty' "$f" 2>/dev/null ;;
    VERSION|*/VERSION|version.txt|*.version) head -n 1 "$f" | tr -d '[:space:]' ;;
    *) grep -m 1 -E '^[[:space:]]*version[[:space:]]*=' "$f" | sed -E 's/^[^=]*=[[:space:]]*["'\'']?([^"'\'' ]*).*/\1/' ;;
  esac
}

nsit_ver_gte() { jq -n -e -L "$NSIT_LIB" --arg a "$1" --arg b "$2" 'include "expiry"; ver_gte($a; $b)' >/dev/null 2>&1; }

# The version of a dependency the project declares, from the usual manifest files.
nsit_dep_version() {
  local n="$1" f v b='["'"'"'[:space:]=<>~^!]'
  if [ -f "$NSIT_ROOT/package.json" ]; then
    v="$(jq -r --arg n "$n" '[.dependencies, .devDependencies, .peerDependencies, .optionalDependencies | objects | .[$n] | strings] | .[0] // empty' "$NSIT_ROOT/package.json" 2>/dev/null)"
    [ -n "$v" ] && { printf '%s\n' "$v" | sed -E 's/^[^0-9]*//'; return; }
  fi
  for f in requirements.txt requirements-dev.txt pyproject.toml Pipfile Cargo.toml go.mod Gemfile; do
    [ -f "$NSIT_ROOT/$f" ] || continue
    v="$(grep -i -m 1 -E "(^|$b)$(printf '%s' "$n" | sed 's/[.[\*^$/]/\\&/g')$b[^0-9]*[0-9]" "$NSIT_ROOT/$f" | sed -E 's/.*'"$(printf '%s' "$n" | sed 's/[.[\*^$/]/\\&/g')"'[^0-9]*([0-9][0-9.]*).*/\1/')"
    [ -n "$v" ] && { printf '%s\n' "$v"; return; }
  done
  return 1
}

nsit_has_script() { [ -f "$NSIT_ROOT/package.json" ] && jq -e --arg s "$1" '.scripts[$s] != null' "$NSIT_ROOT/package.json" >/dev/null 2>&1; }
nsit_has_make_target() {
  local m
  for m in Makefile makefile GNUmakefile; do
    [ -f "$NSIT_ROOT/$m" ] && grep -q -E "^$(printf '%s' "$1" | sed 's/[.[\*^$]/\\&/g')[[:space:]]*:" "$NSIT_ROOT/$m" && return 0
  done
  return 1
}
nsit_path_exists() { local p="${1#./}"; p="${p%/}"; [ -n "$p" ] && compgen -G "$NSIT_ROOT/$p" >/dev/null; }

# What a rule depends on is still there: the path exists, and a folder still holds at least one file
# (git mv and plain moves leave empty folders behind).
nsit_anchor_exists() {
  local p="${1#./}"; p="${p%/}"
  nsit_path_exists "$p" || return 1
  [ -d "$NSIT_ROOT/$p" ] || return 0
  find "$NSIT_ROOT/$p" -type f -print 2>/dev/null | head -n 1 | grep -q .
}

# Was branch tip $1 squash-merged into $2? Looks only at commits the target got after the rule was made
# (after $3, the target's tip then, or since date $4): one whose diff is the branch's whole diff (patch-id),
# or whose message has the title of one of the branch's commits (15+ characters, 3+ words), alone or as
# "* title" (GitHub's squash body).
nsit_squash_merged() {
  local tip="$1" iref="$2" into_at="$3" created="$4" base range pid titles
  base="$(nsit_git merge-base "$tip" "$iref")" || return 1
  [ "$base" != "$tip" ] || return 1
  if [ -n "$into_at" ] && nsit_git cat-file -e "$into_at^{commit}" 2>/dev/null; then range=("$into_at..$iref")
  else range=("$iref" "--since=$created"); fi
  pid="$(nsit_git diff "$base" "$tip" | nsit_git patch-id --stable | cut -d' ' -f1)"
  if [ -n "$pid" ] && nsit_git log -p --no-merges --max-count=300 --format='commit %H' "${range[@]}" |
       nsit_git patch-id --stable | cut -d' ' -f1 | grep -qx "$pid"; then
    return 0
  fi
  # titles short enough to be generic ("wip", "fix tests") could match anything: only distinctive ones
  titles="$(nsit_git log --format='%s' "$base..$tip" | sed -E 's/[[:space:]]+$//' | awk 'length >= 15 && NF >= 3' | head -n 50)"
  [ -n "$titles" ] || return 1
  nsit_git log --no-merges --max-count=300 --format='%B' "${range[@]}" |
    sed -E 's/^[[:space:]]*[*-][[:space:]]+//; s/[[:space:]]+$//' | grep -Fxq -f <(printf '%s\n' "$titles")
}

# Is one leaf condition met now? Exit 0 for yes. For anchors, "met" means the anchor is missing.
nsit_eval_leaf() {
  local source="$1" type="$2" value="$3" into="$4" into_at="$5" file="$6" name="$7" pattern="$8" created="$9"
  local ref iref tip f v
  case "$type" in
    date) [[ "$(date -u +%Y-%m-%d)" > "$value" ]] ;;
    session)
      if [ -z "$value" ]; then
        # an old session rule, not tied to a session: ends at any fresh start
        [ "$source" = "startup" ] || [ "$source" = "clear" ]
      else
        # ends when its own session is cleared, or hasn't been seen for NSIT_SESSION_DAYS (7) days
        [ "$source" = "clear" ] && [ "${NSIT_CUR_SESSION:-}" = "$value" ] && return 0
        v="$(jq -r --arg s "$value" '.[$s] // empty' "$NSIT_ROOT/.claude/nsit/local/sessions.json" 2>/dev/null)"
        [ -n "$v" ] || v="$created"
        [ -n "$v" ] && jq -n -e --arg l "$v" --argjson d "${NSIT_SESSION_DAYS:-7}" '(now - ($l | fromdateiso8601)) >= ($d * 86400)' >/dev/null 2>&1
      fi ;;
    manual) return 1 ;;
    branch_exists) nsit_branch_ref "$value" >/dev/null ;;
    branch_deleted) ! nsit_branch_ref "$value" >/dev/null && nsit_git rev-parse --git-dir >/dev/null ;;
    branch_merged)
      [ -n "$into" ] || into="$(nsit_default_branch)"
      iref="$(nsit_branch_ref "$into")" || return 1
      # a merge commit that names the branch, made after the rule
      nsit_git log "$iref" --since="$created" -i -E --format='%s' \
        --grep="^Merge (remote-tracking )?branch '?(origin/)?$value'?( |$)" --grep="^Merge pull request #[0-9]+ from [^ ]*/$value( |$)" --grep="^Merge branch '$value' into" |
        grep -q . && return 0
      # or the branch's tip is now in the target, with work the target didn't have when the rule was made
      ref="$(nsit_branch_ref "$value")" || return 1
      tip="$(nsit_git rev-parse "$ref")" || return 1
      if nsit_git merge-base --is-ancestor "$tip" "$iref"; then
        if [ -n "$into_at" ] && nsit_git cat-file -e "$into_at^{commit}"; then
          ! nsit_git merge-base --is-ancestor "$tip" "$into_at"
        else
          return 0
        fi
      else
        # squash merge: the branch's commits aren't in the target, but its work is
        nsit_squash_merged "$tip" "$iref" "$into_at" "$created"
      fi ;;
    pr_merged)
      iref="$(nsit_branch_ref "$(nsit_default_branch)")" || iref=HEAD
      nsit_git log "$iref" --since="$created" -E --format='%s' \
        --grep="^Merge pull request #$value( |$)" --grep="\(#$value\)" --grep="See merge request .*!$value( |$)" | grep -q . ;;
    commit_matches) nsit_git log --all --since="$created" -i -E --format='%H' --grep="$value" | grep -q . ;;
    tag_exists) nsit_git tag -l "$value" | grep -q . ;;
    version_tag_gte)
      nsit_git tag -l | grep -E '^[vV]?[0-9]+(\.[0-9]+)*' | jq -R -s -e -L "$NSIT_LIB" --arg b "$value" \
        'include "expiry"; split("\n") | map(select(. != "")) | any(.[]; ver_gte(.; $b))' >/dev/null 2>&1 ;;
    version_gte)
      if [ -n "$file" ]; then v="$(nsit_file_version "$file")"
      else for f in package.json pyproject.toml Cargo.toml VERSION setup.cfg; do v="$(nsit_file_version "$f")" && [ -n "$v" ] && break; done; fi
      [ -n "$v" ] && nsit_ver_gte "$v" "$value" ;;
    changelog_has)
      if [ -z "$file" ]; then for f in CHANGELOG.md CHANGES.md HISTORY.md CHANGELOG; do [ -f "$NSIT_ROOT/$f" ] && { file="$f"; break; }; done; fi
      [ -n "$file" ] && [ -f "$NSIT_ROOT/$file" ] && grep -E '^(#|\[?v?[0-9])' "$NSIT_ROOT/$file" | grep -q -F "$value" ;;
    dependency_gte) v="$(nsit_dep_version "$name")" && [ -n "$v" ] && nsit_ver_gte "$v" "$value" ;;
    file_contains) [ -f "$NSIT_ROOT/$file" ] && grep -q -E -- "$pattern" "$NSIT_ROOT/$file" ;;
    file_lacks) [ ! -f "$NSIT_ROOT/$file" ] || ! grep -q -E -- "$pattern" "$NSIT_ROOT/$file" ;;
    path_exists) nsit_path_exists "$value" ;;
    path_missing) ! nsit_path_exists "$value" ;;
    anchor)
      case "$value" in
        script:*) ! nsit_has_script "${value#script:}" ;;
        make:*) ! nsit_has_make_target "${value#make:}" ;;
        *) ! nsit_anchor_exists "$value" ;;
      esac ;;
    *) return 1 ;;
  esac
}

# stdin: leaf rows from expiry.jq. stdout: {"<key>": true|false, ...}
nsit_eval_leaves() {
  local source="$1" key type value into into_at file name pattern created out='{}'
  while IFS="$US" read -r key type value into into_at file name pattern created; do
    [ -n "$key" ] || continue
    if nsit_eval_leaf "$source" "$type" "$value" "$into" "$into_at" "$file" "$name" "$pattern" "$created"; then
      out="$(jq -c --arg k "$key" '.[$k] = true' <<<"$out")"
    else
      out="$(jq -c --arg k "$key" '.[$k] = false' <<<"$out")"
    fi
  done
  printf '%s\n' "$out"
}

# Hand-written CLAUDE.md lines that mention a project path, script or make target that is gone.
# stdout: [{file, line, kind, token}]
nsit_docs_stale() {
  local f md n kind token top dir out='[]'
  while IFS= read -r f; do
    md="$NSIT_ROOT/$f"
    dir="$(dirname "$f")"; [ "$dir" = "." ] && dir=""
    case "$f" in .claude/*) dir="" ;; esac
    while IFS="$US" read -r n kind token; do
      case "$kind" in
        path)
          token="${token#./}"
          top="${token%%/*}"
          # only paths whose top folder is really in this project (or next to this file),
          # so prose like "and/or" is ignored
          if [ -d "$NSIT_ROOT/$top" ]; then nsit_path_exists "$token" && continue
          elif [ -n "$dir" ] && [ -d "$NSIT_ROOT/$dir/$top" ]; then nsit_path_exists "$dir/$token" && continue
          else continue; fi ;;
        script) [ -f "$NSIT_ROOT/package.json" ] || continue; nsit_has_script "$token" && continue ;;
        make) nsit_has_make_target "$token" && continue ;;
        import)
          # imports are relative to the file that has them
          [ -e "$(dirname "$md")/$token" ] && continue ;;
        *) continue ;;
      esac
      out="$(jq -c --arg f "$f" --argjson n "$n" --arg k "$kind" --arg t "$token" '. + [{file: $f, line: $n, kind: $k, token: $t}] | unique' <<<"$out")"
    done < <(nsit_jq -R -s -r 'include "expiry"; claude_md_refs' "$md" 2>/dev/null)
  done < <(nsit_md_files "$NSIT_ROOT")
  printf '%s\n' "$out"
}

# Rules follow a moved folder or file: rewrite the rules that point at $2 to point at $3.
# Caller holds the lock. stdout: [{id, text, paths, from, to}] (empty when no rule pointed there).
nsit_apply_move() {
  local root="$1" from="$2" to="$3" why="${4:-moved}" store result
  store="$(nsit_store "$root")"
  [ -f "$store" ] || { echo '[]'; return 0; }
  result="$(nsit_jq -c --arg o "$from" --arg n "$to" --arg now "$(nsit_now_iso)" --arg why "$why" \
    'include "store"; move_rules($o; $n; $now; $why)' "$store")" || { echo '[]'; return 1; }
  if [ "$(jq '.moved | length' <<<"$result")" != "0" ]; then
    jq '.store' <<<"$result" | nsit_store_write "$root" || { echo '[]'; return 1; }
  fi
  jq -c '.moved' <<<"$result"
}

# Where did a missing folder or file go? Asks git: renames committed since the rule was made,
# staged renames, and unstaged moves (deleted files matched to new files by content).
# Prints the new path only when the files all agree on one place that exists now.
nsit_find_move() {
  local a="${1#./}" created="$2" pairs
  a="${a%/}"
  [ -n "$a" ] && nsit_git rev-parse --git-dir >/dev/null || return 1
  pairs="$( {
    nsit_git log --since="$created" -M --diff-filter=R --name-status --format='' | awk -F'\t' '$1 ~ /^R/ {print $2 "\t" $3}'
    nsit_git diff --cached -M --diff-filter=R --name-status | awk -F'\t' '$1 ~ /^R/ {print $2 "\t" $3}'
    nsit_moved_by_content "$a"
  } | awk -F'\t' -v a="$a" '$1 == a || index($1, a "/") == 1' )"
  [ -n "$pairs" ] || return 1
  printf '%s\n' "$pairs" | jq -R -s -r --arg a "$a" '
    [ split("\n")[] | select(length > 0) | split("\t") | {old: .[0], new: .[1]}
      | if .old == $a then .new
        else (.old | ltrimstr($a + "/")) as $rest
          | if (.new | endswith("/" + $rest)) then (.new | rtrimstr("/" + $rest)) else null end
        end ] as $to
    | ($to | map(select(. != null)) | unique) as $u
    | if ($u | length) == 1 and ($to | all(. != null)) then $u[0] else empty end' |
    while IFS= read -r t; do nsit_anchor_exists "$t" && printf '%s\n' "$t"; done | grep .
}

# Unstaged moves inside a git project: tracked files under $1 that are gone from disk,
# matched by content to untracked files. stdout: "old<TAB>new" lines.
nsit_moved_by_content() {
  local a="$1" gone new line p
  gone="$(mktemp "$NSIT_ROOT/.claude/nsit/.tmp.gone.XXXXXX" 2>/dev/null)" || return 0
  new="$(mktemp "$NSIT_ROOT/.claude/nsit/.tmp.new.XXXXXX" 2>/dev/null)" || { rm -f "$gone"; return 0; }
  nsit_git ls-files -s -- "$a" | while IFS= read -r line; do
    p="${line#*$'\t'}"
    [ -e "$NSIT_ROOT/$p" ] || printf '%s %s\n' "$(printf '%s' "$line" | awk '{print $2}')" "$p"
  done > "$gone"
  if [ -s "$gone" ]; then
    ( cd "$NSIT_ROOT" && git ls-files --others --exclude-standard 2>/dev/null | grep -v '^\.claude/nsit/' | head -n 2000 > "$new.paths"
      git hash-object --stdin-paths < "$new.paths" 2>/dev/null | paste -d ' ' - "$new.paths" > "$new" )
    awk 'NR == FNR { old[$1] = substr($0, length($1) + 2); next }
         ($1 in old) { print old[$1] "\t" substr($0, length($1) + 2) }' "$gone" "$new"
  fi
  rm -f "$gone" "$new" "$new.paths"
}

# Evaluate every active rule; expire and flag stale ones in the store. Caller holds the lock.
# stdout: {ended: [...], stale: [...], docs: [...]}
nsit_check() {
  NSIT_ROOT="$1"
  local source="${2:-check}" store res result docs
  store="$(nsit_store "$NSIT_ROOT")"
  docs="$(nsit_docs_stale)"
  if [ ! -f "$store" ]; then
    jq -n -c --argjson d "$docs" '{ended: [], stale: [], docs: $d}'; return 0
  fi
  # rules follow folders and files that were moved or renamed since they were made
  local moved='[]' id anchor created m to
  while IFS="$US" read -r id anchor created; do
    [ -n "$anchor" ] || continue
    nsit_anchor_exists "$anchor" && continue
    to="$(nsit_find_move "$anchor" "$created")" || continue
    m="$(nsit_apply_move "$NSIT_ROOT" "$anchor" "$to" "found in git: \"${anchor%/}\" was moved to \"$to\"")"
    moved="$(jq -c --argjson m "$m" '. + $m' <<<"$moved")"
  done < <(jq -r --arg us "$US" '.rules[] | select(.status == "active") | . as $r | (.anchors // [])[]
             | select(startswith("script:") or startswith("make:") | not) | [$r.id, ., ($r.created // "")] | join($us)' "$store")
  res="$(nsit_jq -r 'include "expiry"; check_leaves | leaves_rows' "$store" | nsit_eval_leaves "$source")" || return 1
  result="$(nsit_jq -c --argjson res "$res" --arg now "$(nsit_now_iso)" 'include "expiry"; apply_checks($res; $now)' "$store")" || return 1
  if [ "$(jq -r '.changed' <<<"$result")" = "true" ]; then
    jq '.store' <<<"$result" | nsit_store_write "$NSIT_ROOT" || return 1
  fi
  jq -c --argjson d "$docs" --argjson mv "$moved" '{ended, stale, docs: $d, moved: $mv}' <<<"$result"
}

# Files, folders and scripts a new rule depends on, found in its text and globs, that exist now.
# If one disappears later, the rule is flagged as possibly stale. stdout: JSON array.
nsit_auto_anchors() {
  NSIT_ROOT="$1"
  local text="$2" globs="$3" out='[]' t
  while IFS= read -r t; do
    [ -n "$t" ] || continue
    case "$t" in
      script:*) nsit_has_script "${t#script:}" || continue ;;
      make:*) nsit_has_make_target "${t#make:}" || continue ;;
      *) nsit_path_exists "$t" || continue
         t="${t%/}"; [ -d "$NSIT_ROOT/$t" ] && t="$t/" ;;
    esac
    out="$(jq -c --arg t "$t" '. + [$t] | unique' <<<"$out")"
  done < <(jq -n -r --arg text "$text" --argjson globs "$globs" '
      ($globs[] | sub("[*?{\\[].*$"; "") | sub("[^/]*$"; "") | select(length > 0)),
      ($text | scan("(?<![A-Za-z0-9_./:@~$-])(?:\\./)?([A-Za-z0-9_][A-Za-z0-9_.-]*(?:/[A-Za-z0-9_.-]+)+/?)") | .[0] | ltrimstr("./")),
      ($text | scan("(?<![A-Za-z0-9_./-])([A-Za-z0-9_-]+\\.(?:json|ya?ml|toml|lock|js|mjs|cjs|ts|tsx|jsx|py|rb|go|rs|sh|md|cfg|ini|env\\.example|sql))(?![A-Za-z0-9_/-])") | .[0]),
      ($text | scan("\\b(?:npm|pnpm|yarn|bun)\\s+(?:run\\s+)?([A-Za-z0-9_:.-]+)") | .[0]
         | select(IN("install", "i", "ci", "add", "remove", "exec", "dlx", "x", "run", "test", "start", "publish", "update", "up", "why", "init") | not) | "script:" + .),
      ($text | scan("\\b(?:npm|pnpm|yarn|bun)\\s+run\\s+(test|start)\\b") | .[0] | "script:" + .),
      ($text | scan("`make\\s+([A-Za-z0-9_.-]+)") | .[0] | "make:" + .)' 2>/dev/null)
  printf '%s\n' "$out"
}

# Who wrote each line of the given instruction files, and when (git blame): {"FILE:LINE": {author, date}}
nsit_blame_json() {
  local f
  for f in "$@"; do
    git -C "$NSIT_ROOT" blame --line-porcelain -- "$f" 2>/dev/null |
      awk -v f="$f" -v us="$US" '
        /^[0-9a-f]+ [0-9]+ [0-9]+/ { line = $3; next }
        /^author / { a = substr($0, 8); next }
        /^author-time / { t = $2; next }
        /^\t/ { if (a != "Not Committed Yet") print f us line us a us t }'
  done | jq -R -s -c --arg us "$US" '
    [split("\n")[] | select(length > 0) | split($us)
     | {key: "\(.[0]):\(.[1])", value: {author: .[2], date: (.[3] | tonumber | todate | .[0:10])}}] | from_entries'
}

# The folders of this project that hold files (for "only about one folder").
nsit_project_dirs() {
  { if git -C "$NSIT_ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
      git -C "$NSIT_ROOT" ls-files -co --exclude-standard 2>/dev/null
    else
      (cd "$NSIT_ROOT" && find . \( -name node_modules -o -name .git \) -prune -o -type f -print 2>/dev/null | sed 's|^\./||')
    fi; } | grep / | sed 's|/[^/]*$||' | awk -F/ '{ p = $1; print p; for (i = 2; i <= NF; i++) { p = p "/" $i; print p } }' |
    sort -u | head -n 2000 | jq -R -s -c 'split("\n") | map(select(length > 0))'
}

# The audit as JSON (see lib/audit.jq), with who wrote each line.
nsit_audit_json() {
  local root="$1" store mdjson docs dirs files f
  NSIT_ROOT="$root"; store="$(nsit_store "$root")"
  mdjson="$(nsit_md_json "$root")"
  docs="$(nsit_docs_stale)"
  dirs="$(nsit_project_dirs)"
  files=()
  while IFS= read -r f; do files+=("$f"); done < <(jq -r '.[].file' <<<"$mdjson")
  (cat "$store" 2>/dev/null || echo '{}') | nsit_jq -c \
    --slurpfile md <(printf '%s' "$mdjson") --argjson docs "$docs" --argjson dirs "$dirs" \
    --rawfile envtext <(nsit_env_text "$root") \
    --slurpfile blame <(if [ ${#files[@]} -gt 0 ]; then nsit_blame_json "${files[@]}"; else echo '{}'; fi) \
    'include "audit"; audit($md[0]; $docs; $dirs; $envtext) + {blame: $blame[0]}'
}

# Rules that never matter (lib/usage.jq). Thresholds: sessions and days without mattering, on this machine.
NSIT_UNUSED_SESSIONS="${NSIT_UNUSED_SESSIONS:-20}"
NSIT_UNUSED_DAYS="${NSIT_UNUSED_DAYS:-30}"
nsit_usage_file() { printf '%s\n' "$1/.claude/nsit/local/usage.json"; }

# Session start: count a new session (true/false) and start the clock for rules not seen here yet.
# Caller holds the lock.
nsit_usage_start() {
  local root="$1" f
  f="$(nsit_usage_file "$root")"
  mkdir -p "$root/.claude/nsit/local"
  (cat "$f" 2>/dev/null || echo '{}') |
    nsit_jq --slurpfile s "$(nsit_store "$root")" --arg now "$(nsit_now_iso)" --argjson new "$2" \
      'include "usage"; usage_start($s[0]; $now; $new)' | nsit_json_write "$root" "$f"
}

# These rules mattered now (ids as JSON). Takes the lock.
nsit_usage_mark() {
  local root="$1" f
  [ -n "$2" ] && [ "$2" != "[]" ] || return 0
  f="$(nsit_usage_file "$root")"
  mkdir -p "$root/.claude/nsit/local"
  nsit_lock "$root"
  (cat "$f" 2>/dev/null || echo '{}') |
    nsit_jq --argjson ids "$2" --arg now "$(nsit_now_iso)" 'include "usage"; usage_mark($ids; $now)' | nsit_json_write "$root" "$f"
  nsit_unlock
}

# Learned rules that never matter are retired; people's rules are suggested (once per $NSIT_UNUSED_SESSIONS
# sessions). Caller holds the lock and renders. stdout: {retired: [...], unused: [...]}
nsit_retire_unused() {
  local root="$1" f store found retire ids why
  f="$(nsit_usage_file "$root")"; store="$(nsit_store "$root")"
  [ -f "$f" ] && [ -f "$store" ] || { echo '{"retired":[],"unused":[]}'; return 0; }
  found="$(nsit_jq -c --slurpfile u "$f" --argjson now "$(nsit_now_epoch)" \
    --argjson ms "$NSIT_UNUSED_SESSIONS" --argjson md "$NSIT_UNUSED_DAYS" \
    'include "usage"; unused_rules($u[0]; $now; $ms; $md)' "$store")" || { echo '{"retired":[],"unused":[]}'; return 0; }
  retire="$(jq -c '[.[] | select(.learned)]' <<<"$found")"
  if [ "$retire" != "[]" ]; then
    ids="$(jq -c '[.[].id]' <<<"$retire")"
    why="$(jq -r '.[0] | "never mattered: its command hasn\u0027t run in \(.sessions) sessions over \(.days) days on this machine"' <<<"$retire")"
    nsit_jq --argjson ids "$ids" --arg why "$why" --arg now "$(nsit_now_iso)" \
      'include "usage"; retire_unused($ids; $why; $now)' "$store" | nsit_store_write "$root"
  fi
  # remember which people's rules were suggested, so the question waits another round
  jq --argjson ids "$(jq -c '[.[] | select(.suggest) | .id]' <<<"$found")" \
    '.sessions as $n | .rules = (reduce $ids[] as $id ((.rules // {}); .[$id].suggested_at = $n))' "$f" | nsit_json_write "$root" "$f"
  jq -c '{retired: [.[] | select(.learned)], unused: [.[] | select(.suggest)]}' <<<"$found"
}
