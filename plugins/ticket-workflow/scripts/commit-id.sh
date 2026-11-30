#!/usr/bin/env bash
# commit-id.sh — the one check a commit id taken from fetched text passes
# before the skill puts it into a shell command (START Step 2's *Commit ids*
# in skills/ticket-workflow/SKILL.md). branch-name.sh's sibling: the same
# input, exits and reasons, for the other kind of name a comment can carry. A
# `fixed in <sha>` disposition line, a review body or an issue body is text
# someone wrote, and a "sha" in it could hold `;` or `$(` as easily as a branch
# name could.
#
#   bash "${CLAUDE_TICKET_WORKFLOW_ROOT:?}/scripts/commit-id.sh" <<'COMMIT_ID_EOF'
#   <sha>
#   COMMIT_ID_EOF
#
# The id comes on stdin, never as an argument: putting it on a command line is
# the very step it guards, and the quoted heredoc keeps every character of it
# literal. One id per call, on one line.
#
# Exit 0 (and print nothing) only when the id is one line of 7 to 40 hex
# digits, ^[0-9a-fA-F]{7,40}$, matched in the C locale: an abbreviated or a
# full SHA-1 commit id, with nothing a shell could read as syntax. It doesn't
# look the commit up; the command that uses the id does that.
#
# An id GitHub's API returns as a field (headRefOid, mergeCommit.oid, a
# review's commit_id) or one local git prints (rev-parse, the reflog) is no
# fetched text and needs no check.
#
# Exit 1, with the reason on stderr (the id itself is never echoed), for an
# id that fails; exit 2 for a usage error. Anything but 0 means the id is not
# used: the caller treats it as naming no commit.
set -u
export LC_ALL=C

if [ $# -ne 0 ]; then
	echo "usage: commit-id.sh <<'COMMIT_ID_EOF' (the id on stdin, one line)" >&2
	exit 2
fi

fail() {
	echo "commit-id.sh: not a commit id to use: $1" >&2
	exit 1
}

# Read all of stdin, as branch-name.sh does: a NUL becomes a newline, so it
# fails as a second line; only the heredoc's own last newline is removed.
id=$(tr '\000' '\n'; printf .)
id=${id%.}
id=${id%$'\n'}

[ -n "$id" ] || fail "empty"
case $id in
*$'\n'* | *$'\r'*) fail "more than one line" ;;
esac
pattern='^[0-9a-fA-F]{7,40}$'
[[ $id =~ $pattern ]] || fail "not 7 to 40 hex digits"
exit 0
