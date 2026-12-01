#!/usr/bin/env bash
# Tests for .github/scripts/check-plugin-versions, the `plugin versions` check.
#
# Each case builds fixture branches in a scratch repo and runs the check two
# ways: as CI runs it (on GitHub's merge commit of the PR into its base, with
# --merge, as .github/workflows/plugin-versions.yml does) and as a session runs
# it before pushing (<base branch> <PR branch>). Both must judge a PR by its own
# change against its base as the base is now (#436): a stacked PR whose parent
# gained commits in another plugin passes, while a PR that touches a plugin
# without raising its version above the base's (a stacked one's parent
# included) fails. The marketplace's external entry (provenance's pinned ref and
# sha) is read from a local fixture remote, through git's url.insteadOf, so no
# case needs the network.
#
#   bash .github/scripts/test-check-plugin-versions.sh
set -u

here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
script="$here/check-plugin-versions"
workflow="$root/.github/workflows/plugin-versions.yml"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# Every git call here, the script's own fetches of a pin included, reads this
# config: a fixed identity, and https://github.com/<owner>/<repo>.git served
# from the fixture remotes below.
cat >"$tmp/gitconfig" <<EOF
[user]
	name = A
	email = a@example.invalid
[init]
	defaultBranch = main
[url "file://$tmp/remotes/"]
	insteadOf = https://github.com/
[uploadpack]
	allowAnySHA1InWant = true
[advice]
	detachedHead = false
EOF
export GIT_CONFIG_GLOBAL="$tmp/gitconfig" GIT_CONFIG_NOSYSTEM=1

pass=0
fail=0
out=
code=

# --- The external plugin's repo: owner/prov ---------------------------------
prov=$tmp/remotes/owner/prov.git
git init -q "$prov"
p() { git -C "$prov" "$@"; }
prov_commit() { # prov_commit <version> <message>: commit plugin.json at <version>, print the sha
	mkdir -p "$prov/.claude-plugin"
	printf '{"name":"provenance","version":"%s"}\n' "$1" >"$prov/.claude-plugin/plugin.json"
	echo "$2" >>"$prov/NOTES"
	p add -A
	p commit -q -m "$2"
	p rev-parse HEAD
}
c1=$(prov_commit 1.0.0 "release 1.0.0")
p tag v1.0.0
p tag v1.0.0-final
c1b=$(prov_commit 1.0.0 "docs only, no version bump")
p tag v1.0.0-docs
c2=$(prov_commit 1.1.0 "release 1.1.0")
p tag v1.1.0
c3=$(prov_commit 1.1.0 "docs after 1.1.0, no version bump")
p tag v1.1.0-docs
missing=0123456789abcdef0123456789abcdef01234567

# --- This repo ----------------------------------------------------------------
r=$tmp/repo
git init -q "$r"
g() { git -C "$r" "$@"; }
setver() { # setver <plugin> <version>
	mkdir -p "$r/plugins/$1/.claude-plugin"
	printf '{"name":"%s","version":"%s"}\n' "$1" "$2" >"$r/plugins/$1/.claude-plugin/plugin.json"
	g add -A
}
edit() { # edit <plugin> <who>: change a file of <plugin> that only <who> writes
	echo "$2" >>"$r/plugins/$1/$2.txt"
	g add -A
}
market() { # market <ref> <sha>: the marketplace, with provenance pinned to <ref> and <sha>
	mkdir -p "$r/.claude-plugin"
	cat >"$r/.claude-plugin/marketplace.json" <<EOF
{
  "name": "fixture",
  "plugins": [
    {"name": "a", "source": "./plugins/a"},
    {"name": "b", "source": "./plugins/b"},
    {"name": "provenance", "source": {"source": "github", "repo": "owner/prov", "ref": "$1", "sha": "$2"}}
  ]
}
EOF
	g add -A
}
# A fixture step that fails stops the run, so no case passes on a setup that
# didn't happen (a commit with nothing staged, say).
die() {
	echo "fixture error: $*" >&2
	exit 1
}
commit() { g commit -q -m "$1" || die "commit: $1"; }
branch() { g switch -q -c "$1" "${2:-HEAD}" || die "branch $1"; } # branch <name> [<from>]
on() { g switch -q "$1" || die "switch to $1"; }
pick() { g cherry-pick "$1" >/dev/null || die "cherry-pick $1"; }

ghmerge() { # ghmerge <base> <pr>: GitHub's refs/pull/<n>/merge, parents [base tip, PR head]
	local tree
	tree=$(g merge-tree --write-tree "$1" "$2") || {
		echo "fixture error: $2 conflicts with $1" >&2
		return 1
	}
	g commit-tree "$tree" -p "$1" -p "$2" -m "Merge $(g rev-parse "$2") into $(g rev-parse "$1")"
}
ci() { # ci <base> <pr>: the check as the workflow runs it, on GitHub's merge of <pr> into <base>
	local merge
	merge=$(ghmerge "$1" "$2") || {
		out="fixture: no merge"
		code=99
		return
	}
	out=$(cd "$r" && python3 "$script" --merge "$merge" "$(g rev-parse "$2")" 2>&1)
	code=$?
}
local_run() { # local_run <base> <pr>: the check as a session runs it before pushing
	out=$(cd "$r" && python3 "$script" "$1" "$2" 2>&1)
	code=$?
}
expect() { # expect <label> <exit> [<ERE that must match>...] [! <ERE that must not>...]
	local label=$1 want=$2 ok=1 negate=0
	shift 2
	[ "$code" = "$want" ] || ok=0
	for pattern in "$@"; do
		if [ "$pattern" = "!" ]; then
			negate=1
			continue
		fi
		if printf '%s\n' "$out" | grep -Eq -- "$pattern"; then
			[ $negate = 1 ] && ok=0
		else
			[ $negate = 0 ] && ok=0
		fi
	done
	if [ $ok = 1 ]; then
		pass=$((pass + 1))
	else
		fail=$((fail + 1))
		echo "FAIL: $label (exit $code, want $want)"
		printf '%s\n' "$out" | sed 's/^/    /'
	fi
}
both() { # both <base> <pr> <label> <exit> [patterns...]: expect the same in CI and locally
	local base=$1 pr=$2 label=$3
	shift 3
	ci "$base" "$pr"
	expect "$label (CI)" "$@"
	local_run "$base" "$pr"
	expect "$label (local)" "$@"
}

# main: plugins a and b at 0.1.0, provenance pinned to v1.0.0.
setver a 0.1.0
setver b 0.1.0
edit a main
edit b main
market v1.0.0 "$c1"
echo readme >"$r/README.md"
g add -A
commit main

# --- #436: a stacked PR whose parent gained commits in another plugin -------
# The parent bumps a, the child branches and touches only b, then the parent
# gains a commit in a with no further bump (its own PR is still above main).
branch parent main
edit a parent1
setver a 0.2.0
commit "parent: bump a"
branch child
edit b child
setver b 0.2.0
commit "child: bump b"
on parent
edit a parent2
commit "parent: touch a again"
both parent child "stacked child, parent moved in another plugin" 0 \
	'^ok   b: 0\.1\.0 -> 0\.2\.0$' ! '(^| )a:'

# The same with the parent's move in the external entry: it re-pins provenance
# with a tag that doesn't point at its sha (the parent's own check fails, the
# child's mustn't).
branch parent-pin main
market v1.1.0 "$c2"
commit "parent: re-pin provenance to 1.1.0"
branch child-pin
edit b child
setver b 0.2.0
commit "child: bump b"
on parent-pin
market v1.1.0 "$c3"
commit "parent: re-pin provenance, tag and sha disagree"
both parent-pin child-pin "stacked child, parent re-pinned provenance" 0 \
	'^ok   b: 0\.1\.0 -> 0\.2\.0$' ! 'provenance'

# A PR that touches no plugin passes, whatever its parent did since.
branch docs parent
echo docs >>"$r/README.md"
g add -A
commit "child: docs only"
on parent
edit b parent3
commit "parent: touch b with no bump"
both parent docs "child touches no plugin" 0 '^ok   no plugin touched$'

# The parent is rebased onto a moved main (a registered stack's server-side
# rebase: new commits, same changes), then gains a commit in the same file of
# a with no bump, which its own PR against main doesn't need. The child, not
# yet restacked, still carries the parent's old commits and touches only b:
# merging it would change nothing in a, so neither form may gate a, though a
# file the child carries from the parent still differs from the parent's now.
branch rw-main main
printf 'one\ntwo\nthree\nfour\nfive\nsix\n' >"$r/plugins/a/doc.txt"
g add -A
setver a 0.1.1
commit "main: add a's doc"
branch rw-parent
printf 'one\nTWO\nthree\nfour\nfive\nsix\n' >"$r/plugins/a/doc.txt"
g add -A
setver a 0.2.0
commit "parent: change a's doc, bump a"
branch rw-child
edit b child
setver b 0.2.0
commit "child: bump b"
branch rw-parent2 rw-main
echo moved >>"$r/README.md"
g add -A
commit "main moves on"
pick rw-parent
printf 'one\nTWO\nthree\nfour\nFIVE\nsix\n' >"$r/plugins/a/doc.txt"
g add -A
commit "parent, rebased: change a's doc again, no bump"
both rw-parent2 rw-child "parent rebased and moved, child not restacked" 0 \
	'^ok   b: 0\.1\.0 -> 0\.2\.0$' ! '(^| )a:'

# A branch that doesn't merge cleanly into its base can't land as it is, and CI
# never runs on it: the local form judges what it changed since it forked.
branch clash-base main
printf 'base\n' >"$r/plugins/a/shared.txt"
g add -A
setver a 0.1.1
commit "base: write a's shared file"
branch clash main
printf 'branch\n' >"$r/plugins/a/shared.txt"
g add -A
setver a 0.2.0
commit "branch: write the same file differently"
local_run clash-base clash
expect "doesn't merge cleanly (local)" 0 "doesn't merge cleanly into" '^ok   a: 0\.1\.1 -> 0\.2\.0$'
branch clash-nobump main
printf 'branch\n' >"$r/plugins/a/shared.txt"
g add -A
commit "branch: write the same file differently, no bump"
local_run clash-base clash-nobump
expect "doesn't merge cleanly, no bump (local)" 1 "doesn't merge cleanly into" \
	'^FAIL a: head version 0\.1\.0 is below base.s 0\.1\.1'

# --- What the check is for ------------------------------------------------
# A PR on main that touches a plugin without a bump fails.
branch nobump main
edit a nobump
commit "touch a, no bump"
both main nobump "touches a plugin without a bump" 1 \
	'^FAIL a: head version 0\.1\.0 equals base.s'

# A stacked PR must go above its parent's version, not just above main's.
branch child-same parent
edit a child
commit "child: touch a at the parent's version"
both parent child-same "stacked child at its parent's version" 1 \
	'^FAIL a: head version 0\.2\.0 equals base.s'
branch child-above parent
edit a child
setver a 0.2.1
commit "child: bump a above the parent"
both parent child-above "stacked child above its parent's version" 0 \
	'^ok   a: 0\.2\.0 -> 0\.2\.1$'

# A child bumped above its parent, then the parent moved to the same number.
# Against the base as it is now that's a collision; against the stale base the
# old workflow passed (the parent's 0.2.0), it read as a bump.
branch child-collide parent
edit a child
setver a 0.3.0
commit "child: bump a to 0.3.0"
branch parent-collide parent
edit a parent4
setver a 0.3.0
commit "parent: also bump a to 0.3.0"
both parent-collide child-collide "parent moved to the child's version" 1 \
	'^FAIL a: head version 0\.3\.0 equals base.s'

# A version below the base's fails too.
branch child-below parent-collide
edit a child
setver a 0.2.5
commit "child: a below the parent"
both parent-collide child-below "stacked child below its parent's version" 1 \
	'^FAIL a: head version 0\.2\.5 is below base.s 0\.3\.0'

# A file moved from one plugin into another changes both: the one it left
# needs a bump too, though git's rename detection names only the new path.
branch move main
printf 'line %s\n' 1 2 3 4 5 6 7 8 >"$r/plugins/a/skill.md"
g add -A
setver a 0.1.1
commit "add a skill to a"
branch move-out
g mv plugins/a/skill.md plugins/b/skill.md || die "move a's skill"
setver b 0.2.0
commit "move a's skill into b, bump b only"
both move move-out "file moved out of a plugin with no bump" 1 \
	'^ok   b: 0\.1\.0 -> 0\.2\.0$' '^FAIL a: head version 0\.1\.1 equals base.s'

# --- The external entry (AGENTS.md, Releasing) --------------------------------
branch repin main
market v1.1.0 "$c2"
commit "re-pin provenance to 1.1.0"
both main repin "re-pin to a release whose version rose" 0 \
	'^ok   provenance: 1\.0\.0 -> 1\.1\.0$'

branch repin-flat main
market v1.0.0-docs "$c1b"
commit "re-pin provenance to a commit at the same version"
both main repin-flat "re-pin whose version didn't rise" 1 \
	'^FAIL provenance: head version 1\.0\.0 equals base.s'

branch repin-mistag main
market v1.1.0 "$c1"
commit "pin a sha the tag doesn't point at"
both main repin-mistag "tag ref that doesn't point at the sha" 1 \
	"^FAIL provenance: tag v1\\.1\\.0 in .* doesn't point at the pinned sha $c1\$"

branch repin-label main
market v1.0.0-final "$c1"
commit "fix the ref label, same commit"
both main repin-label "re-pin that installs the same commit" 0 \
	"^ok   provenance: still installs ${c1:0:12} \\(1\\.0\\.0\\)\$"

branch repin-unfetchable main
market v1.0.0 "$missing"
commit "pin a commit the remote doesn't have"
both main repin-unfetchable "head pin it can't fetch" 1 \
	"^FAIL provenance: could not fetch $missing"

branch badbase main
market v1.0.0 "$missing"
commit "a base whose pin can't be read"
branch repin-badbase
market v1.1.0 "$c2"
commit "re-pin from an unreadable base pin"
both badbase repin-badbase "base pin it can't fetch" 0 \
	'^skip provenance: base pin unreadable \(could not fetch' 'head checked alone at 1\.1\.0$'

# A stacked re-pin must go above the parent's pin, as a plugin bump must.
branch child-repin parent-pin~1
market v1.1.0-docs "$c3"
commit "child: re-pin to the same version as the parent's"
both parent-pin~1 child-repin "stacked re-pin at its parent's version" 1 \
	'^FAIL provenance: head version 1\.1\.0 equals base.s'

# --- A head marketplace.json the check can't read -----------------------------
branch badmarket main
printf '{ not json\n' >"$r/.claude-plugin/marketplace.json"
g add -A
commit "break the marketplace"
both main badmarket "unreadable head marketplace.json" 1 \
	"^FAIL marketplace\\.json isn't a JSON object"

# The merge carries a base's unreadable file to every PR on it, so a PR that
# leaves the file alone fails too, until the base fixes it (AGENTS.md).
branch on-badmarket badmarket
echo docs >>"$r/README.md"
g add -A
commit "docs only, on a base with a broken marketplace"
both badmarket on-badmarket "PR on a base whose marketplace.json is unreadable" 1 \
	"^FAIL marketplace\\.json isn't a JSON object"

# --- A plugin directory whose name has a space --------------------------------
# Split on whitespace, its paths named no plugin, so it escaped the check. Now
# it's gated, and no entry may point at such a directory.
branch spaced-base main
setver "my plugin" 0.1.0
commit "a plugin directory with a space in its name"
branch spaced
echo change >>"$r/plugins/my plugin/notes.txt"
g add -A
commit "touch it, no bump"
both spaced-base spaced "a changed plugin whose directory name has a space" 1 \
	"^FAIL my plugin: './plugins/my plugin' isn't a \\./plugins/<name> directory\$"

# --- A git too old to merge in memory (before 2.38) ---------------------------
# The local form falls back to judging what the branch changed since its fork,
# and says why, rather than calling the branch conflicted.
mkdir -p "$tmp/oldgit"
real_git=$(command -v git)
cat >"$tmp/oldgit/git" <<EOF
#!/bin/sh
for arg in "\$@"; do
	if [ "\$arg" = "--write-tree" ]; then
		echo "error: unknown option \\\`write-tree'" >&2
		exit 129
	fi
done
exec "$real_git" "\$@"
EOF
chmod +x "$tmp/oldgit/git"
out=$(cd "$r" && PATH="$tmp/oldgit:$PATH" python3 "$script" parent child 2>&1)
code=$?
expect "git without merge-tree --write-tree (local)" 0 \
	"can't merge .* in memory \\(error: unknown option .write-tree'; .*needs git 2\\.38" \
	'^ok   b: 0\.1\.0 -> 0\.2\.0$' ! "doesn't merge cleanly"

# --- --merge accepts only GitHub's merge of the PR head -----------------------
merge=$(ghmerge parent child)
out=$(cd "$r" && python3 "$script" --merge "$(g rev-parse child)" "$(g rev-parse child)" 2>&1)
code=$?
expect "--merge on a commit that isn't a merge" 1 "^FAIL .* isn't GitHub's merge of PR head"
out=$(cd "$r" && python3 "$script" --merge "$merge" "$(g rev-parse parent)" 2>&1)
code=$?
expect "--merge whose second parent isn't the PR head" 1 "^FAIL .* isn't GitHub's merge of PR head"
out=$(cd "$r" && python3 "$script" --merge "$merge" "$missing" 2>&1)
code=$?
expect "--merge with a PR head that isn't a commit here" 1 "^FAIL .* isn't GitHub's merge of PR head" \
	're-running this run checks the same commit'
local_run main no-such-branch
expect "a ref that names no commit" 1 '^FAIL not a commit here: no-such-branch$'

# --- No shared history: the two refs are compared directly --------------------
g switch -q --orphan orphan || die "orphan branch"
g checkout -q main -- . || die "orphan's files"
edit a orphan
commit "unrelated root, a touched with no bump"
local_run main orphan
expect "no common history" 1 'share no history' '^FAIL a: head version 0\.1\.0 equals base.s'

# --- The workflow runs the check this way -------------------------------------
# CI must pass GitHub's merge commit and the PR head, never the payload's
# base sha, which on a stacked PR can be an older merge base than the one
# the merge ref was built on (#436).
if grep -Eq '^ +run: python3 \.github/scripts/check-plugin-versions --merge HEAD "\$PR_HEAD"$' "$workflow" &&
	grep -Eq '^ +PR_HEAD: \$\{\{ github\.event\.pull_request\.head\.sha \}\}$' "$workflow"; then
	pass=$((pass + 1))
else
	fail=$((fail + 1))
	echo "FAIL: plugin-versions.yml runs the check with --merge HEAD and the PR head"
fi

echo "$pass passed, $fail failed"
[ "$fail" = 0 ]
