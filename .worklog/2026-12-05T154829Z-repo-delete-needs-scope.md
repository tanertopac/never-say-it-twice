**Their words:**

do it.

**What I did:**

I tried to delete the empty SHA-256 GitHub repo with `gh repo delete tanertopac/never-say-it-twice --yes`, so I could create it again and push. GitHub refused: "HTTP 403: Must have admin rights to Repository", because the gh login doesn't have the `delete_repo` scope. Because the delete failed, the create and push steps didn't run.

**Files changed:**

none

**Where it stands:**

Blocked: waiting for the person to run `gh auth refresh -h github.com -s delete_repo`, or to delete the repo on github.com themselves.
