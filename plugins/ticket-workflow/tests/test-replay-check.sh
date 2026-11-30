#!/usr/bin/env bash
# Tests for scripts/replay-check.sh, which decides whether one range of
# commits replays another exactly: a faithful rebase passes, even one whose
# new base changed the lines around a change, and a replay that changes
# whitespace or a binary file, adds or drops a commit, or hides code in a
# merge commit fails, as do conflicts and usage errors.
#
#   bash plugins/ticket-workflow/tests/test-replay-check.sh
set -u

here=$(cd "$(dirname "$0")" && pwd)
plugin=$(cd "$here/.." && pwd)
script="$plugin/scripts/replay-check.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
. "$here/lib.sh"

export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1

repo=$tmp/repo
git init -q -b main "$repo"
g() { git -C "$repo" "$@"; }
g config user.email a@x
g config user.name A
w() { printf "$2" >"$repo/$1"; g add "$1"; } # w <file> <printf format>: write and stage

check() { # check <old-base> <old-head> <new-base> <new-head>: the script's exit code
	(cd "$repo" && bash "$script" "$@" >/dev/null 2>&1)
	echo $?
}

# The old line: a parent layer on main, and a child of two commits on it.
w a.py 'if False:\n    pass\n'
w top.txt 'one\ntwo\nthree\n'
printf '\0bin-one' >"$repo/blob.bin"
g add blob.bin
g commit -q -m base
g tag t-base
g switch -q -c parent
w parent.txt 'parent\n'
g commit -q -m parent
g tag t-parent
g switch -q -c child
w a.py 'if False:\n    pass\n    print("x")\n'
g commit -q -m "child one"
w top.txt 'one\ntwo\nthree\nfour\n'
g commit -q -m "child two"
g tag t-child

# The parent lands on main (rebased), after an unrelated commit and one
# that changes a line in the context of the child's second change.
g switch -q main
w other.txt 'other\n'
g commit -q -m other
w top.txt 'ONE\ntwo\nthree\n'
g commit -q -m "inside the child's context"
g cherry-pick t-parent >/dev/null 2>&1
g tag t-newbase

# A faithful replay of the child onto the new base, as GitHub's rebase makes it.
g switch -q -c faithful t-newbase
g cherry-pick t-parent..t-child >/dev/null 2>&1
record 0 "a faithful replay passes, the changed context included" "$(check t-parent t-child t-newbase faithful)"

# A replay that re-indents the child's first change (print leaves the if).
g switch -q -c whitespace t-newbase
w a.py 'if False:\n    pass\nprint("x")\n'
g commit -q -m "child one"
g cherry-pick t-child >/dev/null 2>&1
record 1 "a replay that changes whitespace fails" "$(check t-parent t-child t-newbase whitespace)"

# A child that changes a binary file, and a replay that writes other bytes.
g switch -q -c binchild t-parent
printf '\0bin-two' >"$repo/blob.bin"
g add blob.bin
g commit -q -m "child bin"
g tag t-binchild
g switch -q -c binreplay t-newbase
printf '\0bin-evil' >"$repo/blob.bin"
g add blob.bin
g commit -q -m "child bin"
record 1 "a replay with other binary bytes fails" "$(check t-parent t-binchild t-newbase binreplay)"
g switch -q -c binfaithful t-newbase
g cherry-pick t-binchild >/dev/null 2>&1
record 0 "a faithful replay of a binary change passes" "$(check t-parent t-binchild t-newbase binfaithful)"

# A merge commit on top of a faithful replay, whose own tree adds a file.
g switch -q faithful
w payload 'payload\n'
tree=$(g write-tree)
g reset -q --hard faithful
merge=$(g commit-tree "$tree" -p faithful -p t-newbase -m merge)
record 1 "a merge commit on top fails" "$(check t-parent t-child t-newbase "$merge")"

# An extra commit on top, and a dropped commit.
g switch -q -c extra faithful
w payload 'payload\n'
g commit -q -m extra
record 1 "an extra commit fails" "$(check t-parent t-child t-newbase extra)"
g switch -q -c dropped t-newbase
g cherry-pick t-child >/dev/null 2>&1
record 1 "a dropped commit fails" "$(check t-parent t-child t-newbase dropped)"

# A new base that conflicts with the child's change.
g switch -q -c conflict t-newbase
w a.py 'if False:\n    return\n'
g commit -q -m conflicting
g tag t-conflictbase
w a.py 'if False:\n    return\n    print("x")\n'
g commit -q -m "child one"
g cherry-pick t-child >/dev/null 2>&1
record 1 "a replay onto a conflicting base fails" "$(check t-parent t-child t-conflictbase conflict)"
why=$(cd "$repo" && bash "$script" t-parent t-child t-conflictbase conflict 2>&1 >/dev/null)
case $why in *"doesn't replay cleanly"*) got=conflict ;; *) got="$why" ;; esac
record conflict "the conflict is named as one" "$got"

# An empty commit in the old range, which a rebase drops.
g switch -q -c emptychild t-child
g commit -q --allow-empty -m "child empty"
g tag t-emptychild
record 0 "an empty old commit dropped from the replay passes" "$(check t-parent t-emptychild t-newbase faithful)"

# The same empty commit kept by the rebase, as git keeps one that started empty.
g switch -q -c keptempty faithful
g commit -q --allow-empty -m "child empty"
record 0 "an empty old commit the rebase kept passes" "$(check t-parent t-emptychild t-newbase keptempty)"
record 0 "a range holding an empty commit replays itself" "$(check t-parent t-emptychild t-parent t-emptychild)"

# An empty commit added on top that the old range doesn't have.
g switch -q -c extraempty faithful
g commit -q --allow-empty -m "extra empty"
record 1 "an extra empty commit fails" "$(check t-parent t-child t-newbase extraempty)"

# Ranges that aren't ranges, a merge in the old range, and the cap.
record 1 "a new base off the new head's history fails" "$(check t-parent t-child t-conflictbase faithful)"
record 1 "an old base off the old head's history fails" "$(check t-newbase t-child t-newbase faithful)"
g switch -q -c oldmerge t-child
omerge=$(g commit-tree "$(g rev-parse 't-child^{tree}')" -p t-child -p t-newbase -m merge)
record 1 "a merge in the old range fails" "$(check t-parent "$omerge" t-newbase faithful)"
g switch -q -c long t-base
k=0
while [ "$k" -le 200 ]; do
	printf '%s\n' "$k" >"$repo/long.txt"
	g add long.txt
	g commit -q -m "long $k"
	k=$((k + 1))
done
record 1 "more than 200 commits fails" "$(check t-base long t-base long)"
why=$(cd "$repo" && bash "$script" t-base long t-base long 2>&1 >/dev/null)
case $why in *"more than 200"*) got=cap ;; *) got="$why" ;; esac
record cap "the cap is what stops 201 commits" "$got"

# Empty and missing ranges, and usage.
record 1 "an empty old range fails" "$(check t-child t-child t-newbase t-newbase)"
record 1 "a commit missing from the checkout fails" "$(check t-parent 0123456789abcdef0123456789abcdef01234567 t-newbase faithful)"
record 2 "three arguments is a usage error" "$(check t-parent t-child t-newbase)"

finish
