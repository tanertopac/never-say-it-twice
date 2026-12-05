#!/usr/bin/env bash
# Command parsing, write targets and globs.
. "$(dirname "$0")/lib.sh"

cmds() { jql -n -r --arg c "$1" 'include "match"; [$c | simple_commands | command_text] | join(" ; ")'; }
targets() { jql -n -r --arg c "$1" 'include "match"; [$c | simple_commands | write_targets] | join(" ")'; }
glob() { jql -n -r --arg g "$1" --arg p "$2" 'include "match"; $p | glob_match($g)'; }
rel() { jql -n -r --arg p "$1" 'include "match"; $p | rel_to("/repo"; "/repo/app") // "null"'; }

assert_eq "simple" "$(cmds 'npm install')" "npm install"
assert_eq "and-chain" "$(cmds 'cd app && npm i left-pad')" "cd app ; npm i left-pad"
assert_eq "env prefix and sudo" "$(cmds 'FOO=1 BAR=2 sudo -E npm ci')" "npm ci"
assert_eq "full path" "$(cmds '/usr/local/bin/npm test')" "npm test"
assert_eq "bash -c" "$(cmds 'bash -c "npm ci && npm test"')" "npm ci ; npm test"
assert_eq "sh -lc nested" "$(cmds "sh -lc 'bash -c \"rm -rf dist\"'")" "rm -rf dist"
assert_eq "pipes and semicolons" "$(cmds 'cat a | grep b; echo c || echo d')" "cat a ; grep b ; echo c ; echo d"
assert_eq "quoted operators stay" "$(cmds 'echo "a && b; c"')" "echo a && b; c"
assert_eq "npx also seen as tool" "$(cmds 'npx -y prettier --write .')" "npx -y prettier --write . ; prettier --write ."
assert_eq "pnpm dlx" "$(cmds 'pnpm dlx eslint .')" "pnpm dlx eslint . ; eslint ."
assert_eq "subshell" "$(cmds 'echo $(git rev-parse HEAD)')" "echo ; git rev-parse HEAD"
assert_eq "comment ignored" "$(cmds 'ls # rm -rf /')" "ls"
assert_eq "timeout wrapper" "$(cmds 'timeout 30s npm test')" "npm test"
assert_eq "redirect fd not an arg" "$(cmds 'npm test 2>&1')" "npm test"

assert_eq "redirect target" "$(targets 'echo hi > src/a.ts')" "src/a.ts"
assert_eq "rm targets" "$(targets 'rm -rf build dist')" "build dist"
assert_eq "cp target is last" "$(targets 'cp a.txt b.txt')" "b.txt"
assert_eq "sed -i file" "$(targets "sed -i 's/a/b/' src/x.ts")" "src/x.ts"
assert_eq "git rm" "$(targets 'git rm -r old/')" "old/"
assert_eq "reads are not writes" "$(targets 'cat src/a.ts')" ""
assert_eq "dev null ignored" "$(targets 'npm test > /dev/null 2>&1')" ""

assert_eq "glob **" "$(glob 'src/**' 'src/a/b.ts')" "true"
assert_eq "glob ** not sibling" "$(glob 'src/**' 'srcx/a.ts')" "false"
assert_eq "glob **/*.ts" "$(glob '**/*.ts' 'a/b/c.ts')" "true"
assert_eq "glob **/*.ts top level" "$(glob '**/*.ts' 'c.ts')" "true"
assert_eq "glob * stays in folder" "$(glob 'src/*.ts' 'src/a/b.ts')" "false"
assert_eq "glob braces" "$(glob 'src/**/*.{ts,tsx}' 'src/a/b.tsx')" "true"
assert_eq "glob folder prefix" "$(glob 'src/legacy' 'src/legacy/x/y.js')" "true"
assert_eq "glob folder prefix exact" "$(glob 'src/legacy' 'src/legacyx')" "false"
assert_eq "glob trailing slash" "$(glob 'docs/' 'docs/a.md')" "true"
assert_eq "glob dot literal" "$(glob '*.md' 'READMExmd')" "false"

assert_eq "relative path" "$(rel 'src/a.ts')" "app/src/a.ts"
assert_eq "dotdot path" "$(rel '../lib/a.ts')" "lib/a.ts"
assert_eq "absolute inside" "$(rel '/repo/x')" "x"
assert_eq "outside root" "$(rel '/etc/passwd')" "null"
assert_eq "escape root" "$(rel '../../etc')" "null"

finish
