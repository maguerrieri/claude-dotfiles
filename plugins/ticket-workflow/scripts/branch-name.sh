#!/usr/bin/env bash
# branch-name.sh — the one check a branch name passes before the skill puts it
# into a shell command (START Step 2's *Branch names* in
# skills/ticket-workflow/SKILL.md, which every phase points to). A base or
# head branch the skill acts on often comes from text someone else wrote: an
# issue body's `Base branch:` line, a dependency PR's head branch, a
# `restack:` comment, a briefing a spawner composed from those. git allows
# `;`, quotes and `$(` in a branch name, so a name read from any of them could
# run as a command in a session with the owner's `gh` and push access.
#
#   bash "${CLAUDE_TICKET_WORKFLOW_ROOT:?}/scripts/branch-name.sh" <<'BRANCH_NAME_EOF'
#   <name>
#   BRANCH_NAME_EOF
#
# The name comes on stdin, never as an argument: putting it on a command line
# is the very step it guards, and the quoted heredoc keeps every character of
# it literal. One name per call, on one line.
#
# Exit 0 (and print nothing) only when the name is all of:
#   - one line, non-empty;
#   - ASCII letters, digits, `.`, `_`, `/` and `-`, starting with a letter or
#     digit: ^[A-Za-z0-9][A-Za-z0-9._/-]*$, matched in the C locale, so no
#     shell metacharacter, quote, space, glob, `~`, `=`, `:` or leading dash
#     can get through, under bash or zsh, quoted or not;
#   - a valid branch name to git (`git check-ref-format --branch`), which
#     also rejects `HEAD`, `..`, a component starting with `.` or ending in
#     `.lock`, `//`, and a trailing `/` or `.`.
# The pattern is the one SPAWN Step 1 checked a briefing's `Base branch:`
# against before this script existed, so both accept the same names a real
# branch can have: git's check only removes names no branch can carry. The
# foreign-implementer skill runs this script through START Step 2, so it
# states no pattern of its own.
#
# Exit 1, with the reason on stderr (the name itself is never echoed), for a
# name that fails; exit 2 for a usage error or no git to check with. Anything
# but 0 means the name is not used: the caller treats its source as giving no
# name, as START Step 1 treats a malformed `Budget:`.
set -u
export LC_ALL=C

if [ $# -ne 0 ]; then
	echo "usage: branch-name.sh <<'BRANCH_NAME_EOF' (the name on stdin, one line)" >&2
	exit 2
fi

fail() {
	echo "branch-name.sh: not a branch name to use: $1" >&2
	exit 1
}

# Read all of stdin. A NUL becomes a newline, so it fails as a second line
# rather than being dropped by the command substitution; the trailing dot
# keeps trailing newlines, and only the heredoc's own last one is removed.
name=$(tr '\000' '\n'; printf .)
name=${name%.}
name=${name%$'\n'}

[ -n "$name" ] || fail "empty"
case $name in
*$'\n'* | *$'\r'*) fail "more than one line" ;;
esac
pattern='^[A-Za-z0-9][A-Za-z0-9._/-]*$'
if ! [[ $name =~ $pattern ]]; then
	case $name in
	[A-Za-z0-9]*) fail "a character outside A-Z a-z 0-9 . _ / -" ;;
	*) fail "it must start with a letter or digit" ;;
	esac
fi
command -v git >/dev/null 2>&1 || {
	echo "branch-name.sh: git not found, so the name can't be checked" >&2
	exit 2
}
git check-ref-format --branch "$name" >/dev/null 2>&1 ||
	fail "git check-ref-format rejects it (HEAD, '..', a '.' component start, '.lock', '//', or a trailing '/' or '.')"
exit 0
