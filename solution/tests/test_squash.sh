#!/usr/bin/env bash
# "until branch X is merged" also ends on a squash merge: the target gets one commit with the branch's
# whole diff (any title), or a commit whose message lists the branch's commit titles (GitHub's body).
. "$(dirname "$0")/lib.sh"

g() { git -c commit.gpgsign=false "$@" >/dev/null 2>&1; }
state() { jq -r --arg id "$1" '.rules[] | select(.id == $id) | .status' .claude/nsit/rules.json; }
setup() {  # a project with a branch of two commits, and main moving on meanwhile
  P="$(new_project)"; cd "$P" || exit 1
  git config user.email "t@example.invalid"; printf '.claude/\nCLAUDE.md\n' >> .git/info/exclude
  mkdir -p src/legacy src/api; echo 'x' > src/legacy/cart.js; echo 'a' > src/api/a.js
  g add -A; g commit -m init; g branch -M main
  "$NSIT" add --text "Leave src/legacy alone until the redesign lands" --expires branch_merged:feature/redesign >/dev/null   # R1
  g checkout -b feature/redesign
  echo 'new cart' > src/legacy/cart.js; g commit -am "Rewrite the cart with the new design"
  echo 'helper' > src/legacy/helper.js; g add -A; g commit -m "Add a helper for the new cart"
  g checkout main
  echo 'b' > src/api/b.js; g add -A; g commit -m "Unrelated work on the API"
}

# squash with a made-up title: found by the diff
setup
g merge --squash feature/redesign; g commit -m "Redesign (#42)"
out="$("$NSIT" check)"
assert_eq "squash by diff: ended" "$(state R1)" "expired"
assert_contains "said so" "$out" "feature/redesign is merged into main"

# squash where the diff differs (a conflict fixed on the way) but GitHub's body lists the commits
setup
echo 'conflicting' > src/legacy/helper.js; g add -A; g commit -m "Hotfix helper on main"
g merge --squash feature/redesign; echo 'resolved' > src/legacy/helper.js; g add -A
g commit -m "Redesign the checkout (#43)" -m "* Rewrite the cart with the new design

* Add a helper for the new cart"
"$NSIT" check >/dev/null
assert_eq "squash by commit titles: ended" "$(state R1)" "expired"

# one-commit branch squashed under its own title, with other changes folded in
P="$(new_project)"; cd "$P" || exit 1
git config user.email "t@example.invalid"; printf '.claude/\nCLAUDE.md\n' >> .git/info/exclude
mkdir -p src/legacy; echo 'x' > src/legacy/cart.js; g add -A; g commit -m init; g branch -M main
"$NSIT" add --text "Leave src/legacy alone until the redesign lands" --expires branch_merged:feature/redesign >/dev/null
g checkout -b feature/redesign; echo 'new' > src/legacy/cart.js; g commit -am "Rewrite the cart with the new design"
g checkout main; g merge --squash feature/redesign; echo 'more' > src/legacy/extra.js; g add -A; g commit -m "Rewrite the cart with the new design"
"$NSIT" check >/dev/null
assert_eq "one-commit squash by title: ended" "$(state R1)" "expired"

# not merged: other work on main, a generic title that matches, and the branch still open
setup
g checkout feature/redesign; g commit --allow-empty -m "wip"; g checkout main
g commit --allow-empty -m "wip"
echo 'c' > src/api/c.js; g add -A; g commit -m "More API work"
"$NSIT" check >/dev/null
assert_eq "not merged yet: still active" "$(state R1)" "active"

# the same work already on main before the rule was made doesn't count
P="$(new_project)"; cd "$P" || exit 1
git config user.email "t@example.invalid"; printf '.claude/\nCLAUDE.md\n' >> .git/info/exclude
mkdir -p src/legacy; echo 'x' > src/legacy/cart.js; g add -A; g commit -m init; g branch -M main
g checkout -b feature/redesign; echo 'new' > src/legacy/cart.js; g commit -am "Rewrite the cart with the new design"
g checkout main; g merge --squash feature/redesign; g commit -m "Rewrite the cart with the new design"
g checkout feature/redesign; echo 'newer' > src/legacy/cart.js; g commit -am "Second pass on the cart redesign"
g checkout main
"$NSIT" add --text "Leave src/legacy alone until the redesign lands" --expires branch_merged:feature/redesign >/dev/null
"$NSIT" check >/dev/null
assert_eq "older squash doesn't end a newer rule" "$(state R1)" "active"

# rebase merge (GitHub "Rebase and merge"): new commits with the same titles
setup
g checkout -b rebased feature/redesign; g rebase main; g checkout main; g merge --ff-only rebased; g branch -D rebased
"$NSIT" check >/dev/null
assert_eq "rebase merge: ended" "$(state R1)" "expired"

# a normal merge still works as before
setup
g merge --no-ff -m "Merge branch 'feature/redesign'" feature/redesign
"$NSIT" check >/dev/null
assert_eq "merge commit: ended" "$(state R1)" "expired"

finish
