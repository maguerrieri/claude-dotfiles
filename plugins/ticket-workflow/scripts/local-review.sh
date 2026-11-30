#!/usr/bin/env bash
# local-review.sh — ask a reviewer on another model, run on this machine, to
# review one head of a PR, and wait for it: the call's exit is the end of the
# review. The default profile's REVIEW_BOT (*Local reviewer*) in
# skills/ticket-workflow/ says when a session calls it and what it does with
# the output. roles/reviewer.md is the reviewer's charter, and the prompt opens
# with that charter's rules.
#
#   local-review.sh <reviewer> [--base <rev>] [--head <rev>] [--file <path>]...
#                   [--context <path>]... [--focus <text>] [--max <n>]
#                   [--model <name>] [--effort <level>] [--timeout <dur>]
#                   [--out <dir>] [-C <repo dir>]
#
# <reviewer>:
#   codex  Codex's non-interactive review command, `codex exec review`, with
#          the prompt as its custom instructions (Codex refuses a prompt
#          together with its own --base, so the scope travels in the prompt)
#   agy    a headless Antigravity run, `agy -p`
#
# Scope. A review is always scoped, never "the whole PR" by default:
#   --base <rev>     review the diff from the merge base of <rev> and the head
#                    to the head (`git diff <rev>...<head>`): the PR's base
#                    branch for a PR's first review, the last reviewed head
#                    after that
#   --file <path>    limit the review to these repository paths (repeatable).
#                    Without --base, review each of them whole, as it is at
#                    the head
#   --context <path> also give the reviewer this file, as it is at the head,
#                    for reference only (repeatable)
#   --head <rev>     the head under review (default HEAD)
# At least one of --base and --file is required. Paths are relative to the
# repository's root.
#
# Options:
#   --focus <text>   what to look at hardest, appended to the prompt
#   --max <n>        the most findings to report (default 10)
#   --model <name>   the reviewer's model (default: its own configured one)
#   --effort <level> its reasoning effort (default high; `default` passes
#                    none, leaving its configured one)
#   --timeout <dur>  give up after this long (default 20m); a <dur> is a
#                    whole number of seconds, or a number with s, m or h
#   --out <dir>      where to write (default: a new temporary directory); it
#                    must be new or empty, and outside every git work tree
#   -C <repo dir>    the repository (default: the current directory's)
#
# What the reviewer gets: a scratch directory, <out>/bundle, outside every git
# work tree, holding `changes.diff` (with --base) and `files/<path>`, each file
# under review and each context file as it is at the head, read from git's
# objects, so the worktree's uncommitted changes never reach it. No .git, no
# checkout it can run, and no project configuration of the repository's: Codex
# finds no project to trust there and loads no project-local config, so this
# script never passes Codex's --trust (it persists, and is the owner's call),
# and the repository's own AGENTS.md is not in the bundle's root.
#
# The sandboxes. Codex's read-only sandbox alone lets its commands read
# anything this user can (seen on 2026-11-30 with a canary file outside the
# bundle), so it also gets a permission profile, `local_review`, whose
# commands read only the bundle, the minimal system paths and Codex's own
# install directories, with no network (the same canary then read "Operation
# not permitted"); plus approval_policy="never" and --ephemeral. Antigravity
# runs with --sandbox, whose commands can't read outside the workspace (the
# canary again), and --add-dir on the bundle's real path (`pwd -P`; its
# terminal sandbox doesn't follow a symlinked mount such as macOS's /var →
# /private/var). Each CLI itself still runs as this user, with its own
# login. And since a prompt-injected reviewer could still copy a secret it
# reached into its answer, which the calling session reads into its
# transcript, an answer or log holding a credential-shaped string is
# withheld: renamed to <file>.withheld, never printed, and the call fails.
#
# Output, in <out>: prompt.txt (what the reviewer was asked), review.out (its
# answer: Codex's final message, Antigravity's text output) and review.err
# (its log; Codex's header there names the model and the sandbox it ran
# with). On stdout, one `<key>: <value>` line each for reviewer, model,
# effort, sandbox, head, range or files, output and a `record:` line, the
# first line of the session's disposition comment with `<n>` left to fill in
# (REVIEW_BOT, *Local reviewer*), then a last line with the state, which is
# also the answer:
#   local-review: done | failed | timed out | nothing to review
#
# Exit codes:
#   0  done: the reviewer exited 0 and wrote an answer, in <out>/review.out
#   1  the reviewer failed: it exited non-zero, wrote nothing, or (Codex) its
#      header shows a sandbox other than read-only, and the end of its log is
#      on stderr; or its answer or log held a credential-shaped string and is
#      withheld (don't open the .withheld file: tell the owner)
#   2  a usage or setup error, something to fix (a bad rev or path, a reviewer
#      that isn't installed, an --out inside a git work tree)
#   4  timed out: the reviewer was stopped, and what it wrote is kept
#   5  nothing to review: the scope's diff is empty
#
# Written for macOS's /bin/bash 3.2 (no associative arrays, no "${arr[@]}" on
# an array that can be empty under set -u). LOCAL_REVIEW_CODEX and
# LOCAL_REVIEW_AGY override the two binaries, and LOCAL_REVIEW_GRACE the
# seconds between asking a timed-out reviewer to stop and killing it
# (default 10), for the tests.
set -uo pipefail

here=$(cd "$(dirname "$0")" && pwd)
charter="$here/../skills/ticket-workflow/roles/reviewer.md"
usage="usage: local-review.sh codex|agy [--base <rev>] [--head <rev>] [--file <path>]... [--context <path>]... [--focus <text>] [--max <n>] [--model <name>] [--effort <level>] [--timeout <dur>] [--out <dir>] [-C <repo dir>]"
nl=$'\n'

die() { # die <message>: exit 2, the message on stderr
	echo "local-review.sh: $*" >&2
	exit 2
}

dur() { # dur <value>: prints the duration in seconds, or fails
	[[ $1 =~ ^([0-9]+)([smh]?)$ ]] || return 1
	local n=$((10#${BASH_REMATCH[1]}))
	case ${BASH_REMATCH[2]} in
	m) n=$((n * 60)) ;;
	h) n=$((n * 3600)) ;;
	esac
	[ "$n" -gt 0 ] || return 1
	echo "$n"
}

path_ok() { # path_ok <path>: a plain path relative to the repository's root
	case $1 in
	'' | /* | . | .. | ./* | ../* | */. | */.. | *'/./'* | *'/../'* | -*) return 1 ;;
	*"$nl"*) return 1 ;;
	esac
}

# --- arguments -------------------------------------------------------------

[ $# -ge 1 ] || die "$usage"
reviewer=$1
shift
case $reviewer in
codex | agy) ;;
-h | --help)
	echo "$usage"
	exit 0
	;;
*) die "unknown reviewer '$reviewer' (codex or agy)" ;;
esac

base='' head=HEAD focus='' max=10 model='' effort=high timeout=20m out='' repo=.
files='' contexts='' # newline-separated paths
while [ $# -gt 0 ]; do
	case $1 in
	--base | --head | --file | --context | --focus | --max | --model | --effort | --timeout | --out | -C)
		[ $# -ge 2 ] || die "$1 needs a value"
		case $1 in
		--base) base=$2 ;;
		--head) head=$2 ;;
		--file)
			path_ok "$2" || die "--file '$2' is not a path relative to the repository's root"
			files="$files$2$nl"
			;;
		--context)
			path_ok "$2" || die "--context '$2' is not a path relative to the repository's root"
			contexts="$contexts$2$nl"
			;;
		--focus) focus=$2 ;;
		--max) max=$2 ;;
		--model) model=$2 ;;
		--effort) effort=$2 ;;
		--timeout) timeout=$2 ;;
		--out) out=$2 ;;
		-C) repo=$2 ;;
		esac
		shift 2
		;;
	*) die "unexpected argument '$1'$nl$usage" ;;
	esac
done

[ -n "$base" ] || [ -n "$files" ] ||
	die "name a scope: --base <rev> for a commit range, or --file <path> for files at the head"
[[ $max =~ ^[1-9][0-9]*$ ]] || die "--max '$max' is not a positive whole number"
[[ $effort =~ ^[a-z]+$ ]] || die "--effort '$effort' is not a level (low, medium, high, ... or default)"
[ -z "$model" ] || [[ $model =~ ^[A-Za-z0-9][A-Za-z0-9._:/-]*$ ]] || die "--model '$model' is not a model name"
limit=$(dur "$timeout") || die "--timeout '$timeout' is not a duration (seconds, or a number with s, m or h)"
grace=${LOCAL_REVIEW_GRACE:-10}
[[ $grace =~ ^[0-9]+$ ]] || die "LOCAL_REVIEW_GRACE '$grace' is not a whole number of seconds"
for r in "$head" "$base"; do
	case $r in -*) die "a rev can't start with '-' ('$r')" ;; esac
done

case $reviewer in
codex) bin=${LOCAL_REVIEW_CODEX:-codex} ;;
agy) bin=${LOCAL_REVIEW_AGY:-agy} ;;
esac
found=$(command -v "$bin" 2>/dev/null) || die "$reviewer isn't installed here ('$bin' not found)"
bindir=$(dirname "$found")
realdir=$(dirname "$(readlink -f "$found" 2>/dev/null || echo "$found")")
[ -r "$charter" ] || die "the reviewer's charter is missing: $charter"

# --- the repository and the scope --------------------------------------------

top=$(git -C "$repo" rev-parse --show-toplevel 2>/dev/null) || die "'$repo' is not in a git work tree"
g() { git --literal-pathspecs -C "$top" "$@"; }
head_sha=$(g rev-parse --verify --quiet "$head^{commit}") || die "--head '$head' is not a commit"
from=''
if [ -n "$base" ]; then
	base_sha=$(g rev-parse --verify --quiet "$base^{commit}") || die "--base '$base' is not a commit"
	from=$(g merge-base "$base_sha" "$head_sha") || die "--base '$base' and the head have no common ancestor"
fi

# The --file paths, as positional parameters for git's pathspec (bash 3.2
# can't expand an empty array under set -u; "$@" is exempt).
set --
while IFS= read -r p; do
	[ -n "$p" ] && set -- "$@" "$p"
done <<EOF
$files
EOF

if [ -n "$from" ]; then
	# The files under review: every path the diff touches that still exists
	# at the head (a deletion is in the diff alone).
	under=$(g diff --name-only --diff-filter=d --no-ext-diff "$from" "$head_sha" -- "$@") ||
		die "git diff failed for $from..$head_sha"
	changed=$(g diff --name-only --no-ext-diff "$from" "$head_sha" -- "$@") ||
		die "git diff failed for $from..$head_sha"
	if [ -z "$changed" ]; then
		echo "reviewer: $reviewer"
		echo "head: $head_sha"
		echo "range: $from..$head_sha"
		echo "local-review: nothing to review"
		exit 5
	fi
else
	under=$files
fi

blob_at_head() { # blob_at_head <path>: succeeds when <path> is a file at the head
	[ "$(g cat-file -t "$head_sha:$1" 2>/dev/null)" = blob ]
}
if [ -z "$from" ]; then
	while IFS= read -r p; do
		[ -z "$p" ] || blob_at_head "$p" || die "--file '$p' is not a file at $head_sha"
	done <<EOF
$files
EOF
fi
while IFS= read -r p; do
	[ -z "$p" ] || blob_at_head "$p" || die "--context '$p' is not a file at $head_sha"
done <<EOF
$contexts
EOF

# --- the output directory and the bundle -------------------------------------

if [ -z "$out" ]; then
	out=$(mktemp -d "${TMPDIR:-/tmp}/local-review.XXXXXX") || die "can't make a temporary directory"
else
	if [ -e "$out" ]; then
		[ -d "$out" ] || die "--out '$out' is not a directory"
		[ -z "$(ls -A "$out")" ] || die "--out '$out' is not empty"
	else
		mkdir -p "$out" || die "can't make --out '$out'"
	fi
fi
out=$(cd "$out" && pwd -P) || die "can't enter '$out'"
# The reviewer works in this directory, so a repository around it would hand
# it that repository's instructions and, where it's trusted, its config.
[ "$(git -C "$out" rev-parse --is-inside-work-tree 2>/dev/null)" != true ] &&
	[ "$(git -C "$out" rev-parse --is-inside-git-dir 2>/dev/null)" != true ] ||
	die "--out '$out' is inside a git repository; give a directory outside every work tree"
bundle="$out/bundle"
mkdir -p "$bundle/files" || die "can't make $bundle"
# These paths go into Codex's TOML config as quoted strings.
for d in "$bundle" "$bindir" "$realdir"; do
	case $d in *'"'* | *'\'* | *[[:cntrl:]]*) die "can't pass the path '$d' to the reviewer's sandbox" ;; esac
done

copy() { # copy <path>: the file at the head, into the bundle at its path
	local dir
	dir=$(dirname "$1")
	mkdir -p "$bundle/files/$dir" && g cat-file blob "$head_sha:$1" >"$bundle/files/$1"
}
nfiles=0
listed='' # the files under review, one "- `path`" line each, for the prompt
while IFS= read -r p; do
	[ -n "$p" ] || continue
	blob_at_head "$p" || continue # a submodule: no file to copy
	copy "$p" || die "can't copy '$p' at $head_sha"
	nfiles=$((nfiles + 1))
	listed="$listed- \`$p\`$nl"
done <<EOF
$under
EOF
ncontext=0
clisted=''
while IFS= read -r p; do
	[ -n "$p" ] || continue
	copy "$p" || die "can't copy '$p' at $head_sha"
	ncontext=$((ncontext + 1))
	clisted="$clisted- \`$p\`$nl"
done <<EOF
$contexts
EOF
if [ -n "$from" ]; then
	g diff --no-color --no-ext-diff --no-textconv "$from" "$head_sha" -- "$@" >"$bundle/changes.diff" ||
		die "git diff failed for $from..$head_sha"
	deleted=$(g diff --name-only --diff-filter=D --no-ext-diff "$from" "$head_sha" -- "$@")
fi

# --- the prompt ---------------------------------------------------------------

rules=$(awk '/<!-- reviewer-rules:end -->/ { f = 0 } f { print } /<!-- reviewer-rules:start -->/ { f = 1 }' "$charter")
[ -n "$rules" ] || die "the reviewer's rules are missing from $charter"
scope_files=''
[ $# -eq 0 ] || scope_files=", limited to the files listed below"
{
	printf '%s\n\n## This review\n\n' "$rules"
	if [ -n "$from" ]; then
		printf 'The change under review is the diff from commit %s to commit %s, the head under review%s. Your workspace, %s, holds:\n\n' \
			"$from" "$head_sha" "$scope_files" "$bundle"
		printf -- '- `changes.diff`: that diff, as `git diff` prints it.\n'
	else
		printf 'The change under review is the files listed below, as they are at commit %s, the head under review. There is no diff: review each file whole. Your workspace, %s, holds:\n\n' \
			"$head_sha" "$bundle"
	fi
	printf -- '- `files/`: each file listed below, as it is at that commit, at its repository path: `files/<path>` is the repository'\''s `<path>`. Cite the repository path in your findings, never the workspace one.\n\n'
	if [ "$nfiles" -gt 0 ]; then
		printf 'Files under review:\n\n%s\n' "$listed"
	fi
	if [ -n "$from" ] && [ -n "$deleted" ]; then
		printf 'Deleted by the change (in the diff only):\n\n'
		while IFS= read -r p; do printf -- '- `%s`\n' "$p"; done <<EOF
$deleted
EOF
		printf '\n'
	fi
	if [ "$ncontext" -gt 0 ]; then
		printf 'Context, for reference only, not under review:\n\n%s\n' "$clisted"
	fi
	if [ -n "$focus" ]; then
		printf 'Focus, from the session that asked:\n\n%s\n\n' "$focus"
	else
		printf 'Focus: none given, so correctness first, as the rules say.\n\n'
	fi
	printf 'Report at most %s findings.\n' "$max"
} >"$out/prompt.txt" || die "can't write $out/prompt.txt"

# --- the run -------------------------------------------------------------------

run_codex() {
	# Codex's read-only sandbox alone still reads anything this user can, so a
	# permission profile narrows its reads to the bundle, the minimal system
	# paths a shell needs, and Codex's own install directories (its sandbox
	# helper re-runs the binary), with no network.
	set -- exec review -c 'sandbox_mode="read-only"' -c 'approval_policy="never"' \
		-c 'default_permissions="local_review"' \
		-c "permissions.local_review.filesystem={\":minimal\"=\"read\", \"$bundle\"=\"read\", \"$bindir\"=\"read\", \"$realdir\"=\"read\"}" \
		-c 'permissions.local_review.network.enabled=false' \
		--skip-git-repo-check --ephemeral
	[ "$effort" = default ] || set -- "$@" -c "model_reasoning_effort=\"$effort\""
	[ -z "$model" ] || set -- "$@" -m "$model"
	cd "$bundle" && exec "$bin" "$@" - <"$out/prompt.txt" >"$out/review.out" 2>"$out/review.err"
}

run_agy() {
	# Its own time limit is a backstop for when this script is killed outright;
	# the watchdog below fires first.
	set -- --add-dir "$bundle" --sandbox --output-format text --print-timeout "$((limit + grace + 30))s"
	[ "$effort" = default ] || set -- "$@" --effort "$effort"
	[ -z "$model" ] || set -- "$@" --model "$model"
	cd "$bundle" && exec "$bin" "$@" -p "$(cat "$out/prompt.txt")" </dev/null >"$out/review.out" 2>"$out/review.err"
}

pid=''
stop() { # stop <signal>: signal the reviewer's whole process group
	[ -n "$pid" ] || return 0
	kill "-$1" -- "-$pid" 2>/dev/null || kill "-$1" "$pid" 2>/dev/null
}
trap 'stop TERM; exit 143' TERM
trap 'stop TERM; exit 130' INT
trap 'stop TERM; exit 129' HUP

# The reviewer runs in a process group of its own (job control on), so a
# timeout stops the commands it started too, not only the CLI.
set -m
"run_$reviewer" &
pid=$!
set +m
start=$SECONDS
status=''
while kill -0 "$pid" 2>/dev/null; do
	if [ $((SECONDS - start)) -ge "$limit" ]; then
		stop TERM
		waited=0
		while kill -0 "$pid" 2>/dev/null && [ "$waited" -lt "$grace" ]; do
			sleep 1
			waited=$((waited + 1))
		done
		stop KILL
		wait "$pid" 2>/dev/null
		status=timeout
		break
	fi
	sleep 1
done
if [ -z "$status" ]; then
	wait "$pid"
	status=$?
fi
pid=''

# A reviewer reads untrusted text, which can ask it to copy a secret into its
# answer, and the session that called it reads the answer into a transcript it
# can't purge. So an answer or a log holding a credential-shaped string is
# withheld (renamed, never printed), and the call fails.
creds='(^|[^A-Za-z0-9])(gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}|sk-[A-Za-z0-9_-]{20,}|xox[abprs]-[A-Za-z0-9-]{10,}|AKIA[0-9A-Z]{16}|AIza[0-9A-Za-z_-]{35}|ya29\.[0-9A-Za-z_-]{20,})|-----BEGIN [A-Z ]*PRIVATE KEY-----'
withheld=''
for f in review.out review.err; do
	if [ -f "$out/$f" ] && grep -qE -- "$creds" "$out/$f"; then
		mv "$out/$f" "$out/$f.withheld"
		withheld="${withheld:+$withheld, }$out/$f.withheld"
	fi
done

# --- the answer -----------------------------------------------------------------

header() { # header <field>: a field of Codex's header block in its log, the
	# lines between its first two `--------` lines, so text it echoes later
	# (the diff, say) can't stand in for one
	awk -v k="$1: " '/^--------$/ { if (++n == 2) exit; next }
		n == 1 && index($0, k) == 1 { print substr($0, length(k) + 1); exit }' "$out/review.err" 2>/dev/null
}
ran_model=$model sandbox=''
case $reviewer in
codex)
	ran_model=$(header model)
	[ -n "$ran_model" ] || ran_model=$model
	sandbox=$(header sandbox)
	;;
agy) sandbox=sandbox ;; # --sandbox: Antigravity's terminal sandbox
esac
[ -n "$ran_model" ] || ran_model=default

scope="range $from..$head_sha"
[ -n "$from" ] || scope=''
if [ $# -gt 0 ]; then
	joined=''
	for p in "$@"; do joined="${joined:+$joined, }$p"; done
	scope="${scope:+$scope }files $joined"
fi

echo "reviewer: $reviewer"
echo "model: $ran_model"
echo "effort: $effort"
echo "sandbox: ${sandbox:-unknown}"
echo "head: $head_sha"
if [ -n "$from" ]; then echo "range: $from..$head_sha"; fi
echo "files: $nfiles under review, $ncontext for context"
echo "output: $out/review.out"
echo "record: Local review: $reviewer ($ran_model) on $head_sha $scope: <n> findings"

if [ -n "$withheld" ]; then
	echo "local-review.sh: what looks like a credential is in the reviewer's output, withheld as $withheld. Don't open it: tell the owner, who decides whether to rotate it." >&2
	echo "local-review: failed"
	exit 1
fi
if [ "$status" = timeout ]; then
	echo "local-review.sh: $reviewer timed out after $timeout; what it wrote is in $out" >&2
	echo "local-review: timed out"
	exit 4
fi
failed=''
if [ "$status" -ne 0 ]; then
	failed="$reviewer exited $status"
elif [ -z "$(tr -d '[:space:]' <"$out/review.out")" ]; then
	failed="$reviewer wrote no answer"
elif [ "$reviewer" = codex ] && [ -n "$sandbox" ] && [ "$sandbox" != read-only ]; then
	failed="codex ran with sandbox '$sandbox', not read-only: don't use its answer"
fi
if [ -n "$failed" ]; then
	echo "local-review.sh: $failed; the end of its log ($out/review.err):" >&2
	tail -n 20 "$out/review.err" >&2
	echo "local-review: failed"
	exit 1
fi
echo "local-review: done"
