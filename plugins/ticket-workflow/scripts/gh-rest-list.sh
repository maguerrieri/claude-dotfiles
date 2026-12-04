#!/usr/bin/env bash
# gh-rest-list.sh — every page of a GitHub REST list endpoint, for the cloud
# spellings in skills/ticket-workflow/github-rest.md.
#
#   gh-rest-list.sh <endpoint> [--key <field>] [--pages] [-f key=value ...]   (in any order)
#
# Prints one JSON array holding every item of every page. --key names the
# array field when the endpoint wraps its list in an object (check-runs:
# --key check_runs). --pages prints an array of pages instead, the shape
# `gh api --paginate --slurp` gives, so a jq filter written for that reads
# this output unchanged. The other arguments it takes are query parameters
# (-f key=value, which gh URL-encodes) and --hostname; it refuses any
# other (below).
#
# Why not `gh api --paginate`: it follows GitHub's Link header, whose
# next-page URL is `repositories/<id>/…`, and the cloud proxy refuses that
# path with HTTP 403. gh still exits 0 having printed page 1, so a list past
# 100 items is silently cut. This script asks for page=1, 2, … on the
# endpoint as given and stops at the first page shorter than 100. A page
# that repeats the one before it (an endpoint that ignores page=) exits 3.
#
# The docs run it as `bash "${CLAUDE_TICKET_WORKFLOW_ROOT:?}/scripts/gh-rest-list.sh" …`,
# the same way as role-marker.sh. GH_REST_LIST_GH overrides the gh binary (tests).
#
# It only ever reads (GET). An Antigravity child may run it unreviewed
# (pr-notifier's runner grants the workflow's scripts by path), so it takes
# nothing that could change gh's method or body: only query parameters,
# -f/--raw-field key=value, and -F/--field key=value whose value isn't
# @<file> (which would read a local file into the request), and
# --hostname <host>. Anything else,
# such as -X, --method, --input or a header, and an endpoint that is
# graphql or starts with -, exits 2.
set -euo pipefail

usage() {
	echo "usage: gh-rest-list.sh <endpoint> [--key <field>] [--pages] [-f key=value]..." >&2
	exit 2
}

refuse() {
	echo "gh-rest-list.sh: reads only (GET): $*" >&2
	exit 2
}

[ $# -ge 1 ] || usage
endpoint=$1
shift
case $endpoint in
'' | -* | graphql | /graphql) refuse "'$endpoint' isn't a REST list endpoint" ;;
esac
key=
pages=false
gh_args=()
while [ $# -gt 0 ]; do
	case $1 in
	--key) [ $# -ge 2 ] || usage; key=$2; shift 2 ;;
	--pages) pages=true; shift ;;
	-f | --raw-field | -F | --field)
		[ $# -ge 2 ] || usage
		case $2 in
		*=*) ;;
		*) refuse "$1 takes key=value, not '$2'" ;;
		esac
		case $1:${2#*=} in
		-F:@* | --field:@*) refuse "$1 $2 would read a file into the request" ;;
		esac
		gh_args+=("$1" "$2")
		shift 2
		;;
	--hostname)
		# Which GitHub host to read (pr-wait.sh passes its own): a name, no
		# more.
		[ $# -ge 2 ] || usage
		[[ $2 =~ ^[A-Za-z0-9][A-Za-z0-9.-]*(:[0-9]+)?$ ]] || refuse "--hostname '$2' isn't a host name"
		gh_args+=("$1" "$2")
		shift 2
		;;
	*) refuse "only query parameters (-f key=value) may follow the endpoint, not '$1'" ;;
	esac
done

gh_bin=${GH_REST_LIST_GH:-gh}
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

page=1
prev=
while :; do
	out=$dir/page-$(printf '%06d' "$page")
	"$gh_bin" api -X GET "$endpoint" ${gh_args[@]+"${gh_args[@]}"} -f per_page=100 -f page="$page" |
		jq -c --arg k "$key" '(if $k == "" then . else .[$k] end)
			| if type == "array" then . else error("not a list (\(type)); pass --key <field>") end' >"$out"
	# An endpoint that ignores page= serves the same full page forever.
	if [ -n "$prev" ] && cmp -s "$prev" "$out"; then
		echo "gh-rest-list.sh: page $page repeats page $((page - 1)); $endpoint ignores page=" >&2
		exit 3
	fi
	[ "$(jq length "$out")" -lt 100 ] && break
	prev=$out
	page=$((page + 1))
done

if $pages; then
	jq -c -s . "$dir"/page-*
else
	jq -c -s 'add' "$dir"/page-*
fi
