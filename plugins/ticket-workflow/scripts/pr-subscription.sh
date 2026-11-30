#!/usr/bin/env bash
# pr-subscription.sh — subscribe this session's PR to the pr-notifier, or
# unsubscribe it, drop a session's usage watch, or hand the notifier a wait
# on the PR (#358), through the notifier's stable path. The skill's
# notifier.md says when START and FINISH run it, and how a woken session
# handles the wake.
#
#   pr-subscription.sh subscribe <pr>
#   pr-subscription.sh unsubscribe <pr> [--session <session id>]
#   pr-subscription.sh usage-unwatch [--session <session id>]
#   pr-subscription.sh wait <pr> --for ci|review|mergeable --head <sha> [--timeout <dur>] [--bot <bot>]
#
# <pr> is the PR's github.com URL (https://github.com/<owner>/<repo>/pull/<n>,
# as gh pr create prints it) or <owner>/<repo>#<n>. Each acts for this
# session, whose id the notifier reads from CLAUDE_CODE_SESSION_ID. --session
# acts for another session instead, by its full id: the one a FINISH is about
# to remove the worktree of, or the one a takeover replaces (notifier.md says
# when).
#
# A usage watch (#367) wakes a session once the usage limit that cut it off
# resets. The pr-notifier plugin's StopFailure hook signs a session up at the
# cut-off, so nothing here does. unsubscribe drops the same session's watch
# too, with its last subscription, since a session done with every PR it
# watched is done with its issue's work;
# usage-unwatch drops the watch alone, for a session that has no PR (a
# takeover's old session).
#
# Being woken is a convenience, never something a step depends on, so this
# prints one line saying what happened and exits:
#
#   0  done; or skipped where there is nothing to do: a cloud session (the
#      harness's own PR events reach it), no notifier installed here, a
#      notifier too old for usage watches (usage-unwatch), or, for
#      subscribe, a session that isn't a background one
#   1  the notifier ran and failed, this session has no id, or subscribe
#      couldn't tell whether it runs in the background; the line says why
#   2  usage error
#
# wait is the exception, since a session that parks on it depends on the
# wake: 0 means the notifier holds the wait (end the turn; it wakes this
# session with the outcome), and anything else means it doesn't, so wait
# in-turn with pr-wait.sh instead (START Step 8). 3 is a skip (a cloud
# session, no notifier here, or one too old to hold waits), 1 a refusal or a
# failure (the notifier's check job isn't running, say), and 2 a usage
# error. A wait from a session whose kind reads as anything but background
# is registered --in-place: the notifier then wakes it only by a message
# while it is open, never by a resume. One whose kind can't be read isn't:
# the notifier reads the row's kind again when it delivers, and holds a
# stopped terminal session's wake then, so a background session that a
# failed listing would have marked in place isn't left unwakeable.
#
# Only a background session subscribes. The notifier resumes a stopped
# subscriber with claude --bg --resume, so a terminal session (an interactive
# claude) would come back as a background one after its owner closed it.
# subscribe reads this session's row from claude agents --json --all: its
# kind, the field the notifier itself checks, skipping any kind but
# background (#312 covers notifying a terminal session without resuming it),
# and its name, passed on so the notifier needn't list the sessions again.
#
# The notifier waits up to five minutes for its lock while a poll holds it, so
# a caller's timeout should allow that. It is called once (twice only for an
# unsubscribe on a notifier older than 0.7.0, which answers the first call at
# once). It is called only at its stable path, $HOME/.local/bin/pr-notifier
# (the pr-notifier plugin's skill), never in a plugin cache, whose directory
# carries a version. PR_SUBSCRIPTION_CLI replaces that path for tests, and
# PR_SUBSCRIPTION_CLAUDE the claude binary, as owner-check.sh's OWNER_CHECK_GH
# replaces gh.
set -uo pipefail

me=pr-subscription
usage() {
	echo "usage: pr-subscription.sh subscribe <pr> | unsubscribe <pr> [--session <session id>] | usage-unwatch [--session <session id>] | wait <pr> --for ci|review|mergeable --head <sha> [--timeout <dur>] [--bot <bot>]" >&2
	exit 2
}
say() { printf '%s: %s\n' "$me" "$*"; }

cmd=${1:-}
case $cmd in subscribe | unsubscribe | usage-unwatch | wait) ;; *) usage ;; esac
shift
pr=
other=
kind=
head=
timeout=
bot=
while [ $# -gt 0 ]; do
	case $1 in
	--for | --head | --timeout | --bot)
		[ "$cmd" = wait ] && [ $# -ge 2 ] || usage
		case $1 in
		--for) kind=$2 ;;
		--head) head=$2 ;;
		--timeout) timeout=$2 ;;
		--bot) bot=$2 ;;
		esac
		shift 2
		;;
	--session)
		case $cmd in unsubscribe | usage-unwatch) ;; *) usage ;; esac
		[ $# -ge 2 ] && [ -z "$other" ] || usage
		other=$2
		shift 2
		;;
	-* | '') usage ;;
	*)
		case $cmd in usage-*) usage ;; esac
		[ -z "$pr" ] || usage
		pr=$1
		shift
		;;
	esac
done
session_re='^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
if [ -n "$other" ] && ! [[ $other =~ $session_re ]]; then
	echo "$me: '$other' isn't a full session id" >&2
	usage
fi
if [ "$cmd" = wait ]; then
	case $kind in ci | review | mergeable) ;; *) echo "$me: wait needs --for ci, review or mergeable" >&2 && usage ;; esac
	[[ $head =~ ^[0-9a-f]{40}$ ]] || { echo "$me: wait needs --head <sha>, the full 40-character commit" >&2 && usage; }
	[ -z "$timeout" ] || [[ $timeout =~ ^[0-9]+[smh]?$ ]] || { echo "$me: '--timeout $timeout' isn't a duration" >&2 && usage; }
	# The engaged review bot, as REVIEW_BOT names it: the notifier holds a
	# review wait only for a bot pr-wait.sh can read, and refuses any other,
	# so the caller waits in-turn. Omitted, it's Copilot.
	if [ -n "$bot" ]; then
		[ "$kind" = review ] || { echo "$me: --bot is for --for review only" >&2 && usage; }
		[[ $bot =~ ^[a-z0-9-]{1,40}$ ]] || { echo "$me: '--bot $bot' isn't a bot name" >&2 && usage; }
	fi
fi

# The notifier's own ref shape: <owner>/<repo>#<n>. A usage command has none.
case $cmd in
usage-*) ;;
*)
	[ -n "$pr" ] || usage
	url_re='^https://github\.com/([A-Za-z0-9][A-Za-z0-9-]*)/([A-Za-z0-9._-]+)/pull/([0-9]+)/?$'
	ref_re='^[A-Za-z0-9][A-Za-z0-9-]*/[A-Za-z0-9._-]+#[0-9]+$'
	if [[ $pr =~ $url_re ]]; then
		ref="${BASH_REMATCH[1]}/${BASH_REMATCH[2]}#${BASH_REMATCH[3]}"
	elif [[ $pr =~ $ref_re ]]; then
		ref=$pr
	else
		echo "$me: '$pr' isn't a github.com PR URL or <owner>/<repo>#<n>" >&2
		usage
	fi
	case ${ref%#*} in */. | */..) echo "$me: '$pr' names no repo" >&2 && usage ;; esac
	;;
esac
# How each line names what didn't happen: "<what> wasn't <done>", and what
# that leaves (tail), which only a PR's line has.
case $cmd in
usage-unwatch) what="the usage watch" done=dropped only= tail= ;;
wait) what="the $kind wait on $ref" done=registered only= tail="; nothing wakes this session on it" ;;
*) what=$ref done=${cmd}d only="only a background session subscribes" tail="; nothing wakes this session on it" ;;
esac
# A skip: exit 0, except for wait, where it means "wait in-turn" (3).
skip=0
[ "$cmd" != wait ] || skip=3
inturn=
[ "$cmd" != wait ] || inturn="; wait in-turn with pr-wait.sh"

if [ "${CLAUDE_CODE_REMOTE:-}" = true ]; then
	say "cloud session, where the harness's own PR events wake it; not $done$inturn"
	exit "$skip"
fi

cli=${PR_SUBSCRIPTION_CLI:-${HOME:+$HOME/.local/bin/pr-notifier}}
if [ -z "$cli" ] || [ ! -f "$cli" ] || [ ! -x "$cli" ]; then
	say "pr-notifier isn't installed here (${cli:-no HOME}), so $what wasn't $done$tail$inturn"
	exit "$skip"
fi

session=()
if [ -n "$other" ]; then
	session=(--session "$other")
elif [ -z "${CLAUDE_CODE_SESSION_ID:-}" ]; then
	say "no session id (CLAUDE_CODE_SESSION_ID), so $what wasn't $done$inturn"
	exit 1
fi

args=("$cmd")
[ -z "$pr" ] || args+=("$ref")
if [ "$cmd" = wait ]; then
	args+=(--for "$kind" --head "$head")
	[ -z "$timeout" ] || args+=(--timeout "$timeout")
	[ -z "$bot" ] || args+=(--bot "$bot")
	# This session's kind, as subscribe reads it: a terminal session is woken
	# only in place (--in-place). An unread kind passes nothing, and the
	# notifier decides by the row's kind at delivery (the header).
	row=
	if command -v jq >/dev/null 2>&1; then
		row=$("${PR_SUBSCRIPTION_CLAUDE:-claude}" agents --json --all 2>/dev/null </dev/null |
			jq -r --arg s "$CLAUDE_CODE_SESSION_ID" '[.[]? | select(.sessionId == $s)] | last // empty
			 | "\((.kind // "") | if . == "" then "unknown" else . end) \(.name // "")"' 2>/dev/null) || row=
	fi
	kind_row=${row%% *}
	name=${row#* }
	[ -n "$row" ] || kind_row=unknown name=
	case $kind_row in background | unknown) ;; *) args+=(--in-place) ;; esac
	[ -z "$name" ] || args+=(--name "$name")
fi
if [ "$cmd" = subscribe ]; then
	# This session's row, by its full id (the last one if the listing repeats
	# it), as "<kind> <name>": an empty kind reads as unknown.
	command -v jq >/dev/null 2>&1 || {
		say "jq not found on PATH, so this session's kind can't be read and $what wasn't $done ($only)"
		exit 1
	}
	listing=$("${PR_SUBSCRIPTION_CLAUDE:-claude}" agents --json --all 2>/dev/null </dev/null) || {
		say "claude agents --json --all failed, so this session's kind can't be read and $what wasn't $done ($only)"
		exit 1
	}
	row=$(printf '%s' "$listing" | jq -r --arg s "$CLAUDE_CODE_SESSION_ID" \
		'[.[]? | select(.sessionId == $s)] | last // empty
		 | "\((.kind // "") | if . == "" then "unknown" else . end) \(.name // "")"' 2>/dev/null) || {
		say "claude agents --json --all printed nothing jq could read, so $what wasn't $done ($only)"
		exit 1
	}
	kind=${row%% *}
	name=${row#* }
	if [ -z "$row" ]; then
		say "this session isn't in claude agents --json --all, so $what wasn't $done ($only)"
		exit 1
	fi
	if [ "$kind" != background ]; then
		say "this session's kind is $kind, not background, so $what wasn't $done: the notifier would resume it in the background once it's closed (#312)"
		exit 0
	fi
	[ -z "$name" ] || args+=(--name "$name")
fi

notifier() { # notifier <args...>: runs it, leaving its exit code in rc and its output, on one line, in out
	out=$("$cli" "$@" 2>&1 </dev/null)
	rc=$?
	out=$(printf '%s' "$out" | tr '\n' ' ')
	out=${out% }
}

# unsubscribe drops the same session's usage watch, with its last
# subscription, under the same lock, in one call. A usage error (exit 2)
# means a notifier older than 0.7.0, which has no usage watches: a plain
# unsubscribe does it all there, and a usage command has nothing to do.
[ "$cmd" != unsubscribe ] || args+=(--with-usage-watch)
notifier "${args[@]}" ${session[@]+"${session[@]}"}
if [ "$rc" -eq 2 ] && [ "$cmd" = wait ]; then
	say "this pr-notifier doesn't hold waits (an install older than 0.8.0), so $what wasn't $done$inturn"
	exit 3
fi
if [ "$rc" -eq 2 ]; then
	case $cmd in
	usage-*)
		say "this pr-notifier has no usage watch (an install older than 0.7.0), so $what wasn't $done"
		exit 0
		;;
	unsubscribe) notifier unsubscribe "$ref" ${session[@]+"${session[@]}"} ;;
	esac
fi
if [ "$rc" -ne 0 ]; then
	say "pr-notifier $cmd${pr:+ $ref} failed (exit $rc): ${out:-no output}$inturn"
	exit 1
fi
say "${out:-pr-notifier $cmd${pr:+ $ref}: done}"
exit 0
