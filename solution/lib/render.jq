# render.jq: turn rules into the text people and Claude read.
# Used for CLAUDE.md, .claude/rules/nsit/*.md, announcements, list and show. jq 1.6+.

def active_rules: [.rules[] | select(.status == "active")];

# The session a "for this session only" rule belongs to, or null (any other rule, or an old session rule).
def session_of: first((.expires // [])[] | select(.type == "session") | .value | select(. != null and . != "")) // null;

# Does the rule apply in session $sid? Session rules only in their own session.
def in_session($sid): session_of as $s | $s == null or $s == $sid;

def is_global:
  session_of == null
  and ((.scope.paths // []) | length) == 0
  and ((.scope.tasks // []) | length) == 0
  and ((.scope.commands // []) | length) == 0;

def slug:
  ascii_downcase | gsub("[^a-z0-9]+"; "-") | gsub("^-+|-+$"; "") | .[:40] | gsub("-+$"; "");

def _nodot: sub("[.]+$"; "");

# The condition that ends a rule, as a clause: "feature/x is merged into main".
def expiry_clause:
  if .type == "date" then .value
  elif .type == "branch_merged" then "\(.value) is merged into \(.into // "the main branch")"
  elif .type == "branch_deleted" then "branch \(.value) is deleted"
  elif .type == "branch_exists" then "branch \(.value) exists"
  elif .type == "pr_merged" then "PR #\(.value) is merged"
  elif .type == "commit_matches" then "a commit matches /\(.value)/"
  elif .type == "tag_exists" then "tag \(.value) exists"
  elif .type == "version_tag_gte" then "a v\(.value) or later tag exists"
  elif .type == "version_gte" then "\(.file // "the project version") reaches \(.value)"
  elif .type == "changelog_has" then "\(.file // "CHANGELOG.md") lists \(.value)"
  elif .type == "dependency_gte" then "\(.name) is at \(.value) or later"
  elif .type == "file_contains" then "\(.file) contains /\(.pattern)/"
  elif .type == "file_lacks" then "\(.file) no longer contains /\(.pattern)/"
  elif .type == "path_exists" then "\(.value) exists"
  elif .type == "path_missing" then "\(.value) is gone"
  elif .type == "all" then [.of[] | expiry_clause] | join(" and ")
  else "\(.type) \(.value // "")" end;

# How long a rule lasts: "until 2026-12-20 or feature/x is merged", "for this session only", or "".
def lasts:
  [(.expires // [])[] | select(.type != "manual")] as $e
  | if any($e[]; .type == "session") then "for this session only"
    elif ($e | length) == 0 then ""
    else "until " + ([$e[] | expiry_clause] | join(" or ")) end;

def enforce_text:
  if .enforce == null then ""
  elif .enforce.mode == "block" then "always blocked"
  elif .enforce.mode == "remind" then "reminder before matching actions"
  else "reminder on the first slip, blocked after that" end;

def _guessed($f): any((.guessed // [])[]; . == $f);

# "R7 · Taner Topaç · 2026-12-05 · why: … · until …"
def rule_meta:
  [ .id, (.author // "user"), (.created // "")[:10],
    (if .reason then "why: \(.reason | _nodot)" else empty end),
    (lasts | select(. != "")) ]
  | join(" · ");

def _anchor_text: if startswith("script:") then "the \(ltrimstr("script:")) script" elif startswith("make:") then "the make target \(ltrimstr("make:"))" else . end;

def _stale_note: if .stale then " · may be stale: \([.stale.missing[] | _anchor_text] | join(", ")) no longer exists" else "" end;

def rule_line: "- \(.text | _nodot). (\(rule_meta)\(_stale_note))";

# The managed block for CLAUDE.md, or "" when there are no global rules.
def _idnum: .id | ltrimstr("R") | tonumber? // 0;

# Global rules, one line per distinct text (the newest wins), in the order they were made.
def _global_rules:
  [active_rules[] | select(is_global)]
  | group_by(.text | ascii_downcase | gsub("[^a-z0-9]+"; ""))
  | map(max_by(_idnum)) | sort_by(_idnum);

def claude_block:
  _global_rules as $g
  | ($g | map(select(.kind != "fact"))) as $rules
  | ($g | map(select(.kind == "fact"))) as $facts
  | if ($g | length) == 0 then ""
    else
      "<!-- nsit:begin (managed by the never-say-it-twice plugin from .claude/nsit/rules.json; change rules through it, not here) -->\n"
      + "## Remembered project rules\n"
      + (if ($rules | length) > 0 then "\n" + ([$rules[] | rule_line] | join("\n")) + "\n" else "" end)
      + (if ($facts | length) > 0 then "\n### How this project really works (learned from failures)\n\n" + ([$facts[] | rule_line] | join("\n")) + "\n" else "" end)
      + "<!-- nsit:end -->\n"
    end;

# Put the block into CLAUDE.md text, replacing an old block, keeping everything else.
def splice_block($block):
  (capture("^(?<pre>[\\s\\S]*?)<!-- nsit:begin[\\s\\S]*?<!-- nsit:end -->\\n?(?<post>[\\s\\S]*)$") // null) as $m
  | if $m != null then
      (if $block == "" then ($m.pre | sub("\\n+$"; "\n")) + $m.post else $m.pre + $block + $m.post end)
    elif $block == "" then .
    elif test("^\\s*$") then $block
    else sub("\\n*$"; "") + "\n\n" + $block end;

def scoped_file_name: "\(.id)-\(.text | slug).md";

def scoped_file_content:
  "---\npaths:\n"
  + ([.scope.paths[] | "  - \"\(gsub("\""; "\\\""))\""] | join("\n"))
  + "\n---\n<!-- managed by the never-say-it-twice plugin from .claude/nsit/rules.json -->\n"
  + rule_line + "\n";

# What Claude shows the user after saving a rule.
def announce:
  _guessed("reason") as $why_guessed
  | _guessed("expires") as $end_guessed
  | [ (if .reason then (if $why_guessed then "Why (my guess): " else "Why: " end) + (.reason | _nodot) else empty end),
    (lasts | select(. != "") | (if $end_guessed then "Lasts (my guess): " else "Lasts: " end) + .),
    (if ((.scope.paths // []) | length) > 0 then "Applies to: " + (.scope.paths | join(", ")) else empty end),
    (enforce_text | select(. != "") | "Enforced: " + .) ] as $details
  | "Remembered \(.id): \(.text)\n"
    + (if ($details | length) > 0 then ($details | join(" · ")) + "\n" else "" end)
    + "Not what you meant? Say \"forget \(.id)\", or tell me what to change.";

def list_line:
  .id as $id
  | [ (if .status != "active" then "[\(.status)]" elif .stale then "[stale?]" else empty end),
    .text,
    "(" + ([ (.author // "user"), (.created // "")[:10],
             (if ((.scope.paths // []) | length) > 0 then "paths: " + (.scope.paths | join(", ")) else empty end),
             (if .enforce then "enforced: " + .enforce.mode else empty end),
             (lasts | select(. != "")) ] | join(" · ")) + ")" ]
  | "\($id)  " + join(" ");

def show_rule($viol):
  [ "\(.id): \(.text)",
    "  status:     \(.status)" + (if .status_reason then " (\(.status_reason))" else "" end),
    "  said by:    \(.author // "user") on \(.created // "?")",
    (if .reason then "  why:        \(.reason)" + (if _guessed("reason") then " (guessed)" else "" end) else empty end),
    (if .source.quote then "  their words: \"\(.source.quote)\"" else empty end),
    "  source:     \(.source.type // "prompt")",
    "  applies:    " + (if is_global then "everywhere (in CLAUDE.md)" else
        ([ (if ((.scope.paths // []) | length) > 0 then "paths " + (.scope.paths | join(", ")) else empty end),
           (if ((.scope.tasks // []) | length) > 0 then "tasks " + (.scope.tasks | join(", ")) else empty end),
           (if ((.scope.commands // []) | length) > 0 then "commands " + (.scope.commands | join(", ")) else empty end) ] | join("; ")) end),
    (if .enforce then "  enforced:   \(enforce_text)"
        + (if (.enforce.command_patterns | length) > 0 then "; commands /" + (.enforce.command_patterns | join("/, /")) + "/" else "" end)
        + (if (.enforce.path_globs | length) > 0 then "; paths " + (.enforce.path_globs | join(", ")) else "" end)
        + (if .enforce.alternative then "; instead: \(.enforce.alternative)" else "" end)
        + "; broken \($viol[.id].count // 0) time(s)" else empty end),
    (lasts | select(. != "") | "  lasts:      " + .),
    (if ((.anchors // []) | length) > 0 then "  depends on: " + (.anchors | join(", ")) else empty end),
    (if .stale then "  STALE:      \([.stale.missing[] | _anchor_text] | join(", ")) no longer exists (since \(.stale.since[:10]))" else empty end),
    (if .ended then "  ended:      \(.ended[:10])" else empty end),
    (if ((.supersedes // []) | length) > 0 then "  replaces:   " + (.supersedes | join(", ")) else empty end),
    ((.replaced_lines // [])[] | "  replaced:   a line of \(.file // "CLAUDE.md"): \(.text)"),
    (if .superseded_by then "  replaced by: \(.superseded_by)" else empty end),
    ((.moves // [])[] | "  moved:      \(.from) -> \(.to) on \(.at[:10]) (\(.why))") ]
  | join("\n");
