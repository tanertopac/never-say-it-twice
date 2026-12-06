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

# Is one leaf condition met now? Exit 0 for yes. For anchors, "met" means the anchor is missing.
nsit_eval_leaf() {
  local source="$1" type="$2" value="$3" into="$4" into_at="$5" file="$6" name="$7" pattern="$8" created="$9"
  local ref iref tip f v
  case "$type" in
    date) [[ "$(date -u +%Y-%m-%d)" > "$value" ]] ;;
    session) [ "$source" = "startup" ] || [ "$source" = "clear" ] ;;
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
      nsit_git merge-base --is-ancestor "$tip" "$iref" || return 1
      if [ -n "$into_at" ] && nsit_git cat-file -e "$into_at^{commit}"; then
        ! nsit_git merge-base --is-ancestor "$tip" "$into_at"
      else
        return 0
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
        *) ! nsit_path_exists "$value" ;;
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
  local md n kind token top out='[]' rel
  for md in "$NSIT_ROOT/CLAUDE.md" "$NSIT_ROOT/.claude/CLAUDE.md"; do
    [ -f "$md" ] || continue
    rel="${md#"$NSIT_ROOT"/}"
    while IFS="$US" read -r n kind token; do
      case "$kind" in
        path)
          token="${token#./}"
          top="${token%%/*}"
          # only paths whose top folder is really in this project, so prose like "and/or" is ignored
          [ -d "$NSIT_ROOT/$top" ] || continue
          nsit_path_exists "$token" && continue ;;
        script) [ -f "$NSIT_ROOT/package.json" ] || continue; nsit_has_script "$token" && continue ;;
        make) nsit_has_make_target "$token" && continue ;;
        *) continue ;;
      esac
      out="$(jq -c --arg f "$rel" --argjson n "$n" --arg k "$kind" --arg t "$token" '. + [{file: $f, line: $n, kind: $k, token: $t}] | unique' <<<"$out")"
    done < <(nsit_jq -R -s -r 'include "expiry"; claude_md_refs' "$md" 2>/dev/null)
  done
  printf '%s\n' "$out"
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
  res="$(nsit_jq -r 'include "expiry"; check_leaves | leaves_rows' "$store" | nsit_eval_leaves "$source")" || return 1
  result="$(nsit_jq -c --argjson res "$res" --arg now "$(nsit_now_iso)" 'include "expiry"; apply_checks($res; $now)' "$store")" || return 1
  if [ "$(jq -r '.changed' <<<"$result")" = "true" ]; then
    jq '.store' <<<"$result" | nsit_store_write "$NSIT_ROOT" || return 1
  fi
  jq -c --argjson d "$docs" '{ended, stale, docs: $d}' <<<"$result"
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
