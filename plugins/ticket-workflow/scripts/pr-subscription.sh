#!/usr/bin/env bash
# pr-subscription.sh — subscribe this session's PR to the pr-notifier, or
# unsubscribe it, and sign this session up for the notifier's usage-limit
# reset wake, through the notifier's stable path. The skill's notifier.md
# says when START and FINISH run it, and how a woken session handles the wake.
#
#   pr-subscription.sh subscribe <pr>
#   pr-subscription.sh unsubscribe <pr> [--session <session id>]
#   pr-subscription.sh usage-watch
#   pr-subscription.sh usage-unwatch [--session <session id>]
#
# <pr> is the PR's github.com URL (https://github.com/<owner>/<repo>/pull/<n>,
# as gh pr create prints it) or <owner>/<repo>#<n>. Each acts for this
# session, whose id the notifier reads from CLAUDE_CODE_SESSION_ID. --session
# acts for another session instead, by its full id: the one a FINISH is about
# to remove the worktree of, or the one a takeover replaces (notifier.md says
# when).
#
# usage-watch (START Step 4) is a standing wish: if a usage limit cuts this
# session off, wake it once the limit resets (#367). unsubscribe drops the
# same session's usage watch too, since a session done with its PR is done
# with its issue's work; usage-unwatch drops the watch alone, for a session
# that has no PR.
#
# Being woken is a convenience, never something a step depends on, so this
# prints one line saying what happened and exits:
#
#   0  done; or skipped where there is nothing to do: a cloud session (the
#      harness's own PR events reach it), no notifier installed here, a
#      notifier too old for usage-watch, or, for subscribe and usage-watch,
#      a session that isn't a background one
#   1  the notifier ran and failed, this session has no id, or subscribe or
#      usage-watch couldn't tell whether it runs in the background; the line
#      says why. An unsubscribe that dropped the subscription but not the
#      usage watch exits 1 too, and its line says which
#   2  usage error
#
# Only a background session subscribes or signs up. The notifier resumes a
# stopped session with claude --bg --resume, so a terminal session (an
# interactive claude) would come back as a background one after its owner
# closed it. Both read this session's row from claude agents --json --all:
# its kind, the field the notifier itself checks, skipping any kind but
# background (#312 covers notifying a terminal session without resuming it),
# and its name, passed on so the notifier needn't list the sessions again.
#
# The notifier waits up to five minutes for its lock while a poll holds it, so
# a caller's timeout should allow that (twice, for unsubscribe, which runs it
# twice). It is called only at its stable path, $HOME/.local/bin/pr-notifier
# (the pr-notifier plugin's skill), never in a plugin cache, whose directory
# carries a version. PR_SUBSCRIPTION_CLI replaces that path for tests, and
# PR_SUBSCRIPTION_CLAUDE the claude binary, as owner-check.sh's OWNER_CHECK_GH
# replaces gh.
set -uo pipefail

me=pr-subscription
usage() {
	echo "usage: pr-subscription.sh subscribe <pr> | unsubscribe <pr> [--session <session id>] | usage-watch | usage-unwatch [--session <session id>]" >&2
	exit 2
}
say() { printf '%s: %s\n' "$me" "$*"; }

cmd=${1:-}
case $cmd in subscribe | unsubscribe | usage-watch | usage-unwatch) ;; *) usage ;; esac
shift
pr=
other=
while [ $# -gt 0 ]; do
	case $1 in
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
# How each line names what didn't happen: "<what> wasn't <done>".
case $cmd in
usage-watch) what="this session" done="signed up for the usage-limit reset wake" only="only a background session signs up" ;;
usage-unwatch) what="the usage watch" done=dropped only= ;;
*) what=$ref done=${cmd}d only="only a background session subscribes" ;;
esac

if [ "${CLAUDE_CODE_REMOTE:-}" = true ]; then
	say "cloud session, where the harness's own PR events wake it; not $done"
	exit 0
fi

cli=${PR_SUBSCRIPTION_CLI:-${HOME:+$HOME/.local/bin/pr-notifier}}
if [ -z "$cli" ] || [ ! -f "$cli" ] || [ ! -x "$cli" ]; then
	say "pr-notifier isn't installed here (${cli:-no HOME}), so $what wasn't $done; nothing wakes this session on it"
	exit 0
fi

session=()
if [ -n "$other" ]; then
	session=(--session "$other")
elif [ -z "${CLAUDE_CODE_SESSION_ID:-}" ]; then
	say "no session id (CLAUDE_CODE_SESSION_ID), so $what wasn't $done"
	exit 1
fi

args=("$cmd")
[ -z "$pr" ] || args+=("$ref")
if [ "$cmd" = subscribe ] || [ "$cmd" = usage-watch ]; then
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

notifier "${args[@]}" ${session[@]+"${session[@]}"}
if [ "$cmd" = usage-watch ] && [ "$rc" -eq 2 ]; then
	# A usage error from a notifier that has no usage-watch: an install older
	# than pr-notifier 0.7.0.
	say "this pr-notifier has no usage-watch (an install older than 0.7.0), so $what wasn't $done"
	exit 0
fi
if [ "$rc" -ne 0 ]; then
	say "pr-notifier $cmd${pr:+ $ref} failed (exit $rc): ${out:-no output}"
	exit 1
fi
line=${out:-pr-notifier $cmd${pr:+ $ref}: done}
if [ "$cmd" = unsubscribe ]; then
	# The same session's usage watch goes too. A notifier too old to know it
	# (exit 2) has none to drop.
	first=$line
	notifier usage-unwatch ${session[@]+"${session[@]}"}
	if [ "$rc" -eq 0 ]; then
		line="$first; ${out:-its usage watch dropped}"
	elif [ "$rc" -ne 2 ]; then
		# The subscription is gone, so the line says so first. Exit 1 all the
		# same: a watch left behind can wake a replaced session beside its
		# successor once a usage limit resets, and the caller only reports it.
		say "$first; but its usage watch wasn't dropped: pr-notifier usage-unwatch failed (exit $rc): ${out:-no output}"
		exit 1
	fi
fi
say "$line"
exit 0
