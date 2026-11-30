#!/usr/bin/env bash
# trusted-author.sh — did a trusted login write this? The one check START
# Step 2's *Trusted text* (skills/ticket-workflow/SKILL.md) makes before a base
# taken from text counts, which SPAWN and EPIC point to: the head of a
# dependency's PR counts only when a trusted login opened that PR, and an
# issue's `Base branch:` and dependency lines count only when trusted logins
# wrote every word of the issue's text. The session checks the base out and
# runs its tests with its own gh login and push access, so code chosen by
# anyone else would run as the session.
#
# A trusted login is the tree's own, the account gh runs as (`gh api user`),
# which every session posts and opens its PRs as, or one owner-check.sh
# (beside it) exits 0 for: an admin, while the tree's own login isn't one, so
# the owner. Nobody else's: a repo writer can push a branch and edit an issue.
#
#   bash "${CLAUDE_TICKET_WORKFLOW_ROOT:?}/scripts/trusted-author.sh" -R <host>/<owner>/<repo> login|issue <<'TRUSTED_AUTHOR_EOF'
#   <value>
#   TRUSTED_AUTHOR_EOF
#
# The value comes on stdin, never as an argument, as branch-name.sh and
# text-value.sh take theirs: one line, the quoted heredoc keeping every
# character literal. -R names the repo, host included, so that no read goes to
# another host's namesake; the kind is a word the caller writes.
#
#   login  the value is a GitHub login (a PR's author, read from the API).
#          Exit 0 when it is the tree's own login or owner-check.sh exits 0
#          for it.
#   issue  the value is an issue's number on <owner>/<repo> (the digits
#          alone). Exit 0 when the issue's author and every login in its edit
#          history are trusted, and print its body, from that same read, on
#          stdout: take the issue's directives from that text, not from a copy
#          read earlier, since an edit can land between two reads.
#
# Every editor counts, not only the last one (owner-comment.sh's rule for a
# comment): text someone else put into a body stays there after a trusted
# login's later edit, and ticking a task-list box is an edit. GitHub lists an
# edited item's history newest first, its oldest entry the creation (by the
# author, at createdAt), and an unedited item's as empty (checked live on
# github.com on 2026-11-30). The newest entry must agree with GraphQL's editor
# and lastEditedAt, so an editor field that lagged behind fails closed, and a
# history past 100 entries, which one read can't hold, fails too.
#
# Exits:
#   0  trusted (issue: the body on stdout)
#   1  not trusted, or can't tell: a login that isn't the tree's and that
#      owner-check rejects, a Bot, Mannequin or deleted account (GraphQL drops
#      a Bot's [bot] suffix, so no Bot is checked by login), an edit history
#      that disagrees with the editor fields, a value that isn't one line of
#      its kind, a failed read. GraphQL refused (a cloud session's proxy, #419)
#      is a failed read, so there an issue's text is never trusted.
#   2  a usage error (no -R or a malformed one, no kind or an unknown one, an
#      argument past them): a wrong call, never a verdict.
#
# One line on stderr says why, and owner-check.sh's own lines with it. The
# value is never echoed until it has passed its shape check. Needs gh, and
# owner-check.sh beside it; OWNER_CHECK_GH overrides the gh binary for both
# (tests). Written for macOS's /bin/bash 3.2.
set -uo pipefail
export LC_ALL=C

usage="usage: trusted-author.sh -R <host>/<owner>/<repo> login|issue <<'TRUSTED_AUTHOR_EOF' (the value on stdin, one line)"
untrusted() {
	echo "trusted-author.sh: $*" >&2
	exit 1
}
usage_error() {
	echo "trusted-author.sh: $*" >&2
	exit 2
}
lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }

expected= kind=
while [ $# -gt 0 ]; do
	case $1 in
	-R)
		[ $# -ge 2 ] || usage_error "$usage"
		expected=$2
		shift 2
		;;
	*)
		[ -z "$kind" ] || usage_error "$usage"
		kind=$1
		shift
		;;
	esac
done
[ -n "$expected" ] || usage_error "$usage"
case $kind in
login | issue) ;;
*) usage_error "$usage" ;;
esac

host_part='[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?'
owner_part='[A-Za-z0-9][A-Za-z0-9-]*'
repo_part='[A-Za-z0-9._-]+'
repo_re="^($host_part)/($owner_part)/($repo_part)\$"
[[ $expected =~ $repo_re ]] || usage_error "-R '$expected' is not a <host>/<owner>/<repo>"
host=${BASH_REMATCH[1]} owner=${BASH_REMATCH[3]} repo=${BASH_REMATCH[4]}
[ "${#owner}" -le 39 ] || usage_error "-R '$expected' names no GitHub owner"
case $repo in . | ..) usage_error "-R '$expected' names no repo" ;; esac

# Read all of stdin, as branch-name.sh does: a NUL becomes a newline, so it
# fails as a second line; only the heredoc's own last newline is removed.
value=$(tr '\000' '\n'; printf .)
value=${value%.}
value=${value%$'\n'}
case $value in
'') untrusted "no $kind on stdin" ;;
*$'\n'* | *$'\r'*) untrusted "the $kind is more than one line" ;;
esac
login_re='^[A-Za-z0-9][A-Za-z0-9-]{0,38}$'
number_re='^[1-9][0-9]{0,9}$'
case $kind in
login) [[ $value =~ $login_re ]] || untrusted "not a GitHub user login (an app's [bot] login never is one), so not trusted" ;;
issue) [[ $value =~ $number_re ]] || untrusted "not an issue number (the digits alone), so nothing is trusted" ;;
esac

gh_bin=${OWNER_CHECK_GH:-gh}
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

me=$("$gh_bin" api user --hostname "$host" --jq .login </dev/null 2>/dev/null) || me=
[[ $me =~ $login_re ]] || untrusted "can't read the tree's own login (gh api user), so nobody is trusted"

trusted_list= # the logins already found trusted on this run, lowercased, one per line
trusted() {   # trusted <login>: 0 when it is the tree's own login or owner-check.sh exits 0 for it
	local l
	l=$(lower "$1")
	case $'\n'"$trusted_list" in *$'\n'"$l"$'\n'*) return 0 ;; esac
	[[ $1 =~ $login_re ]] || return 1
	if [ "$l" = "$(lower "$me")" ]; then
		echo "trusted-author.sh: $1 is the tree's own login" >&2
	else
		bash "$here/owner-check.sh" -R "$host/$owner/$repo" "$1" </dev/null >/dev/null || return 1
	fi
	trusted_list="$trusted_list$l"$'\n'
}

if [ "$kind" = login ]; then
	trusted "$value" || untrusted "$value is neither the tree's own login nor the owner's, so not trusted"
	exit 0
fi

# --- issue: its author, its edit history and its body, in one GraphQL read ---
number=$value
query='query($owner:String!,$repo:String!,$number:Int!){repository(owner:$owner,name:$repo){issue(number:$number){
	__typename author{__typename login} lastEditedAt editor{__typename login}
	userContentEdits(first:100){totalCount nodes{editedAt editor{__typename login}}} body}}}'
filter='.data.repository.issue | (.userContentEdits.nodes // []) as $h | ($h[0] // {}) as $newest
	| "\(.__typename // "")\n\(.author.__typename // "")\n\(.author.login // "")\n\(.lastEditedAt // "")\n\(.editor.__typename // "")\n\(.editor.login // "")\n\(.userContentEdits.totalCount // "")\n\($newest.editedAt // "")\n\($newest.editor.__typename // "")\n\($newest.editor.login // "")\n\([$h[] | "\(.editor.__typename // "")/\(.editor.login // "")"] | join(" "))\n\(.body // "")"'
gql_out=$("$gh_bin" api graphql --hostname "$host" -f owner="$owner" -f repo="$repo" -F number="$number" \
	-f query="$query" --jq "$filter" </dev/null 2>/dev/null) || gql_out=
{
	IFS= read -r node_type
	IFS= read -r author_type
	IFS= read -r author
	IFS= read -r edited_at
	IFS= read -r editor_type
	IFS= read -r editor
	IFS= read -r total
	IFS= read -r newest_at
	IFS= read -r newest_type
	IFS= read -r newest_editor
	IFS= read -r history
	body=$(cat)
} <<<"$gql_out"
[ "$node_type" = Issue ] ||
	untrusted "can't read issue #$number's author and edit history over GraphQL (no such issue, a failed read, or GraphQL refused, as a cloud session's proxy refuses it: #419), so its text isn't trusted"

[ "$author_type" = User ] && [ -n "$author" ] ||
	untrusted "issue #$number's author ${author:-(none)} is a ${author_type:-deleted account}, not a user"
trusted "$author" || untrusted "issue #$number was written by $author, who is neither the tree's own login nor the owner"

if [ -z "$edited_at" ]; then
	[ "$total" = 0 ] || untrusted "issue #$number has no last edit but an edit history of ${total:-unknown} entries"
	echo "trusted-author.sh: issue #$number is unedited: $author's" >&2
else
	case $total in
	'' | *[!0-9]*) untrusted "can't read issue #$number's edit history" ;;
	esac
	[ "$total" -ge 1 ] || untrusted "issue #$number was last edited at $edited_at, but its edit history is empty"
	[ "$total" -le 100 ] || untrusted "issue #$number has $total edits, more than one read holds, so its editors aren't all known"
	[ "$editor_type" = User ] && [ -n "$editor" ] ||
		untrusted "issue #$number was last edited by ${editor:-an unnamed account}, a ${editor_type:-deleted account}, not a user"
	if [ "$newest_at" != "$edited_at" ] || [ "$newest_type" != "$editor_type" ] ||
		[ "$(lower "$newest_editor")" != "$(lower "$editor")" ]; then
		untrusted "issue #$number's edit history (newest: ${newest_editor:-none} at ${newest_at:-no time}) disagrees with its last editor $editor at $edited_at"
	fi
	editors= seen=0
	set -f # the entries are words to split, never globs
	for entry in $history; do
		seen=$((seen + 1))
		entry_type=${entry%%/*} entry_login=${entry#*/}
		[ "$entry_type" = User ] && [ -n "$entry_login" ] ||
			untrusted "an edit of issue #$number was made by ${entry_login:-an unnamed account}, a ${entry_type:-deleted account}, not a user"
		trusted "$entry_login" ||
			untrusted "issue #$number was edited by $entry_login, who is neither the tree's own login nor the owner, so its text isn't trusted whoever edited it after"
		case " $editors " in *" $entry_login "*) ;; *) editors="${editors:+$editors }$entry_login" ;; esac
	done
	set +f
	[ "$seen" = "$total" ] || untrusted "issue #$number lists $seen edits of the $total its history counts"
	echo "trusted-author.sh: issue #$number was written by $author and edited by $editors, all trusted" >&2
fi
printf '%s\n' "$body"
exit 0
