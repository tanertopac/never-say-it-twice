# tests/lib.sh: tiny assertion helpers. Sourced by tests/test_*.sh.
NSIT_SOLUTION="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
NSIT="$NSIT_SOLUTION/bin/nsit"
RUN="$NSIT_SOLUTION/hooks/run.sh"
unset NSIT_SESSION_ID NSIT_CUR_SESSION NSIT_PROJECT_DIR NSIT_SESSION_DAYS NSIT_UNUSED_SESSIONS NSIT_UNUSED_DAYS
PASS=0
FAIL=0

ok() { PASS=$((PASS + 1)); }
bad() { FAIL=$((FAIL + 1)); printf '  FAIL %s\n' "$1"; [ -n "${2:-}" ] && printf '       %s\n' "$2"; }

assert_eq() { [ "$2" = "$3" ] && ok || bad "$1" "expected [$3], got [$2]"; }
assert_contains() { case "$2" in *"$3"*) ok ;; *) bad "$1" "[$3] not in [$2]" ;; esac; }
assert_not_contains() { case "$2" in *"$3"*) bad "$1" "[$3] found in [$2]" ;; *) ok ;; esac; }

# jq with the plugin's modules
jql() { jq -L "$NSIT_SOLUTION/lib" "$@"; }

# A fresh git project in a temp folder; prints its path.
new_project() {
  local d
  d="$(mktemp -d "${TMPDIR:-/tmp}/nsit-test.XXXXXX")"
  ( cd "$d" && git init -q && git config user.name "Test Person" )
  printf '%s\n' "$d"
}

finish() {
  printf '%s: %d passed, %d failed\n' "$(basename "$0")" "$PASS" "$FAIL"
  [ "$FAIL" -eq 0 ]
}
