#!/usr/bin/env bash
# replay-check.sh — does one range of commits replay another exactly?
#
#   replay-check.sh <old-base> <old-head> <new-base> <new-head>
#
# Exits 0 when <new-base>..<new-head> replays <old-base>..<old-head> commit
# for commit: both linear (no merge commit on either side), and each new
# commit's tree exactly its old counterpart merged onto the new commit before
# it (git merge-tree --write-tree --merge-base, the merge a cherry-pick
# makes). An old commit whose replay changes nothing has no counterpart when
# the rebase drops it: always for one that became empty (its change is
# already in the new base), and sometimes for one that started empty, which
# git's rebase keeps by default. So a commit that started empty is matched to
# the next new commit when that one is empty too, and otherwise skipped. Every
# new commit needs a counterpart. The same changes, in the same
# places, with nothing added, byte for byte. git cherry and git range-diff
# don't promise that: cherry compares patch ids, which ignore whitespace,
# range-diff compares patches, in which two different binary files read the
# same, and neither sees a merge commit. A server-side rebase of a registered
# GitHub stack passes, and so does a plain git rebase onto a new base that
# needed no conflict resolution, even where the new base changed the lines
# around a change.
#
# Exits 1 otherwise, with one line on stderr saying why: a merge commit, an
# old commit with no counterpart or a new one left over, a replayed commit
# whose tree differs, a merge that conflicts, a commit missing from this
# checkout, more than 200 commits on either side, an empty old range, or a
# git too old for merge-tree's --merge-base (before 2.40). Exits 2 on a usage
# error. Object ids may be SHA-1 or SHA-256. Reads only this checkout, so
# fetch both ranges first.
#
# For ticket-workflow's START Step 8 (starting from the remote after a
# server-side rebase) and FINISH Steps 1 and 2, in skills/ticket-workflow/.
# Standalone on purpose (git only), and written for macOS's /bin/bash 3.2.
set -uo pipefail

usage="usage: replay-check.sh <old-base> <old-head> <new-base> <new-head>"
if [ $# -ne 4 ]; then
	echo "$usage" >&2
	exit 2
fi

sha_re='^[0-9a-f]{40}([0-9a-f]{24})?$'
no() {
	echo "replay-check.sh: $*" >&2
	exit 1
}
commit() { # commit <rev>: its full sha, or nothing
	local c
	c=$(git rev-parse --verify --quiet "$1^{commit}" 2>/dev/null) || return 1
	[[ $c =~ $sha_re ]] && printf '%s\n' "$c"
}

ob=$(commit "$1") || no "no commit $1 in this checkout"
oh=$(commit "$2") || no "no commit $2 in this checkout"
nb=$(commit "$3") || no "no commit $3 in this checkout"
nh=$(commit "$4") || no "no commit $4 in this checkout"
[ "$ob" != "$oh" ] || no "$1..$2 is empty"
git merge-base --is-ancestor "$ob" "$oh" 2>/dev/null || no "$1 isn't an ancestor of $2"
git merge-base --is-ancestor "$nb" "$nh" 2>/dev/null || no "$3 isn't an ancestor of $4"
[ -z "$(git rev-list --merges "$ob..$oh" 2>/dev/null)" ] || no "$1..$2 holds a merge commit"
[ -z "$(git rev-list --merges "$nb..$nh" 2>/dev/null)" ] || no "$3..$4 holds a merge commit"

old_list=$(git rev-list --reverse "$ob..$oh" 2>/dev/null) || no "can't list $1..$2"
new_list=$(git rev-list --reverse "$nb..$nh" 2>/dev/null) || no "can't list $3..$4"
n=$(printf '%s' "$old_list" | grep -c . || true)
m=$(printf '%s' "$new_list" | grep -c . || true)
[ "$n" -le 200 ] && [ "$m" -le 200 ] || no "more than 200 commits in $1..$2 or $3..$4"

prev_o=$ob
prev_n=$nb
i=1
j=1
while [ "$i" -le "$n" ]; do
	o=$(printf '%s\n' "$old_list" | sed -n "${i}p")
	tree=$(git merge-tree --write-tree --no-messages --merge-base="$prev_o" "$prev_n" "$o" 2>/dev/null) ||
		no "commit $i of $1..$2 ($o) doesn't replay cleanly onto $prev_n (a conflict, or a git before 2.40)"
	tree=$(printf '%s\n' "$tree" | head -n 1)
	[[ $tree =~ $sha_re ]] || no "git merge-tree printed no tree for commit $i (a git before 2.40?)"
	prev_n_tree=$(git rev-parse --verify --quiet "$prev_n^{tree}" 2>/dev/null)
	if [ "$tree" = "$prev_n_tree" ]; then
		# Its replay changes nothing. One that started empty (its tree is its
		# parent's, the commit before it in a linear range) may have been kept
		# as an empty commit: match it to the next new commit when that one is
		# empty too. Otherwise the rebase dropped it, so it has no counterpart.
		if [ "$(git rev-parse --verify --quiet "$o^{tree}" 2>/dev/null)" = "$(git rev-parse --verify --quiet "$prev_o^{tree}" 2>/dev/null)" ] && [ "$j" -le "$m" ]; then
			c=$(printf '%s\n' "$new_list" | sed -n "${j}p")
			if [ "$(git rev-parse --verify --quiet "$c^{tree}" 2>/dev/null)" = "$prev_n_tree" ]; then
				prev_o=$o
				prev_n=$c
				i=$((i + 1))
				j=$((j + 1))
				continue
			fi
		fi
		prev_o=$o
		i=$((i + 1))
		continue
	fi
	[ "$j" -le "$m" ] || no "commit $i of $1..$2 ($o) has no replay in $3..$4"
	c=$(printf '%s\n' "$new_list" | sed -n "${j}p")
	[ "$tree" = "$(git rev-parse --verify --quiet "$c^{tree}" 2>/dev/null)" ] ||
		no "commit $j of $3..$4 ($c) isn't commit $i of $1..$2 ($o) replayed: its tree differs"
	prev_o=$o
	prev_n=$c
	i=$((i + 1))
	j=$((j + 1))
done
[ "$j" -gt "$m" ] || no "$3..$4 has commits past the replay of $1..$2"
exit 0
