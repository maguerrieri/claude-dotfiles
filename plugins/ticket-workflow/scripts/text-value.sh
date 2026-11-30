#!/usr/bin/env bash
# text-value.sh — the one check a number, an issue key or a login taken from
# fetched text passes before the skill puts it into a shell command (START
# Step 2's *Values from text* in skills/ticket-workflow/SKILL.md, which every
# phase points to). branch-name.sh and commit-id.sh's sibling, for the other
# kinds of value a comment, a marker, a body or a relayed line can carry: a
# `filed: #<n>` note, a `Depends on #<n>` line, an `on #<follow-up>`
# disposition, an epic's `- [ ] #<n>` task list, a `restack:` line's PR
# numbers, a login named in a repo's instructions. Someone wrote each of them,
# and a "number" can hold `;` or `$(` as easily as a branch name can.
#
#   bash "${CLAUDE_TICKET_WORKFLOW_ROOT:?}/scripts/text-value.sh" <kind> <<'TEXT_VALUE_EOF'
#   <value>
#   TEXT_VALUE_EOF
#
# The value comes on stdin, never as an argument: putting it on a command line
# is the very step it guards, and the quoted heredoc keeps every character of
# it literal. The one argument names the kind, which the caller writes, never
# the value. One value per call, on one line.
#
# Kinds, each matched in the C locale:
#   number    a GitHub issue, PR or stack number, or a comment or review id:
#             ^[1-9][0-9]{0,15}$ (no sign, no leading zero, no `#`: strip the
#             `#` of `#42` before pasting the digits).
#   jira-key  a Jira issue key, the Jira tracker's ID format:
#             ^[A-Za-z][A-Za-z0-9]+-[0-9]+$.
#   login     a GitHub user or organization login: ^[A-Za-z0-9][A-Za-z0-9-]{0,38}$,
#             with no `@` (strip it first). An app's `name[bot]` login is
#             never one: no instruction names an app by login.
# A value that passes holds no shell syntax, space, glob or leading dash, so it
# is inert in bash or zsh, quoted or not.
#
# A value GitHub's API returns as a field (a PR's `number`, its `.stack`, a
# comment's `.user.login`, an `id`) or one local git prints is no fetched text
# and needs no check.
#
# Exit 0 (and print nothing) when the value is one line of that kind. Exit 1,
# with the reason on stderr (the value itself is never echoed), for a value
# that fails; exit 2 for a usage error (no kind, an unknown kind, or more than
# one argument). Anything but 0 means the value is not used: the caller treats
# its source as naming none.
set -u
export LC_ALL=C

usage() {
	echo "usage: text-value.sh number|jira-key|login <<'TEXT_VALUE_EOF' (the value on stdin, one line)" >&2
	exit 2
}
[ $# -eq 1 ] || usage
kind=$1
case $kind in
number) pattern='^[1-9][0-9]{0,15}$' want='1 to 16 digits, not starting with 0' ;;
jira-key) pattern='^[A-Za-z][A-Za-z0-9]+-[0-9]+$' want='a Jira key such as ABC-12' ;;
login) pattern='^[A-Za-z0-9][A-Za-z0-9-]{0,38}$' want='a GitHub login: letters, digits and -, up to 39, not starting with -' ;;
*) usage ;;
esac

fail() {
	echo "text-value.sh: not a $kind to use: $1" >&2
	exit 1
}

# Read all of stdin, as branch-name.sh does: a NUL becomes a newline, so it
# fails as a second line; only the heredoc's own last newline is removed.
value=$(tr '\000' '\n'; printf .)
value=${value%.}
value=${value%$'\n'}

[ -n "$value" ] || fail "empty"
case $value in
*$'\n'* | *$'\r'*) fail "more than one line" ;;
esac
[[ $value =~ $pattern ]] || fail "$want"
exit 0
