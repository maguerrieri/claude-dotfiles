#!/usr/bin/env bash
# Tests for scripts/pr-wait.sh, the in-turn wait for CI, the review bot and
# mergeability: every exit path of each subcommand, with gh replaced by a
# stub that serves fixtures by endpoint. A fixture named <key>.<n> answers
# the n-th call to that endpoint and <key> every other call, so a test can
# script a sequence (pending, then green). The key is the endpoint after
# repos/o/r/, with / turned into _ (pulls_7, commits_<sha>_check-runs). A
# read with no fixture gets GitHub's answer for a repo with nothing set up
# where it has one: check-suites an empty list, a branch's rules
# (rules_branches_<base>) no rules, and the branch itself (branches_<base>)
# no classic protection. Any other endpoint without one gets a 404.
#
#   bash plugins/ticket-workflow/tests/test-pr-wait.sh
#
# The case #351 is about, a check that errors on every call, must end with
# exit 2 within the retry budget rather than wait.
set -u

here=$(cd "$(dirname "$0")" && pwd)
plugin=$(cd "$here/.." && pwd)
script="$plugin/scripts/pr-wait.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
. "$here/lib.sh"

cat >"$tmp/gh" <<'STUB_EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$STUB_DIR/calls"
[ -z "${STUB_WARN:-}" ] || echo "$STUB_WARN" >&2 # gh warning before the read
# A read that stalls: every call, or from call STUB_SLEEP_FROM on.
if [ -n "${STUB_SLEEP:-}" ] && [ "$(wc -l <"$STUB_DIR/calls")" -ge "${STUB_SLEEP_FROM:-0}" ]; then sleep "$STUB_SLEEP"; fi
if [ -n "${STUB_FAIL:-}" ]; then
	echo "$STUB_FAIL" >&2
	exit 1
fi
[ "${1:-}" = api ] || { echo "stub gh: only api is stubbed: $*" >&2; exit 1; }
shift
endpoint=
page=1
suite=
while [ $# -gt 0 ]; do
	case $1 in
	-f)
		case ${2:-} in
		page=*) page=${2#page=} ;;
		check_suite_id=*) suite=${2#check_suite_id=} ;;
		esac
		shift 2
		;;
	-X | -F | --hostname | --jq) shift 2 ;;
	*) [ -n "$endpoint" ] || endpoint=$1; shift ;;
	esac
done
key=$(printf '%s' "${endpoint#repos/o/r/}" | tr / _)
[ "$page" = 1 ] || key=$key.p$page # page 2 of a list is the fixture <key>.p2
[ -z "$suite" ] || key=$key.s$suite # a suite's workflow runs are actions_runs.s<id>
n=$(($(cat "$STUB_DIR/n-$key" 2>/dev/null || echo 0) + 1))
echo "$n" >"$STUB_DIR/n-$key"
if [ "${STUB_FAIL_ONCE:-}" = "$key" ] && [ "$n" = 1 ]; then
	echo 'HTTP 502: Bad Gateway' >&2
	exit 1
fi
if [ "${STUB_FAIL_KEY:-}" = "$key" ]; then # every call to one endpoint fails like an outage
	echo 'HTTP 502: Bad Gateway' >&2
	exit 1
fi
if [ "${STUB_ERR_KEY:-}" = "$key" ]; then # every call to one endpoint fails with $STUB_ERR
	echo "$STUB_ERR" >&2
	exit 1
fi
for f in "$STUB_DIR/$key.$n" "$STUB_DIR/$key"; do
	if [ -f "$f" ]; then
		cat "$f"
		exit 0
	fi
done
case $key in
*_check-suites) echo '{"total_count":0,"check_suites":[]}'; exit 0 ;;
rules_branches_*) echo '[]'; exit 0 ;;
branches_*) echo '{"protection":{"enabled":false,"required_status_checks":{"enforcement_level":"off","contexts":[],"checks":[]}}}'; exit 0 ;;
esac
echo "gh: Not Found (HTTP 404) $endpoint" >&2
exit 1
STUB_EOF
chmod +x "$tmp/gh"

A=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
B=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
stub=$tmp/stub
long_ago=2020-01-01T00:00:00Z

reset() { rm -rf "$stub" && mkdir -p "$stub"; }
fx() { printf '%s\n' "$2" >"$stub/$1"; } # fx <key> <json>

pr() { # pr <head> [requested login] [mergeable] [mergeable_state] [state] [merged_at] [updated_at]: a PR as REST returns it, based on $base (main)
	local requested= updated=
	[ -z "${2:-}" ] || requested="{\"login\":\"$2\"}"
	[ -z "${7:-}" ] || updated=",\"updated_at\":\"$7\""
	printf '{"number":7,"state":"%s","merged_at":%s,"head":{"sha":"%s"},"base":{"ref":"%s"},"requested_reviewers":[%s],"mergeable":%s,"mergeable_state":"%s"%s}' \
		"${5:-open}" "${6:-null}" "$1" "${base:-main}" "$requested" "${3:-null}" "${4:-unknown}" "$updated"
}
runs() { # runs <name:status:conclusion[:suite[:app]]>...: a check-runs reply (suite 1, and GitHub Actions' app id 15368, by default)
	local out= r name status conclusion suite app
	for r in "$@"; do
		IFS=: read -r name status conclusion suite app <<<"$r"
		[ -n "$conclusion" ] && conclusion="\"$conclusion\"" || conclusion=null
		out="$out${out:+,}{\"name\":\"$name\",\"status\":\"$status\",\"conclusion\":$conclusion,\"check_suite\":{\"id\":${suite:-1}},\"app\":{\"id\":${app:-15368}},\"output\":{\"text\":\"long\"}}"
	done
	printf '{"total_count":%s,"check_runs":[%s]}' "$#" "$out"
}
rules() { # rules <context[:integration_id]>...: a branch's rules, one required_status_checks rule among others
	local out= r
	for r in "$@"; do
		case $r in
		*:*) out="$out${out:+,}{\"context\":\"${r%:*}\",\"integration_id\":${r##*:}}" ;;
		*) out="$out${out:+,}{\"context\":\"$r\"}" ;;
		esac
	done
	printf '[{"type":"deletion"},{"type":"required_status_checks","parameters":{"strict_required_status_checks_policy":true,"required_status_checks":[%s]}}]' "$out"
}
classic() { # classic <enforcement_level> <context[:app_id]>...: a branch whose classic protection requires these checks
	local level=$1 out= r
	shift
	for r in "$@"; do
		case $r in
		*:*) out="$out${out:+,}{\"context\":\"${r%:*}\",\"app_id\":${r##*:}}" ;;
		*) out="$out${out:+,}{\"context\":\"$r\",\"app_id\":null}" ;;
		esac
	done
	printf '{"name":"main","protected":true,"protection":{"enabled":true,"required_status_checks":{"enforcement_level":"%s","checks":[%s]}}}' "$level" "$out"
}
suites() { # suites <app:id:status[:conclusion]>...: a check-suites reply
	local out= s app id status conclusion
	for s in "$@"; do
		IFS=: read -r app id status conclusion <<<"$s"
		[ -n "$conclusion" ] && conclusion="\"$conclusion\"" || conclusion=null
		out="$out${out:+,}{\"id\":$id,\"app\":{\"slug\":\"$app\"},\"status\":\"$status\",\"conclusion\":$conclusion,\"latest_check_runs_count\":0}"
	done
	printf '{"total_count":%s,"check_suites":[%s]}' "$#" "$out"
}
statuses() { # statuses <context:state>...: a combined-status reply (its .state reads pending with none)
	local out= s
	for s in "$@"; do out="$out${out:+,}{\"context\":\"${s%%:*}\",\"state\":\"${s#*:}\"}"; done
	printf '{"state":"pending","statuses":[%s]}' "$out"
}
review() { # review <id> <commit> <submitted_at> <body>: one Copilot review
	jq -cn --argjson id "$1" --arg c "$2" --arg at "$3" --arg b "$4" \
		'{id: $id, user: {login: "copilot-pull-request-reviewer[bot]"}, commit_id: $c, submitted_at: $at, state: "COMMENTED", body: $b}'
}

run() { # run <args...>: "<last stdout line>|exit <n>"; every stdout line is kept in $tmp/out
	local code
	: >"$stub/calls"
	rm -f "$stub"/n-* # each run starts its fixture sequences at call 1
	PR_WAIT_GH="$tmp/gh" STUB_DIR="$stub" PR_WAIT_RETRY_DELAY=${PR_WAIT_RETRY_DELAY:-0} PR_WAIT_FAST=${PR_WAIT_FAST-1} \
		bash "$script" "$@" -R o/r >"$tmp/out" 2>"$tmp/err"
	code=$?
	printf '%s|exit %s' "$(tail -n 1 "$tmp/out")" "$code"
}
lines() { wc -l <"$tmp/out" | tr -d ' '; }
calls() { grep -c "${1:-}" "$stub/calls" | tr -d ' '; }

# --- ci ----------------------------------------------------------------------

reset
fx pulls_7 "$(pr "$A")"
fx "commits_${A}_check-runs" "$(runs hooks:completed:success test:completed:skipped)"
fx "commits_${A}_status" "$(statuses)"
record "ci #7 aaaaaaaaaaaa: green 2 passed|exit 0" 'ci: every check passed' "$(run ci 7 --head "$A" --interval 0)"
record 1 'ci: one line for one state' "$(lines)"

fx "commits_${A}_check-runs" "$(runs hooks:completed:success lint:completed:failure test:in_progress:)"
record "ci #7 aaaaaaaaaaaa: failed lint (failure)|exit 1" 'ci: a failed check ends the wait at once' "$(run ci 7 --head "$A" --interval 0)"

fx "commits_${A}_check-runs" "$(runs hooks:completed:success)"
fx "commits_${A}_status" "$(statuses deploy:error)"
record "ci #7 aaaaaaaaaaaa: failed deploy (error)|exit 1" 'ci: a failed commit status fails it too' "$(run ci 7 --head "$A" --interval 0)"

# Statuses past the first 100 count too.
hundred=
for i in $(seq 1 100); do hundred="$hundred ctx$i:success"; done
# shellcheck disable=SC2086 # one argument per status
fx "commits_${A}_status" "$(statuses $hundred)"
fx "commits_${A}_status.p2" "$(statuses late:failure)"
record "ci #7 aaaaaaaaaaaa: failed late (failure)|exit 1" 'ci: a failed status on the second page of statuses' "$(run ci 7 --head "$A" --interval 0)"
rm "$stub/commits_${A}_status.p2"

reset
fx pulls_7 "$(pr "$A")"
fx "commits_${A}_check-runs.1" "$(runs)"
fx "commits_${A}_check-runs.2" "$(runs hooks:queued:)"
fx "commits_${A}_check-runs.3" "$(runs hooks:completed:stale)"
fx "commits_${A}_check-runs" "$(runs hooks:completed:success)"
fx "commits_${A}_status.1" "$(statuses)"
fx "commits_${A}_status.2" "$(statuses deploy:pending)"
fx "commits_${A}_status" "$(statuses deploy:success)"
record "ci #7 aaaaaaaaaaaa: green 2 passed|exit 0" 'ci: no checks yet, then pending, then green' "$(run ci 7 --head "$A" --interval 0)"
record "ci #7 aaaaaaaaaaaa: registering no checks reported yet" 'ci: the first line waits for checks to register' "$(head -n 1 "$tmp/out")"
record "ci #7 aaaaaaaaaaaa: pending 2 of 2 running: hooks, deploy" 'ci: a queued run and a pending status are pending' "$(sed -n 2p "$tmp/out")"
record "ci #7 aaaaaaaaaaaa: pending 1 of 2 running: hooks" 'ci: a stale conclusion is pending' "$(sed -n 3p "$tmp/out")"
record 4 'ci: one line per state change' "$(lines)"

reset
fx pulls_7 "$(pr "$A")"
fx "commits_${A}_check-runs" "$(runs)"
fx "commits_${A}_status" "$(statuses)"
fx "commits_${A}_check-suites" "$(suites vercel:5:queued claude:6:queued)"
record "ci #7 aaaaaaaaaaaa: none no check registered within 1s of the push|exit 5" \
	"ci: no check ever registers (an empty combined status reads pending, and other apps' suites sit queued)" \
	"$(run ci 7 --head "$A" --interval 1s --settle 1s)"
fx pulls_7 "$(pr "$A" '' null unknown open null "$long_ago")"
record "ci #7 aaaaaaaaaaaa: none no check registered within 5m of the push|exit 5" \
	"ci: a PR that hasn't changed in --settle has nothing left to register" "$(run ci 7 --head "$A" --interval 1s)"
record 1 'ci: so it answers at once' "$(lines)"

# Check suites: a GitHub Actions workflow run whose jobs aren't all created
# yet (needs:) is pending, however its created runs read.
reset
fx pulls_7 "$(pr "$A")"
fx "commits_${A}_check-runs.1" "$(runs build:completed:success:1)"
fx "commits_${A}_check-runs" "$(runs build:completed:success:1 deploy:completed:success:1)"
fx "commits_${A}_check-suites.1" "$(suites github-actions:1:in_progress vercel:5:queued)"
fx "commits_${A}_check-suites" "$(suites github-actions:1:completed vercel:5:queued)"
fx "commits_${A}_status" "$(statuses)"
record "ci #7 aaaaaaaaaaaa: green 2 passed|exit 0" 'ci: a workflow with jobs still to start, then done' "$(run ci 7 --head "$A" --interval 0)"
record "ci #7 aaaaaaaaaaaa: pending 1 GitHub Actions workflow run(s) with jobs still to start" \
	'ci: its unfinished suite is pending, though every run so far passed' "$(head -n 1 "$tmp/out")"
fx "commits_${A}_check-runs.1" "$(runs)"
fx "commits_${A}_check-suites.1" "$(suites github-actions:2:queued)"
record "ci #7 aaaaaaaaaaaa: pending 1 GitHub Actions workflow run(s) with jobs still to start" \
	'ci: a queued suite with no runs is pending, not registering' "$(run ci 7 --head "$A" --interval 0 >/dev/null; head -n 1 "$tmp/out")"
# ...but only within --settle of the push: GitHub can leave one queued for good.
rm "$stub/commits_${A}_check-runs.1" "$stub/commits_${A}_check-suites.1"
fx "commits_${A}_check-suites" "$(suites github-actions:1:completed github-actions:2:queued)"
fx pulls_7 "$(pr "$A" '' null unknown open null "$long_ago")"
record "ci #7 aaaaaaaaaaaa: green 2 passed|exit 0" 'ci: a stray queued Actions suite with no runs, long after the push' "$(run ci 7 --head "$A" --interval 0)"
fx pulls_7 "$(pr "$A")"
record "ci #7 aaaaaaaaaaaa: green 2 passed|exit 0" 'ci: or once this wait has run past --settle' "$(run ci 7 --head "$A" --interval 1s --settle 1s)"

# The review bot's run is review's to wait for, not ci's, but only the one
# from GitHub's own dynamic workflow (as on #352: event dynamic, path
# dynamic/agents/copilot-pull-request-reviewer; it fails when Copilot is out
# of quota). A job a PR names the same is CI like any other.
reset
fx pulls_7 "$(pr "$A")"
fx "commits_${A}_check-runs" "$(runs hooks:completed:success:1 copilot-pull-request-reviewer:in_progress::9)"
fx "commits_${A}_check-suites" "$(suites github-actions:1:completed github-actions:9:in_progress)"
fx "commits_${A}_status" "$(statuses)"
fx actions_runs.s9 '{"total_count":1,"workflow_runs":[{"event":"dynamic","path":"dynamic/agents/copilot-pull-request-reviewer"}]}'
fx actions_runs.s1 '{"total_count":1,"workflow_runs":[{"event":"pull_request","path":".github/workflows/ci.yml"}]}'
record "ci #7 aaaaaaaaaaaa: green 1 passed|exit 0" "ci: leaves out Copilot's run and its suite" "$(run ci 7 --head "$A" --interval 0)"
fx "commits_${A}_check-runs" "$(runs hooks:completed:success:1 copilot-pull-request-reviewer:completed:failure:9)"
record "ci #7 aaaaaaaaaaaa: green 1 passed|exit 0" "ci: and Copilot's run failing isn't a CI failure" "$(run ci 7 --head "$A" --interval 0)"
fx "commits_${A}_check-suites" "$(suites github-actions:1:completed:success github-actions:9:completed:failure)"
record "ci #7 aaaaaaaaaaaa: green 1 passed|exit 0" "ci: nor is its suite's failure" "$(run ci 7 --head "$A" --interval 0)"
fx "commits_${A}_check-runs" "$(runs)"
fx "commits_${A}_check-suites" "$(suites github-actions:5:completed:skipped)"
record "ci #7 aaaaaaaaaaaa: none no check registered within 0s of the push|exit 5" \
	"ci: a completed Actions suite with no runs is no check" "$(run ci 7 --head "$A" --interval 0 --settle 0)"
fx "commits_${A}_check-runs" "$(runs hooks:completed:success:1 copilot-pull-request-reviewer:completed:failure:9)"
fx "commits_${A}_check-suites" "$(suites github-actions:1:completed github-actions:9:in_progress)"
fx "commits_${A}_check-runs.1" "$(runs hooks:in_progress::1 copilot-pull-request-reviewer:completed:failure:9)"
record "2 polls, 1 suite read" 'ci: each suite is checked once, not on every poll' \
	"$(run ci 7 --head "$A" --interval 0 >/dev/null; echo "$(lines) polls, $(calls actions/runs) suite read")"
rm "$stub/commits_${A}_check-runs.1"
fx "commits_${A}_check-runs" "$(runs hooks:completed:success:1 copilot-pull-request-reviewer:completed:failure:1)"
fx "commits_${A}_check-suites" "$(suites github-actions:1:completed)"
record "ci #7 aaaaaaaaaaaa: failed copilot-pull-request-reviewer (failure)|exit 1" \
	"ci: a job a PR's own workflow names like Copilot's run can't hide a failure" "$(run ci 7 --head "$A" --interval 0)"
fx actions_runs.s1 'not json'
got=$(run ci 7 --head "$A" --interval 0)
case $got in *": error a read failed 3 times in a row: pr-wait.sh: unexpected reply from GitHub"*"|exit 2") got=ok ;; esac
record ok "ci: a suite whose workflow can't be read is an error, never left out" "$got"
fx "commits_${A}_check-runs" "$(runs hooks:completed:success:1 copilot-pull-request-reviewer:completed:failure:9)"
fx "commits_${A}_check-suites" "$(suites github-actions:1:completed github-actions:9:completed)"
fx actions_runs.s1 '{"total_count":1,"workflow_runs":[{"event":"pull_request","path":".github/workflows/ci.yml"}]}'
fx actions_runs.s9.1 '{"total_count":0,"workflow_runs":[]}'
record "ci #7 aaaaaaaaaaaa: green 1 passed|exit 0" "ci: a suite GitHub lists no workflow run for yet is asked again" \
	"$(run ci 7 --head "$A" --interval 0)"
record "ci #7 aaaaaaaaaaaa: pending 1 of 2 running: copilot-pull-request-reviewer" "ci: and its run counts as pending meanwhile" "$(head -n 1 "$tmp/out")"
record 2 "ci: two suite reads" "$(calls 'check_suite_id=9')"
fx actions_runs.s9 '{"total_count":0,"workflow_runs":[]}'
record "ci #7 aaaaaaaaaaaa: failed copilot-pull-request-reviewer (failure)|exit 1" \
	"ci: one that never lists a workflow run counts as CI once the push has settled" "$(run ci 7 --head "$A" --interval 1s --settle 1s)"
rm "$stub/actions_runs.s9" "$stub/actions_runs.s9.1"
record "ci #7 aaaaaaaaaaaa: failed copilot-pull-request-reviewer (failure)|exit 1" \
	"ci: a token that can't read Actions (a 404) counts the run as CI" "$(run ci 7 --head "$A" --interval 0)"
record 1 "ci: and says so on stderr" "$(grep -c "can't read the workflow run behind check suite 9" "$tmp/err")"

# The head: GitHub can show the old one for a moment after a push, and a
# head that moves after it was seen ends the wait.
reset
fx pulls_7.1 "$(pr "$B")"
fx pulls_7 "$(pr "$A")"
fx "compare_${A}...${B}" '{"status":"behind"}'
fx "commits_${A}_check-runs" "$(runs hooks:completed:success)"
fx "commits_${A}_status" "$(statuses)"
record "ci #7 aaaaaaaaaaaa: green 1 passed|exit 0" 'ci: the PR catches up to the pushed head' "$(run ci 7 --head "$A" --interval 0)"
record "ci #7 aaaaaaaaaaaa: syncing the PR still shows $B" 'ci: while it shows the old head, it says so' "$(head -n 1 "$tmp/out")"
record 0 'ci: and reads no checks of the old head' "$(calls "commits_$B")"

# --settle runs from when the PR first shows the head, so a PR slow to show
# a push leaves its checks the whole window.
reset
fx pulls_7.1 "$(pr "$B")"
fx pulls_7.2 "$(pr "$B")"
fx pulls_7 "$(pr "$A")"
fx "compare_${A}...${B}" '{"status":"behind"}'
fx "commits_${A}_check-runs" "$(runs)"
fx "commits_${A}_status" "$(statuses)"
record "ci #7 aaaaaaaaaaaa: none no check registered within 3s of the push|exit 5" 'ci: --settle counts from when the head shows' \
	"$(run ci 7 --head "$A" --interval 1s --settle 3s)"
record 1 'ci: so the checks get the whole window to register' "$(grep -c 'registering no checks reported yet' "$tmp/out")"

reset
fx pulls_7.1 "$(pr "$A")"
fx pulls_7.2 "$(pr "$A")"
fx pulls_7 "$(pr "$B")"
fx "commits_${A}_check-runs" "$(runs hooks:in_progress:)"
fx "commits_${A}_status" "$(statuses)"
record "ci #7 aaaaaaaaaaaa: moved the head is now $B|exit 3" 'ci: a head that moves mid-wait' "$(run ci 7 --head "$A" --interval 0)"

reset
fx pulls_7 "$(pr "$B")"
fx "compare_${A}...${B}" '{"status":"ahead"}'
record "ci #7 aaaaaaaaaaaa: moved the head is now $B, a later commit|exit 3" 'ci: a head already past the sha ends it at once' \
	"$(run ci 7 --head "$A" --interval 1s)"
fx "compare_${A}...${B}" '{"status":"diverged"}'
record "ci #7 aaaaaaaaaaaa: moved the head is $B, not this one, after 1s|exit 3" 'ci: a head the PR never shows' \
	"$(run ci 7 --head "$A" --interval 1s --settle 1s)"
rm "$stub/compare_${A}...${B}"
record "ci #7 aaaaaaaaaaaa: moved the head is $B, not this one, after 1s|exit 3" \
	"ci: a compare GitHub can't answer waits out --settle like any other" "$(run ci 7 --head "$A" --interval 1s --settle 1s)"
record "ci #7 aaaaaaaaaaaa: unavailable GitHub looks unavailable (a read failed 2 times in a row: HTTP 502: Bad Gateway); try again later|exit 7" \
	"ci: a compare failing like an outage is an outage (exit 7), not a head that moved" \
	"$(PR_WAIT_TRANSIENT_ATTEMPTS=2 STUB_FAIL_KEY="compare_${A}...${B}" run ci 7 --head "$A" --interval 1s --settle 1s)"

reset
fx pulls_7 "$(pr "$A" '' null unknown closed '"2026-11-19T00:00:00Z"')"
record "ci #7 aaaaaaaaaaaa: merged|exit 6" 'ci: a PR merged meanwhile' "$(run ci 7 --head "$A" --interval 0)"
fx pulls_7 "$(pr "$A" '' null unknown closed)"
record "ci #7 aaaaaaaaaaaa: closed|exit 6" 'ci: or closed' "$(run ci 7 --head "$A" --interval 0)"
record "mergeable #7 aaaaaaaaaaaa: closed|exit 6" 'mergeable: names the head of a PR already closed' "$(run mergeable 7 --interval 0)"

# Timeout: still pending when time runs out.
reset
fx pulls_7 "$(pr "$A")"
fx "commits_${A}_check-runs" "$(runs hooks:in_progress:)"
fx "commits_${A}_status" "$(statuses)"
record "ci #7 aaaaaaaaaaaa: timeout after 2s; last: pending 1 of 1 running: hooks|exit 4" 'ci: a timeout names the last state' \
	"$(run ci 7 --head "$A" --interval 1s --timeout 2s)"
record 1 'ci: and goes to stderr too' "$(grep -c 'timeout after 2s' "$tmp/err")"
before=$SECONDS
record "ci #7 aaaaaaaaaaaa: timeout after 2s; last: pending 1 of 1 running: hooks|exit 4" 'ci: an interval past the deadline is cut short' \
	"$(run ci 7 --head "$A" --interval 30s --timeout 2s)"
record yes 'ci: so the wait keeps to its deadline' "$([ $((SECONDS - before)) -le 4 ] && echo yes || echo no)"

# A read that stalls is cut off at the deadline too.
reset
fx pulls_7 "$(pr "$A" '' true clean)"
before=$SECONDS
got=$(STUB_SLEEP=5 run mergeable 7 --interval 0 --timeout 1s)
case $got in
"mergeable #7 -: timeout after 1s; last: a read failing: pr-wait.sh: a GitHub read was cut off at the wait's deadline|exit 4") got=ok ;;
esac
record ok 'ci: a stalled read ends the wait at its deadline' "$got"
record yes 'ci: not when the read would have finished' "$([ $((SECONDS - before)) -le 3 ] && echo yes || echo no)"
record "mergeable #7 -: unavailable GitHub looks unavailable (a read failed 2 times in a row: pr-wait.sh: a GitHub read got no answer in 1s); try again later|exit 7" \
	'errors: a read never answered is an outage (exit 7)' \
	"$(PR_WAIT_READ_LIMIT=1 PR_WAIT_TRANSIENT_ATTEMPTS=2 STUB_SLEEP=5 run mergeable 7 --interval 0 --timeout 30s)"
fx pulls_7 "$(pr "$A")"
record "mergeable #7 aaaaaaaaaaaa: timeout after 2s; last: computing UNKNOWN UNKNOWN|exit 4" \
	"errors: a read the deadline cuts short leaves the last state seen" \
	"$(STUB_SLEEP=5 STUB_SLEEP_FROM=2 run mergeable 7 --interval 0 --timeout 2s)"
record "mergeable #7 aaaaaaaaaaaa: timeout after 2s; last: computing UNKNOWN UNKNOWN|exit 4" \
	"errors: even when gh wrote a line to stderr first" \
	"$(STUB_WARN='warning: something' STUB_SLEEP=5 STUB_SLEEP_FROM=2 run mergeable 7 --interval 0 --timeout 2s)"

# Check runs too big for one command-line argument (Linux caps one at
# 128 KB): 600 runs with long names, over six pages.
reset
fx pulls_7 "$(pr "$A")"
fx "commits_${A}_status" "$(statuses)"
for p in 1 2 3 4 5 6 7; do
	n=100
	[ "$p" -lt 7 ] || n=0
	f="commits_${A}_check-runs"
	[ "$p" = 1 ] || f="$f.p$p"
	jq -cn --argjson p "$p" --argjson n "$n" \
		'{check_runs: [range($n) | {name: ("job-\($p)-\(.)-" + ("x" * 2000)), status: "completed", conclusion: "success", check_suite: {id: 1}}]}' \
		>"$stub/$f"
done
record "ci #7 aaaaaaaaaaaa: green 600 passed|exit 0" 'ci: hundreds of long-named checks, past one argument' "$(run ci 7 --head "$A" --interval 0)"

# --- ci: the base branch's required checks -----------------------------------

# #377: on #354 and #368 the push-triggered runs were green, but the
# pull_request-triggered ones, main's required check among them, were never
# created, and ci read green. A required check that hasn't reported on the
# head holds the wait until it does, and a timeout names it.
reset
fx pulls_7 "$(pr "$A")"
fx "commits_${A}_check-runs" "$(runs hooks:completed:success)"
fx "commits_${A}_status" "$(statuses)"
fx rules_branches_main "$(rules check:15368)"
record "ci #7 aaaaaaaaaaaa: timeout after 2s; last: pending required check(s) not reported yet: check (1 passed so far)|exit 4" \
	'required: a push-only green head missing the required check times out, never green' \
	"$(run ci 7 --head "$A" --interval 1s --timeout 2s)"
record "ci #7 aaaaaaaaaaaa: pending required check(s) not reported yet: check (1 passed so far)" \
	'required: its pending line names the missing check' "$(head -n 1 "$tmp/out")"
record 1 'required: and so does the timeout on stderr' "$(grep -cF 'last: pending required check(s) not reported yet: check' "$tmp/err")"
record 1 "required: the base's rules are read once, not on every poll" "$(calls rules/branches/main)"
record 1 "required: and its classic protection too" "$(calls 'repos/o/r/branches/main')"

fx "commits_${A}_check-runs.1" "$(runs hooks:completed:success)"
fx "commits_${A}_check-runs.2" "$(runs hooks:completed:success check:queued:)"
fx "commits_${A}_check-runs" "$(runs hooks:completed:success check:completed:success)"
record "ci #7 aaaaaaaaaaaa: green 2 passed|exit 0" 'required: the same head with the required check reported goes green' \
	"$(run ci 7 --head "$A" --interval 0)"
record "ci #7 aaaaaaaaaaaa: pending 1 of 2 running: check" 'required: a required check that has started is running, not missing' "$(sed -n 2p "$tmp/out")"
rm "$stub/commits_${A}_check-runs.1" "$stub/commits_${A}_check-runs.2"

fx "commits_${A}_check-runs.1" "$(runs hooks:in_progress:)"
fx "commits_${A}_check-runs" "$(runs hooks:completed:failure)"
record "ci #7 aaaaaaaaaaaa: failed hooks (failure)|exit 1" 'required: a failed check still ends the wait at once' "$(run ci 7 --head "$A" --interval 0)"
record "ci #7 aaaaaaaaaaaa: pending 1 of 1 running: hooks; required check(s) not reported yet: check" \
	'required: a pending line names running and missing checks both' "$(head -n 1 "$tmp/out")"
rm "$stub/commits_${A}_check-runs.1"

fx "commits_${A}_check-runs" "$(runs)"
record "ci #7 aaaaaaaaaaaa: timeout after 2s; last: pending required check(s) not reported yet: check|exit 4" \
	'required: no check at all, past --settle, is a missing required check, not none' \
	"$(run ci 7 --head "$A" --interval 1s --settle 1s --timeout 2s)"

# Matching: a check run by name and, when the rule names one, its app; a
# commit status by its context alone, since REST doesn't say which app
# posted a status (python/cpython requires bedevere's statuses by app id).
fx "commits_${A}_check-runs" "$(runs hooks:completed:success check:completed:success:1:99)"
record "ci #7 aaaaaaaaaaaa: timeout after 1s; last: pending required check(s) not reported yet: check (2 passed so far)|exit 4" \
	"required: a check run of the right name from another app isn't the required one" \
	"$(run ci 7 --head "$A" --interval 1s --timeout 1s)"
fx rules_branches_main "$(rules check)"
record "ci #7 aaaaaaaaaaaa: green 2 passed|exit 0" 'required: a rule that names no app takes any' "$(run ci 7 --head "$A" --interval 0)"
fx rules_branches_main "$(rules bedevere/news:388350)"
fx "commits_${A}_check-runs" "$(runs hooks:completed:success)"
fx "commits_${A}_status" "$(statuses bedevere/news:success)"
record "ci #7 aaaaaaaaaaaa: green 2 passed|exit 0" 'required: a commit status reports by its context' "$(run ci 7 --head "$A" --interval 0)"

# Classic branch protection, read from the branch itself, which needs only
# read access (its protection endpoint needs admin).
reset
fx pulls_7 "$(pr "$A")"
fx "commits_${A}_check-runs" "$(runs hooks:completed:success)"
fx "commits_${A}_status" "$(statuses)"
fx branches_main "$(classic non_admins 'build (macos-latest)' lint:15368)"
record "ci #7 aaaaaaaaaaaa: timeout after 1s; last: pending required check(s) not reported yet: build (macos-latest), lint (1 passed so far)|exit 4" \
	'required: classic protection requires checks too' "$(run ci 7 --head "$A" --interval 1s --timeout 1s)"
fx branches_main "$(classic off lint)"
record "ci #7 aaaaaaaaaaaa: green 1 passed|exit 0" 'required: classic protection with enforcement off requires nothing' "$(run ci 7 --head "$A" --interval 0)"
fx branches_main '{"protection":{"enabled":true,"required_status_checks":{"enforcement_level":"everyone","contexts":["lint"]}}}'
record "ci #7 aaaaaaaaaaaa: timeout after 1s; last: pending required check(s) not reported yet: lint (1 passed so far)|exit 4" \
	'required: classic protection that lists contexts only' "$(run ci 7 --head "$A" --interval 1s --timeout 1s)"
fx branches_main "$(classic everyone lint:-1)"
fx "commits_${A}_check-runs" "$(runs hooks:completed:success lint:completed:success:1:99)"
record "ci #7 aaaaaaaaaaaa: green 2 passed|exit 0" "required: classic protection's app -1 is any app" "$(run ci 7 --head "$A" --interval 0)"
fx "commits_${A}_check-runs" "$(runs hooks:completed:success)"
fx branches_main "$(classic everyone check:15368)"
fx rules_branches_main "$(rules check:15368)"
record "ci #7 aaaaaaaaaaaa: timeout after 1s; last: pending required check(s) not reported yet: check (1 passed so far)|exit 4" \
	'required: a check both sources require is named once' "$(run ci 7 --head "$A" --interval 1s --timeout 1s)"
fx rules_branches_main '[]'
# GitHub sends checks and contexts in sync; a context in contexts alone
# still holds, since jq's // doesn't fall through on an empty list.
fx branches_main '{"protection":{"enabled":true,"required_status_checks":{"enforcement_level":"everyone","contexts":["lint","check"],"checks":[{"context":"check","app_id":15368}]}}}'
record "ci #7 aaaaaaaaaaaa: timeout after 1s; last: pending required check(s) not reported yet: check, lint (1 passed so far)|exit 4" \
	'required: a context classic protection lists in contexts alone' "$(run ci 7 --head "$A" --interval 1s --timeout 1s)"
fx branches_main '{"protection":{"enabled":true,"required_status_checks":{"enforcement_level":"everyone","contexts":["lint"],"checks":[]}}}'
record "ci #7 aaaaaaaaaaaa: timeout after 1s; last: pending required check(s) not reported yet: lint (1 passed so far)|exit 4" \
	'required: even with checks an empty list' "$(run ci 7 --head "$A" --interval 1s --timeout 1s)"
fx branches_main "$(classic off)"
fx rules_branches_main '[{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"a"}]}},{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"b","integration_id":15368}]}}]'
record "ci #7 aaaaaaaaaaaa: timeout after 1s; last: pending required check(s) not reported yet: a, b (1 passed so far)|exit 4" \
	'required: two required_status_checks rules both count' "$(run ci 7 --head "$A" --interval 1s --timeout 1s)"

# A bot's own run that the base requires is CI like any other, since
# GitHub's merge gate waits for it; one it doesn't require is still left to
# review.
reset
fx pulls_7 "$(pr "$A")"
fx "commits_${A}_status" "$(statuses)"
fx actions_runs.s9 '{"total_count":1,"workflow_runs":[{"event":"dynamic","path":"dynamic/agents/copilot-pull-request-reviewer"}]}'
fx actions_runs.s1 '{"total_count":1,"workflow_runs":[{"event":"pull_request","path":".github/workflows/ci.yml"}]}'
fx rules_branches_main "$(rules copilot-pull-request-reviewer:15368)"
fx "commits_${A}_check-suites.1" "$(suites github-actions:1:completed github-actions:9:in_progress)"
fx "commits_${A}_check-suites" "$(suites github-actions:1:completed github-actions:9:completed)"
fx "commits_${A}_check-runs.1" "$(runs hooks:completed:success:1 copilot-pull-request-reviewer:in_progress::9)"
fx "commits_${A}_check-runs" "$(runs hooks:completed:success:1 copilot-pull-request-reviewer:completed:failure:9)"
record "ci #7 aaaaaaaaaaaa: failed copilot-pull-request-reviewer (failure)|exit 1" \
	"required: a bot's run the base requires fails ci when it fails" "$(run ci 7 --head "$A" --interval 0)"
record "ci #7 aaaaaaaaaaaa: pending 1 of 2 running: copilot-pull-request-reviewer" \
	'required: and is pending while it runs' "$(head -n 1 "$tmp/out")"
fx "commits_${A}_check-runs" "$(runs hooks:completed:success:1 copilot-pull-request-reviewer:completed:success:9)"
record "ci #7 aaaaaaaaaaaa: green 2 passed|exit 0" 'required: and passes when it passes' "$(run ci 7 --head "$A" --interval 0)"
fx rules_branches_main "$(rules hooks:15368)"
fx "commits_${A}_check-runs" "$(runs hooks:completed:success:1 copilot-pull-request-reviewer:completed:failure:9)"
record "ci #7 aaaaaaaaaaaa: green 1 passed|exit 0" "required: a bot's run the base doesn't require is still left out" \
	"$(run ci 7 --head "$A" --interval 0)"

# Rules that gate a merge on workflows name no check to wait for: a
# warning, once per base, and the wait goes on as before.
reset
fx pulls_7 "$(pr "$A")"
fx "commits_${A}_status" "$(statuses)"
fx rules_branches_main '[{"type":"workflows","parameters":{"workflows":[{"repository_id":1,"path":".github/workflows/req.yml","ref":"refs/heads/main"}]}},{"type":"code_scanning","parameters":{"code_scanning_tools":[]}},{"type":"workflows","parameters":{"workflows":[]}}]'
fx "commits_${A}_check-runs.1" "$(runs hooks:in_progress:)"
fx "commits_${A}_check-runs" "$(runs hooks:completed:success)"
record "ci #7 aaaaaaaaaaaa: green 1 passed|exit 0" 'required: workflows and code scanning rules hold nothing' "$(run ci 7 --head "$A" --interval 0)"
record 1 'required: but warn, once per base, naming them' \
	"$(grep -c "main also has code_scanning and workflows rules, which name no check ci can wait for" "$tmp/err")"

# The base is the PR's own, read again when the PR is retargeted, and
# encoded for the path.
reset
fx pulls_7.1 "$(pr "$A")"
fx pulls_7 "$(base=feat/a#b pr "$A")"
fx "commits_${A}_check-runs" "$(runs hooks:completed:success)"
fx "commits_${A}_status" "$(statuses)"
fx rules_branches_main "$(rules check:15368)"
record "ci #7 aaaaaaaaaaaa: green 1 passed|exit 0" 'required: a PR retargeted to a base requiring nothing' "$(run ci 7 --head "$A" --interval 0)"
record "ci #7 aaaaaaaaaaaa: pending required check(s) not reported yet: check (1 passed so far)" \
	'required: held while its base was main' "$(head -n 1 "$tmp/out")"
record "1 1" "required: each base's rules read once" "$(calls 'rules/branches/main') $(calls 'rules/branches/feat/a%23b')"
record 1 "required: and each branch name encoded for the path" "$(calls 'repos/o/r/branches/feat/a%23b$')"
fx pulls_7 "$(pr "$A" '' true clean)"
run mergeable 7 --interval 0 >/dev/null
record 0 'required: mergeable reads no rules' "$(calls branches/)"

# A base whose required checks GitHub won't show leaves them out, with a
# warning, as before; one it fails to answer is a failed read like any other.
reset
fx pulls_7 "$(pr "$A")"
fx "commits_${A}_check-runs" "$(runs hooks:completed:success)"
fx "commits_${A}_status" "$(statuses)"
record "ci #7 aaaaaaaaaaaa: green 1 passed|exit 0" 'required: a base with no rules and no protection is as before' "$(run ci 7 --head "$A" --interval 0)"
record 0 'required: and says nothing about it' "$(grep -c "required" "$tmp/err")"
record "ci #7 aaaaaaaaaaaa: green 1 passed|exit 0" "required: rulesets GitHub won't show (a 404)" \
	"$(STUB_ERR_KEY=rules_branches_main STUB_ERR='gh: Not Found (HTTP 404)' run ci 7 --head "$A" --interval 0)"
record 1 'required: are left out with a warning' "$(grep -c "can't read the rulesets of main" "$tmp/err")"
record "ci #7 aaaaaaaaaaaa: green 1 passed|exit 0" "required: or a 403 that isn't a rate limit" \
	"$(STUB_ERR_KEY=rules_branches_main STUB_ERR='gh: Upgrade to GitHub Pro or make this repository public to enable this feature. (HTTP 403)' run ci 7 --head "$A" --interval 0)"
record "ci #7 aaaaaaaaaaaa: green 1 passed|exit 0" "required: branch protection GitHub won't show (a 403)" \
	"$(STUB_ERR_KEY=branches_main STUB_ERR='gh: Resource not accessible by integration (HTTP 403)' run ci 7 --head "$A" --interval 0)"
record 1 'required: leaves out classic protection with a warning' "$(grep -c "can't read the branch protection of main" "$tmp/err")"
record "ci #7 aaaaaaaaaaaa: green 1 passed|exit 0" "required: branch protection behind a plain 404" \
	"$(STUB_ERR_KEY=branches_main STUB_ERR='gh: Not Found (HTTP 404)' run ci 7 --head "$A" --interval 0)"
record 1 'required: is left out with the same warning' "$(grep -c "can't read the branch protection of main" "$tmp/err")"
record "ci #7 aaaaaaaaaaaa: green 1 passed|exit 0" "required: a base branch GitHub can't find (a 404)" \
	"$(STUB_ERR_KEY=branches_main STUB_ERR='gh: Branch not found (HTTP 404)' run ci 7 --head "$A" --interval 0)"
record 1 'required: says the branch is missing, not that its protection is unreadable' "$(grep -c "GitHub has no branch main" "$tmp/err")"
record "ci #7 aaaaaaaaaaaa: unavailable GitHub looks unavailable (a read failed 3 times in a row: HTTP 502: Bad Gateway); try again later|exit 7" \
	'required: rulesets it will not show, then a branch read failing like an outage' \
	"$(PR_WAIT_TRANSIENT_ATTEMPTS=3 STUB_ERR_KEY=rules_branches_main STUB_ERR='gh: Not Found (HTTP 404)' STUB_FAIL_KEY=branches_main run ci 7 --head "$A" --interval 0)"
record "1 1" 'required: reads the rulesets, and warns, once across the retries' \
	"$(calls rules/branches/main) $(grep -c "can't read the rulesets of main" "$tmp/err")"
record "ci #7 aaaaaaaaaaaa: unavailable GitHub looks unavailable (a read failed 2 times in a row: You have exceeded a secondary rate limit (HTTP 403)); try again later|exit 7" \
	'required: a rate-limited rules read is an outage, not a missing ruleset' \
	"$(PR_WAIT_TRANSIENT_ATTEMPTS=2 STUB_ERR_KEY=rules_branches_main STUB_ERR='You have exceeded a secondary rate limit (HTTP 403)' run ci 7 --head "$A" --interval 0)"
abuse='gh: You have triggered an abuse detection mechanism. Please wait a few minutes before you try again. (HTTP 403)'
record "ci #7 aaaaaaaaaaaa: unavailable GitHub looks unavailable (a read failed 2 times in a row: $abuse); try again later|exit 7" \
	"required: so is one in the older wording, never a missing ruleset" \
	"$(PR_WAIT_TRANSIENT_ATTEMPTS=2 STUB_ERR_KEY=rules_branches_main STUB_ERR="$abuse" run ci 7 --head "$A" --interval 0)"
record "ci #7 aaaaaaaaaaaa: error a read failed 3 times in a row: boom|exit 2" \
	'required: any other failed rules read is an error' \
	"$(STUB_ERR_KEY=rules_branches_main STUB_ERR=boom run ci 7 --head "$A" --interval 0)"
fx pulls_7 '{"number":7,"state":"open","merged_at":null,"head":{"sha":"'"$A"'"}}'
record "ci #7 aaaaaaaaaaaa: error a read failed 3 times in a row: pr-wait.sh: GitHub's reply for PR #7 has no base branch|exit 2" \
	'required: a PR reply without a base is a failed read' "$(run ci 7 --head "$A" --interval 0)"

# --- reads that fail ---------------------------------------------------------

# The #351 case: a check whose read errors on every call. It must end, with
# gh's error shown, not spin.
reset
fx pulls_7 "$(pr "$A")"
before=$SECONDS
got=$(STUB_FAIL='accepts 1 arg(s), received 4' run ci 7 --head "$A" --interval 0)
record "ci #7 aaaaaaaaaaaa: error a read failed 3 times in a row: accepts 1 arg(s), received 4|exit 2" \
	'errors: a read that keeps failing ends the wait' "$got"
record 3 'errors: after three tries (PR_WAIT_ATTEMPTS)' "$(calls)"
record yes "errors: gh's error is shown on each try" "$([ "$(grep -c 'accepts 1 arg' "$tmp/err")" -ge 3 ] && echo yes || echo no)"
record yes 'errors: in seconds' "$([ $((SECONDS - before)) -le 5 ] && echo yes || echo no)"
record "ci #7 aaaaaaaaaaaa: error a read failed 2 times in a row: accepts 1 arg(s), received 4|exit 2" \
	'errors: PR_WAIT_ATTEMPTS sets the tries' "$(PR_WAIT_ATTEMPTS=2 STUB_FAIL='accepts 1 arg(s), received 4' run ci 7 --head "$A" --interval 0)"
before=$SECONDS
PR_WAIT_RETRY_DELAY=1 STUB_FAIL=boom run ci 7 --head "$A" --interval 0 >/dev/null
record yes 'errors: the retry delay doubles (1s, then 2s)' "$([ $((SECONDS - before)) -ge 3 ] && echo yes || echo no)"

# GitHub briefly unavailable gets a longer budget, still bounded, and then
# its own exit (7): the caller tries again later from a wake of its own.
record "ci #7 aaaaaaaaaaaa: unavailable GitHub looks unavailable (a read failed 8 times in a row: HTTP 502: Bad Gateway); try again later|exit 7" \
	'errors: a 5xx is retried longer (PR_WAIT_TRANSIENT_ATTEMPTS), then exit 7' "$(STUB_FAIL='HTTP 502: Bad Gateway' run ci 7 --head "$A" --interval 0)"
record 8 'errors: eight tries' "$(calls)"
record 1 'errors: and says so' "$(grep -c 'read failed (try 1 of 8)' "$tmp/err")"
record 1 'errors: the outage line goes to stderr too' "$(grep -c 'unavailable GitHub looks unavailable' "$tmp/err")"
for msg in 'HTTP 429: Too Many Requests' 'You have exceeded a secondary rate limit (HTTP 403)' \
	'You have triggered an abuse detection mechanism. Please wait a few minutes before you try again. (HTTP 403)' \
	$'error connecting to api.github.com\ncheck your internet connection or https://githubstatus.com' 'read: connection reset by peer'; do
	got=$(PR_WAIT_TRANSIENT_ATTEMPTS=3 PR_WAIT_ATTEMPTS=1 STUB_FAIL="$msg" run ci 7 --head "$A" --interval 0)
	record "3 tries, exit 7" "errors: transient: $msg" "$(calls) tries, ${got##*|}"
done
got=$(PR_WAIT_ATTEMPTS=1 STUB_FAIL='gh: Not Found (HTTP 404)' run ci 7 --head "$A" --interval 0)
record "1 tries, exit 2" 'errors: a 404 is not transient, so it is an error to fix' "$(calls) tries, ${got##*|}"
before=$SECONDS
record "ci #7 aaaaaaaaaaaa: unavailable GitHub looks unavailable (a read still failing at the 2s deadline: HTTP 502: Bad Gateway); try again later|exit 7" \
	"errors: an outage still failing at the deadline is exit 7 too" \
	"$(PR_WAIT_RETRY_DELAY=5 STUB_FAIL='HTTP 502: Bad Gateway' run ci 7 --head "$A" --interval 0 --timeout 2s)"
record yes 'errors: at once, not after the retry delay' "$([ $((SECONDS - before)) -le 3 ] && echo yes || echo no)"
record "ci #7 aaaaaaaaaaaa: timeout after 2s; last: a read failing: boom|exit 4" \
	"errors: any other failure at the deadline is a timeout" \
	"$(PR_WAIT_RETRY_DELAY=5 STUB_FAIL=boom run ci 7 --head "$A" --interval 0 --timeout 2s)"

fx "commits_${A}_check-runs" "$(runs hooks:completed:success)"
fx "commits_${A}_status" "$(statuses)"
record "ci #7 aaaaaaaaaaaa: green 1 passed|exit 0" 'errors: one failed read is retried, then the wait goes on' \
	"$(STUB_FAIL_ONCE="commits_${A}_check-runs" run ci 7 --head "$A" --interval 0)"
record 1 'errors: and the retry says so on stderr' "$(grep -c 'read failed (try 1 of 8)' "$tmp/err")"

fx pulls_7 'not json'
got=$(run ci 7 --head "$A" --interval 0)
case $got in # jq words its parse error its own way
"ci #7 aaaaaaaaaaaa: error a read failed 3 times in a row: pr-wait.sh: unexpected reply from GitHub: jq: parse error"*"|exit 2") got=ok ;;
esac
record ok 'errors: a reply that is not JSON is a failed read' "$got"
fx pulls_7 '{"number":7}'
record "ci #7 aaaaaaaaaaaa: error a read failed 3 times in a row: pr-wait.sh: GitHub's reply for PR #7 has no head sha or state|exit 2" \
	'errors: a reply without a head is a failed read' "$(run ci 7 --head "$A" --interval 0)"

# --- review (Copilot) --------------------------------------------------------

green='### 🟢 Approval recommended

Nothing to change.'
reset
fx pulls_7 "$(pr "$A")"
fx "commits_${A}_check-runs" "$(runs hooks:completed:success copilot-pull-request-reviewer:completed:success)"
fx pulls_7_reviews "[$(review 11 "$A" 2026-11-19T01:00:00Z "$green")]"
fx pulls_7_reviews_11_comments '[]'
record "review #7 aaaaaaaaaaaa: clean review 11: Approval recommended|exit 0" 'review: a green review with nothing in it' "$(run review 7 --head "$A" --interval 0)"

fx pulls_7_reviews_11_comments '[{"id":1}]'
record "review #7 aaaaaaaaaaaa: findings review 11: Approval recommended, 1 comments, body sections counting 0|exit 1" \
	'review: a green verdict with a comment of its own has findings' "$(run review 7 --head "$A" --interval 0)"

fx pulls_7_reviews_11_comments '[]'
fx pulls_7_reviews "[$(review 11 "$A" 2026-11-19T01:00:00Z "<!-- ccr-overview-v2 -->
## Copilot review overview

### 🟢 Approval recommended
<details><summary><strong>Previously missed (2)</strong></summary>")]"
record "review #7 aaaaaaaaaaaa: findings review 11: Approval recommended, 0 comments, body sections counting 2|exit 1" \
	'review: a green v2 verdict with body entries has findings' "$(run review 7 --head "$A" --interval 0)"

fx pulls_7_reviews "[$(review 11 "$A" 2026-11-19T01:00:00Z '### Suppressed comments (2)')]"
record "review #7 aaaaaaaaaaaa: findings review 11: 0 comments, body sections counting 2|exit 1" \
	'review: a body with no verdict keeps its fields in order' "$(run review 7 --head "$A" --interval 0)"

fx pulls_7_reviews "[$(review 10 "$B" 2026-11-19T00:00:00Z "$green"),$(review 11 "$A" 2026-11-19T01:00:00Z '### 🟡 Changes recommended

Two moderate findings.')]"
record "review #7 aaaaaaaaaaaa: findings review 11: Changes recommended, 0 comments, body sections counting 0|exit 1" \
	'review: a yellow verdict has findings, even with no threads' "$(run review 7 --head "$A" --interval 0)"

# Pending, by request and then by its check run, then the review lands.
reset
fx pulls_7.1 "$(pr "$A" Copilot)"
fx pulls_7 "$(pr "$A")"
fx pulls_7_reviews "[$(review 11 "$A" 2026-11-19T01:00:00Z "$green")]"
fx "commits_${A}_check-runs.1" "$(runs copilot-pull-request-reviewer:in_progress:)"
fx "commits_${A}_check-runs" "$(runs copilot-pull-request-reviewer:completed:success)"
fx pulls_7_reviews_11_comments '[]'
record "review #7 aaaaaaaaaaaa: clean review 11: Approval recommended|exit 0" 'review: pending, then the review lands' "$(run review 7 --head "$A" --interval 0)"
record "review #7 aaaaaaaaaaaa: pending requested or running" 'review: one line while pending, by request or by run' "$(head -n 1 "$tmp/out")"
record 2 'review: and one for the review' "$(lines)"

# A re-request on a head Copilot already reviewed waits for the newer review:
# while Copilot is requested, no review of the head ends the wait.
reset
fx pulls_7.1 "$(pr "$A" Copilot)"
fx pulls_7 "$(pr "$A")"
fx pulls_7_reviews "[$(review 11 "$A" 2026-11-19T01:00:00Z "$green"),$(review 12 "$A" 2026-11-19T02:00:00Z '### 🔵 Needs a closer look')]"
fx "commits_${A}_check-runs" "$(runs copilot-pull-request-reviewer:completed:success)"
fx pulls_7_reviews_12_comments '[]'
record "review #7 aaaaaaaaaaaa: findings review 12: Needs a closer look, 0 comments, body sections counting 0|exit 1" \
	'review: a re-request on a reviewed head waits for the newer review' "$(run review 7 --head "$A" --interval 0)"
record "review #7 aaaaaaaaaaaa: pending requested or running" "review: and doesn't take the earlier one's verdict" "$(head -n 1 "$tmp/out")"

# Idle: a review of an older head only, and nothing pending.
reset
fx pulls_7 "$(pr "$A")"
fx pulls_7_reviews "[$(review 10 "$B" 2026-11-19T00:00:00Z "$green")]"
fx "commits_${A}_check-runs" "$(runs hooks:completed:success copilot-pull-request-reviewer:completed:success)"
record "review #7 aaaaaaaaaaaa: idle Copilot is neither requested nor running, for 1s|exit 5" 'review: a bot that never starts ends the wait (--idle)' \
	"$(run review 7 --head "$A" --interval 1s --idle 1s)"
record "review #7 aaaaaaaaaaaa: quiet Copilot is neither requested nor running; waiting up to 1s for copilot to start" \
	'review: it waits --idle first' "$(head -n 1 "$tmp/out")"

# Unable to review: reported at once, unless a retry was requested after it.
unable='Copilot was unable to review this pull request because the user who requested the review has reached their quota limit.'
reset
fx pulls_7 "$(pr "$A")"
fx pulls_7_reviews "[$(review 12 "$A" 2026-11-19T02:00:00Z "$unable")]"
fx "commits_${A}_check-runs" "$(runs)"
fx issues_7_timeline '[{"event":"review_requested","requested_reviewer":{"login":"Copilot"},"created_at":"2026-11-19T01:59:00Z"}]'
record "review #7 aaaaaaaaaaaa: unable review 12: Copilot was unable to review this head|exit 5" 'review: an unable body' "$(run review 7 --head "$A" --interval 0)"
fx pulls_7_reviews "[$(review 12 "$A" 2026-11-19T02:00:00Z "<!-- ccr-overview-v2 -->
## Copilot review overview

$unable")]"
record "review #7 aaaaaaaaaaaa: unable review 12: Copilot was unable to review this head|exit 5" 'review: an unable v2 body' "$(run review 7 --head "$A" --interval 0)"
fx issues_7_timeline '[{"event":"review_requested","requested_reviewer":{"login":"Copilot"},"created_at":"2026-11-19T02:01:00Z"}]'
record "review #7 aaaaaaaaaaaa: idle a retry was requested after unable review 12, and nothing is pending, for 2s|exit 5" \
	'review: a retry that never starts is idle, not unable' "$(run review 7 --head "$A" --interval 1s --idle 2s)"
record 1 'review: the timeline is read once, not on every pass' "$(calls issues/7/timeline)"
fx issues_7_timeline '[{"event":"review_requested","requested_reviewer":{"login":"copilot-pull-request-reviewer[bot]"},"created_at":"2026-11-19T02:01:00Z"}]'
record "review #7 aaaaaaaaaaaa: idle a retry was requested after unable review 12, and nothing is pending, for 1s|exit 5" \
	"review: a retry under Copilot's bot login counts too" "$(run review 7 --head "$A" --interval 1s --idle 1s)"
fx pulls_7.1 "$(pr "$A" Copilot)"
fx pulls_7_reviews "[$(review 12 "$A" 2026-11-19T02:00:00Z "$unable"),$(review 13 "$A" 2026-11-19T02:05:00Z "$green")]"
fx pulls_7_reviews_13_comments '[]'
record "review #7 aaaaaaaaaaaa: clean review 13: Approval recommended|exit 0" 'review: a pending retry, then a real review' "$(run review 7 --head "$A" --interval 0)"

reset
fx pulls_7 "$(pr "$A")"
fx pulls_7_reviews '[]'
fx pulls_7.2 "$(pr "$B")"
fx "commits_${A}_check-runs" "$(runs copilot-pull-request-reviewer:in_progress:)"
record "review #7 aaaaaaaaaaaa: moved the head is now $B|exit 3" 'review: a head that moves mid-wait' "$(run review 7 --head "$A" --interval 0)"

# --- mergeable ---------------------------------------------------------------

reset
fx pulls_7.1 "$(pr "$A")"
fx pulls_7.2 "$(pr "$A" '' true unknown)"
fx pulls_7 "$(pr "$A" '' true behind)"
record "mergeable #7 aaaaaaaaaaaa: mergeable MERGEABLE BEHIND|exit 0" 'mergeable: computing, then known (in gh spelling)' "$(run mergeable 7 --interval 0)"
record "mergeable #7 aaaaaaaaaaaa: computing UNKNOWN UNKNOWN" 'mergeable: UNKNOWN in both fields is still computing' "$(head -n 1 "$tmp/out")"
record "mergeable #7 aaaaaaaaaaaa: computing MERGEABLE UNKNOWN" 'mergeable: and in either one' "$(sed -n 2p "$tmp/out")"
record 3 'mergeable: one line per change' "$(lines)"

fx pulls_7 "$(pr "$A" '' false dirty)"
record "mergeable #7 aaaaaaaaaaaa: conflicting CONFLICTING DIRTY|exit 1" 'mergeable: conflicting' "$(run mergeable 7 --interval 0)"

reset
fx pulls_7.1 "$(pr "$A")"
fx pulls_7 "$(pr "$B" '' true clean)"
record "mergeable #7 aaaaaaaaaaaa: moved the head is now $B|exit 3" 'mergeable: pins the head it reads first' "$(run mergeable 7 --interval 0)"
record "mergeable #7 aaaaaaaaaaaa: moved the head is now $B|exit 3" 'mergeable: or the --head given' "$(run mergeable 7 --head "$A" --interval 0)"

# --- one line per state ------------------------------------------------------

# A PR names its own checks, so a name can carry a newline. Printed raw it
# split the state line, and #380's notifier read "green" off the second
# half of a failed check's line. Every control character prints as a space.
others() { grep -vc "^$1 #7 ${A:0:12}: " "$tmp/out" | tr -d ' '; } # others <sub>: stdout lines that aren't this wait's state lines (an injected one reads "ci #7 x: …")
reset
fx pulls_7 "$(pr "$A")"
fx "commits_${A}_check-runs" '{"check_runs":[{"name":"lint\nx: green","status":"completed","conclusion":"failure","check_suite":{"id":1},"app":{"id":15368}}]}'
fx "commits_${A}_status" "$(statuses)"
record "ci #7 aaaaaaaaaaaa: failed lint x: green (failure)|exit 1" 'one line: a check name with a newline' "$(run ci 7 --head "$A" --interval 0)"
record 1 'one line: so the failure is the only line' "$(lines)"
fx "commits_${A}_check-runs" "$(runs hooks:completed:success)"
fx "commits_${A}_status" '{"state":"pending","statuses":[{"context":"deploy\r\nci #7 x: green\u001b[0m\u007f","state":"pending"}]}'
fx rules_branches_main '[{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"check\nci #7 y: green"}]}}]'
record "ci #7 aaaaaaaaaaaa: timeout after 1s; last: pending 1 of 2 running: deploy  ci #7 x: green [0m ; required check(s) not reported yet: check ci #7 y: green|exit 4" \
	'one line: status contexts and required names, any control character' "$(run ci 7 --head "$A" --interval 1s --timeout 1s)"
record "2 0" 'one line: a pending line and the timeout, nothing else' "$(lines) $(others ci)"
record 0 'one line: the timeout on stderr too' "$(grep -c '^ci #7 x: green' "$tmp/err")"

reset
fx pulls_7 "$(pr "$A")"
fx "commits_${A}_check-runs" "$(runs copilot-pull-request-reviewer:completed:success)"
fx pulls_7_reviews "[$(review 11 "$A" 2026-11-19T01:00:00Z $'### 🟡 Changes\x1frecommended\r\n\nOne finding.')]"
fx pulls_7_reviews_11_comments '[]'
record "review #7 aaaaaaaaaaaa: findings review 11: Changes recommended , 0 comments, body sections counting 0|exit 1" \
	"one line: a verdict with control characters keeps the review's fields apart" "$(run review 7 --head "$A" --interval 0)"
record "1 0" 'one line: for review too' "$(lines) $(others review)"

reset
fx pulls_7 '{"number":7,"state":"open","merged_at":null,"head":{"sha":"'"$A"'"},"base":{"ref":"main"},"requested_reviewers":[],"mergeable":true,"mergeable_state":"behind\nmergeable #7 x: conflicting"}'
record "mergeable #7 aaaaaaaaaaaa: mergeable MERGEABLE BEHIND MERGEABLE #7 X: CONFLICTING|exit 0" \
	'one line: a mergeable state with a newline' "$(run mergeable 7 --interval 0)"
record "1 0" 'one line: for mergeable too' "$(lines) $(others mergeable)"

# --- usage and repo ----------------------------------------------------------

reset
fx pulls_7 "$(pr "$A" '' true clean)"
usage() { # usage <args...>: "exit <n>", plus "+msg" when stderr says why
	local got
	got=$(run "$@")
	printf 'exit %s%s' "${got##*exit }" "$([ -s "$tmp/err" ] && printf '+msg')"
}
record 'exit 2+msg' 'usage: an unknown subcommand' "$(usage wait 7)"
record 'exit 2+msg' 'usage: a PR that is not a number' "$(usage ci 7x --head "$A")"
record 'exit 2+msg' 'usage: ci needs --head' "$(usage ci 7)"
record 'exit 2+msg' 'usage: a short sha' "$(usage ci 7 --head aaaaaaa)"
record 'exit 2+msg' 'usage: a bad duration' "$(usage ci 7 --head "$A" --timeout soon)"
record 'exit 2+msg' 'usage: --idle is for review' "$(usage ci 7 --head "$A" --idle 1m)"
record 'exit 2+msg' 'usage: an option with no value' "$(usage ci 7 --head)"
record 'exit 2+msg' 'usage: an interval under 5s' "$(PR_WAIT_FAST= usage ci 7 --head "$A" --interval 1s)"
record 'exit 2+msg' 'usage: an unknown bot' "$(usage review 7 --head "$A" --bot nobot)"
record 1 'usage: an unknown bot names the known ones' "$(grep -c 'known: copilot' "$tmp/err")"
record 0 'usage: and reads nothing' "$(calls)"

record 'exit 2+msg' 'usage: --once needs --state' "$(usage ci 7 --head "$A" --once)"
record 'exit 2+msg' 'usage: --state is for --once' "$(usage ci 7 --head "$A" --state "$tmp/st")"
record 'exit 2+msg' 'usage: outage-ladder takes nothing' "$(PR_WAIT_GH="$tmp/gh" bash "$script" outage-ladder 7 2>"$tmp/err" >/dev/null; printf 'exit %s%s' "$?" "$([ -s "$tmp/err" ] && printf '+msg')")"

# --- one read (--once, #358) -------------------------------------------------

record '900 3600 14400' 'outage-ladder: the three steps, in seconds' "$(bash "$script" outage-ladder)"

st=$tmp/wait-state.json
once() { # once <now> <args...>: one read at that clock, against the state file $st
	local t=$1
	shift
	PR_WAIT_NOW=$t run "$@" --once --state "$st"
}
clocks() { jq -c '[.start, .seen_at, .idle_since]' "$st"; }

reset
rm -f "$st"
fx pulls_7 "$(pr "$A")"
fx "commits_${A}_check-runs" "$(runs hooks:completed:success)"
fx "commits_${A}_status" "$(statuses)"
record "ci #7 aaaaaaaaaaaa: green 1 passed|exit 0" 'once: a settled read exits as the wait would' "$(once 1000 ci 7 --head "$A")"
record '[1000,1000,null]' 'once: and starts the state file' "$(clocks)"

rm -f "$st"
fx "commits_${A}_check-runs" "$(runs hooks:completed:success test:in_progress:)"
record "ci #7 aaaaaaaaaaaa: pending 1 of 2 running: test|exit 8" 'once: nothing settled yet is exit 8' "$(once 1000 ci 7 --head "$A")"
record 1 'once: one read of the PR, no loop' "$(calls pulls/7)"

# The settle clock carries over between reads: no check at the first read is
# still registering, and none past --settle of the PR showing the head is none.
rm -f "$st"
fx "commits_${A}_check-runs" "$(runs)"
record "ci #7 aaaaaaaaaaaa: registering no checks reported yet|exit 8" 'once: no checks yet, inside --settle' "$(once 1000 ci 7 --head "$A")"
record "ci #7 aaaaaaaaaaaa: registering no checks reported yet|exit 8" 'once: still inside it a little later' "$(once 1290 ci 7 --head "$A")"
record '[1000,1000,null]' 'once: the first sighting stays the clock' "$(clocks)"
record "ci #7 aaaaaaaaaaaa: none no check registered within 5m of the push|exit 5" 'once: past --settle, from the state file' "$(once 1300 ci 7 --head "$A")"

# A PR that hasn't shown the head yet: syncing, then moved once --settle has
# passed since the wait began (the state file's start).
rm -f "$st"
fx pulls_7 "$(pr "$B")"
record "ci #7 aaaaaaaaaaaa: syncing the PR still shows $B|exit 8" 'once: the PR still shows the old head' "$(once 1000 ci 7 --head "$A")"
record '[1000,null,null]' 'once: no sighting recorded' "$(clocks)"
record "ci #7 aaaaaaaaaaaa: moved the head is $B, not this one, after 5m|exit 3" 'once: never shown within --settle' "$(once 1301 ci 7 --head "$A")"

# Seen, then moved: the sighting in the state file makes a new head a move.
printf '{"start":1000,"seen_at":1000,"idle_since":null}' >"$st"
record "ci #7 aaaaaaaaaaaa: moved the head is now $B|exit 3" 'once: a head seen before, then moved' "$(once 1010 ci 7 --head "$A")"

rm -f "$st"
fx pulls_7 "$(pr "$A" '' null unknown closed '"2026-11-19T00:00:00Z"')"
record "ci #7 aaaaaaaaaaaa: merged|exit 6" 'once: merged' "$(once 1000 ci 7 --head "$A")"

# The idle clock carries over too.
rm -f "$st"
fx pulls_7 "$(pr "$A")"
fx pulls_7_reviews '[]'
fx "commits_${A}_check-runs" "$(runs hooks:completed:success)"
record "review #7 aaaaaaaaaaaa: quiet Copilot is neither requested nor running; waiting up to 5m for copilot to start|exit 8" \
	'once: review, quiet at first' "$(once 1000 review 7 --head "$A")"
record '[1000,1000,1000]' 'once: the quiet clock starts' "$(clocks)"
record "review #7 aaaaaaaaaaaa: idle Copilot is neither requested nor running, for 5m|exit 5" 'once: idle past --idle' "$(once 1300 review 7 --head "$A")"
fx pulls_7 "$(pr "$A" Copilot)"
printf '{"start":1000,"seen_at":1000,"idle_since":1000}' >"$st"
record "review #7 aaaaaaaaaaaa: pending requested or running|exit 8" 'once: pending clears the quiet clock' "$(once 1300 review 7 --head "$A")"
record '[1000,1000,null]' 'once: and saves it cleared' "$(clocks)"

# A failed read isn't retried: an outage is 7, anything else 2.
rm -f "$st"
fx pulls_7 "$(pr "$A")"
record "ci #7 aaaaaaaaaaaa: unavailable GitHub looks unavailable (HTTP 502: Bad Gateway)|exit 7" 'once: an outage-like failure is 7' \
	"$(STUB_FAIL='HTTP 502: Bad Gateway' once 1000 ci 7 --head "$A")"
record 1 'once: tried once' "$(calls)"
record "ci #7 aaaaaaaaaaaa: error a read failed: no stub|exit 2" 'once: any other failure is 2' "$(STUB_FAIL='no stub' once 1000 ci 7 --head "$A")"
printf 'not json' >"$st"
record 'exit 2+msg' "once: a state file that isn't one is an error" "$(usage ci 7 --head "$A" --once --state "$st")"
printf '{"start":"soon"}' >"$st"
record 'exit 2+msg' 'once: so is one with a bad clock' "$(usage ci 7 --head "$A" --once --state "$st")"

# One read needs --head: nothing else pins the head across reads.
record 'exit 2+msg' 'once: mergeable needs --head too' "$(usage mergeable 7 --once --state "$st")"

# The PR's age is judged against the run's own clock (PR_WAIT_NOW), not the
# wall clock: a push 100s before the read is no proof the checks had time.
reset
rm -f "$st"
fx pulls_7 "$(pr "$A" '' '' '' '' '' 1970-01-01T00:16:40Z)"
fx "commits_${A}_check-runs" "$(runs)"
fx "commits_${A}_status" "$(statuses)"
record "ci #7 aaaaaaaaaaaa: registering no checks reported yet|exit 8" "once: the PR's age is against PR_WAIT_NOW" \
	"$(once 1100 ci 7 --head "$A")"
# Past --settle plus 15 minutes by that clock, it vouches for the push.
rm -f "$st"
record "ci #7 aaaaaaaaaaaa: none no check registered within 5m of the push|exit 5" 'once: an old enough push still settles at once' \
	"$(once 2200 ci 7 --head "$A")"
# --no-age leaves it out: only this wait's own sighting counts, as for a
# wait whose clocks a caller started afresh after an outage.
rm -f "$st"
record "ci #7 aaaaaaaaaaaa: registering no checks reported yet|exit 8" "once: --no-age doesn't take the PR's age for --settle" \
	"$(once 2200 ci 7 --head "$A" --no-age)"
record "ci #7 aaaaaaaaaaaa: none no check registered within 5m of the push|exit 5" "once: --no-age settles on its own clock" \
	"$(once 2500 ci 7 --head "$A" --no-age)"

# The -R cases below read a mergeable PR and stop at once.
reset
fx pulls_7 "$(pr "$A" '' true clean)"
: >"$stub/calls"
PR_WAIT_GH="$tmp/gh" STUB_DIR="$stub" PR_WAIT_FAST=1 bash "$script" mergeable 7 -R ghe.example.com/o/r --interval 0 >/dev/null 2>&1
record 'api repos/o/r/pulls/7 --hostname ghe.example.com' '-R: a host goes to gh as --hostname' "$(head -n 1 "$stub/calls")"
PR_WAIT_GH="$tmp/gh" STUB_DIR="$stub" PR_WAIT_FAST=1 bash "$script" mergeable 7 -R 'o/r;x' --interval 0 >/dev/null 2>&1
record 2 '-R: a repo with shell characters is refused' "$?"

finish
