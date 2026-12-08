#!/usr/bin/env bash
# gh-api-guard.sh — holds a foreign child's gh api to the review loop (#447).
# The plugin's root hooks.json, which only Antigravity reads, runs it as
# `bash ./hooks/gh-api-guard.sh PreToolUse` on every run_command, from its own
# group, gh-api-guard, which is what pr-notifier's agy-runner.sh looks for
# before it grants a turn command(gh api) (its gh_guard: the group present,
# not disabled, and every file of the installed plugin's hooks.json, hooks/
# and scripts/ byte-identical to the current copy's). gh-api-guard.jq, beside
# this, is the classifier and says what passes.
#
#   PreToolUse   Antigravity's payload on stdin. Inside a runner turn
#                (PR_NOTIFIER_AGY_TURN set, as the runner sets it on agy and
#                agy passes it on to its hooks), it prints
#                {"decision":"deny","reason":…} for a gh api call the
#                classifier denies, and nothing otherwise. Outside a turn it
#                prints nothing: gh api is granted only in one.
#   classify     a command line on stdin; prints the classifier's verdict
#                line ("<allow|deny|pass>\t<why>") and exits 0 for allow or
#                pass, 1 for deny, 2 when it can't run. For the tests.
#
# Once installed it runs on every run_command of every agy conversation on
# the machine, and a hook that fails, or prints anything but a JSON object,
# blocks the call it ran on (#447's probe, agy 1.5.20). So where it has no
# opinion it reads its input, prints nothing and exits 0, and outside a turn
# it needs no jq. Inside one it fails closed: when jq is missing or fails, a
# payload that says api from its command line on (anywhere, when it has
# none) is denied.
# shellcheck source-path=SCRIPTDIR
set -uo pipefail

hook_dir=${BASH_SOURCE[0]%/*}
[ "$hook_dir" != "${BASH_SOURCE[0]}" ] || hook_dir=.
filter="$hook_dir/gh-api-guard.jq"

case "${1:-}" in
classify)
	command -v jq >/dev/null 2>&1 || { echo "gh-api-guard: no jq" >&2; exit 2; }
	out=$(jq -Rsr --arg mode classify -f "$filter") || { echo "gh-api-guard: the classifier failed" >&2; exit 2; }
	printf '%s\n' "$out"
	case $out in
	allow* | pass*) exit 0 ;;
	deny*) exit 1 ;;
	*) exit 2 ;;
	esac
	;;
PreToolUse)
	input=$(cat)
	[ -n "${PR_NOTIFIER_AGY_TURN:-}" ] || exit 0
	out=
	if command -v jq >/dev/null 2>&1; then
		out=$(printf '%s' "$input" | jq -c --arg mode hook -f "$filter" 2>/dev/null) || out=failed
	else
		out=failed
	fi
	if [ "$out" = failed ]; then
		# Judge from the command line on, where the payload has one, so a
		# prompt or a path that says api doesn't stop every call.
		rest=$input
		case $input in
		*'"CommandLine"'*) rest=${input#*\"CommandLine\"} ;;
		esac
		case $rest in
		*[Aa][Pp][Ii]*) printf '%s\n' '{"decision":"deny","reason":"gh-api-guard (ticket-workflow, #447): this call couldn'"'"'t be checked (no working jq, or jq couldn'"'"'t read the call), and in a pr-notifier runner turn a gh api call runs only once checked."}' ;;
		esac
		exit 0
	fi
	[ -z "$out" ] || printf '%s\n' "$out"
	;;
*)
	cat >/dev/null
	;;
esac
exit 0
