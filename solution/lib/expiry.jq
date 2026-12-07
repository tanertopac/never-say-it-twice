# expiry.jq: which rules have ended, and which have gone stale. jq 1.6+.
# The shell evaluates each leaf condition (git, files) in lib/check.sh; this file
# turns rules into leaves and applies the results back to the store.
include "render";

# "v2.10.1-rc1" -> [2, 10, 1]
def ver_core: tostring | ltrimstr("v") | ltrimstr("V") | sub("[-+].*$"; "") | [scan("[0-9]+") | tonumber] | (. + [0, 0, 0])[:3];
def ver_gte($a; $b): ($a | ver_core) >= ($b | ver_core);

def _leaf($key; $r):
  if .type == "all" then (.of | to_entries[] | .key as $i | .value | _leaf("\($key).\($i)"; $r))
  else {key: $key, type, value: ((.value // "") | tostring), into: (.into // ""), into_at: (.into_at // ""),
        file: (.file // ""), name: (.name // ""), pattern: (.pattern // ""), created: ($r.created // "")} end;

# Every condition to evaluate for the active rules: end conditions (key R2.e0, R2.e0.1 inside "all")
# and anchors (key R2.a0; true means the anchored file or script is missing).
def check_leaves:
  [ .rules[]? | select(.status == "active") | . as $r
    | (((.expires // []) | to_entries[] | .key as $i | .value | _leaf("\($r.id).e\($i)"; $r)),
       ((.anchors // []) | to_entries[] | {key: "\($r.id).a\(.key)", type: "anchor", value: .value,
          into: "", into_at: "", file: "", name: "", pattern: "", created: ($r.created // "")})) ];

# One line per leaf, fields split by the unit separator (tabs would collapse empty fields in bash's read).
def _row: map(tostring | gsub("[\n\r\u001f]"; " ")) | join("\u001f");
def leaves_rows: .[] | [.key, .type, .value, .into, .into_at, .file, .name, .pattern, .created] | _row;

def _met($res; $key):
  if .type == "all" then all(.of | to_entries[] | .key as $i | .value | _met($res; "\($key).\($i)"); .)
  else $res[$key] == true end;

# The first end condition of a rule that is met now, or null.
def ended_by($res):
  .id as $id | [(.expires // []) | to_entries[] | .key as $i | .value | select(_met($res; "\($id).e\($i)"))] | .[0];

def _missing($res): .id as $id | [(.anchors // []) | to_entries[] | select($res["\($id).a\(.key)"] == true) | .value];


# Apply evaluated leaves: end rules whose condition is met, flag (or unflag) stale ones.
# Output: {store, changed, ended: [{id, text, why}], stale: [{id, text, missing}]}
def apply_checks($res; $now_iso):
  reduce range(0; .rules | length) as $i ({store: ., changed: false, ended: [], stale: []};
    .store.rules[$i] as $r
    | if $r.status != "active" then .
      else ($r | ended_by($res)) as $e
      | ($r | _missing($res)) as $m
      | if $e != null then
          ($e | if .type == "session" then "the session it was made for has ended" else "until " + expiry_clause end) as $why
          | .store.rules[$i] |= (.status = "expired" | .status_reason = "its end condition was met: \($why)" | .ended = $now_iso | del(.stale))
          | .changed = true
          | .ended += [{id: $r.id, text: $r.text, why: $why}]
        elif ($m | length) > 0 then
          (if ($r.stale.missing // []) != $m then .changed = true else . end)
          | .store.rules[$i].stale = {missing: $m, since: ($r.stale.since // $now_iso)}
          | .stale += [{id: $r.id, text: $r.text, missing: [$m[] | _anchor_text]}]
        elif $r.stale != null then
          .store.rules[$i] |= del(.stale) | .changed = true
        else . end
      end);

# Hand-written CLAUDE.md lines (outside our block) that name project paths or scripts.
# Output rows (unit-separated): line number, kind (path|script|make), token. The shell checks which are missing.
def claude_md_refs:
  split("\n") | to_entries
  | reduce .[] as $l ({in_block: false, out: []};
      if ($l.value | test("<!-- nsit:begin")) then .in_block = true
      elif ($l.value | test("<!-- nsit:end")) then .in_block = false
      elif .in_block then .
      else .out += [$l] end)
  | .out[]
  | (.key + 1) as $n | .value as $line
  | ( ($line | scan("(?<![A-Za-z0-9_./:@~$-])(?:\\./)?([A-Za-z0-9_][A-Za-z0-9_.-]*(?:/[A-Za-z0-9_.-]+)+/?)(?![A-Za-z0-9_/(-])") | .[0]
        | select(test("[*{}]") | not) | select(test("^[0-9.]+/") | not) | [$n, "path", .]),
      ($line | scan("\\b(?:npm|pnpm|yarn|bun)\\s+run\\s+([A-Za-z0-9_:.-]+)") | .[0] | [$n, "script", .]),
      ($line | scan("`make\\s+([A-Za-z0-9_.-]+)") | .[0] | [$n, "make", .]),
      # CLAUDE.md imports: @path/to/file.md (not emails, not ~/ home paths)
      ($line | scan("(?:^|[\\s(])@((?:\\.{1,2}/)?[A-Za-z0-9_][A-Za-z0-9_./-]*\\.[A-Za-z0-9]+)") | .[0] | [$n, "import", .]) )
  | _row;
