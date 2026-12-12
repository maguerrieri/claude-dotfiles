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
#   claude tool-free Claude Code in safe mode, bundle inline on stdin.
#          Safe mode disables auto memory. Administrator-managed hooks
#          remain part of the trusted host environment.
#   agy    a headless Antigravity run, `agy -p`
#
# Scope. A review is always scoped, never "the whole PR" by default:
#   --base <rev>     review the diff from the merge base of <rev> and the head
#                    to the head (`git diff <rev>...<head>`). The default
#                    profile pins the PR merge base for the whole diff
#                    on each pass, including re-review.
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
#   --focus <text>   what to look at hardest, appended to the prompt; `-` reads
#                    it from stdin, so text that quotes a finding or the code
#                    never sits in a command line's quotes
#   --max <n>        the most findings to report (default 10)
#   --model <name>   the reviewer's model (default: its own configured one)
#   --effort <level> its reasoning effort (default high; `default` passes
#                    none, leaving its configured one)
#   --timeout <dur>  give up after this long (default 20m); a <dur> is a
#                    whole number of seconds, or a number with s, m or h
#   --out <dir>      where to write (default: a new private directory in
#                    ${XDG_CACHE_HOME:-~/.cache}/local-review); it must be new
#                    or empty, outside every git work tree, and outside shared
#                    temporary directories (/tmp, $TMPDIR), which agy can write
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
# not permitted"); plus approval_policy="never", --ephemeral and
# --strict-config, so a Codex that doesn't know the profile's keys fails
# rather than ignoring them, and a header that doesn't say read-only fails
# the call. Those install directories are refused when they are /, or the
# home directory, an ancestor of it or a directory inside it, where the
# user's own files sit. Tools that run outside the sandbox are left out: the
# user's config and rules (--ignore-user-config, --ignore-rules), so none of
# its MCP servers start, and the features that reach out (the account's
# connectors, browser and computer use, plugins, hooks, web search).
# Antigravity runs with --sandbox, whose terminal commands can't read the
# home directory (the canary again) but can read and write /tmp, and --add-dir
# on the bundle's real path (`pwd -P`; its terminal sandbox doesn't follow a
# symlinked mount such as macOS's /var → /private/var). Its own tools aren't
# sandboxed (its read_file read the canary, and search_web reached the web),
# so a PreToolUse hook in the workspace's .agents/hooks.json, read once at
# start, allows the terminal alone and never a call to leave the sandbox. Its
# gate is the hook's inline command, never a file the terminal could rewrite,
# and it runs jq by an absolute path outside every directory the terminal can
# write, under a fixed PATH. Since that terminal can write /tmp, every
# review's output directory (a Codex review's too, which an agy review beside
# it could reach) is a private one in the user's cache, which that terminal
# can't reach, and an --out in a shared temporary directory is refused: there
# it could swap an output file for a symlink to a file it can't read, which
# this script would read and pass on. It has no switch to
# leave its MCP servers and plugins out of one run, so it runs only while
# `agy mcp list` shows none, its global config holds no hooks, rules or skills
# of its own (~/.gemini/config, and a GEMINI.md or AGENTS.md in ~/.gemini;
# other places it may read are #443), and `agy plugin list --json` shows none, or this
# repository's ticket-workflow alone (#400), with no plugins.json in agy's
# config and no folder in its plugins directory that list doesn't name, since
# agy may load either unlisted. That one must be installed at
# ~/.gemini/config/plugins/ticket-workflow, with no link or special file in
# it, and byte for byte plugins/ticket-workflow as a commit on this
# repository's default branch holds it, found through git in the repository
# under review (its origin/HEAD, else origin/main, and only when its origin is
# the repository this script came from) or in the clone of this repository
# Claude Code keeps beside the plugin cache this script runs from (at its
# checked-out commit, its marketplace's tip as Claude Code last fetched it). Any version that
# history's first-parent line holds will do (a state the branch itself held,
# a merge's result included, not a merged branch's own commits), the one it
# was installed from, so a release doesn't stale the install. What that
# establishes is narrower than it sounds: the copy is a version the clone's
# origin/HEAD held, and origin/HEAD is the
# clone's own setting (`git remote set-head` moves it), over branches anyone
# who can push to the repository can push. It rules out a hand-edited,
# third-party or imported copy, and one only the change holds. It doesn't
# rule out a bad commit pushed to the default branch, or a clone told to
# treat another branch as its default: those are the calling environment
# and the repository's own trust (authenticating commits is #370). Nor can it
# revoke a version: any the history holds stays acceptable, so one whose hook
# wasn't inert would too (a floor or a revocation list is #442). That version must also bring agy nothing but its
# manifests, its skills and its role hooks, which in a reviewer's run inject
# nothing, touch no file and answer nothing: its conversation has no role
# marker, and agy gets no Claude Code session id from the cleaned environment
# below, the one thing that arms their deny of a role-marker.sh write in
# Claude Code's form (the comment above agy_plugin_check says what is allowed
# and why). And no PATH entry the
# reviewer's terminal could write reaches agy, which finds that hook's `bash`
# through PATH, and may find its gate's shell that way too, outside the
# sandbox.
# Each CLI itself still runs as this user, with its own login, under
# `env -i` with only the variables a CLI needs to find its login and config
# and to reach its API (HOME, PATH, the locale, TMPDIR, CODEX_HOME, Claude profile, the XDG
# directories, proxies and their certificates), so no token in the calling
# session's environment reaches it. And since a prompt-injected reviewer could
# still copy a secret it reached into its answer, which the calling session
# reads into its transcript, the reviewer writes to <file>.unscanned, and only
# a clean check renames that to review.out or review.err. One holding a
# credential-shaped string the bundle didn't hold before the run, or that is
# no longer a plain file (a symlink, a hard link), becomes <file>.withheld, is
# never read or printed, and the call ends `withheld`. Whatever the reviewer
# left running is killed before the check, however the run ended. An
# interrupted run leaves only the .unscanned names.
#
# Threat model, accepted by the owner on 2026-12-03. The script defends
# against everything in the change under review: its files, their names and
# attributes, any config directory or hooks file it adds, and any text a
# reviewer's run prints. None of that may make the reviewer read or run what it
# shouldn't, hide part of the change from it, or end a review `unavailable`,
# which would blame the reviewer's setup for what the change did. It does not defend against the calling session's own
# environment and shell: a variable set before the script starts, or a hook
# the session's shell has already been told to trust. direnv and mise each
# need a per-directory trust step (`direnv allow`, `mise trust`) before their
# hooks run. Whoever controls that environment already controls the session
# that holds the GitHub token and pushes, so no check inside this script can
# be a boundary against them. The environment checks below (git's variables
# unset, PATH and the config directories kept out of the repository, relative
# ones refused, the reviewer binary's path checked) are hardening, not that
# boundary.
#
# Output, in <out>: prompt.txt (what the reviewer was asked), review.out (its
# answer: Codex final message, Claude result or Antigravity text) and review.err
# (its log; Codex's header there names the model and the sandbox it ran
# with). On stdout, one `<key>: <value>` line each for reviewer, requested model,
# actual model (unknown without evidence),
# effort, sandbox, plugins (agy: `none`, or the ticket-workflow version and
# the commit it matched), head, range or files, output and a `record:` line, the
# line the session adds to the PR's `## Self-review` record, with `<n>` left to
# fill in (REVIEW_BOT, *Local reviewer*), then a last line with the state,
# which is also the answer:
#   local-review: done | failed | withheld | timed out | nothing to review |
#                 usage error | unavailable: <cause> | refused: <why>
#
# Exit codes. 6, unavailable, says the reviewer's own setup stopped the review,
# so it is only ever a cause of that setup this script names on purpose,
# never one the change under review could bring about. Nothing a run PRINTED
# ever decides it: 6 comes only from checks made BEFORE the review, from /, a
# directory the change can't influence, with no environment that points into
# the repository. Every other ending but 0 is the change's doing, a failed
# run, or unknown.
#   0  done: the reviewer exited 0 and wrote an answer, in <out>/review.out
#   1  the reviewer failed: it exited non-zero, wrote nothing, or (Codex) its
#      header doesn't show the read-only sandbox; the end of its log is on
#      stderr
#   2  usage error: the call is wrong (a bad rev, path or option, an --out
#      inside a git work tree or a shared temporary directory). Fix the call
#   3  withheld: the answer or the log held a credential-shaped string from
#      outside the bundle, or stopped being a plain file. Don't open the
#      .withheld file and don't run it again: tell the owner
#   4  timed out: the reviewer was stopped, and what it wrote is kept. Never
#      unavailable: a change too big to review in time is one cause
#   5  nothing to review: the scope's diff is empty
#   6  unavailable: the reviewer's own setup can't run a review here (it isn't
#      installed, Claude lacks safe mode or jq, Codex isn't logged in,
#      its install is where its sandbox
#      can't run it, agy has MCP servers, hooks, rules or skills in its global
#      config, a plugin other than ticket-workflow as this repository shipped
#      it, or no usable jq for its gate), named on
#      the last line, with the plugins found or what failed the comparison.
#      Decided only by checks run before the review, from /, never from what a
#      run printed
#   7  refused: the change's files can't make the reviewer's copy (two paths
#      landing on one file), or something failed that this script can't
#      attribute. Tell the owner
#
# Written for macOS's /bin/bash 3.2 (no associative arrays, no "${arr[@]}" on
# an array that can be empty under set -u). LOCAL_REVIEW_CODEX,
# LOCAL_REVIEW_AGY and LOCAL_REVIEW_CLAUDE override the binaries,
# LOCAL_REVIEW_GRACE the seconds
# between asking a stopped reviewer to exit and killing it (default 10), for
# the tests. LOCAL_REVIEW_KEEP_ENV names more variables to pass the reviewer,
# the tests' stubs' settings, `STUB_` names only: the reviewer's own commands
# inherit what the CLI gets, and a review the change steers could print any
# of it encoded past the credential check, so nothing else passes, whatever
# its name says, and a reviewer logs in from its own credential store.
set -uo pipefail
# A CDPATH would make `cd` on a relative path print the directory it found, or
# go to another one, and every $(cd … && pwd) below relies on neither.
unset CDPATH
# git reads these before anything on its command line, and a hook the checkout
# runs on cd (direnv, mise) can set them: they could point this script's reads
# at another repository or another config, and the review would copy other
# files than the change's. Its git reads only the repository -C names, with
# this user's own config.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES \
	GIT_COMMON_DIR GIT_NAMESPACE GIT_REPLACE_REF_BASE GIT_CEILING_DIRECTORIES \
	GIT_DISCOVERY_ACROSS_FILESYSTEM GIT_CONFIG GIT_CONFIG_GLOBAL GIT_CONFIG_SYSTEM \
	GIT_CONFIG_NOSYSTEM GIT_CONFIG_PARAMETERS GIT_CONFIG_COUNT
# Before this script runs any command of its own, PATH loses every relative
# entry, which resolves against the caller's directory (usually the PR's own
# checkout), and every entry spelled under a shared temporary directory, which
# Antigravity's sandboxed terminal can write: the checks below decide what may
# run beside the reviewer, and no tool planted there may answer them. Plain
# bash, since nothing can be run yet; rpath, below, drops the rest once the
# repository is known. (Hardening: PATH is the calling environment.)
pre_path=''
old_ifs=$IFS
IFS=:
set -f
for e in $PATH; do
	case $e in /*) ;; *) continue ;; esac
	case $e/ in /tmp/* | /private/tmp/* | /var/tmp/* | /private/var/tmp/* | /var/folders/* | /private/var/folders/*) continue ;; esac
	if [ -n "${TMPDIR:-}" ]; then
		case $e/ in "${TMPDIR%/}"/*) continue ;; esac
	fi
	pre_path="${pre_path:+$pre_path:}$e"
done
set +f
IFS=$old_ifs
PATH=$pre_path
export PATH

# Builtins only: no command may run before the repository's own PATH entries
# are dropped (below).
case $0 in */*) here=${0%/*} ;; *) here=. ;; esac
here=$(cd "$here" && pwd)
charter="$here/../skills/ticket-workflow/roles/reviewer.md"
usage="usage: local-review.sh codex|agy|claude [--base <rev>] [--head <rev>] [--file <path>]... [--context <path>]... [--focus <text>] [--max <n>] [--model <name>] [--effort <level>] [--timeout <dur>] [--out <dir>] [-C <repo dir>]"
nl=$'\n'

die() { # die <message>: the call's own mistake, exit 2, the message on stderr
	echo "local-review.sh: $*" >&2
	echo "local-review: usage error"
	exit 2
}
unavailable() { # unavailable <cause>: the reviewer's own setup can't run a review here, exit 6
	# The one ending a session may record as `unavailable`, which passes the
	# gate, so only causes this script names on purpose reach it, and never one
	# the change under review could bring about.
	echo "local-review.sh: $*" >&2
	echo "local-review: unavailable: $*"
	exit 6
}
refuse() { # refuse <message>: the change's doing, or a failure this script can't attribute, exit 7
	# The gate stays shut: a session records no `unavailable` line for it.
	echo "local-review.sh: $*" >&2
	echo "local-review: refused: $*"
	exit 7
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
codex | agy | claude) ;;
-h | --help)
	echo "$usage"
	exit 0
	;;
*) die "unknown reviewer '$reviewer' (codex, agy or claude)" ;;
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

# Before the first command runs, PATH also loses its entries inside the work
# tree -C names, found by walking up to the nearest .git with builtins only,
# since git, which finds it properly below, could itself be one of them (a
# direnv PATH_add in the checkout, say). rpath, below, drops the rest once git
# has named the repository. (Hardening: PATH is the calling environment.)
wt=$(cd "$repo" 2>/dev/null && pwd -P) || wt=''
while [ -n "$wt" ] && [ "$wt" != / ] && [ ! -e "$wt/.git" ]; do wt=${wt%/*}; done
case $wt in '' | /) wt='' ;; esac
if [ -n "$wt" ]; then
	pre_path=''
	old_ifs=$IFS
	IFS=:
	set -f
	for e in $PATH; do
		er=$(cd "$e" 2>/dev/null && pwd -P) || er=$e
		case $e/ in "$wt"/*) continue ;; esac
		case $er/ in "$wt"/*) continue ;; esac
		pre_path="${pre_path:+$pre_path:}$e"
	done
	set +f
	IFS=$old_ifs
	PATH=$pre_path
	export PATH
fi

if [ "$focus" = - ]; then
	focus=$(cat) || die "can't read --focus from stdin"
fi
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

# The repository under review, found first: nothing the reviewer runs with may
# come from inside it (below).
top=$(git -C "$repo" rev-parse --show-toplevel 2>/dev/null) || die "'$repo' is not in a git work tree"
top_real=$(cd "$top" && pwd -P) || die "can't enter '$top'"
# Unquoted path names (core.quotePath=false), so a file named in UTF-8 is
# copied like any other; git still quotes a name with a control character,
# which the bundle then lists as not copied. No replace refs, so every object
# read is the one its id names.
g() { git -c core.quotePath=false --no-replace-objects --literal-pathspecs -C "$top" "$@"; }
in_repo() { # in_repo <path>: succeeds when <path> is the repository under review or inside it
	local d
	d=$(cd "$1" 2>/dev/null && pwd -P) || d=$(cd "$(dirname "$1")" 2>/dev/null && pwd -P) || d=$1
	case $d/ in "$top_real"/* | "$top"/*) return 0 ;; esac
	case $1/ in "$top_real"/* | "$top"/*) return 0 ;; esac
	return 1
}
# Antigravity's sandboxed terminal can write /tmp (tested), and so whatever
# sits in a shared temporary directory.
hops() { # hops <absolute path>: the path, every directory and link its resolution passes through, and each spelling its links lead to, ending resolved; fails on a loop
	# Every hop counts, not just the end: a link in /tmp that points back out
	# is one the reviewer's terminal can re-point, and a dangling one, one it
	# can fill. A part that doesn't exist yet stays as spelled. Each step is
	# printed as it is taken, so a '..' that walks back out of /tmp (as in
	# /usr/../tmp/x/../../usr/bin) still shows the /tmp it passed through.
	local todo=${1#/} done_='' comp t n=0
	printf '%s\n' "$1"
	while [ -n "$todo" ]; do
		comp=${todo%%/*}
		case $todo in */*) todo=${todo#*/} ;; *) todo='' ;; esac
		case $comp in
		'' | .) continue ;;
		..)
			done_=$(dirname "${done_:-/}")
			[ "$done_" != / ] || done_=''
			continue
			;;
		esac
		printf '%s/%s\n' "$done_" "$comp"
		if [ -L "$done_/$comp" ]; then
			n=$((n + 1))
			[ "$n" -le 40 ] || return 1
			t=$(readlink "$done_/$comp") || return 1
			case $t in
			/*) done_='' todo="${t#/}${todo:+/$todo}" ;;
			*) todo="$t${todo:+/$todo}" ;;
			esac
			printf '%s/%s\n' "$done_" "$todo"
		else
			done_="$done_/$comp"
		fi
	done
	printf '%s\n' "${done_:-/}"
}
tmp_roots='' # each shared temporary directory as spelled and as resolved, one per line
for t in /tmp /private/tmp /var/tmp /private/var/tmp /var/folders /private/var/folders "${TMPDIR:-/tmp}"; do
	for r in "$t" "$(cd "$t" 2>/dev/null && pwd -P)"; do
		r=${r%/}
		[ -z "$r" ] || tmp_roots="$tmp_roots$r$nl"
	done
done
shared_tmp() { # shared_tmp <absolute path>: succeeds when <path>, or any hop its links take, is in a shared temporary directory
	local h r p
	h=$(hops "$1") || return 0 # a link loop: no telling where it leads
	while IFS= read -r p; do
		while IFS= read -r r; do
			[ -n "$r" ] || continue
			case $p/ in "$r"/*) return 0 ;; esac
		done <<EOF
$tmp_roots
EOF
	done <<EOF
$h
EOF
	return 1
}
# The PATH the reviewer, its probes and the lookup below use: this one less
# any entry that is relative (it would resolve against a directory the change
# can fill), inside the repository, or in a shared temporary directory as
# spelled or through any link on the way, so no file the change holds, and
# none Antigravity's sandboxed terminal could plant, runs as a command the
# reviewer, a probe, or a hook agy runs outside its sandbox (its tool gate's
# shell, an installed plugin's `bash`) calls. (Hardening: PATH is the calling
# environment, which the threat model below trusts.)
rpath=''
old_ifs=$IFS
IFS=:
set -f
for e in $PATH; do
	case $e in /*) ;; *) continue ;; esac
	! in_repo "$e" || continue
	! shared_tmp "$e" || continue
	rpath="${rpath:+$rpath:}$e"
done
set +f
IFS=$old_ifs
# This script's own tools (git, jq, find, awk, …) come from it too from here
# on, as they came from the first pass at the top until now: the checks
# below decide what may run beside the reviewer, so a tool planted where the
# change or the reviewer's terminal can write must not answer them.
# (Hardening, as above.)
PATH=$rpath
export PATH
hash -r

case $reviewer in
codex) bin=${LOCAL_REVIEW_CODEX:-codex} ;;
claude) bin=${LOCAL_REVIEW_CLAUDE:-claude} ;;
agy) bin=${LOCAL_REVIEW_AGY:-agy} ;;
esac
# Every lookup and probe of the reviewer's own setup runs from /, never from
# the caller's directory, which is usually the PR's own checkout: a relative
# PATH entry would find a file the change added, and agy and Codex read a
# workspace's config from their working directory. So nothing the change holds
# can make a probe fail, and the `unavailable` its failure leads to is the
# machine's doing alone.
case $bin in
*/*) # a path the caller gave (LOCAL_REVIEW_CODEX, LOCAL_REVIEW_AGY): absolute only
	found=$bin
	case $found in /*) ;; *) refuse "the $reviewer path '$bin' is relative: give an absolute path outside the repository under review" ;; esac
	;;
*) # a bare name: looked up on PATH from /
	found=$(cd / && PATH=$rpath command -v "$bin" 2>/dev/null) || unavailable "$reviewer isn't installed here ('$bin' not found)"
	case $found in /*) ;; *) found="/$found" ;; esac
	;;
esac
resolve() { # resolve <path>: the file it finally names, every link followed, or fails
	# Hop by hop with plain readlink, which every macOS has (its -f came only
	# in 12.3), and never the unresolved spelling as a fallback.
	local p=$1 t n=0 d
	while [ -L "$p" ]; do
		n=$((n + 1))
		[ "$n" -le 40 ] || return 1
		t=$(readlink "$p") || return 1
		case $t in /*) p=$t ;; *) p=$(dirname "$p")/$t ;; esac
	done
	d=$(cd -P "$(dirname "$p")" 2>/dev/null && pwd -P) || return 1
	printf '%s/%s\n' "$d" "$(basename "$p")"
}
# The reviewer never runs a file the change holds: not the path itself, nor
# what a link there points to. A path whose links can't be followed is refused.
! in_repo "$found" || refuse "the $reviewer to run ('$found') is inside the repository under review"
linked=$(resolve "$found") || refuse "can't follow the links of '$found', so can't tell whether they lead into the repository under review"
! in_repo "$linked" || refuse "the $reviewer to run ('$found') links into the repository under review ('$linked')"
[ -f "$found" ] || unavailable "$reviewer is not a file here ('$found')"
# Nor one in a shared temporary directory, as spelled or after its links,
# where one review's sandboxed terminal could rewrite the binary the next
# review runs, outside its sandbox. (Hardening: the reviewer's install is the
# calling environment.)
! shared_tmp "$found" && ! shared_tmp "$linked" ||
	unavailable "won't run the $reviewer at '$found', in or linked into a shared temporary directory, which Antigravity's sandboxed terminal can write"
# Canonical paths (no ., .. or symlinked directory), so the guard below
# compares like with like.
bindir=$(cd "$(dirname "$found")" && pwd -P) || unavailable "can't resolve the directory of '$found'"
realdir=$(dirname "$linked") # where it is installed, every link followed
home=$(cd "${HOME:-/}" 2>/dev/null && pwd -P) || home=${HOME:-/}
# Codex's sandbox must read these two directories to run its own binary, so
# they can't be ones that hold this user's files: never /, the home directory
# or an ancestor of it.
if [ "$reviewer" = codex ]; then
	for d in "$bindir" "$realdir"; do
		case $d in /?*) ;; *) unavailable "won't let the reviewer's sandbox read '$d' (not an absolute path below /)" ;; esac
		case $home/ in "$d"/*) unavailable "won't let the reviewer's sandbox read '$d', which holds the home directory" ;; esac
		# Nor inside it: a ~/.local/bin holds the user's own scripts too.
		case $d/ in "$home"/*) unavailable "won't let the reviewer's sandbox read '$d', inside the home directory; install codex outside it (Homebrew's cask is tested)" ;; esac
	done
fi

# The environment the reviewer runs with: only what a CLI needs to find its
# own login and config and to reach its API (a proxy and its certificates),
# so no token in this session's environment reaches it. LOCAL_REVIEW_KEEP_ENV
# names more variables to pass: the tests' stubs' settings, `STUB_` names only
# (the header says why).
set -f # the names are split on spaces, never globbed
for v in ${LOCAL_REVIEW_KEEP_ENV:-}; do
	[[ $v =~ ^STUB_[A-Z0-9_]+$ ]] ||
		die "LOCAL_REVIEW_KEEP_ENV: won't pass $v to the reviewer: only the tests' STUB_ settings pass, since its commands inherit whatever it gets and a review the change steers could print it encoded past the credential check; a reviewer logs in from its own credential store"
done
envs=("PATH=$rpath") # never empty, which bash 3.2 needs under set -u
claude_config=''
[ "$reviewer" != claude ] || claude_config=CLAUDE_CONFIG_DIR
for v in HOME USER LOGNAME SHELL TMPDIR LANG LC_ALL LC_CTYPE TERM CODEX_HOME $claude_config \
	XDG_CONFIG_HOME XDG_DATA_HOME XDG_CACHE_HOME XDG_STATE_HOME \
	HTTP_PROXY HTTPS_PROXY NO_PROXY ALL_PROXY http_proxy https_proxy no_proxy all_proxy \
	SSL_CERT_FILE SSL_CERT_DIR ${LOCAL_REVIEW_KEEP_ENV:-}; do
	[[ $v =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || die "LOCAL_REVIEW_KEEP_ENV: '$v' is not a variable name"
	eval "[ -n \"\${$v+set}\" ]" || continue
	eval "value=\${$v}"
	# A directory the reviewer finds its login or config in, or writes to, that
	# points into the repository would hand the change that config. A relative
	# one means one place here and another in the bundle the reviewer runs
	# from, so it's refused too. (Hardening, not a boundary: the threat model in
	# this header.)
	case $v in HOME | TMPDIR | CODEX_HOME | CLAUDE_CONFIG_DIR | XDG_*_HOME | SSL_CERT_FILE | SSL_CERT_DIR)
		case $value in /*) ;; *) refuse "$v is relative ('$value'): it would mean another directory to the reviewer, which runs from its bundle" ;; esac
		! in_repo "$value" || refuse "$v points into the repository under review ('$value'), so the change would supply the reviewer's config"
		;;
	esac
	# A proxy URL with a login in it would reach the reviewer's own commands,
	# whose environment the CLI passes on, so it stays behind: any `@`, with a
	# scheme or without one (user:pw@host:8080).
	case $v in *_PROXY | *_proxy)
		case $value in *@*)
			echo "local-review.sh: leaving $v out: it holds a login, which the reviewer's commands would see" >&2
			continue
			;;
		esac
		;;
	esac
	envs+=("$v=$value")
done
set +f
[ -r "$charter" ] || refuse "the reviewer's charter is missing: $charter"

# A Codex that isn't logged in fails every review the same way, which is its
# setup, so it's named here rather than read from a failed run. Its output can
# name the account, so it isn't shown.
if [ "$reviewer" = codex ]; then
	(cd / && env -i "${envs[@]}" "$found" login status) >/dev/null 2>&1 ||
		unavailable "codex isn't logged in here ('codex login status' failed)"
fi

# Antigravity has no switch to leave its MCP servers and plugins out of one
# run, and what they bring runs outside its terminal sandbox, with this user's
# access: a plugin's hooks run on every turn and tool call, its MCP servers
# start, and its rules and skills join the reviewer's context. So it runs with
# no MCP server, and with no plugin but one: this repository's own
# ticket-workflow, exactly as its default branch shipped it (agy_plugin_check,
# below). Its tool gate (below) needs jq.
#
# Why that one is allowed: what it registers in agy, its root hooks.json, runs
# hooks/antigravity-hook.sh alone. In a conversation with no role marker, and
# a reviewer's conversation is a new one, with none, that hook injects
# nothing, touches no file and prints nothing. Its one other answer, a deny
# of a role-marker.sh write in Claude Code's form (with no --antigravity),
# needs a Claude Code session id in agy's environment, and env -i gives the
# reviewer's agy none unless LOCAL_REVIEW_KEEP_ENV names one; even then it
# can only narrow what the reviewer may do (its tests check both). It has no
# MCP server, no rules, no subagents and no command-line tools. Its skills
# are text the reviewer can read but its gate keeps it from acting on,
# beyond the sandboxed terminal. The hook's command, `bash
# ./hooks/antigravity-hook.sh`, runs `bash` and `cat` through PATH before it
# looks for a marker, and `jq` only for a pinned conversation or for that
# deny, so in a reviewer's run `bash` and `cat` alone; the reviewer's PATH
# holds no directory its terminal can write (rpath, above). The check below holds every version to that: a version that adds
# an MCP config, rules, subagents, tools, another hook command, or a manifest
# field beyond the plain ones is refused until this script allows it.
tw_install=.gemini/config/plugins/ticket-workflow # under the home directory, where `agy plugin install` copies it
agy_plugins=none # the summary's `plugins:` line
gr() { # gr <repo dir> <git args...>: git on that repository, with every object read the one its id names
	local r=$1
	shift
	git -c core.quotePath=false --no-replace-objects --literal-pathspecs -C "$r" "$@"
}
dir_listing() { # dir_listing <dir>: sets inst to "<blob id> <path>" for each file under <dir>, sorted, or why and fails
	local d=$1 files oids nul lines
	inst='' why=''
	# Plain files and directories only: a link could lead out of the copy
	# (agy refuses to install one that does), and a FIFO or a device is no
	# file to compare.
	if [ -n "$(cd / && find "$d" -mindepth 1 ! -type f ! -type d -print 2>/dev/null | head -n 1)" ]; then
		why="a link or a special file"
		return 1
	fi
	# Nor a file with another hard link, which may sit where the reviewer's
	# terminal can write and change the file after this check. (Hardening, as
	# the links above: the install is the calling environment's.)
	if [ -n "$(cd / && find "$d" -type f -links +1 -print 2>/dev/null | head -n 1)" ]; then
		why="a file with another hard link"
		return 1
	fi
	nul=$(cd / && find "$d" -mindepth 1 -print0 2>/dev/null | tr -dc '\000' | wc -c | tr -d ' ')
	lines=$(cd / && find "$d" -mindepth 1 -print 2>/dev/null | wc -l | tr -d ' ')
	if [ "$nul" != "$lines" ]; then
		why="a name with a line break"
		return 1
	fi
	files=$(cd "$d" && LC_ALL=C find . -type f -print | LC_ALL=C sed 's|^\./||') || {
		why="files this user can't list"
		return 1
	}
	[ -n "$files" ] || return 0
	# Each file's blob id, as git would store it, with no filter applied, read
	# from /, where no repository's config or attributes apply.
	oids=$(printf '%s\n' "$files" | LR_DIR="$d" awk '{ print ENVIRON["LR_DIR"] "/" $0 }' |
		(cd / && git hash-object --no-filters --stdin-paths)) || {
		why="files this user can't read"
		return 1
	}
	inst=$(printf '%s\n' "$files" | LR_OIDS="$oids" awk '
		BEGIN { n = split(ENVIRON["LR_OIDS"], o, "\n") }
		{ print o[NR] " " $0 }
		END { if (NR != n) exit 1 }' | LC_ALL=C sort) || {
		why="files this user can't read"
		return 1
	}
}
marketplace_clone() { # prints the clone of this repository Claude Code keeps beside the plugin cache this script runs from, or fails
	# This script's plugin folder there is <plugins>/cache/<marketplace>/ticket-workflow/<version>,
	# and the clone is <plugins>/marketplaces/<marketplace>.
	local v t m c
	v=$(cd "$here/.." && pwd -P) || return 1
	t=$(dirname "$v") m=$(dirname "$t")
	c=$(dirname "$m")
	[ "$(basename "$t")" = ticket-workflow ] && [ "$(basename "$c")" = cache ] || return 1
	c="$(dirname "$c")/marketplaces/$(basename "$m")"
	[ -d "$c" ] || return 1
	printf '%s\n' "$c"
}
norm_url() { # norm_url <remote url>: host/owner/repo, lowercased, so two spellings of one remote compare equal; nothing for none
	# git's scp-like form (host:path, no scheme and no slash before the colon)
	# names the same path as a URL's host/path, whatever the path starts with;
	# a URL keeps its port.
	[ -n "$1" ] || return 0
	printf '%s\n' "$1" | LC_ALL=C tr 'A-Z' 'a-z' |
		LC_ALL=C sed -E -e '/^[a-z][a-z0-9+.-]*:\/\//!s#^([^@/]*@)?([^/:]+):#\1\2/#' -e 's#^[a-z][a-z0-9+.-]*://##' -e 's#^[^@/]*@##' -e 's#/+$##' -e 's#\.git$##' |
		LC_ALL=C tr -cd 'a-z0-9._/:~-'
}
self_origin() { # the origin of the repository this script came from, normalized, or nothing
	# Claude Code's clone of its marketplace when it runs from the plugin
	# cache, else the checkout that holds it.
	local s t
	if s=$(marketplace_clone); then
		:
	elif t=$(cd / && git -C "$here" rev-parse --show-toplevel 2>/dev/null) &&
		[ "$(cd "$t/plugins/ticket-workflow" 2>/dev/null && pwd -P)" = "$(cd "$here/.." && pwd -P)" ]; then
		s=$t
	else
		return 0
	fi
	norm_url "$(gr "$s" config --get remote.origin.url 2>/dev/null)"
}
allowed_key() { # allowed_key <key>: a plugin.json field that loads nothing into agy
	# Fields that only describe the plugin, and Claude Code's `dependencies`,
	# which agy's plugin docs don't name. Not `skills`, `extensions`, `$schema`
	# or anything else agy may read components from.
	case $1 in name | description | version | author | dependencies | homepage | repository | license | keywords) return 0 ;; esac
	return 1
}
tree_listing() { # tree_listing <repo dir> <tree id>: the same lines for a tree git holds
	# A link or a submodule gets a line no file can match.
	gr "$1" ls-tree -r "$2" |
		awk -F'\t' '{ split($1, m, " "); if (m[2] == "blob" && m[1] != "120000") print m[3] " " $2; else print "- " $2 }' |
		LC_ALL=C sort
}
match_in() { # match_in <repo dir> <ref> <label>: sets hit, hit_repo when <ref>'s history holds the installed copy
	# Every commit on <ref>'s first-parent line that changed
	# plugins/ticket-workflow and whose .claude-plugin/plugin.json, the
	# version, is the installed one's, newest first, is a candidate: one
	# compare of the whole folder each. The first-parent line is the states
	# <ref> itself held, a merge's result included. A merged branch's own
	# commits are work it never held, and git's default walk follows that
	# branch instead of <ref> wherever a merge's folder matches its side.
	local r=$1 ref=$2 label=$3 tip commits pairs cands c t l seen=''
	tip=$(gr "$r" rev-parse --verify --quiet "$ref^{commit}" 2>/dev/null) || return 1
	searched="${searched:+$searched; }$label at $tip"
	# A tip without the folder ships no version of it, and the history walk
	# below would cost a large repository's every commit.
	gr "$r" cat-file -e "$tip:plugins/ticket-workflow" 2>/dev/null || return 1
	# A clone whose history can't be read is this machine's setup, as the
	# install is: unavailable, naming it.
	commits=$(gr "$r" rev-list --first-parent "$tip" -- plugins/ticket-workflow) || unavailable "can't read the history of $label, to compare agy's ticket-workflow with"
	[ -n "$commits" ] || return 1
	pairs=$(printf '%s\n' "$commits" |
		awk '{ print $0 ":plugins/ticket-workflow/.claude-plugin/plugin.json"; print $0 ":plugins/ticket-workflow" }' |
		gr "$r" cat-file --batch-check='%(objectname) %(objecttype)') || unavailable "can't read the history of $label, to compare agy's ticket-workflow with"
	cands=$(printf '%s\n' "$pairs" | LR_COMMITS="$commits" LR_V="$vblob" awk '
		BEGIN { split(ENVIRON["LR_COMMITS"], c, "\n") }
		NR % 2 == 1 { v = $1; vt = $2; next }
		{ if (vt == "blob" && v == ENVIRON["LR_V"] && $2 == "tree") print c[NR / 2], $1 }')
	while read -r c t; do
		[ -n "$c" ] || continue
		case " $seen " in *" $t "*) continue ;; esac
		seen="$seen $t"
		l=$(tree_listing "$r" "$t") || unavailable "can't read plugins/ticket-workflow at $c in $label, to compare agy's ticket-workflow with"
		# The newest candidate, the version the copy names, is the one a
		# refusal compares it with.
		[ -n "$near" ] || near=$l near_c=$c
		if [ "$l" = "$inst" ]; then
			hit=$c hit_repo=$r
			return 0
		fi
	done <<EOF
$cands
EOF
	return 1
}
agy_plugin_check() { # unavailable unless agy has no plugin, or ticket-workflow alone as shipped
	local listing n named name lpath real want top_entries e k keys cmds ver lver clone pdir unlisted self_url top_url differ n_differ
	# Nothing of the listing is shown but names, versions and sources that are
	# plain words: a plugin's listing can carry its servers' settings.
	listing=$(cd / && env -i "${envs[@]}" "$found" plugin list --json 2>/dev/null) ||
		unavailable "'agy plugin list --json' failed, so which plugins would run beside the reviewer is unknown"
	n=$(printf '%s' "$listing" | jq -r 'if type == "array" and all(.[]; type == "object") then length else "x" end' 2>/dev/null)
	case $n in '' | *[!0-9]*) unavailable "'agy plugin list --json' printed no list of plugins" ;; esac
	# agy also loads a plugin a plugins.json in its config registers from
	# another folder, and its list doesn't show it (tested on agy 1.5.20, #400:
	# a registered probe's skill loaded, and `plugin list --json` named only
	# ticket-workflow). A folder placed in its plugins directory by hand loads
	# and is listed there, but a later agy may not list one. So there is no
	# plugins.json, and the plugins directory holds no folder or link the
	# list doesn't name.
	pdir="$home/$(dirname "$tw_install")"
	[ ! -e "$(dirname "$pdir")/plugins.json" ] && [ ! -L "$(dirname "$pdir")/plugins.json" ] ||
		unavailable "agy's config has a plugins.json ($(dirname "$pdir")/plugins.json), which can register plugins its plugin list may not show; it reviews only without one"
	unlisted=$(cd / && find -H "$pdir" -mindepth 1 -maxdepth 1 \( -type d -o -type l \) -print 2>/dev/null |
		LR_DIR="$pdir/" awk '{ print substr($0, length(ENVIRON["LR_DIR"]) + 1) }' |
		LR_NAMES="$(printf '%s' "$listing" | jq -r '.[].name | strings' 2>/dev/null)" awk '
			BEGIN { n = split(ENVIRON["LR_NAMES"], l, "\n"); for (i = 1; i <= n; i++) listed[l[i]] = 1 }
			!($0 in listed) { n = $0; gsub(/[^A-Za-z0-9._+-]/, "", n); if (n == "") n = "(a folder whose name is not shown)"; print n }' |
		LC_ALL=C sort | paste -sd, - | sed 's/,/, /g')
	[ -z "$unlisted" ] ||
		unavailable "agy's plugins directory ($pdir) holds folders its plugin list doesn't name ($unlisted), which it may load beside the reviewer; it reviews only when the list names everything there"
	[ "$n" -gt 0 ] || return 0
	named=$(printf '%s' "$listing" | jq -r '
		def tok($re): if type == "string" and test($re) then . else null end;
		[.[] | ((.name | tok("^[A-Za-z0-9._+-]{1,64}$")) // "(a plugin whose name is not shown)")
			+ ((.version | tok("^[0-9A-Za-z][0-9A-Za-z.+_-]{0,63}$")) // "" | if . == "" then "" else " " + . end)
			+ ((.source | tok("^[A-Za-z0-9._-]{1,64}$")) // "" | if . == "" then "" else " from " + . end)]
		| join(", ")' 2>/dev/null) || named='names not shown'
	name=$(printf '%s' "$listing" | jq -r '.[0].name // empty' 2>/dev/null)
	if [ "$n" -ne 1 ] || [ "$name" != ticket-workflow ]; then
		unavailable "agy has plugins installed, whose hooks, MCP servers and rules would run outside its sandbox; it reviews only with none, or with this repository's ticket-workflow alone: found $n ($named)"
	fi
	# Where agy loads it from: the one place `agy plugin install` copies it, in
	# the home directory, which its sandboxed terminal can't reach. A link to
	# anywhere else, a shared temporary directory above all, could hand the
	# reviewer the hook it runs outside the sandbox.
	lpath=$(printf '%s' "$listing" | jq -r '.[0].path // empty' 2>/dev/null)
	# The plugins directory may be reached through a link (a ~/.gemini kept in
	# a dotfiles directory), so it is compared resolved, but the folder in it
	# must be a folder, not a link elsewhere. Every hop is then checked below.
	real='' want=''
	case $lpath in /*) real=$(cd / && cd -P -- "$lpath" 2>/dev/null && pwd -P) || real='' ;; esac
	want=$(cd "$home/$(dirname "$tw_install")" 2>/dev/null && pwd -P) && want="$want/$(basename "$tw_install")" || want=''
	[ -n "$real" ] && [ "$real" = "$want" ] && [ ! -L "$home/$tw_install" ] ||
		unavailable "agy's ticket-workflow ($named) isn't installed at $home/$tw_install, where 'agy plugin install' copies it, but elsewhere or through a link, which this script doesn't check"
	# As agy spells it, too: a home reached through a link in /tmp is one the
	# terminal could re-point. (Hardening: the home and its links are the
	# calling environment, which the threat model below trusts.)
	! shared_tmp "$real" && ! shared_tmp "$lpath" ||
		unavailable "agy's ticket-workflow is installed in a shared temporary directory, or through one ($(printf '%s' "$lpath" | LC_ALL=C tr -cd '[:print:]')), where a review's sandboxed terminal could rewrite the hook it runs outside the sandbox"
	dir_listing "$real" || unavailable "agy's ticket-workflow ($real) holds $why, so it isn't a copy this script can compare"
	# The versions it may be: plugins/ticket-workflow as this repository's
	# default branch has held it, read through git, never from a working tree or
	# a commit the change under review could add. Two clones can hold that
	# history: the repository under review, when it is this one (its
	# origin/HEAD, or origin/main where origin/HEAD isn't set), and the clone of
	# this repository Claude Code keeps for the plugin this script was installed
	# from, beside its plugin cache (<plugins>/cache/<marketplace>/ticket-workflow/<version>/scripts
	# here, <plugins>/marketplaces/<marketplace> there), at the commit it has
	# checked out, which holds its tip at least: its marketplace's ref (the
	# default branch unless it was added at another) as Claude Code last
	# fetched it, which can be newer than the cached version this script runs
	# from. It is the source Claude Code installs this script from, so trusting
	# it trusts nothing this script's own updates don't.
	vblob=$(printf '%s\n' "$inst" | awk '{ p = $0; sub(/^[^ ]* /, "", p) } p == ".claude-plugin/plugin.json" { print $1 }')
	hit='' hit_repo='' searched='' near='' near_c=''
	if [ -n "$vblob" ]; then
		# The repository under review counts only when it is the repository this
		# script came from, by its origin, however spelled: a fork's history, or
		# a repository's that vendors this plugin, never vouches for an install.
		# A fork whose own marketplace this script came from is that repository,
		# so its history does. Every case that skips it is named in the refusal.
		self_url=$(self_origin)
		top_url=$(norm_url "$(gr "$top" config --get remote.origin.url 2>/dev/null)")
		if [ -z "$top_url" ]; then
			searched="not the repository under review, which has no origin"
		elif [ -z "$self_url" ]; then
			searched="not the repository under review, since the repository this script came from has no origin to compare it with"
		elif [ "$top_url" != "$self_url" ]; then
			searched="not the repository under review, whose origin ($top_url) isn't the one this script came from ($self_url)"
		elif gr "$top" rev-parse --verify --quiet refs/remotes/origin/HEAD >/dev/null 2>&1; then
			match_in "$top" refs/remotes/origin/HEAD "the repository under review's origin/HEAD" || true
		elif gr "$top" rev-parse --verify --quiet refs/remotes/origin/main >/dev/null 2>&1; then
			match_in "$top" refs/remotes/origin/main "the repository under review's origin/main" || true
		else
			searched="not the repository under review, which has no origin/HEAD or origin/main"
		fi
		if [ -z "$hit" ] && clone=$(marketplace_clone); then
			match_in "$clone" HEAD "Claude Code's clone of its marketplace ($clone)" || true
		fi
	fi
	[ -n "$vblob" ] ||
		unavailable "agy's ticket-workflow ($named) has no .claude-plugin/plugin.json, so it isn't a version this repository shipped; agy reviews beside it only when it is one"
	if [ -z "$hit" ]; then
		# Where it parts from the version it names, the newest commit holding
		# that version: a stray file in the folder it was installed from (an
		# editor's backup, a .DS_Store) shows up here, by path.
		differ=''
		if [ -n "$near" ]; then
			differ=$(LR_A="$near" LR_B="$inst" awk '
				function load(s, m,   n, i, a, l, o) {
					n = split(s, a, "\n")
					for (i = 1; i <= n; i++) {
						l = a[i]; if (l == "") continue
						o = l; sub(/ .*/, "", o); sub(/^[^ ]* /, "", l); m[l] = o
					}
				}
				BEGIN {
					load(ENVIRON["LR_A"], A); load(ENVIRON["LR_B"], B)
					for (p in B) if (!(p in A)) print "extra " p; else if (A[p] != B[p]) print "changed " p
					for (p in A) if (!(p in B)) print "missing " p
				}' | LC_ALL=C sort | LC_ALL=C tr -cd 'A-Za-z0-9._/ \n-')
			n_differ=$(printf '%s\n' "$differ" | grep -c .)
			differ="; it differs from the newest commit holding its version ($near_c) in $n_differ path(s): $(printf '%s\n' "$differ" | head -n 3 | paste -sd, - | sed 's/,/, /g')$([ "$n_differ" -le 3 ] || printf ', …')"
		fi
		unavailable "agy's ticket-workflow ($named) isn't, byte for byte, a version of plugins/ticket-workflow this repository's default branch holds (searched: ${searched:-no clone of this repository here})$differ; agy reviews beside it only when it is one"
	fi
	# What that version brings into agy, read from git: the shipped bytes,
	# which are the installed ones. Its top holds only what loads nothing
	# beyond its manifests, skills and hooks.json; an empty directory, which
	# the comparison above can't see, counts too.
	top_entries=$(cd / && find "$real" -mindepth 1 -maxdepth 1 -print | LR_DIR="$real/" awk '{ print substr($0, length(ENVIRON["LR_DIR"]) + 1) }' | LC_ALL=C sort)
	while IFS= read -r e; do
		case $e in
		'' | .antigravity-plugin | .claude-plugin | hooks | hooks.json | scripts | skills | tests) ;;
		*) unavailable "agy's ticket-workflow (its files as shipped at $hit) has '$(printf '%s' "$e" | LC_ALL=C tr -cd 'A-Za-z0-9._-')' at its top, which Antigravity may load beside the reviewer and this script doesn't allow (only .antigravity-plugin, .claude-plugin, hooks, hooks.json, scripts, skills and tests)" ;;
		esac
	done <<EOF
$top_entries
EOF
	for e in .antigravity-plugin .claude-plugin; do
		[ -z "$(printf '%s\n' "$inst" | awk -v d="$e/" '{ p = $0; sub(/^[^ ]* /, "", p) } index(p, d) == 1 && p != d "plugin.json"')" ] ||
			unavailable "agy's ticket-workflow, as shipped at $hit, has more than plugin.json in $e, which this script doesn't allow"
		keys=$(gr "$hit_repo" cat-file blob "$hit:plugins/ticket-workflow/$e/plugin.json" 2>/dev/null |
			jq -r 'if type == "object" then keys_unsorted[] else error("not an object") end' 2>/dev/null) ||
			unavailable "agy's ticket-workflow, as shipped at $hit, has no readable $e/plugin.json"
		while IFS= read -r k; do
			[ -z "$k" ] || allowed_key "$k" ||
				unavailable "agy's ticket-workflow, as shipped at $hit, declares '$(printf '%s' "$k" | LC_ALL=C tr -cd 'A-Za-z0-9._$-')' in $e/plugin.json, which Antigravity may load something from beside the reviewer and this script doesn't allow"
		done <<EOF
$keys
EOF
	done
	# Its hooks: hooks.json registers, under each group, only PreInvocation and
	# PreToolUse, each the role-hook adapter's command for that event, with no
	# field beyond the type, the command, a timeout and a PreToolUse matcher
	# (no environment, no working directory). A version with no hooks.json
	# registers none.
	case $nl$inst$nl in
	*" hooks.json$nl"*)
		cmds=$(gr "$hit_repo" cat-file blob "$hit:plugins/ticket-workflow/hooks.json" 2>/dev/null | jq -r '
			def cmd($ev): type == "object" and (keys - ["type", "command", "timeout"] | length) == 0
				and .type == "command" and .command == "bash ./hooks/antigravity-hook.sh " + $ev;
			if type == "object" and all(.[]; type == "object" and all(to_entries[];
					.key as $ev | ($ev == "PreInvocation" or $ev == "PreToolUse") and (.value | type) == "array"
					and all(.value[]; cmd($ev)
						or ($ev == "PreToolUse" and type == "object" and (keys - ["matcher", "hooks"] | length) == 0
							and (.hooks | type) == "array" and all(.hooks[]; cmd($ev))))))
			then "ok" else "other" end' 2>/dev/null)
		[ "$cmds" = ok ] ||
			unavailable "agy's ticket-workflow, as shipped at $hit, has a hooks.json that registers more than 'bash ./hooks/antigravity-hook.sh <event>' on PreInvocation and PreToolUse, which this script doesn't allow"
		;;
	esac
	# agy lists a version though its own manifest carries none: the only one in
	# the folder is .claude-plugin/plugin.json's. One that differs came from
	# somewhere this check didn't compare.
	ver=$(gr "$hit_repo" cat-file blob "$hit:plugins/ticket-workflow/.claude-plugin/plugin.json" 2>/dev/null | jq -r '.version // empty' 2>/dev/null)
	[[ $ver =~ ^[0-9A-Za-z][0-9A-Za-z.+_-]{0,63}$ ]] || ver=unknown
	lver=$(printf '%s' "$listing" | jq -r '.[0].version // empty | strings' 2>/dev/null)
	[ -z "$lver" ] || [ "$lver" = "$ver" ] ||
		unavailable "agy lists $named, but its files are version $ver as shipped at $hit, so agy takes its version from somewhere this check didn't compare"
	agy_plugins="ticket-workflow $ver (as shipped at $hit)"
}
agy_global_check() { # unavailable while agy's global config holds hooks, rules or skills of its own
	# agy's global customization root, ~/.gemini/config, loads more than
	# plugins into every run (its own docs): its own hooks.json, rules (a
	# rules directory, or a GEMINI.md or AGENTS.md there) and skills (a skills
	# directory, or a skills.json that registers them from elsewhere). So do a
	# GEMINI.md and an AGENTS.md in ~/.gemini itself. Tested live on agy
	# 1.5.20 (#400): each of the four rule files, and rules/AGENTS.md, put its
	# rule into a headless run (a plain .md in rules/ didn't). The rest is from
	# its docs, and other places it may read are #443. They are
	# refused not because the owner's own config is hostile (the threat model
	# below trusts the calling environment) but because agy has no per-run
	# switch to keep them out of a run that reads untrusted PR content, the
	# reason plugins and MCP servers are refused. Nothing else in that root is
	# judged here. Its owner can remove them, or accept that the agy pass is
	# skipped on that machine.
	local e what=''
	# Its config root, as spelled or through any link on the way, must not be
	# in a shared temporary directory, with or without a plugin: a review's
	# terminal could plant a plugin, hooks or rules there for every later agy
	# run. (Hardening: the home and its links are the calling environment.)
	! shared_tmp "$home/.gemini/config" ||
		unavailable "agy's config ($home/.gemini/config) is in, or reached through, a shared temporary directory, where a review's sandboxed terminal could plant what later agy runs load outside the sandbox"
	for e in .gemini/GEMINI.md .gemini/AGENTS.md .gemini/config/hooks.json .gemini/config/rules \
		.gemini/config/GEMINI.md .gemini/config/AGENTS.md .gemini/config/skills .gemini/config/skills.json; do
		[ ! -e "$home/$e" ] && [ ! -L "$home/$e" ] || what="${what:+$what, }~/$e"
	done
	[ -z "$what" ] ||
		unavailable "agy's global config holds $what, which agy loads into every run outside its sandbox, the reviewer's included, with no switch to leave them out of one; it reviews only without them (remove them, or accept that the agy pass is skipped on this machine)"
}
if [ "$reviewer" = claude ]; then
	(cd / && env -i "${envs[@]}" sh -c 'command -v jq') >/dev/null 2>&1 ||
		unavailable "Claude result decoding needs jq, which is not on PATH"
	# Check every option the selected invocation needs before sending code.
	claude_help=$(cd / && env -i "${envs[@]}" "$found" --help </dev/null 2>/dev/null) ||
		unavailable "cannot read Claude CLI options"
	for flag in print safe-mode tools strict-mcp-config disable-slash-commands no-session-persistence output-format effort model; do
		[ "$flag" != effort ] || [ "$effort" != default ] || continue
		[ "$flag" != model ] || [ -n "$model" ] || continue
		printf '%s\n' "$claude_help" | grep -E "^[[:space:]]*(-[[:alnum:]], *)?--$flag([[:space:]]|$)" >/dev/null ||
			unavailable "Claude does not advertise --$flag"
	done
fi
if [ "$reviewer" = agy ]; then
	(cd / && env -i "${envs[@]}" sh -c 'command -v jq') >/dev/null 2>&1 ||
		unavailable "agy's tool gate needs jq, which isn't on PATH"
	# Their output isn't shown: a server's listing can hold its credentials.
	tools=$(cd / && env -i "${envs[@]}" "$found" mcp list 2>&1)
	[ "$tools" = "No MCP servers configured." ] ||
		unavailable "agy has MCP servers configured (or 'agy mcp list' failed), whose tools would run outside its sandbox; it reviews only with none"
	agy_global_check
	agy_plugin_check
fi

# --- the repository and the scope --------------------------------------------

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
		refuse "git diff failed for $from..$head_sha"
	changed=$(g diff --name-only --no-ext-diff "$from" "$head_sha" -- "$@") ||
		refuse "git diff failed for $from..$head_sha"
	# Every --file must have a change in the range, or the record would list
	# a file the reviewer never saw. One with none (a conflicted restack's
	# file whose resolution took the base's side) is reviewed whole instead.
	while IFS= read -r p; do
		[ -n "$p" ] || continue
		case $nl$changed$nl in
		*"$nl$p$nl"* | *"$nl$p/"*) ;;
		*) die "--file '$p' has no change in $from..$head_sha: review it whole at the head with --file alone, and no --base" ;;
		esac
	done <<EOF
$files
EOF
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

# Antigravity's sandboxed terminal can write /tmp (tested), so where it could
# reach any review's output files (its own, or a Codex review running beside
# it), it could swap one for a symlink to a file in the home directory, which
# this script would then read and pass on. So every review's output directory
# is a private one in the user's cache, which that terminal can't reach, and
# an --out in a shared temporary directory (shared_tmp, above) is refused.
made=''
if [ -z "$out" ]; then
	cache=${XDG_CACHE_HOME:-$home/.cache}/local-review
	(umask 077 && mkdir -p "$cache") || refuse "can't make $cache"
	out=$(mktemp -d "$cache/run.XXXXXX") || refuse "can't make a directory in $cache"
	made=yes
else
	if [ -e "$out" ]; then
		[ -d "$out" ] || die "--out '$out' is not a directory"
		[ -z "$(ls -A "$out")" ] || die "--out '$out' is not empty"
	else
		mkdir -p "$out" || die "can't make --out '$out'"
		made=yes
	fi
fi
out=$(cd "$out" && pwd -P) || die "can't enter '$out'"
# The reviewer works in this directory, so a repository around it would hand
# it that repository's instructions and, where it's trusted, its config.
if [ "$(git -C "$out" rev-parse --is-inside-work-tree 2>/dev/null)" = true ] ||
	[ "$(git -C "$out" rev-parse --is-inside-git-dir 2>/dev/null)" = true ]; then
	[ -z "$made" ] || rmdir "$out" 2>/dev/null
	die "--out '$out' is inside a git repository; give a directory outside every work tree"
fi
if shared_tmp "$out"; then
	[ -z "$made" ] || rmdir "$out" 2>/dev/null
	die "--out '$out' is in a shared temporary directory, which agy's sandbox can write; leave --out out, or give a private directory"
fi
# Nor one that holds a PATH entry: the reviewer's workspace is inside it and
# writable to Antigravity's terminal, and agy finds its hooks' commands
# through PATH, outside the sandbox. (Hardening: PATH is the calling
# environment.)
old_ifs=$IFS
IFS=:
set -f
for e in $rpath; do
	er=$(cd "$e" 2>/dev/null && pwd -P) || er=$e
	case $e/ in "$out"/*)
		[ -z "$made" ] || rmdir "$out" 2>/dev/null
		die "--out '$out' holds a PATH entry ('$e'), and the reviewer can write its workspace there; give another --out"
		;;
	esac
	case $er/ in "$out"/*)
		[ -z "$made" ] || rmdir "$out" 2>/dev/null
		die "--out '$out' holds a PATH entry ('$e'), and the reviewer can write its workspace there; give another --out"
		;;
	esac
done
set +f
IFS=$old_ifs
chmod 700 "$out" 2>/dev/null
bundle="$out/bundle"
mkdir -p "$bundle/files" || refuse "can't make $bundle"
# These paths go into Codex's TOML config and Antigravity's hooks.json as
# quoted strings.
for d in "$out" "$bindir" "$realdir"; do
	case $d in *'"'* | *\'* | *'\'* | *[[:cntrl:]]*) refuse "can't pass the path '$d' to the reviewer's sandbox" ;; esac
done

# Antigravity's --sandbox confines its terminal, but its own tools run outside
# it: on 2026-11-30 its read_file read a canary file outside the workspace and
# its search_web reached the web. So a PreToolUse hook in the workspace's
# .agents/hooks.json, which it reads once at start, allows the terminal alone,
# and denies a terminal call that asks to leave the sandbox (it retries a
# blocked command with BypassSandbox) and every other tool. The gate is the
# hook's own command, inline, not a script file: its sandboxed terminal can
# write /tmp (and so a default --out) as well as its workspace, but a change
# to hooks.json after the start changes nothing.
if [ "$reviewer" = agy ]; then
	# The gate runs jq by its absolute path, under a fixed PATH: found
	# through PATH, a jq the reviewer planted in a directory it can write
	# (its workspace, /tmp, a relative PATH entry) could answer for it.
	jq_bin=$(cd / && env -i "${envs[@]}" sh -c 'command -v jq') && jq_bin=$(resolve "$jq_bin") ||
		refuse "can't follow the links of agy's gate's jq, so can't tell whether they lead into the repository under review"
	# The gate runs jq as this user, outside the sandbox, on every tool call.
	! in_repo "$jq_bin" || refuse "agy's gate's jq ('$jq_bin') is in the repository under review"
	case $jq_bin in /?*) ;; *) unavailable "agy's tool gate needs jq at an absolute path, not '$jq_bin'" ;; esac
	case $jq_bin in *'"'* | *\'* | *'\'* | *[[:cntrl:]]* | *' '*) unavailable "can't put jq's path '$jq_bin' in agy's tool gate" ;; esac
	! shared_tmp "$jq_bin" || unavailable "won't let agy's tool gate run '$jq_bin', in a directory its sandbox can write"
	case $jq_bin in "$out"/*) unavailable "won't let agy's tool gate run '$jq_bin', in its own workspace" ;; esac
	gate=$(
		cat <<'GATE_EOF'
PATH=/usr/bin:/bin
in=$(/bin/cat)
name=$(printf '%s' "$in" | @JQ@ -r '.toolCall.name // empty' 2>/dev/null)
bypass=$(printf '%s' "$in" | @JQ@ -r '[.toolCall.args // {} | to_entries[] | select((.key | test("bypass|sandbox"; "i")) and .value != false and .value != null and .value != "")] | length' 2>/dev/null)
if [ "$name" = run_command ] && [ "$bypass" = 0 ]; then
	echo '{"decision":"allow"}'
else
	echo '{"decision":"deny","reason":"A local review may only run read-only terminal commands in its sandboxed workspace."}'
fi
GATE_EOF
	)
	gate=${gate//@JQ@/$jq_bin}
	mkdir -p "$bundle/.agents" || refuse "can't make $bundle/.agents"
	jq -n --arg cmd "$gate" \
		'{"local-review-gate": {PreToolUse: [{matcher: "*", hooks: [{type: "command", command: $cmd, timeout: 10}]}]}}' \
		>"$bundle/.agents/hooks.json" || refuse "can't write the agy tool gate"
fi

bpath() { # bpath <path>: where a repository path sits under files/
	# Antigravity reads its own config (hooks, plugins, settings) from a
	# workspace's .agents and .gemini directories, and a hook runs outside its
	# sandbox. Whether it reads them below the workspace's root is untested, and
	# a name list can't match every name a case-insensitive volume folds to one
	# of them (`.Agents`), so for agy every file and directory name of the change
	# that starts with `.` gets `.pr` appended. Appending one suffix to every such
	# name, a file's included, can't map two paths to one, nor put a file where
	# another path needs a directory, and the prompt explains it.
	if [ "$reviewer" = agy ]; then
		printf '%s\n' "$1" | LC_ALL=C awk -F/ -v OFS=/ '{ for (i = 1; i <= NF; i++) if ($i ~ /^\./) $i = $i ".pr"; print }'
	else
		printf '%s\n' "$1"
	fi
}
renamed='' copied='' # copied: the repository paths copied so far, one per line
copy() { # copy <path>: the file at the head, into the bundle at its path
	local dir b
	case $nl$copied in *"$nl$1$nl"*) return 0 ;; esac # under review and context both
	b=$(bpath "$1") || return 1
	[ "$b" = "$1" ] || renamed=yes
	# Two paths of the change that land on one file, or a file where another
	# path needs a directory (names differing only in case, on a
	# case-insensitive volume), would show the reviewer one of them, so the
	# copy stops. Whatever stops it here, the change's files are the cause or
	# may be.
	if [ -e "$bundle/files/$b" ] || [ -L "$bundle/files/$b" ]; then
		refuse "'$1' lands on a file another path of the change already wrote ('files/$b'), likely names that differ only in case on this volume"
	fi
	dir=$(dirname "$b")
	mkdir -p "$bundle/files/$dir" 2>/dev/null ||
		refuse "can't make 'files/$dir' for '$1': another path of the change holds a file there, likely names that differ only in case on this volume"
	g cat-file blob "$head_sha:$1" >"$bundle/files/$b" || return 1
	copied="$copied$1$nl"
}
nfiles=0
listed='' # the files under review, one "- `path`" line each, for the prompt
skipped='' # in the diff, but no file to copy: a submodule, or a name git quotes
while IFS= read -r p; do
	[ -n "$p" ] || continue
	if ! blob_at_head "$p"; then
		skipped="$skipped- \`$p\`$nl"
		continue
	fi
	copy "$p" || refuse "can't copy '$p' at $head_sha"
	nfiles=$((nfiles + 1))
	listed="$listed- \`$p\`$nl"
done <<EOF
$under
EOF
ncontext=0
clisted=''
while IFS= read -r p; do
	[ -n "$p" ] || continue
	copy "$p" || refuse "can't copy '$p' at $head_sha"
	ncontext=$((ncontext + 1))
	clisted="$clisted- \`$p\`$nl"
done <<EOF
$contexts
EOF
if [ -n "$from" ]; then
	g diff --no-color --no-ext-diff --no-textconv --text "$from" "$head_sha" -- "$@" >"$bundle/changes.diff" ||
		refuse "git diff failed for $from..$head_sha"
	deleted=$(g diff --name-only --diff-filter=D --no-ext-diff "$from" "$head_sha" -- "$@")
fi

# --- the prompt ---------------------------------------------------------------

rules=$(awk '/<!-- reviewer-rules:end -->/ { f = 0 } f { print } /<!-- reviewer-rules:start -->/ { f = 1 }' "$charter")
[ -n "$rules" ] || refuse "the reviewer's rules are missing from $charter"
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
	printf -- '- `files/`: each file listed below, as it is at that commit, at its repository path: `files/<path>` is the repository'\''s `<path>`. Cite the repository path in your findings, never the workspace one.\n'
	if [ "$reviewer" = agy ]; then
		printf -- '- `.agents/`: this harness'\''s guard on your tools, which lets you use the terminal only. Not part of the change.\n'
	fi
	if [ -n "$renamed" ]; then
		printf -- '- A file or directory of the change whose name starts with `.` is under `files/` with `.pr` appended (`.github` as `.github.pr`, `.env` as `.env.pr`), so this harness never reads one as its own config. Cite its repository path.\n'
	fi
	printf '\n'
	if [ "$nfiles" -gt 0 ]; then
		printf 'Files under review:\n\n%s\n' "$listed"
	fi
	if [ -n "$skipped" ]; then
		printf 'In the diff, but not in `files/` (a submodule, or a name git prints quoted): review them from the diff alone.\n\n%s\n' "$skipped"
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
	# The prompt carries text from the PR (file names, a focus quoting it), and
	# a harness can attach the file an at sign names, as Claude Code does at a
	# line's start or after whitespace (AGENTS.md); agy's rule is untested. So
	# an at sign goes fullwidth (U+FF20) unless it follows a letter, a digit,
	# `.`, `/`, `_` or `-` (an address, `node_modules/@types`), whatever comes
	# before it otherwise, a Unicode space or a quote included. The second pass
	# catches the second of two adjacent ones.
	# Claude encodes the entire input once in run_claude.
} | if [ "$reviewer" = claude ]; then
	cat
else
	LC_ALL=C sed -E -e 's/(^|[^A-Za-z0-9./_-])@/\1＠/g' -e 's/(^|[^A-Za-z0-9./_-])@/\1＠/g'
fi >"$out/prompt.txt" || refuse "can't write $out/prompt.txt"

# --- the run -------------------------------------------------------------------

# The credential-shaped strings the PR itself carries, snapshotted before the
# reviewer starts (the check after the run explains why).
creds='gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}|(^|[^A-Za-z0-9])sk-[A-Za-z0-9_-]{20,}|xox[abprs]-[A-Za-z0-9-]{10,}|AKIA[0-9A-Z]{16}|AIza[0-9A-Za-z_-]{35}|ya29\.[0-9A-Za-z_-]{20,}|-----BEGIN [A-Z ]*PRIVATE KEY-----'
matches() { # matches <file|dir>: each credential-shaped string in it, once, read as bytes
	# -a: GNU grep prints only "binary file matches" for a file with a NUL.
	# LC_ALL=C: under a UTF-8 locale, BSD grep matches nothing on a line with
	# an invalid byte. An `sk-` match keeps the character before it, which goes.
	LC_ALL=C grep -rhaoE -- "$creds" "$1" | LC_ALL=C sed -E 's/^[^A-Za-z0-9]+(sk-)/\1/' | LC_ALL=C sort -u
}
# Kept in memory, not in a file: Antigravity's terminal can write /tmp, where
# a default --out lives, so a file there could gain a string mid-run.
pr_creds=$(matches "$bundle") || true

# The reviewer writes to .unscanned names. Only the credential check below
# renames them to review.out and review.err, so a run that is interrupted
# never leaves an unchecked answer under the name a session reads.
run_codex() {
	# Codex's read-only sandbox alone still reads anything this user can, so a
	# permission profile narrows its reads to the bundle, the minimal system
	# paths a shell needs, and Codex's own install directories (its sandbox
	# helper re-runs the binary), with no network. --strict-config makes a
	# Codex that doesn't know those keys fail instead of ignoring them. The
	# user's config and rules are left out (--ignore-user-config,
	# --ignore-rules), so none of their MCP servers start, and the features
	# that reach outside the sandbox are off: the account's connectors (apps),
	# browser and computer use, plugins and hooks, and its web search.
	local grants="\":minimal\"=\"read\", \"$bundle\"=\"read\", \"$bindir\"=\"read\""
	[ "$realdir" = "$bindir" ] || grants="$grants, \"$realdir\"=\"read\""
	set -- exec review --strict-config --ignore-user-config --ignore-rules \
		-c 'sandbox_mode="read-only"' -c 'approval_policy="never"' -c 'web_search="disabled"' \
		-c 'default_permissions="local_review"' \
		-c "permissions.local_review.filesystem={$grants}" \
		-c 'permissions.local_review.network.enabled=false' \
		--disable apps --disable browser_use --disable browser_use_external --disable computer_use \
		--disable plugins --disable remote_plugin --disable hooks \
		--skip-git-repo-check --ephemeral
	[ "$effort" = default ] || set -- "$@" -c "model_reasoning_effort=\"$effort\""
	[ -z "$model" ] || set -- "$@" -m "$model"
	cd "$bundle" && exec env -i "${envs[@]}" "$found" "$@" - <"$out/prompt.txt" \
		>"$out/review.out.unscanned" 2>"$out/review.err.unscanned"
}

run_claude() {
	# Even with no tools, Claude expands file mentions. Neutralize them
	# throughout the inline bundle, including names and unchanged context.
	set -- -p --safe-mode --tools "" --strict-mcp-config --disable-slash-commands \
		--no-session-persistence --output-format json
	[ "$effort" = default ] || set -- "$@" --effort "$effort"
	[ -z "$model" ] || set -- "$@" --model "$model"
	cd "$bundle" || return 1
	{
		cat "$out/prompt.txt" || exit 1
		printf '\nNo tools. Only unprefixed --- headers start files. Strip one leading | from each data line. Decode the data left to right. U+FF20 followed by a lowercase a means ASCII U+0040. Two U+FF20 characters mean one literal fullwidth at sign.\n'
		if [ -n "$from" ]; then
			printf '%s\n' '--- changes.diff'
			LC_ALL=C sed 's/^/|/' changes.diff || exit 1
		fi
		while IFS= read -r p; do
			[ -n "$p" ] || continue
			printf '\n--- files/%s\n' "$p"
			LC_ALL=C sed 's/^/|/' "files/$p" || exit 1
		done <<EOF
$copied
EOF
	} | LC_ALL=C sed 's/＠/＠＠/g; s/@/＠a/g' |
		env -i "${envs[@]}" "$found" "$@" 2>>"$out/review.err.unscanned" |
		jq -ser '
			if length != 1 then error("expected one result") else .[0] end
			| if .type!="result" or .subtype!="success" or .is_error!=false
			  then error({subtype,is_error,result} | tostring) else . end
			| if (.result | type=="string" and test("\\S")) then .
			  else error("empty Claude result") end
			| ((.modelUsage // {} | keys) |
			   if length==1 and (.[0] | test("^[A-Za-z0-9._:/-]+\\z")) then .[0] else "unknown" end),
			  .result' >"$out/review.out.unscanned" 2>>"$out/review.err.unscanned"
}

run_agy() {
	# Its own time limit is a backstop for when this script is killed outright;
	# the watchdog below fires first.
	set -- --add-dir "$bundle" --sandbox --output-format text --print-timeout "$((limit + grace + 30))s"
	[ "$effort" = default ] || set -- "$@" --effort "$effort"
	[ -z "$model" ] || set -- "$@" --model "$model"
	cd "$bundle" && exec env -i "${envs[@]}" "$found" "$@" -p "$(cat "$out/prompt.txt")" </dev/null \
		>"$out/review.out.unscanned" 2>"$out/review.err.unscanned"
}

pid=''
stop() { # stop <signal>: signal the reviewer's whole process group
	[ -n "$pid" ] || return 0
	kill "-$1" -- "-$pid" 2>/dev/null || kill "-$1" "$pid" 2>/dev/null
}
shutdown() { # ask the reviewer's group to stop, wait up to $grace, then kill it
	local waited=0
	stop TERM
	while [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null && [ "$waited" -lt "$grace" ]; do
		sleep 1
		waited=$((waited + 1))
	done
	stop KILL
}
trap 'shutdown; exit 143' TERM
trap 'shutdown; exit 130' INT
trap 'shutdown; exit 129' HUP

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
		shutdown
		wait "$pid" 2>/dev/null
		status=timeout
		break
	fi
	sleep 1
done
if [ -z "$status" ]; then
	wait "$pid"
	status=$?
	# Whatever the reviewer left running in its group goes too, so nothing
	# can change its output after the check below has passed it.
	# The group only: the reviewer itself is reaped, and its pid may already
	# belong to another process.
	kill -KILL -- "-$pid" 2>/dev/null || true
fi
pid=''

# A reviewer reads untrusted text, which can ask it to copy a secret into its
# answer, and the session that called it reads the answer into a transcript it
# can't purge. The sandboxes above keep secrets out of its reach; this is the
# backstop: an answer or a log holding a credential-shaped string is withheld
# (renamed, never printed), and the call ends `withheld`. A token-shaped
# string the PR itself carries (a test fixture, say) reached the reviewer
# from the PR and leaks nothing, so it doesn't count: those are the ones in
# $pr_creds, taken from the bundle before the run and kept in this script's
# memory, where the reviewer (Antigravity may write in its workspace and in
# /tmp) can't add one.
# A private key's header always counts, since the key under it is what would
# leak. Only `sk-` needs a boundary before it, so a hyphenated word ending in
# "sk" isn't one.
leaks() { # leaks <file>: succeeds when <file> holds a credential-shaped string the PR didn't carry
	local found m
	# grep exits 1 for no match; anything else (an unreadable file) counts as
	# a leak, so a check that couldn't run never passes an answer on.
	found=$(
		set +o pipefail
		LC_ALL=C grep -haoE -- "$creds" "$1"
		[ $? -le 1 ] || echo '-----BEGIN unreadable'
	) 2>/dev/null
	found=$(printf '%s\n' "$found" | LC_ALL=C sed -E 's/^[^A-Za-z0-9]+(sk-)/\1/' | grep -v '^$' | LC_ALL=C sort -u)
	[ -n "$found" ] || return 1
	while IFS= read -r m; do
		case $m in -----BEGIN*) return 0 ;; esac
		case $nl$pr_creds$nl in *"$nl$m$nl"*) ;; *) return 0 ;; esac # no pipe: grep -q exiting early would SIGPIPE printf under pipefail
	done <<EOF
$found
EOF
	return 1
}
plain() { # plain <file>: a regular file, not a symlink, with one link
	[ -n "$(find "$1" -maxdepth 0 -type f -links 1 2>/dev/null)" ]
}
withheld=''
for f in review.out review.err; do
	[ -e "$out/$f.unscanned" ] || [ -L "$out/$f.unscanned" ] || : >"$out/$f.unscanned"
	# A file swapped for a symlink or a hard link would have this script read
	# something the reviewer couldn't, so it's withheld unread.
	if ! plain "$out/$f.unscanned" || leaks "$out/$f.unscanned"; then
		mv "$out/$f.unscanned" "$out/$f.withheld"
		withheld="${withheld:+$withheld, }$out/$f.withheld"
	else
		mv "$out/$f.unscanned" "$out/$f"
	fi
done

# --- the answer -----------------------------------------------------------------

header() { # header <field>: a field of Codex's header block in its log, the
	# lines between its first two `--------` lines, so text it echoes later
	# (the diff, say) can't stand in for one
	awk -v k="$1: " '/^--------$/ { if (++n == 2) exit; next }
		n == 1 && index($0, k) == 1 { print substr($0, length(k) + 1); exit }' "$out/review.err" 2>/dev/null
}
ran_model=unknown sandbox=''
case $reviewer in
codex)
	ran_model=$(header model)
	sandbox=$(header sandbox)
	;;
claude)
	sandbox=tool-free
	if [ -z "$withheld" ] && [ "$status" = 0 ]; then
		# Only split the decoded response after the credential check.
		IFS= read -r ran_model <"$out/review.out"
		sed '1d' "$out/review.out" >"$out/answer" && mv "$out/answer" "$out/review.out" || status=1
	fi
	;;
agy) sandbox=sandbox ;; # --sandbox: Antigravity's terminal sandbox
esac
[ -n "$ran_model" ] || ran_model=unknown
# The record line is parsed back (REVIEW_BOT's *Rounds* query reads the model
# between parentheses), so a model name from the log that isn't one, such as
# one holding a parenthesis, reads `unknown` there.
[[ $ran_model =~ ^[A-Za-z0-9][A-Za-z0-9._:/-]*$ ]] || ran_model=unknown

scope="range $from..$head_sha"
[ -n "$from" ] || scope=''
if [ $# -gt 0 ]; then
	joined=''
	for p in "$@"; do joined="${joined:+$joined, }$p"; done
	scope="${scope:+$scope }files $joined"
fi

echo "reviewer: $reviewer"
echo "requested: ${model:-default}"
echo "model: $ran_model"
echo "effort: $effort"
echo "sandbox: ${sandbox:-unknown}"
[ "$reviewer" != agy ] || echo "plugins: $agy_plugins"
echo "head: $head_sha"
if [ -n "$from" ]; then echo "range: $from..$head_sha"; fi
echo "files: $nfiles under review, $ncontext for context"
echo "output: $out/review.out"
echo "record: Local review: $reviewer ($ran_model) on $head_sha $scope: <n> findings"

if [ -n "$withheld" ]; then
	echo "local-review.sh: what looks like a credential is in the reviewer's output, withheld as $withheld. Don't open it, and don't run the review again: tell the owner, who decides whether to rotate it." >&2
	echo "local-review: withheld"
	exit 3
fi
if [ "$status" = timeout ]; then
	# Never `unavailable`: a change too big to review in time is one cause, and
	# Codex writes its answer only at the end, so an empty answer can't tell a
	# reviewer that never started from one the change kept busy.
	echo "local-review.sh: $reviewer timed out after $timeout; what it wrote is in $out" >&2
	echo "local-review: timed out"
	exit 4
fi
# Codex's sandbox helper re-runs the binary, which fails this way when the
# profile can't reach where Codex is installed. But its log also echoes text
# the run read, the PR's included, so the line never decides that the
# reviewer's setup is at fault: the run counts as failed, and the line only
# adds a hint for whoever reads the failure.
if [ "$reviewer" = codex ] && [ "$status" -ne 0 ] &&
	grep -qE "sandbox-exec: execvp\(\) of '[^']*' failed" "$out/review.err" 2>/dev/null; then
	echo "local-review.sh: Codex's log says its sandbox couldn't run Codex (from $bindir or $realdir?). If every run fails this way, this install layout isn't supported yet (tested: Homebrew's codex cask)." >&2
fi
failed=''
if [ "$status" -ne 0 ]; then
	failed="$reviewer exited $status"
elif [ -z "$(tr -d '[:space:]' <"$out/review.out")" ]; then
	failed="$reviewer wrote no answer"
elif [ "$reviewer" = codex ] && [ "$sandbox" != read-only ]; then
	failed="can't confirm codex ran read-only (its header's sandbox: '${sandbox:-none}'): don't use its answer"
fi
if [ -n "$failed" ]; then
	echo "local-review.sh: $failed; the end of its log ($out/review.err):" >&2
	tail -n 20 "$out/review.err" >&2
	echo "local-review: failed"
	exit 1
fi
echo "local-review: done"
