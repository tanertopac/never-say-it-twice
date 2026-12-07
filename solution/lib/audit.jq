# audit.jq: a first look at the project's hand-written instruction files (CLAUDE.md, nested CLAUDE.md,
# CLAUDE.local.md, .claude/rules/*.md). Finds look-alike lines, lines on the same subject that may
# contradict, stale references, secrets, and lines that only matter in one folder. No model calls:
# Claude judges the findings (skills/audit) and changes nothing the user hasn't agreed to.
include "store";
include "redact";

def _norm: ascii_downcase | gsub("[^a-z0-9]+"; " ") | ltrimstr(" ") | rtrimstr(" ");

def _path_tokens:
  [ scan("(?<![A-Za-z0-9_./:@~$-])(?:\\./)?([A-Za-z0-9_][A-Za-z0-9_.-]*(?:/[A-Za-z0-9_.-]+)+/?)(?![A-Za-z0-9_/(-])")
    | .[0] | rtrimstr("/") ];

# The project folder a path token is in: itself when it is a folder, else its parent.
# (A missing folder is a stale reference, not a scope.)
def _dir_of($dirs):
  if IN($dirs[]) then .
  elif test("\\.[A-Za-z0-9]+$") and (sub("/[^/]*$"; "") | IN($dirs[])) then sub("/[^/]*$"; "")
  else empty end;

def _root_file: IN("CLAUDE.md", ".claude/CLAUDE.md", "CLAUDE.local.md");

# Input: the store ({rules: [...]}, or {} before the first rule).
# $md: [{file, text}]; $docs: stale references [{file, line, kind, token}]; $dirs: project folders.
# Output: {files, lookalike, related, stale, secrets, scoped}
def audit($md; $docs; $dirs; $envtext):
  . as $s
  | all_md_lines($md) as $lines
  | ( [$lines[] | {id, file, line, text}]
      + [($s.rules // [])[] | select(.status == "active") | {id, file: null, line: null, text, author, created}] )
    | map(. + {norm: (.text | _norm), words: (.text | _words), stems: (.text | _stems)}) as $items
  | [ range(0; $items | length) as $i | range($i + 1; $items | length) as $j
      | $items[$i] as $a | $items[$j] as $b
      # pairs of remembered rules are nsit tidy's job
      | select(($a.file == null and $b.file == null) | not)
      | ([$a.words[] | select(IN($b.words[]))] | length) as $cw
      | ((($a.words + $b.words) | unique | length)) as $aw
      | (if $aw == 0 then 0 else $cw / $aw end) as $sim
      | if $a.norm == $b.norm or $sim >= 0.5 then
          {kind: "lookalike", a: $a.id, b: $b.id, score: (if $a.norm == $b.norm then 1 else $sim end), same: ($a.norm == $b.norm)}
        else
          [$a.stems[] | select(IN($b.stems[]))] as $sh
          | ((($a.stems + $b.stems) | unique | length)) as $as
          | select(($sh | length) > 0 and ($sh | length) / $as >= 0.14)
          | {kind: "related", a: $a.id, b: $b.id, score: (($sh | length) / $as), shared: $sh}
        end ] as $pairs
  | {
      files: [ $md[] | . as $f | {file, lines: (.text | split("\n") | length),
                        instructions: ([$f.text | md_lines($f.file)[]] | length)} ],
      items: ($items | map({key: .id, value: {text: (.text | redact($envtext)), file, line, author, created}}) | from_entries),
      lookalike: [$pairs[] | select(.kind == "lookalike")] | sort_by(-.score),
      # a line that repeats another is shown once: pairs with its twin are dropped
      related: (( [$pairs[] | select(.kind == "lookalike" and .same) | {key: .b, value: .a}] | from_entries ) as $twin
               | ( [$pairs[] | select(.kind == "related")
                    | . + {ra: ($twin[.a] // .a), rb: ($twin[.b] // .b)}]
                   | unique_by([.ra, .rb] | sort) | map(del(.ra, .rb)) | sort_by(-.score) | .[:20] )),
      stale: [$docs[] | {id: "\(.file):\(.line)", kind, token}],
      secrets: [$lines[] | select((.text | redact($envtext)) != .text) | {id}],
      scoped: [ $lines[] | select(.file | _root_file)
                | ([.text | _path_tokens[] | _dir_of($dirs)] | unique) as $d
                | select(($d | length) == 1 and $d[0] != "")
                | {id, dir: $d[0]} ]
    }
  | .count = ((.lookalike | length) + (.related | length) + (.stale | length) + (.secrets | length) + (.scoped | length));

# The report, for Claude and the user. $blame: {"FILE:LINE": {author, date}}. Texts are redacted.
def audit_text($blame; $envtext):
  . as $r
  | def who($id): ($r.items[$id]) as $it
      | if $it.file == null then " (rule, \($it.author // "?"), \(($it.created // "")[:10]))"
        elif $blame[$id] then " (\($blame[$id].author), \($blame[$id].date))"
        else "" end;
    def say($id): "\($id)\(who($id)): \(($r.items[$id].text // "") | redact($envtext))";
  [ "Instruction files: " + ([$r.files[] | "\(.file) (\(.lines) lines, \(.instructions) instructions)"] | join(", ")),
    (if ($r.files | length) == 0 then "No CLAUDE.md or .claude/rules files in this project." else empty end),
    (if ($r.lookalike | length) > 0 then "", "Look-alikes (the same instruction twice, or one the opposite of the other):" else empty end),
    ($r.lookalike[] | "  - " + (if .same then "same text" else "\(.score * 100 | floor)% alike" end),
                       "      " + say(.a), "      " + say(.b)),
    (if ($r.related | length) > 0 then "", "Same subject, other words (check whether they contradict):" else empty end),
    ($r.related[] | "  - shared: \(.shared | join(", "))", "      " + say(.a), "      " + say(.b)),
    (if ($r.stale | length) > 0 then "", "Stale (points at something that no longer exists):" else empty end),
    ($r.stale[] | "  - \(say(.id))", "      " + (if .kind == "script" then "package.json has no \(.token) script"
                                          elif .kind == "make" then "the Makefile has no \(.token) target"
                                          elif .kind == "import" then "imports \(.token), which doesn't exist"
                                          else "\(.token) doesn't exist" end)),
    (if ($r.secrets | length) > 0 then "", "Looks like a secret (take it out, and rotate it):" else empty end),
    ($r.secrets[] | "  - " + say(.id)),
    (if ($r.scoped | length) > 0 then "", "Only about one folder (could move to that folder's CLAUDE.md, so it loads only there):" else empty end),
    ($r.scoped[] | "  - \(say(.id))", "      -> \(.dir)/CLAUDE.md"),
    "",
    (if $r.count == 0 then "Nothing to clean up."
     else "\($r.count) possible issue(s). These are candidates: read each one before proposing a change." end) ]
  | join("\n");
