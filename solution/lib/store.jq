# store.jq: build, validate and change rules in .claude/nsit/rules.json. jq 1.6+.
# The functions here return {ok: true, store, rule} or {ok: false, error | similar};
# the nsit CLI writes the store (through redact) only when ok is true.

def _expiry_types: [
  "date", "session", "ttl_days", "branch_merged", "branch_deleted", "branch_exists",
  "pr_merged", "commit_matches", "tag_exists", "version_tag_gte", "version_gte",
  "changelog_has", "dependency_gte", "file_contains", "file_lacks",
  "path_exists", "path_missing", "all", "manual"
];

# Shorthands: "ttl_days:7" -> a date; "feature/x@main" -> into; "2.0.0@package.json" -> file;
# "react@19.0.0" -> name and version.
def _normalize_expiry($now):
  if .type == "ttl_days" then {type: "date", value: ($now + ((.value | tonumber) * 86400) | strftime("%Y-%m-%d"))}
  elif .type == "all" then .of |= map(_normalize_expiry($now))
  elif .type == "pr_merged" then .value |= (tostring | ltrimstr("#"))
  elif .type == "branch_merged" and .into == null and ((.value // "") | test("@")) then
    (.value | capture("^(?<b>[^@]+)@(?<i>.+)$")) as $m | {type, value: $m.b, into: $m.i}
  elif (.type | IN("version_gte", "changelog_has")) and .file == null and ((.value // "") | test("@")) then
    (.value | capture("^(?<v>[^@]+)@(?<f>.+)$")) as $m | {type, value: $m.v, file: $m.f}
  elif .type == "dependency_gte" and .name == null and ((.value // "") | test(".@.")) then
    (.value | capture("^(?<n>@?[^@]+)@(?<v>.+)$")) as $m | {type, name: $m.n, value: $m.v}
  else . end;

def _check_expiry:
  if (.type | IN(_expiry_types[])) | not then
    error("unknown expiry type \"\(.type)\". Known types: \(_expiry_types | join(", "))")
  elif .type == "date" and (((.value // "") | tostring | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}$")) | not) then
    error("a date expiry needs YYYY-MM-DD, got \"\(.value)\"")
  elif .type == "all" then
    (if (.of | type) != "array" or (.of | length) == 0 then error("an \"all\" expiry needs a non-empty \"of\" list")
     else .of |= map(_check_expiry) end)
  elif (.type | IN("file_contains", "file_lacks")) and (.file == null or .pattern == null) then
    error("\(.type) needs \"file\" and \"pattern\"; give it as JSON, e.g. {\"type\":\"\(.type)\",\"file\":\"config/flags.json\",\"pattern\":\"newCheckout\"}")
  elif .type == "dependency_gte" and (.name == null or .value == null) then
    error("dependency_gte needs a package and version, e.g. dependency_gte:react@19.0.0")
  elif (.type | IN("session", "manual", "all", "file_contains", "file_lacks") | not) and (((.value // "") | tostring | length) == 0) then
    error("a \(.type) expiry needs a value, e.g. \(.type):...")
  else . end;

# "type:value" or a JSON object -> a validated expiry condition.
def parse_expiry($now):
  (if startswith("{") then (try fromjson catch error("expiry is not valid JSON: \(.)"))
   else ((capture("^(?<t>[a-z_]+):(?<v>[\\s\\S]*)$") // null) as $m
         | if $m != null then {type: $m.t, value: $m.v} else {type: .} end) end)
  | _normalize_expiry($now)
  | _check_expiry;

def _stopwords: [
  "the", "and", "for", "with", "not", "don", "dont", "this", "that", "from", "into", "when",
  "until", "before", "after", "only", "all", "any", "are", "was", "its", "our", "you", "your",
  "must", "should", "always", "never", "make", "sure", "use", "using", "instead", "please"
];

def _words: ascii_downcase | [scan("[a-z0-9]+")] | map(select(length >= 3 and (IN(_stopwords[]) | not))) | unique;

# Share of distinct words two texts have in common (0..1).
def similarity($a; $b):
  ($a | _words) as $x | ($b | _words) as $y
  | ([$x[] | select(IN($y[]))] | length) as $common
  | (($x + $y) | unique | length) as $all
  | if $all == 0 then 0 else $common / $all end;

# Active rules that look like the same rule, or its opposite ("always X" vs "never X").
def similar_rules($text):
  [ .rules[] | select(.status == "active")
    | {id, text, score: similarity(.text; $text)} | select(.score >= 0.5) ]
  | sort_by(-.score);

# Hand-written instruction lines of a CLAUDE.md or rules file (outside our block, code fences and
# YAML front matter): [{id: "CLAUDE.md:7", file, line, raw, text}]
def md_lines($file):
  split("\n") | to_entries
  | reduce .[] as $l ({skip: false, fence: false, fm: false, out: []};
      ($l.value) as $t
      | if $l.key == 0 and ($t | test("^---\\s*$")) then .fm = true
        elif .fm then (if ($t | test("^---\\s*$")) then .fm = false else . end)
        elif ($t | test("<!-- nsit:begin")) then .skip = true
        elif ($t | test("<!-- nsit:end")) then .skip = false
        elif ($t | test("^\\s*(```|~~~)")) then .fence = (.fence | not)
        elif .skip or .fence then .
        elif ($t | test("^\\s*(#|<!--|\\||$)")) then .
        else .out += [{id: "\($file):\($l.key + 1)", file: $file, line: ($l.key + 1), raw: $t,
                       text: ($t | sub("^\\s*([-*+]|[0-9]+[.)])\\s+"; "") | sub("\\s+$"; ""))}] end)
  | [.out[] | select((.text | [scan("[A-Za-z0-9]+")] | length) >= 3)];

# $md is one instruction file {file, text} or a list of them; their hand-written lines.
def all_md_lines($md):
  [ ($md | if type == "array" then .[] elif type == "object" then . else empty end)
    | select(.text != null) | . as $f | $f.text | md_lines($f.file // "CLAUDE.md")[] ];

# Active rules, and hand-written instruction lines, that look like the same rule or its opposite.
def similar_with_md($text; $md):
  similar_rules($text)
  + [ all_md_lines($md)[] | {id, text, score: similarity(.text; $text)} | select(.score >= 0.5) ]
  | sort_by(-.score);

# Related, but below the look-alike bar: what the new rule might contradict or repeat in other words
# ("Use yarn" vs "Use npm for installing packages", "Indent with tabs" vs "Indent with 2 spaces").
# Word stems shared, or the same paths, task or command. Claude reads the list and decides.
def _stem:
  if length > 6 and test("ations?$") then sub("ations?$"; "")
  elif length > 5 and test("ings?$") then sub("ings?$"; "")
  elif length > 4 and test("ed$") then sub("ed$"; "")
  elif length > 3 and test("[^s]s$") then sub("s$"; "")
  else . end;
def _stems: [_words[] | _stem | select(length >= 3 and (IN(_stopwords[]) | not))] | unique;
def _glob_base: sub("[*?{\\[].*$"; "") | sub("/+$"; "");
def _paths_meet($a; $b):
  any($a[] | _glob_base; . as $x | any($b[] | _glob_base; . as $y
    | $x == "" or $y == "" or $x == $y or ($x | startswith($y + "/")) or ($y | startswith($x + "/"))));
def _scope_meets($n; $r):
  (($n.paths // []) | length) > 0 and (($r.paths // []) | length) > 0 and _paths_meet($n.paths; $r.paths)
  or any(($n.tasks // [])[]; IN(($r.tasks // [])[]))
  or any(($n.commands // [])[]; IN(($r.commands // [])[]));
def related_to($text; $scope; $md; $skip; $limit):
  ($text | _stems) as $mine
  | [ (.rules[] | select(.status == "active") | {id, text, scope: (.scope // {})}),
      (all_md_lines($md)[] | {id, text, scope: {}}) ]
  | map(select(.id | IN($skip[]) | not)
        | . as $c
        | {id, text,
           shared: [($c.text | _stems)[] | select(IN($mine[]))],
           same_scope: _scope_meets($scope; $c.scope)}
        | select((.shared | length) > 0 or .same_scope))
  | sort_by(-(.shared | length), (if .same_scope then 0 else 1 end))
  | .[:$limit];

def _check_args($a):
  if (($a.text // "") | test("^\\s*$")) then error("a rule needs text: nsit add --text \"...\"")
  elif ($a.kind // "instruction") | IN("instruction", "prohibition", "fact") | not then
    error("--kind must be instruction, prohibition or fact")
  elif ($a.mode // "escalate") | IN("remind", "escalate", "block") | not then
    error("--mode must be remind, escalate or block")
  elif any($a.guessed[]; IN("reason", "expires") | not) then
    error("--guessed takes reason or expires")
  else
    reduce ($a.block_commands[], $a.commands[]) as $p (null;
      (try ("" | test($p)) catch error("--block-command or --command is not a valid regex: \($p)")) | null)
    | $a
  end;

def _enforce($a):
  if (($a.block_commands | length) + ($a.block_paths | length)) == 0 then null
  else {
    tools: ((if ($a.block_commands | length) > 0 then ["Bash"] else [] end)
            + (if ($a.block_paths | length) > 0 then ["Bash", "Edit", "MultiEdit", "NotebookEdit", "Write"] else [] end)
            | unique),
    path_globs: $a.block_paths,
    command_patterns: $a.block_commands,
    mode: ($a.mode // "escalate"),
    alternative: $a.alternative
  } end;

def new_rule($a; $id; $now_iso; $now):
  {
    id: $id,
    text: ($a.text | sub("^\\s+"; "") | sub("\\s+$"; "")),
    kind: ($a.kind // (if (($a.block_commands | length) + ($a.block_paths | length)) > 0 then "prohibition" else "instruction" end)),
    scope: {paths: $a.paths, tasks: [$a.tasks[] | ascii_downcase | sub("^\\s+"; "") | sub("\\s+$"; "")], commands: $a.commands},
    enforce: _enforce($a),
    reason: $a.reason,
    author: $a.author,
    created: $now_iso,
    source: {type: ($a.source // "prompt"), quote: $a.quote},
    expires: [$a.expires[] | if type == "object" then (_normalize_expiry($now) | _check_expiry) else parse_expiry($now) end],
    anchors: $a.anchors,
    status: "active",
    status_reason: null,
    supersedes: $a.supersedes,
    replaced_lines: [($a.replaced_lines // [])[] | {file, text: .raw}],
    superseded_by: null,
    guessed: $a.guessed
  } + (if (($a.needs // []) | length) > 0 then {needs: $a.needs} else {} end);

# Pairs of active rules that look like duplicates or contradictions: [{a, b, score}]
def similar_pairs:
  [.rules[] | select(.status == "active")] as $act
  | [ range(0; $act | length) as $i | range($i + 1; $act | length) as $j
      | {a: $act[$i].id, b: $act[$j].id, score: similarity($act[$i].text; $act[$j].text)} | select(.score >= 0.5) ];

def add_rule($a; $now_iso; $now; $md):
  . as $s
  | ($a | _check_args($a)) as $a
  | ([$a.supersedes[] | select(. as $id | any($s.rules[]; .id == $id and .status == "active") | not)]) as $missing
  | if ($missing | length) > 0 then
      {ok: false, error: "can't replace \($missing | join(", ")): no active rule with that id (see: nsit list)"}
    else
      [similar_with_md($a.text; $md)[] | select(.id | IN($a.supersedes[], ($a.replaced_lines // [])[].id) | not)] as $sim
      | if ($sim | length) > 0 and ($a.force | not) then {ok: false, similar: $sim}
        else
          "R\($s.next_id)" as $id
          | new_rule($a; $id; $now_iso; $now) as $r
          | {ok: true, rule: $r, store: ($s
              | .next_id += 1
              | .rules |= map(
                  if (.id | IN($a.supersedes[])) then
                    .status = "superseded" | .superseded_by = $id | .status_reason = "replaced by \($id)" | .ended = $now_iso
                  else . end)
              | .rules += [$r])}
        end
    end;

# After the fact: rule $new replaces active rules $olds and hand-written lines $lines ([{file, raw}]).
def supersede_rule($new; $olds; $lines; $now_iso):
  . as $s
  | ([$olds[] | select(. as $id | any($s.rules[]; .id == $id and .status == "active") | not)]) as $missing
  | if any($s.rules[]; .id == $new and .status == "active") | not then
      {ok: false, error: "no active rule \($new) (see: nsit list)"}
    elif any($olds[]; . == $new) then {ok: false, error: "a rule can't replace itself"}
    elif ($missing | length) > 0 then
      {ok: false, error: "can't replace \($missing | join(", ")): no active rule with that id (see: nsit list)"}
    else
      {ok: true, store: (.rules |= map(
        if .id == $new then
          .supersedes = ((.supersedes // []) + $olds | unique)
          | .replaced_lines = ((.replaced_lines // []) + [$lines[] | {file, text: .raw}])
        elif (.id | IN($olds[])) then
          .status = "superseded" | .superseded_by = $new | .status_reason = "replaced by \($new)" | .ended = $now_iso
        else . end))}
    end;

def forget_rule($id; $why; $now_iso):
  if any(.rules[]; .id == $id and .status == "active") | not then
    {ok: false, error: "no active rule \($id) (see: nsit list --all)"}
  else
    {ok: true, store: (.rules |= map(
      if .id == $id then .status = "retired" | .status_reason = ($why // "the user asked to forget it") | .ended = $now_iso
      else . end))}
  end;

# Moves: when a folder or file a rule points at is renamed or moved, the rule follows it.

def _re_esc: gsub("(?<c>[.*+?^${}()|\\[\\]\\\\/])"; "\\\(.c)");

# A path or glob under $o, rewritten to sit under $n. Others are returned unchanged.
def _move_path($o; $n):
  if . == $o or . == $o + "/" then $n + (if endswith("/") then "/" else "" end)
  elif startswith($o + "/") then $n + "/" + ltrimstr($o + "/")
  else . end;

# The old path written as a word in a rule's text ("Don't edit src/legacy/ ...").
def _move_text($o; $n): gsub("(?<![A-Za-z0-9_./-])" + ($o | _re_esc) + "(?=/|[^A-Za-z0-9_.-]|$)"; $n);

# Rewrite every active rule that points at $o (paths, block paths, anchors, wording) to point at $n.
# Output: {store, moved: [{id, text, paths, from, to}]}
def move_rules($o; $n; $now_iso; $why):
  ($o | sub("^\\./"; "") | sub("/+$"; "")) as $o
  | ($n | sub("^\\./"; "") | sub("/+$"; "")) as $n
  | reduce range(0; .rules | length) as $i ({store: ., moved: []};
      .store.rules[$i] as $r
      | if $r.status != "active" or $o == "" or $n == "" or $o == $n then .
        else ($r
          | .scope.paths = [(.scope.paths // [])[] | _move_path($o; $n)]
          | (if .enforce != null then .enforce.path_globs = [(.enforce.path_globs // [])[] | _move_path($o; $n)] else . end)
          | .anchors = [(.anchors // [])[] | if startswith("script:") or startswith("make:") then . else _move_path($o; $n) end]
          | .text |= _move_text($o; $n)) as $new
        | if ($new | del(.text)) == ($r | del(.text)) then .
          else .store.rules[$i] = ($new | del(.stale) | .moves = ((.moves // []) + [{from: $o, to: $n, at: $now_iso, why: $why, old_text: $r.text}]))
            | .moved += [{id: $r.id, text: $new.text, paths: ($new.scope.paths + ($new.enforce.path_globs // []) | unique), from: $o, to: $n}]
          end
        end);
