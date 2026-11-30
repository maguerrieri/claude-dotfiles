#!/usr/bin/env bash
# pr-wait.sh — wait in-turn for one PR state, and end loudly, for every wait
# START Step 8, the default profile's REVIEW_BOT and FINISH in
# skills/ticket-workflow/ tell a session to make.
#
#   pr-wait.sh ci <pr> --head <sha> [options]          every check on <sha> done
#   pr-wait.sh review <pr> --head <sha> [--bot <bot>] [--idle <dur>] [options]
#                                                      the bot's review of <sha>
#   pr-wait.sh mergeable <pr> [--head <sha>] [options] GitHub's mergeability known
#   pr-wait.sh outage-ladder                           the outage retry steps (below)
#
# Options, in any order:
#   -R [<host>/]<owner>/<repo>  the PR's repo (default: the current
#                               directory's origin, which gh fills in)
#   --timeout <dur>   give up after this long (default 30m), retries included;
#                     under the Monitor tool, whose limit is 30 minutes, pass 25m
#   --interval <dur>  time between reads (default 30s; 10s for mergeable;
#                     at least 5s, since each read is several API calls)
#   --settle <dur>    how long GitHub may take, after a push, to show <sha>
#                     as the PR's head and to register its checks (default 5m)
#   --idle <dur>      review: how long the bot may show no sign of reviewing
#                     (neither requested nor running) before the wait ends
#                     (default 5m)
#   --bot <bot>       review: the engaged bot (default copilot; see BOTS)
#   --once --state <file>
#                     one read instead of a wait (ONE READ, below)
#   --no-age          don't let the PR's own age stand in for --settle: the
#                     settle clock counts only from when this wait saw the
#                     head (for a caller that started the wait's clocks
#                     afresh, the pr-notifier after an outage)
# A <dur> is a whole number of seconds, or a number with s, m or h.
# <sha> is the full 40-character sha. mergeable without --head pins the head
# it reads first.
#
# Exit codes, so a caller never mistakes "still running" for "broken":
#   0  done and green: ci, every check passed, each status check the base
#      branch requires among them; review, the bot's review of <sha> lists
#      no findings; mergeable, MERGEABLE
#   1  done and failed: ci, a check failed (it stops at the first; the last
#      line names each with its conclusion, and action_required is a run
#      waiting for a maintainer's approval, not a fault in the code); review,
#      the review lists findings; mergeable, CONFLICTING
#   2  error: a usage error, or a read that still fails after its retries
#      (gh's error is on stderr), something to fix; never "not yet"
#   3  head moved: the PR's head moved off <sha>, has moved past it (a later
#      commit), or never showed it within --settle
#   4  timed out, with the last state seen (for ci, a check the base
#      requires that never reported is named there)
#   5  nothing to wait for: ci, no check registered on <sha> within --settle
#      of its push, and the base requires none (or GitHub won't show which
#      it requires, a warning on stderr); review, the bot couldn't
#      review <sha> ("unable"), or showed no sign of reviewing it for --idle
#      ("idle")
#   6  the PR merged or closed while it waited (the last line says which)
#   7  GitHub looks unavailable: a read kept failing with HTTP 5xx or 429, a
#      rate limit or a network error, through its retries or up to the
#      deadline. Nothing to fix here: the caller tries the same wait again
#      later, at each step of the outage ladder in turn (below), rather than
#      in a longer wait in this one
#   8  --once only: not settled yet (pending, registering, syncing, quiet or
#      computing); read again later
#
# The outage ladder: after an exit 7, the same wait is tried again 15
# minutes later, then an hour after that, then four hours after that, and an
# outage still there after the third try is reported. `pr-wait.sh
# outage-ladder` prints the three steps in seconds, and both callers read
# them from it: a session waiting in-turn, from one-shot wakes of its own
# (START Step 8), and the pr-notifier, for the waits it holds (#358), from
# its vendored copy of this file.
#
# ONE READ (--once --state <file>, #358): one read of everything the
# subcommand needs, its line, and its exit code, 8 when nothing has settled.
# The clocks the wait keeps between reads (when it began, when the PR first
# showed <sha>, when the bot went quiet) are kept in <file> instead, as epoch
# seconds, so --settle and --idle mean the same over reads made minutes
# apart by a caller that holds the wait itself (the pr-notifier's `wait`). A
# missing <file> starts a new wait. A read that fails isn't retried: exit 7
# when it looks like an outage, 2 otherwise, and a read cut off at --timeout
# (this read's budget) counts as an outage. It needs --head, since nothing
# else pins the head across reads, and every time it judges, the PR's age
# included, is the run's own clock. PR_WAIT_NOW fixes that clock (epoch
# seconds) for the tests.
#
# ci reads the head's check runs and commit statuses as github-rest.md's CI
# read classifies them, and counts a GitHub Actions check suite that hasn't
# completed as pending too, so a job that waits on another (needs:) isn't
# missed before GitHub creates it; an Actions suite with no runs counts only
# within --settle of the push. Other apps' suites are left out (a Vercel,
# Cloudflare or Claude app's sit queued with no runs for good), and so is the
# review bot's own run (copilot-pull-request-reviewer), which is `review`'s
# to wait for, and which fails whenever Copilot is out of quota, unless the
# base branch requires it (below), which makes it CI. Only the run
# from GitHub's own dynamic workflow is left out: a job a PR names the same
# counts as CI, so a failing one can't hide behind the name.
#
# ci also holds for every status check the PR's base branch requires, from
# its rulesets (rules/branches/<base>) and its classic branch protection (the
# branch's own protection field), both read with read access alone. Until a
# check run of that name (from the app the rule names, if it names one) or a
# commit status of that context reports on <sha>, the wait is pending, its
# line naming the check as "not reported yet", so a workflow GitHub never
# created ends at the timeout (4), never at green or none. On #354 and #368
# the push-triggered runs passed while the pull_request-triggered ones, main's
# required check among them, were never created (#377). Ruleset rules that
# gate a merge on required workflows or code scanning name no check to wait
# for, so ci can't vouch for them: it warns once per base that has one, and a
# session then reads the PR's merge state (pr-wait.sh mergeable, whose second
# field reads BLOCKED while a gate still holds the PR) before taking green as
# mergeable. Nor does ci ever vouch for a merge gate that isn't a check:
# required deployments, reviews or signatures, or a merge queue. The merge
# state shows those too.
#
# Output: one stdout line per state change, "<subcommand> #<pr> <sha12>:
# <state>[ <detail>]", ending with the final state, so the same call works as
# a run_in_background wait (one notification, at exit) or as a Monitor
# stream (one event per line). The final line is also the answer: for
# mergeable its detail is "<mergeable> <mergeStateStatus>" in gh's uppercase
# spelling (MERGEABLE BEHIND, say). A timeout or an error also goes to
# stderr. Each state is exactly one line: a control character in the text
# GitHub supplies (a check's name, which a PR picks itself) prints as a
# space. Even so, read the outcome from the exit code, not the line.
#
# Why a script: a hand-rolled wait loop whose check errors spins silently.
# On sprue-works/cbeams#104 one used `gh --jq --arg`, which gh rejects
# ("accepts at most 1 arg(s), received 4"), so its test was false on every
# pass, and the session waited 5.5 hours on a green, reviewed PR (#351).
# Here a read that fails is retried (PR_WAIT_ATTEMPTS tries in all, default
# 3, PR_WAIT_RETRY_DELAY seconds apart, default 5, doubling), then ends the
# wait with exit 2. A failure that reads as GitHub being briefly unavailable
# (HTTP 5xx or 429, a rate limit, a network error, or no answer at all within
# two minutes) gets PR_WAIT_TRANSIENT_ATTEMPTS tries instead (default 8, the
# delay capped at a minute: about four minutes, more when reads hang), then
# ends with exit 7, so a longer outage is the caller's to wait out.
#
# Every read is REST (gh api, and scripts/gh-rest-list.sh for lists), never
# GraphQL, and every comparison is standalone jq with --arg, never
# `gh --jq --arg`, so it runs unchanged behind the cloud proxy
# (github-rest.md). It needs gh and jq.
#
# BOTS: `review` reads the engaged bot through one function per bot,
# bot_<name> (bot_copilot below), and ci leaves out the run each one names in
# bot_runs. The function runs once per read with $pr, $sha, $repo and
# $pr_json (the PR as REST returns it) set, prints one line,
# "<state> <detail>", and returns non-zero when a read fails. <state> is:
#   pending   the bot is requested or running on <sha>
#   idle      no sign of it doing either (the wait ends after --idle)
#   clean     its review of <sha> lists no findings
#   findings  its review of <sha> lists findings, to read as REVIEW_BOT says
#   unable    it couldn't review <sha>, and no retry has been requested
# A new bot (Codex, #260) is one more function.
#
# The docs run it as `bash "${CLAUDE_TICKET_WORKFLOW_ROOT:?}/scripts/pr-wait.sh" …`,
# the same way as role-marker.sh. PR_WAIT_GH overrides the gh binary (tests).
set -uo pipefail

here=$(cd "$(dirname "$0")" && pwd)
gh_bin=${PR_WAIT_GH:-gh}
usage="usage: pr-wait.sh ci|review|mergeable <pr> [--head <sha>] [-R [<host>/]<owner>/<repo>] [--timeout <dur>] [--interval <dur>] [--settle <dur>] [--idle <dur>] [--bot <bot>] [--no-age] [--once --state <file>] | pr-wait.sh outage-ladder"

# The outage ladder (the header): seconds from one try to the next.
outage_ladder='900 3600 14400'

# Each review bot's own check run, named once: bot_<name> reads it as the
# bot's running signal, and ci leaves every one in bot_runs to `review`.
copilot_run=copilot-pull-request-reviewer
bot_runs="[\"$copilot_run\"]" # JSON
# Splits the fields one jq call prints: the unit separator, not a tab, since
# read collapses empty fields between whitespace separators.
sep=$'\x1f'

die() { # die <message>: exit 2, the message on stderr
	echo "pr-wait.sh: $*" >&2
	exit 2
}

dur() { # dur <value>: prints the duration in seconds, or fails
	[[ $1 =~ ^([0-9]+)([smh]?)$ ]] || return 1
	local n=$((10#${BASH_REMATCH[1]}))
	case ${BASH_REMATCH[2]} in
	m) n=$((n * 60)) ;;
	h) n=$((n * 3600)) ;;
	esac
	echo "$n"
}

fmt() { # fmt <seconds>: 30m, 90s
	if [ "$1" -ge 60 ] && [ $(($1 % 60)) -eq 0 ]; then echo "$(($1 / 60))m"; else echo "${1}s"; fi
}

# --- arguments -------------------------------------------------------------

if [ "${1:-}" = outage-ladder ]; then
	[ $# -eq 1 ] || die "$usage"
	echo "$outage_ladder"
	exit 0
fi
[ $# -ge 2 ] || die "$usage"
sub=$1
pr=$2
shift 2
case $sub in ci | review | mergeable) ;; *) die "$usage" ;; esac
[[ $pr =~ ^[1-9][0-9]*$ ]] || die "'$pr' is not a PR number"

sha=
repo='{owner}/{repo}'
host=
timeout=1800
interval=30
[ "$sub" = mergeable ] && interval=10
settle=300
idle=300
bot=copilot
once=
state_file=
no_age=
while [ $# -gt 0 ]; do
	if [ "$1" = --once ]; then
		once=1
		shift
		continue
	fi
	if [ "$1" = --no-age ]; then
		no_age=1
		shift
		continue
	fi
	[ $# -ge 2 ] || die "$usage"
	case $1 in
	--state) state_file=$2 ;;
	--head) sha=$2 ;;
	-R) repo=$2 ;;
	--timeout) timeout=$(dur "$2") || die "--timeout '$2' is not a duration" ;;
	--interval) interval=$(dur "$2") || die "--interval '$2' is not a duration" ;;
	--settle) settle=$(dur "$2") || die "--settle '$2' is not a duration" ;;
	--idle)
		[ "$sub" = review ] || die "--idle is for review only"
		idle=$(dur "$2") || die "--idle '$2' is not a duration"
		;;
	--bot)
		[ "$sub" = review ] || die "--bot is for review only"
		bot=$2
		;;
	*) die "$usage" ;;
	esac
	shift 2
done

if [ "$sub" != mergeable ] && [ -z "$sha" ]; then
	die "$sub needs --head <sha>, the commit to wait on"
fi
# Each read is several API calls, so a shorter interval only spends the rate
# limit. PR_WAIT_FAST lifts the floor for the tests, which script sequences
# by call rather than by time.
[ "$interval" -ge 5 ] || [ -n "${PR_WAIT_FAST:-}" ] || die "--interval must be at least 5s"
[ -z "$sha" ] || [[ $sha =~ ^[0-9a-f]{40}$ ]] || die "--head '$sha' is not a full 40-character commit sha"

if [ "$repo" != '{owner}/{repo}' ]; then
	case $repo in */*/*) host=${repo%%/*} repo=${repo#*/} ;; esac
	[[ $repo =~ ^[A-Za-z0-9-]+/[A-Za-z0-9._-]+$ ]] || die "-R '$repo' is not an <owner>/<repo>"
	[ -z "$host" ] || [[ $host =~ ^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$ ]] || die "'$host' is not a host name"
fi
if [ -n "$once" ]; then
	[ -n "$state_file" ] || die "--once needs --state <file>, where the wait's clocks are kept between reads"
	[ -n "$sha" ] || die "--once needs --head <sha>, the commit the wait's reads are pinned to"
elif [ -n "$state_file" ]; then
	die "--state is for --once only"
fi

attempts=${PR_WAIT_ATTEMPTS:-3}
transient_attempts=${PR_WAIT_TRANSIENT_ATTEMPTS:-8}
retry_delay=${PR_WAIT_RETRY_DELAY:-5}
[[ $attempts =~ ^[1-9][0-9]*$ ]] || die "PR_WAIT_ATTEMPTS '$attempts' is not a positive number"
[[ $transient_attempts =~ ^[1-9][0-9]*$ ]] || die "PR_WAIT_TRANSIENT_ATTEMPTS '$transient_attempts' is not a positive number"
[[ $retry_delay =~ ^[0-9]+$ ]] || die "PR_WAIT_RETRY_DELAY '$retry_delay' is not a whole number of seconds"

command -v jq >/dev/null 2>&1 || die "needs jq on PATH"
command -v "$gh_bin" >/dev/null 2>&1 || die "needs gh on PATH"

tmp=$(mktemp -d) || die "can't make a temp directory"
trap 'rm -rf "$tmp"' EXIT

# --- reads -----------------------------------------------------------------

# Every read runs inside $(...), a subshell, so a failed one keeps its error
# in a file for the retry decision and the final report, and shows it on
# stderr as it happens.
failed_read() { # failed_read <stderr file>
	cat "$1" >&2
	cp "$1" "$tmp/last-err"
	return 1
}

perl_bin=$(command -v perl 2>/dev/null) || perl_bin=
# perl is what cuts a read off (macOS ships it, and Debian and Ubuntu count
# it essential). Without it a read GitHub never answers isn't cut off, so
# say so rather than promise a deadline the wait can't keep.
[ -n "$perl_bin" ] ||
	echo "pr-wait.sh: no perl on PATH, so a read GitHub never answers isn't cut off, and the wait can run past --timeout" >&2
# The longest one read may take (PR_WAIT_READ_LIMIT seconds, for the tests).
read_limit=${PR_WAIT_READ_LIMIT:-120}
[[ $read_limit =~ ^[1-9][0-9]*$ ]] || die "PR_WAIT_READ_LIMIT '$read_limit' is not a positive number of seconds"
bounded() { # bounded <err file> <command...>: run it, cut off at the deadline (and after $read_limit seconds at most)
	local err=$1 left rc capped=
	shift
	left=$((timeout - (SECONDS - start)))
	[ "$left" -ge 1 ] || left=1
	if [ "$left" -gt "$read_limit" ]; then
		left=$read_limit
		capped=1
	fi
	if [ -n "$perl_bin" ]; then
		# The read runs in a process group of its own, killed whole at the
		# alarm: a child left running (gh under gh-rest-list.sh) would hold
		# the $(...) pipe open, and the caller would wait for it anyway.
		"$perl_bin" -e '
			my $t = shift;
			my $pid = fork() // die "fork: $!\n";
			if ($pid == 0) { setpgrp(0, 0); exec { $ARGV[0] } @ARGV or die "exec $ARGV[0]: $!\n"; }
			$SIG{ALRM} = sub { kill "KILL", -$pid; waitpid($pid, 0); exit 142; };
			alarm $t;
			waitpid($pid, 0);
			alarm 0;
			exit(($? & 127) ? 128 + ($? & 127) : $? >> 8);' "$left" "$@" 2>"$err"
	else
		"$@" 2>"$err"
	fi
	rc=$?
	if [ "$rc" -eq 142 ]; then
		# A read GitHub never answers is an outage like a 5xx (transient()
		# matches "got no answer"); one the wait's own deadline cut short is
		# only the deadline. With --once, --timeout is this one read's budget,
		# so a read that outlasts it is one GitHub didn't answer.
		if [ -n "$capped" ] || [ -n "$once" ]; then
			echo "pr-wait.sh: a GitHub read got no answer in ${left}s" >>"$err"
		else
			echo "pr-wait.sh: a GitHub read was cut off at the wait's deadline" >>"$err"
		fi
	fi
	return "$rc"
}

api() { # api <endpoint> [gh api args...]: one REST read, raw JSON on stdout
	# </dev/null: gh never needs stdin here.
	bounded "$tmp/err-api" "$gh_bin" api "$@" ${host:+--hostname "$host"} </dev/null || failed_read "$tmp/err-api"
}

export GH_REST_LIST_GH=$gh_bin
rest_list() { # rest_list <endpoint> [gh-rest-list.sh args...]: every item, one JSON array
	bounded "$tmp/err-list" bash "$here/gh-rest-list.sh" "$@" ${host:+--hostname "$host"} </dev/null ||
		failed_read "$tmp/err-list"
}

j() { # j <jq args...>: standalone jq; a failure (a reply of the wrong shape) is a failed read
	local why
	jq "$@" 2>"$tmp/err-jq" && return 0
	why=$(head -n 1 "$tmp/err-jq")
	printf 'pr-wait.sh: unexpected reply from GitHub: %s\n' "$why" >"$tmp/err-jq"
	failed_read "$tmp/err-jq"
}

fail() { # fail <message>: a reply that parsed but can't be used
	printf 'pr-wait.sh: %s\n' "$1" >"$tmp/err-own"
	failed_read "$tmp/err-own"
}

transient() { # did the last failed read look like GitHub being briefly unavailable?
	# gh's own words for a network it can't reach are "error connecting to
	# api.github.com" and "check your internet connection"; the Go errors
	# behind them show only with its debug output on.
	# A secondary rate limit is a 403, worded "You have exceeded a secondary
	# rate limit" now and "You have triggered an abuse detection mechanism"
	# before; without the second phrase, that 403 read as a plain one, which
	# the required-checks reads leave out (unreadable, below).
	grep -qiE 'HTTP (5[0-9][0-9]|429)|rate limit|abuse detection|timed? ?out|connection (reset|refused)|error connecting to|check your internet connection|unexpected EOF|no such host|TLS handshake|dial tcp|network is unreachable|got no answer' \
		"$tmp/last-err" 2>/dev/null
}

# --- the PR and its head ---------------------------------------------------

start=$SECONDS
# The clock the wait's own times (begun, seen_at, idle_since) are kept in:
# this run's SECONDS, or, with --once, epoch seconds, since there they
# outlive the run (ONE READ, in the header). start stays the run's own, for
# the --timeout budget.
if [ -n "$once" ]; then
	now_epoch=${PR_WAIT_NOW:-$(date +%s)}
	[[ $now_epoch =~ ^[0-9]+$ ]] || die "PR_WAIT_NOW '$now_epoch' is not epoch seconds"
	clock() { echo "$now_epoch"; }
else
	clock() { echo "$SECONDS"; }
fi
begun=$(clock)
head_seen=
seen_at=
pr_json=
age=0
state=
detail=

# Has GitHub had --settle to register the head's checks? Its clock starts
# when this wait first saw the PR show the head, not when it began, so a PR
# slow to show a push doesn't use up the checks' time. (A wait started long
# after the push still gives a run-less Actions suite the whole window,
# unless $age vouches for the push.) The push was also at least
# $age seconds ago (the PR hasn't changed since). $age is GitHub's time
# against the local clock, so trust it only past 15 more minutes, for a
# clock that runs fast. --no-age leaves $age out.
settled() {
	[ $(($(clock) - ${seen_at:-$(clock)})) -ge "$settle" ] || { [ -z "$no_age" ] && [ "$age" -ge $((settle + 900)) ]; }
}

read_pr() { # sets pr_json and age, and state/detail when the PR or its head ends this read
	local fields head pr_state rel
	pr_json=$(api "repos/$repo/pulls/$pr") || return 1
	# age: seconds since the PR last changed (a push changes it), 0 when
	# GitHub doesn't say, which only ever makes the wait longer.
	# The age is against the run's own clock: --once's PR_WAIT_NOW when set.
	fields=$(printf '%s' "$pr_json" | j -r --argjson t "${now_epoch:-null}" '($t // now) as $now
		| [(.head.sha // ""),
		(if .merged_at then "merged" else (.state // "") end),
		(if .updated_at then ([$now - (.updated_at | fromdateiso8601), 0] | max | floor) else 0 end)]
		| map(tostring) | join("\u001f")') || return 1
	IFS=$sep read -r head pr_state age <<<"$fields"
	if [ -z "$head" ] || [ -z "$pr_state" ]; then
		fail "GitHub's reply for PR #$pr has no head sha or state"
		return 1
	fi
	[ -n "$sha" ] || sha=$head # before the state check, so every line names a head
	if [ "$pr_state" != open ]; then
		state=closed
		[ "$pr_state" != merged ] || state=merged
		return 0
	fi
	if [ "$head" = "$sha" ]; then
		[ -n "$head_seen" ] || seen_at=$(clock)
		head_seen=1
		return 0
	fi
	if [ -n "$head_seen" ]; then
		state=moved detail="the head is now $head"
		return 0
	fi
	# Not seen yet: right after a push GitHub can show the old head for a
	# moment, but a head that is already past <sha> won't come back to it.
	# A compare GitHub can't answer (a sha it doesn't have yet, or at all)
	# settles nothing, so the wait goes on to --settle, as for any other. One
	# that fails like an outage (transient) is a failed read, so it gets the
	# outage's retries and exit 7 rather than running out --settle into a
	# "moved".
	if rel=$(api "repos/$repo/compare/$sha...$head" 2>/dev/null); then
		rel=$(printf '%s' "$rel" | jq -r '.status // ""' 2>/dev/null) || rel=
	elif transient; then
		cat "$tmp/last-err" >&2
		return 1
	else
		rm -f "$tmp/last-err"
		rel=
	fi
	if [ "$rel" = ahead ]; then
		state=moved detail="the head is now $head, a later commit"
	elif [ $(($(clock) - begun)) -ge "$settle" ]; then
		# Timed from this wait's start only: right after a push the PR's own
		# update time is the old head's.
		state=moved detail="the head is $head, not this one, after $(fmt "$settle")"
	else
		state=syncing detail="the PR still shows $head"
	fi
	return 0
}

# --- ci --------------------------------------------------------------------

# The check suites behind runs named as a review bot's (bot_runs) that GitHub
# itself started, written to $tmp/botsuites.json. Copilot's review runs in a
# workflow GitHub creates, with event "dynamic" and a path under dynamic/,
# which no workflow file in a repo can produce; a job a PR names the same
# runs from a workflow file, so it stays in ci like any other check. A suite
# keeps its workflow run, so each answer is read once. Suites GitHub lists
# no workflow run for yet go to $tmp/unsure.json and are asked again on the
# next poll. A token that can't read Actions (a 403 or 404) leaves the run
# counted as CI, with a warning, rather than ending the wait.
verified_bot_suites() {
	local ids id found verdict out='[]' unsure='[]'
	ids=$(j -r --argjson bots "$bot_runs" '[.[] | select(.name as $n | any($bots[]; . == $n)) | .suite | numbers] | unique | .[]' "$tmp/runs.json") ||
		return 1
	for id in $ids; do
		[[ $id =~ ^[0-9]+$ ]] || continue
		if [ ! -f "$tmp/botsuite-$id" ]; then
			if found=$(api "repos/$repo/actions/runs" -X GET -f check_suite_id="$id" -f per_page=10); then
				verdict=$(printf '%s' "$found" |
					j -r 'if any(.workflow_runs[]?; .event == "dynamic" and ((.path // "") | startswith("dynamic/"))) then "yes"
					      elif (.workflow_runs // []) == [] then "unsure" else "no" end') ||
					return 1
			elif ! transient && grep -qE 'HTTP 40[34]' "$tmp/last-err"; then
				echo "pr-wait.sh: can't read the workflow run behind check suite $id, so its $(j -rn --argjson b "$bot_runs" '$b | join(", ")') run counts as CI" >&2
				rm -f "$tmp/last-err"
				verdict=no
			else
				return 1
			fi
			[ "$verdict" = unsure ] || printf '%s' "$verdict" >"$tmp/botsuite-$id"
		else
			verdict=$(cat "$tmp/botsuite-$id")
		fi
		case $verdict in
		yes) out=$(printf '%s' "$out" | j -c --argjson i "$id" '. + [$i]') || return 1 ;;
		unsure) unsure=$(printf '%s' "$unsure" | j -c --argjson i "$id" '. + [$i]') || return 1 ;;
		esac
	done
	printf '%s' "$out" >"$tmp/botsuites.json"
	printf '%s' "$unsure" >"$tmp/unsure.json"
}

# The status checks the PR's base branch requires, as [{context, app}] in
# $tmp/required.json: its rulesets' required_status_checks rules and its
# classic branch protection's required checks, read once per base (a
# retarget reads again). Rules that gate a merge on workflows (required
# workflows, code scanning) name no check to wait for, so they only draw a
# warning, once per base. Both reads need only read
# access: classic protection's own endpoint needs admin, but the branch
# itself carries the required checks. A source GitHub won't show (a 404, or
# a 403 that isn't a rate limit) is left out with a warning, once per base,
# as before this hold existed, rather than ending the wait; any other
# failure is a failed read. An app id that isn't positive (classic
# protection's -1 for any app) is no app.
required_base=
rules_base=
unreadable() { # was the last failed read a plain 403 or 404?
	! transient && grep -qE 'HTTP 40[34]' "$tmp/last-err" && rm -f "$tmp/last-err"
}
required_checks() { # required_checks <base branch>
	local base=$1 branch_path rules branch ungated
	[ "$base" != "$required_base" ] || return 0
	# Each segment encoded on its own, so the slashes stay path separators
	# and nothing in a name (#, %, gh's {branch}) reads as anything else.
	branch_path=$(j -rn --arg b "$base" '$b | split("/") | map(@uri) | join("/")') || return 1
	# The rulesets' answer is kept once read, so a retry of the branch read
	# doesn't read them, or warn, again.
	if [ "$base" != "$rules_base" ]; then
		if rules=$(rest_list "repos/$repo/rules/branches/$branch_path"); then
			printf '%s' "$rules" | j -c '[.[] | select(.type == "required_status_checks")
				| .parameters.required_status_checks[]?
				| {context, app: (.integration_id | if type == "number" and . > 0 then . else null end)}]' \
				>"$tmp/required-rules.json" || return 1
			ungated=$(printf '%s' "$rules" | j -r '[.[] | .type | select(. == "workflows" or . == "code_scanning")] | unique | join(" and ")') ||
				return 1
			[ -z "$ungated" ] ||
				echo "pr-wait.sh: $base also has $ungated rules, which name no check ci can wait for, so ci can't vouch for them: read the PR's merge state (pr-wait.sh mergeable) before taking green as mergeable" >&2
		elif unreadable; then
			echo "pr-wait.sh: can't read the rulesets of $base, so ci doesn't wait for the checks they require" >&2
			echo '[]' >"$tmp/required-rules.json"
		else
			return 1
		fi
		rules_base=$base
	fi
	# Classic protection lists its checks twice: checks, with their app ids,
	# and contexts, the names alone (older GitHub Enterprise sends contexts
	# alone). GitHub sends the two in sync today, so taking every context
	# either one lists covers no case seen live; it only keeps a reply that
	# lists one in contexts alone from losing it.
	if branch=$(api "repos/$repo/branches/$branch_path"); then
		branch=$(printf '%s' "$branch" | j -c '.protection // {}
			| if .enabled == true and ((.required_status_checks.enforcement_level // "off") != "off")
			  then .required_status_checks
			       | [(.checks // [])[] | {context, app: (.app_id | if type == "number" and . > 0 then . else null end)}] as $checks
			       | $checks + [(.contexts // [])[] | select(. as $x | any($checks[]; .context == $x) | not) | {context: ., app: null}]
			  else [] end') || return 1
	elif grep -q 'Branch not found' "$tmp/last-err" 2>/dev/null && unreadable; then
		echo "pr-wait.sh: GitHub has no branch $base, so ci reads no branch protection for it" >&2
		branch='[]'
	elif unreadable; then
		echo "pr-wait.sh: can't read the branch protection of $base, so ci doesn't wait for the checks it requires" >&2
		branch='[]'
	else
		return 1
	fi
	printf '%s\n' "$branch" | j -cs --slurpfile r "$tmp/required-rules.json" '$r[0] + .[0] | unique' >"$tmp/required.json" || return 1
	required_base=$base
}

poll_ci() {
	local runs suites statuses summary fresh base
	base=$(printf '%s' "$pr_json" | j -r '.base.ref // ""') || return 1
	if [ -z "$base" ]; then
		fail "GitHub's reply for PR #$pr has no base branch"
		return 1
	fi
	required_checks "$base" || return 1
	# Each list goes to jq as a file (--slurpfile), never an argument: Linux
	# caps one argument at 128 KB, which a head's check runs can pass. Only
	# the fields used are kept, since a check run's output can be large.
	runs=$(rest_list "repos/$repo/commits/$sha/check-runs" --key check_runs) || return 1
	printf '%s' "$runs" | j -c 'map({name, status, conclusion, suite: .check_suite.id, app: .app.id})' >"$tmp/runs.json" || return 1
	suites=$(rest_list "repos/$repo/commits/$sha/check-suites" --key check_suites) || return 1
	printf '%s' "$suites" | j -c 'map(select(.app.slug == "github-actions") | {id, status})' >"$tmp/suites.json" || return 1
	# Every page: a failing context past the first 100 would otherwise read
	# as green.
	statuses=$(rest_list "repos/$repo/commits/$sha/status" --key statuses) || return 1
	printf '%s' "$statuses" | j -c 'map({context, state})' >"$tmp/statuses.json" || return 1
	verified_bot_suites || return 1
	# Classified as github-rest.md's CI read and gh pr checks do: a stale
	# conclusion is pending, these conclusions fail, the rest pass.
	# An unfinished Actions suite with runs is a workflow with jobs still to
	# start (needs:). One with no runs yet counts only until the push has
	# settled, since GitHub can leave such a suite queued for good. So does a
	# bot-named run whose suite GitHub lists no workflow run for yet (unsure),
	# which then counts as CI.
	# A check the base requires that hasn't reported on the head (missing) is
	# pending however long it takes, so a workflow GitHub never created can't
	# read as green or as none: the wait ends at its timeout instead, naming
	# it. A check run reports one by its name and, where the rule names an
	# app, that app; a commit status by its context alone, since REST doesn't
	# say which app posted a status. A bot's own run that the base requires
	# is CI like any other, since GitHub's merge gate waits for it.
	fresh=true
	! settled || fresh=false
	summary=$(j -rn --slurpfile R "$tmp/runs.json" --slurpfile S "$tmp/suites.json" --slurpfile T "$tmp/statuses.json" \
		--slurpfile V "$tmp/botsuites.json" --slurpfile U "$tmp/unsure.json" --slurpfile Q "$tmp/required.json" \
		--argjson bots "$bot_runs" --argjson fresh "$fresh" '
		def failed: test("^(failure|cancelled|timed_out|action_required|startup_failure)$");
		def required: . as $r | any($Q[0][]; .context == $r.name and (.app == null or .app == $r.app));
		def isbot: . as $r | any($bots[]; . == $r.name) and any($V[0][]; . == $r.suite) and (required | not);
		def unsure: . as $r | $fresh and any($bots[]; . == $r.name) and any($U[0][]; . == $r.suite);
		$R[0] as $runs | $S[0] as $suites | $T[0] as $st
		| ([$Q[0][] | . as $q
		    | select((any($runs[]; .name == $q.context and ($q.app == null or .app == $q.app))
		              or any($st[]; .context == $q.context)) | not)
		    | .context] | unique
		   | if length > 0 then ["required check(s) not reported yet: \(join(", "))"] else [] end) as $missing
		| [$runs[] | select(isbot | not)] as $mine
		| ([$runs[] | select(isbot) | .suite] - [$mine[] | .suite]) as $botsuites
		| ([$mine[] | {name, suite, s: (if unsure or .status != "completed" or .conclusion == "stale" then "pending"
		                       elif ((.conclusion // "") | failed) then .conclusion else "pass" end)}]
		 + [$st[] | {name: .context, suite: null, s: (if .state == "pending" then "pending"
		                       elif ((.state // "") | test("^(failure|error)$")) then .state else "pass" end)}]) as $c
		| ($c | map(select(.s == "pending"))) as $p
		| ($c | map(select(.s != "pending" and .s != "pass")) | map("\(.name) (\(.s))")) as $f
		| [$suites[] | select(.status != "completed") | .id as $i
		   | select((any($botsuites[]; . == $i) or any($p[]; .suite == $i)) | not)
		   | select($fresh or any($mine[]; .suite == $i))] as $waiting
		| if ($f | length) > 0 then "failed \($f | join(", "))"
		  elif ($p | length) > 0 or ($waiting | length) > 0 then
		    "pending " + ([if ($p | length) > 0 then "\($p | length) of \($c | length) running: \($p | map(.name) | join(", "))" else empty end,
		                   if ($waiting | length) > 0 then "\($waiting | length) GitHub Actions workflow run(s) with jobs still to start" else empty end]
		                  + $missing | join("; "))
		  elif ($missing | length) > 0 then
		    "pending " + $missing[0] + (if ($c | length) > 0 then " (\($c | length) passed so far)" else "" end)
		  elif ($c | length) == 0 then "none"
		  else "green \($c | length) passed" end') || return 1
	state=${summary%% *}
	detail=${summary#"$state"}
	detail=${detail# }
	if [ "$state" = none ]; then
		# Checks register within --settle of the push.
		if [ "$fresh" = false ]; then
			detail="no check registered within $(fmt "$settle") of the push"
		else
			state=registering detail="no checks reported yet"
		fi
	fi
	return 0
}

# --- review ----------------------------------------------------------------

# Copilot: its reviews are by copilot-pull-request-reviewer[bot]; a request
# shows as Copilot in requested_reviewers and the timeline, and a run as a
# copilot-pull-request-reviewer check run on the head (REVIEW_BOT's detect
# step). Its review body's shapes are REVIEW_BOT's.
bot_copilot() {
	local reviews newest id at unable verdict sections comments pending runs retried
	# Pending first: a re-request on a head Copilot already reviewed is a
	# newer review on its way, which an earlier verdict must not stand in for.
	pending=$(printf '%s' "$pr_json" | j -r '[.requested_reviewers[]?.login] | any(test("^(Copilot|copilot-pull-request-reviewer(\\[bot\\])?)$"))') ||
		return 1
	if [ "$pending" = false ]; then
		runs=$(rest_list "repos/$repo/commits/$sha/check-runs" --key check_runs) || return 1
		pending=$(printf '%s' "$runs" | j -r --arg run "$copilot_run" 'any(.[]; .name == $run and .status != "completed")') || return 1
	fi
	if [ "$pending" = true ]; then
		echo "pending requested or running"
		return 0
	fi
	reviews=$(rest_list "repos/$repo/pulls/$pr/reviews") || return 1
	# The newest review of this head, as id, time, unable, verdict, and the
	# sum of its body sections' counts (Suppressed comments, Previously
	# missed, Open), split by $sep.
	newest=$(printf '%s' "$reviews" | j -r --arg sha "$sha" '
		[.[] | select(.user.login == "copilot-pull-request-reviewer[bot]" and .commit_id == $sha)]
		| sort_by(.submitted_at) | last // empty
		| (.body // "") as $b
		| [.id, .submitted_at,
		   ($b | test("^\\s*(<!--[^>]*-->\\s*)?(## Copilot review overview\\s*)?Copilot was unable to review")),
		   ((first($b | capture("###[ \\t]+(?<v>(🟢|🟡|🔵)[^\\n]*)")) // {v: ""}).v | gsub("[[:cntrl:]]"; " ")),
		   ([$b | scan("(Suppressed comments|Previously missed|Open) \\(([0-9]+)\\)") | .[1] | tonumber] | add // 0)]
		| map(tostring) | join("\u001f")') || return 1
	[ -z "$newest" ] || IFS=$sep read -r id at unable verdict sections <<<"$newest"
	if [ -n "$newest" ] && [ "$unable" = false ]; then
		comments=$(rest_list "repos/$repo/pulls/$pr/reviews/$id/comments") || return 1
		comments=$(printf '%s' "$comments" | j length) || return 1
		# Clean only when nothing could need an answer: a green verdict, no
		# comment of its own, and no counted body section. Anything else goes
		# back to the caller, to read as REVIEW_BOT says.
		case $verdict in
		"🟢"*)
			if [ "$comments" -eq 0 ] && [ "$sections" -eq 0 ]; then
				echo "clean review $id: ${verdict#* }"
				return 0
			fi
			;;
		esac
		echo "findings review $id: ${verdict:+${verdict#* }, }$comments comments, body sections counting $sections"
		return 0
	fi
	if [ -n "$newest" ]; then
		# An unable body is not a review, and REVIEW_BOT retries it once: report
		# it, unless a request for Copilot came after it (under either of its
		# logins, as the pending check reads them). A retry found once stays
		# found, so the timeline isn't read again on every pass.
		if [ -f "$tmp/retried-$id" ]; then
			retried=true
		else
			retried=$(rest_list "repos/$repo/issues/$pr/timeline") || return 1
			retried=$(printf '%s' "$retried" | j -r --arg at "$at" '
				any(.[]; .event == "review_requested"
				         and ((.requested_reviewer.login // "") | test("^(Copilot|copilot-pull-request-reviewer(\\[bot\\])?)$"))
				         and (.created_at // "") > $at)') || return 1
			[ "$retried" = false ] || : >"$tmp/retried-$id"
		fi
		if [ "$retried" = false ]; then
			echo "unable review $id: Copilot was unable to review this head"
		else
			echo "idle a retry was requested after unable review $id, and nothing is pending"
		fi
		return 0
	fi
	echo "idle Copilot is neither requested nor running"
	return 0
}

bot_fn=bot_${bot//-/_}
if ! [[ $bot =~ ^[a-z0-9-]+$ ]] || ! declare -F "$bot_fn" >/dev/null; then
	die "no bot check for '$bot' (known: $(declare -F | sed -n 's/^declare -f bot_//p' | tr _ - | paste -sd , - | sed 's/,/, /g'))"
fi

idle_since=
poll_review() {
	local out
	out=$("$bot_fn") || return 1
	state=${out%% *}
	detail=${out#"$state"}
	detail=${detail# }
	case $state in
	pending) idle_since= ;;
	idle)
		[ -n "$idle_since" ] || idle_since=$(clock)
		if [ $(($(clock) - idle_since)) -lt "$idle" ]; then
			state=quiet detail="$detail; waiting up to $(fmt "$idle") for $bot to start"
		else
			detail="$detail, for $(fmt "$idle")"
		fi
		;;
	clean | findings | unable) ;;
	*)
		fail "$bot_fn printed '$out', which isn't one of its states"
		return 1
		;;
	esac
	return 0
}

# --- mergeable -------------------------------------------------------------

poll_mergeable() {
	local m
	m=$(printf '%s' "$pr_json" | j -r '
		(if .mergeable == true then "MERGEABLE" elif .mergeable == false then "CONFLICTING" else "UNKNOWN" end)
		+ " " + ((.mergeable_state // "unknown") | ascii_upcase)') || return 1
	case $m in
	UNKNOWN* | *" UNKNOWN") state=computing detail=$m ;;
	MERGEABLE*) state=mergeable detail=$m ;;
	*) state=conflicting detail=$m ;;
	esac
	return 0
}

# --- the wait --------------------------------------------------------------

poll() { # one read of everything the subcommand needs
	state= detail=
	read_pr || return 1
	[ -z "$state" ] || return 0 # merged, closed, moved, or still syncing
	"poll_$sub"
}

emit() { # a read that fails before the head is known prints "-" in its place
	local shown=${sha:0:12} said
	# The detail carries text from GitHub (check names, status contexts, a
	# review's verdict, gh's error), and a PR names its own checks. A newline
	# there would split the state line in two, and a caller reading the last
	# line would read the wrong state (#380's notifier read "green" for a
	# failed check), so every control character becomes a space. tr works on
	# bytes, which never cuts a UTF-8 character: its bytes are all 0x80 and up.
	said=$(printf '%s%s' "$state" "${detail:+ $detail}" | LC_ALL=C tr '\000-\037\177' ' ')
	printf '%s #%s %s: %s\n' "$sub" "$pr" "${shown:--}" "$said"
}

remaining() { echo $((timeout - (SECONDS - start))); }

timed_out() { # timed_out <what was last seen>: exit 4
	state=timeout detail="after $(fmt "$timeout"); last: $1"
	emit
	emit >&2
	exit 4
}

unavailable() { # unavailable <what failed>: exit 7, GitHub looks unavailable
	state=unavailable detail="GitHub looks unavailable ($1); try again later"
	emit
	emit >&2
	exit 7
}

# --once: the wait's clocks come from --state and go back to it (ONE READ, in
# the header). A file that isn't a wait's state is an error, never a new wait.
if [ -n "$once" ] && [ -s "$state_file" ]; then
	clocks=$(jq -r 'if type == "object" then [.start, .seen_at, .idle_since] | map(if . == null then "" else tostring end) | join("\u001f")
		else error("not an object") end' "$state_file" 2>/dev/null) || die "--state '$state_file' isn't a wait's state"
	IFS=$sep read -r s_start s_seen s_idle <<<"$clocks"
	for v in "$s_start" "$s_seen" "$s_idle"; do
		[ -z "$v" ] || [[ $v =~ ^[0-9]+$ ]] || die "--state '$state_file' isn't a wait's state"
	done
	[ -n "$s_start" ] || die "--state '$state_file' isn't a wait's state"
	begun=$s_start
	if [ -n "$s_seen" ]; then
		seen_at=$s_seen
		head_seen=1
	fi
	idle_since=$s_idle
fi

save_state() {
	[ -n "$once" ] || return 0
	jq -n --argjson b "$begun" --arg s "${seen_at:-}" --arg i "${idle_since:-}" \
		'{start: $b, seen_at: (if $s == "" then null else ($s | tonumber) end), idle_since: (if $i == "" then null else ($i | tonumber) end)}' \
		>"$state_file.new.$$" 2>/dev/null && mv -f "$state_file.new.$$" "$state_file" || {
		rm -f "$state_file.new.$$"
		die "can't write --state '$state_file'"
	}
}

if [ -n "$once" ]; then
	rm -f "$tmp/last-err"
	if ! poll; then
		err=$(head -n 1 "$tmp/last-err" 2>/dev/null)
		save_state
		if transient; then
			state=unavailable detail="GitHub looks unavailable ($err)"
			emit
			exit 7
		fi
		state=error detail="a read failed: $err"
		emit
		emit >&2
		exit 2
	fi
	save_state
	emit
	case $state in
	green | clean | mergeable) exit 0 ;;
	failed | findings | conflicting) exit 1 ;;
	moved) exit 3 ;;
	none | idle | unable) exit 5 ;;
	merged | closed) exit 6 ;;
	esac
	exit 8
fi

# The wait keeps to its own deadline, retries included, so a caller's outer
# limit set a little past --timeout (Monitor's, say) always sees its last line.
last=
while :; do
	attempt=1
	delay=$retry_delay
	rm -f "$tmp/last-err"
	until poll; do
		budget=$attempts
		outage=
		if transient; then
			budget=$transient_attempts
			outage=1
		fi
		err=$(head -n 1 "$tmp/last-err" 2>/dev/null)
		if [ "$attempt" -ge "$budget" ]; then
			[ -z "$outage" ] || unavailable "a read failed $attempt times in a row: $err"
			state=error detail="a read failed $attempt times in a row: $err"
			emit
			emit >&2
			exit 2
		fi
		if [ "$(remaining)" -le "$delay" ]; then
			[ -z "$outage" ] || unavailable "a read still failing at the $(fmt "$timeout") deadline: $err"
			# A read the deadline itself cut short says nothing new: report
			# the last state seen instead.
			# (bounded appends its note after anything gh wrote first.)
			if [ -n "$last" ] && grep -q "cut off at the wait's deadline" "$tmp/last-err" 2>/dev/null; then
				timed_out "${last#*: }"
			fi
			timed_out "a read failing: $err"
		fi
		echo "pr-wait.sh: read failed (try $attempt of $budget); retrying in ${delay}s" >&2
		sleep "$delay"
		attempt=$((attempt + 1))
		delay=$((delay * 2))
		[ "$delay" -le 60 ] || delay=60
	done
	line=$(emit)
	[ "$line" = "$last" ] || printf '%s\n' "$line"
	last=$line
	case $state in
	green | clean | mergeable) exit 0 ;;
	failed | findings | conflicting) exit 1 ;;
	moved) exit 3 ;;
	none | idle | unable) exit 5 ;;
	merged | closed) exit 6 ;;
	esac
	left=$(remaining)
	[ "$left" -gt 0 ] || timed_out "${last#*: }"
	if [ "$left" -lt "$interval" ]; then sleep "$left"; else sleep "$interval"; fi
done
