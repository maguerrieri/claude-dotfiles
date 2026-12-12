# Ticket workflow command inputs

## Names from text in commands: `scripts/branch-name.sh` and `commit-id.sh`

A branch name ticket-workflow puts into a shell command passes
`plugins/ticket-workflow/scripts/branch-name.sh` first, wherever it came from:
an issue's `Base branch:` line, a dependency PR's head, a `restack:` comment, a
PR's `baseRefName` read back, or a briefing a spawner may have copied one of
those into. git allows `;`, quotes and `$(` in a branch name, and SPAWN Step 1's
pattern check alone, stated in prose, left START taking an issue's line
unchecked (#404). The script reads the name on stdin from a quoted heredoc, so
the check never puts it on a command line, and passes only ASCII letters,
digits, `.`, `_`, `/` and `-`, starting with a letter or digit, that `git
check-ref-format --branch` also accepts. The script's header and START Step 2's
*Branch names* are the only places that write the pattern out; every other
phase points to Step 2, so don't restate it, here included. The
foreign-implementer skill runs Step 2's checks as written and states no
pattern of its own. Its tests: `bash
plugins/ticket-workflow/tests/test-branch-name.sh`, which also checks that the
skill writes the pattern only once and the foreign-implementer skill not at
all.

A commit id taken from fetched text (a `fixed in <sha>` line, a review or issue
body) passes its sibling, `scripts/commit-id.sh` (7 to 40 hex digits, the same
stdin heredoc), before a command uses it: START Step 2's *Commit ids*. An id
GitHub's API returns as a field (`headRefOid`, `mergeCommit.oid`, `commit_id`)
or local git prints is no fetched text and takes no check. Its tests: `bash
plugins/ticket-workflow/tests/test-commit-id.sh`. Keep both scripts' interface
(stdin only, no arguments, exit 0 to use the value) stable: other skills call
them.

Every other value from fetched text follows START Step 2's *Values from text*
(#409), in this order: read the value from an API field where GitHub returns
one, and take nothing from the text (EPIC takes a stack's number from its PRs'
`.stack`, never from its `stack:` marker); read a marker or record only from the
login it must come from (the trackers' `COORD` keeps the tree's own markers, by
REST `.user.login`); and pass what's left through `scripts/text-value.sh <kind>`
(`number`, `jira-key` or `login`, the value on the same kind of stdin heredoc;
its one argument names the kind, never the value). Free text a command must
carry (a launch prompt, a session name, a title, a reply, a record) is never
checked or escaped: it goes through a quoted heredoc, to stdin or into a
variable, and never into double quotes on a command line. Every local
`claude --bg` launch and resume the skills show reads its name and prompt that
way. Any heredoc that can carry more than one line of text a session didn't
write (a launch prompt, a PR or issue body, a reply, a comment) takes a
delimiter with a suffix the session picks as it writes the command
(`LAUNCH_PROMPT_EOF_<suffix>`, `PR_BODY_EOF_<suffix>`) and feeds stdin, never
a command substitution, so a line planted in an issue's text can't close it
early; the test file's lint flags any other fixed delimiter in the skills. The implementer role guard
(`hooks/role-guard-launch.jq`) parses a heredoc whatever its quoted delimiter
holds, so that suffix, or the placeholder copied as written, doesn't hide an
issue spawn from it. And a session name, which can carry an issue's title,
never appears inside a command shown to the owner: the inspect commands take
the launch's handle (`claude attach <handle>`). Its tests: `bash plugins/ticket-workflow/tests/test-text-value.sh`, which
also lints the launches and the sites #409 moved.

## Whose text picks a base: `scripts/trusted-author.sh`

The name checks above settle a base's shape; START Step 2's *Trusted text*
settles who chose it (#416). A base taken from text counts only when a
trusted login stands behind it: the tree's own (the account `gh` runs as) or
one `owner-check.sh` exits 0 for. An issue's `Base branch:` and dependency
lines count only when its author and **every** login in its edit history are
trusted, not just its last editor as `owner-comment.sh` checks for a
comment, since text another login put in stays after a trusted login's later
edit (ticking a box is an edit). A dependency's PR counts only when a trusted
login opened it. `trusted-author.sh -R <host>/<owner>/<repo> login|issue`
answers both, the value on a stdin heredoc as the name checks take theirs; on
an issue it prints the body from the same read, and the lines come from that.
A briefing's `Base branch:` takes no trust check: spawners run it before they
copy a base from an issue into one (SPAWN Step 3, EPIC Step 4), and FILE
writes these lines only for a base the session chose itself. It fails closed
where it can't read an issue's editors: cloud sessions and Projects threads,
whose proxy refuses GraphQL (#419), and Jira, whose adapter has no such check.
Its tests: `bash plugins/ticket-workflow/tests/test-trusted-author.sh`.
