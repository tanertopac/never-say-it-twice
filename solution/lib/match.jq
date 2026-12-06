# match.jq: parse shell commands and match project paths against globs.
# Pure jq 1.6+. Nothing here runs a shell.

# Split a command line into words and operators, honouring quotes, escapes and comments.
# Output: an array of {w: word} and {op: operator}.
def shell_tokens:
  explode as $c
  | ($c | length) as $n
  | def flush: if .cur != null then .toks += [{w: .cur}] | .cur = null else . end;
    def op($o): flush | .toks += [{op: $o}];
    reduce range(0; $n) as $i ({toks: [], cur: null, q: null, esc: false, skip: 0, comment: false};
      if .skip > 0 then .skip -= 1
      else
        ([$c[$i]] | implode) as $ch
        | (if $i + 1 < $n then [$c[$i + 1]] | implode else "" end) as $nx
        | if .comment then (if $ch == "\n" then .comment = false | op(";") else . end)
          elif .esc then .cur = ((.cur // "") + $ch) | .esc = false
          elif .q == "'" then (if $ch == "'" then .q = null else .cur += $ch end)
          elif .q == "\"" then
            (if $ch == "\"" then .q = null
             elif $ch == "\\" and ($nx | IN("\"", "\\", "$", "`")) then .esc = true
             else .cur += $ch end)
          elif $ch == "\\" then (if $nx == "\n" then .skip = 1 else .esc = true | .cur = (.cur // "") end)
          elif $ch == "'" or $ch == "\"" then .q = $ch | .cur = (.cur // "")
          elif $ch == "#" and .cur == null then .comment = true
          elif $ch == " " or $ch == "\t" or $ch == "\r" then flush
          elif $ch == "\n" then op(";")
          elif ($ch + $nx) | IN("&&", "||", ">>", "$(", ";;", "&>", ">&", "|&") then op($ch + $nx) | .skip = 1
          elif $ch | IN(";", "|", "&", "(", ")", "`", ">", "<") then op($ch)
          else .cur = ((.cur // "") + $ch)
          end
      end)
  | flush | .toks;

def _is_sep: IN("&&", "||", ";", "|", "|&", "&", "(", ")", "`", "$(", ";;");

# Group tokens into simple commands: [{argv: [...], redirs: [targets]}].
def shell_segments:
  def close:
    (if (.cur.argv | length) > 0 or (.cur.redirs | length) > 0 then .segs += [.cur] else . end)
    | .cur = {argv: [], redirs: []};
  reduce shell_tokens[] as $t ({segs: [], cur: {argv: [], redirs: []}, pend: null};
    if $t.op != null then
      if ($t.op | _is_sep) then close | .pend = null
      else
        # "2>" style: drop the file-descriptor number before a redirect
        (if (.cur.argv | length) > 0 and (.cur.argv[-1] | test("^[0-9]$")) then .cur.argv |= .[:-1] else . end)
        | .pend = $t.op
      end
    elif .pend != null then (if .pend == "<" then . else .cur.redirs += [$t.w] end) | .pend = null
    else .cur.argv += [$t.w] end)
  | close | .segs;

def _base: sub("^.*/"; "");

# Drop env assignments and wrapper commands: FOO=1 sudo -E nohup cmd -> cmd
def _strip_wrappers:
  if length == 0 then .
  elif .[0] | test("^[A-Za-z_][A-Za-z0-9_]*=") then .[1:] | _strip_wrappers
  elif (.[0] | _base) | IN("sudo", "doas", "env", "command", "builtin", "exec", "nohup", "time", "nice", "ionice", "stdbuf", "xargs") then
    .[1:] | until(length == 0 or (.[0] | startswith("-") | not); .[1:]) | _strip_wrappers
  elif (.[0] | _base) == "timeout" then
    .[1:] | until(length == 0 or (.[0] | test("^-|^[0-9.]+[smhd]?$") | not); .[1:]) | _strip_wrappers
  else . end;

def _dash_c_index: to_entries | map(select(.value | test("^-[A-Za-z]*c[A-Za-z]*$"))) | (first // {}) | .key;

# Every simple command a command line runs, normalised:
# wrappers stripped, argv[0] reduced to its basename, `bash -c "..."` unwrapped,
# and `npx tool` / `pnpm dlx tool` also seen as `tool`.
def simple_commands($depth):
  shell_segments[]
  | .argv |= _strip_wrappers
  | (if (.argv | length) > 0 then .argv[0] |= _base else . end)
  | if $depth < 3 and (.argv | length) >= 3 and (.argv[0] | IN("bash", "sh", "zsh", "dash", "ksh")) and ((.argv | _dash_c_index) != null)
    then (.argv[(.argv | _dash_c_index) + 1] // "") | simple_commands($depth + 1)
    elif (.argv | length) >= 2 and ((.argv[0] | IN("npx", "pnpx", "bunx")) or ((.argv[0] | IN("pnpm", "yarn", "bun")) and (.argv[1] | IN("dlx", "x", "exec"))))
    then ., ((.argv |= ((if (.[0] | IN("npx", "pnpx", "bunx")) then .[1:] else .[2:] end)
                        | until(length == 0 or (.[0] | startswith("-") | not); .[1:])))
             | select((.argv | length) > 0))
    else . end;
def simple_commands: simple_commands(0);

# The text a command pattern is matched against.
def command_text: .argv | join(" ");

# Paths a simple command may change (best effort; reads are not listed).
def write_targets:
  ( .redirs[],
    ( .argv as $a | ($a[0] // "") as $cmd | [$a[1:][] | select(startswith("-") | not)] as $args
      | if $cmd | IN("rm", "rmdir", "mv", "touch", "truncate", "tee", "chmod", "chown", "chgrp", "mkdir", "unlink", "shred") then $args[]
        elif $cmd | IN("cp", "install", "ln", "rsync", "scp") then (($args | last) // empty)
        elif ($cmd | IN("sed", "gsed", "perl")) and any($a[]; test("^-[A-Za-z]*i")) then $args[1:][]
        elif $cmd == "dd" then ($a[] | select(startswith("of=")) | .[3:])
        elif $cmd == "git" and (($a[1] // "") | IN("rm", "mv", "checkout", "restore", "clean")) then ($a[2:][] | select(startswith("-") | not))
        else empty end ) )
  | select(. != "" and . != "-" and (test("^[0-9]+$") | not) and (startswith("/dev/") | not));

# Every path-like argument a command touches, read or write (for showing scoped rules, not for blocking).
def touched_paths:
  (.redirs[], (.argv[1:][] | select(startswith("-") | not) | sub("^[A-Za-z_]+="; "")))
  | select(. != "" and . != "-" and (test("^[0-9]+$") | not) and (startswith("/dev/") | not) and (test("://") | not));

# A short signature for one simple command: "npm test", "npm run build", "pytest", "make lint".
def _pm: IN("npm", "pnpm", "yarn", "bun", "npx", "pnpx", "bunx", "uv", "poetry", "pipenv", "cargo", "go", "mix", "bundle", "dotnet", "gradle", "./gradlew", "mvn");
def _sig1:
  .argv as $a
  | [$a[1:][] | select((startswith("-") or test("[/=]") or test("\\.[A-Za-z0-9]+$")) | not)] as $words
  | [$a[0]] + (if ($a[0] | _pm) and (($words[0] // "") | IN("run", "exec", "x", "dlx", "test", "run-script")) then $words[:2] else $words[:1] end)
  | join(" ");

# Commands whose failure says nothing about how the project works (lookups, searches, probes).
def noise_sig:
  (split(" ")) as $w
  | ($w[0] | IN("ls", "cat", "head", "tail", "less", "grep", "egrep", "rg", "ag", "find", "fd", "test", "[", "which", "command",
                "type", "diff", "cmp", "stat", "file", "wc", "kill", "pkill", "pgrep", "ps", "lsof", "jq", "sed", "awk", "nsit", "tee", "sort", "uniq", "cut", "tr", "xargs"))
  or ($w[0] == "git" and (($w[1] // "") | IN("status", "diff", "log", "show", "grep", "rev-parse", "ls-files", "cat-file", "branch", "remote", "describe", "merge-base", "show-ref", "symbolic-ref", "config", "tag")));

# The signature of a command line: its last meaningful command ("cat x; npm test" -> "npm test"),
# to recognise the same command failing again. Null for setup-only lines (cd, export, ...).
def command_sig:
  [ simple_commands
    | select((.argv | length) > 0 and (.argv[0] | IN("cd", "pushd", "popd", "export", "set", "source", ".", "true", "echo", "printf", "sleep") | not))
    | _sig1 ] as $all
  | ([$all[] | select(noise_sig | not)] | last) // ($all | last);

# Paths

def _unprivate: sub("^/private/(?<d>tmp|var)/"; "/\(.d)/");

# Collapse "//", "." and ".." without touching the disk.
def norm_path:
  (startswith("/")) as $abs
  | split("/")
  | reduce .[] as $p ([];
      if $p == "" or $p == "." then .
      elif $p == ".." then (if length > 0 and .[-1] != ".." then .[:-1] else . + [".."] end)
      else . + [$p] end)
  | (if $abs then "/" else "" end) + join("/");

# A path as written (absolute, or relative to $cwd) -> relative to $root, or null if outside it.
def rel_to($root; $cwd):
  if startswith("~") or startswith("$") then null
  else
    ((if startswith("/") then . else $cwd + "/" + . end) | norm_path | _unprivate) as $p
    | ($root | norm_path | _unprivate) as $r
    | if $p == $r then "" elif ($p | startswith($r + "/")) then $p[($r | length) + 1:] else null end
  end;

# Glob (relative to the project root, as in .claude/rules `paths:`) -> anchored regex.
# ** crosses folders, * and ? stay inside one, {a,b} is either. A glob with no
# wildcard also matches everything below it ("src/legacy" covers "src/legacy/x").
def glob_regex:
  (ltrimstr("./") | ltrimstr("/")) as $g0
  | (if ($g0 | endswith("/")) then $g0 + "**" else $g0 end) as $g
  | ($g | test("[*?{]")) as $wild
  | ($g | explode) as $c
  | ($c | length) as $n
  | (reduce range(0; $n) as $i ({out: "", skip: 0, brace: 0};
      if .skip > 0 then .skip -= 1
      else
        ([$c[$i]] | implode) as $ch
        | (if $i + 1 < $n then [$c[$i + 1]] | implode else "" end) as $nx
        | (if $i + 2 < $n then [$c[$i + 2]] | implode else "" end) as $nx2
        | if $ch == "*" and $nx == "*" then
            (if $nx2 == "/" then .out += "(.*/)?" | .skip = 2 else .out += ".*" | .skip = 1 end)
          elif $ch == "*" then .out += "[^/]*"
          elif $ch == "?" then .out += "[^/]"
          elif $ch == "{" then .out += "(" | .brace += 1
          elif $ch == "}" and .brace > 0 then .out += ")" | .brace -= 1
          elif $ch == "," and .brace > 0 then .out += "|"
          elif $ch | IN(".", "+", "(", ")", "|", "^", "$", "[", "]", "\\", "{", "}") then .out += "\\" + $ch
          else .out += $ch end
      end)).out as $body
  | if $wild then "^" + $body + "$" else "^" + $body + "(/.*)?$" end;

def glob_match($g): test($g | glob_regex);
