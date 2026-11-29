#!/usr/bin/env bash
# usage-signup.sh: Claude Code's StopFailure hook, for a turn a rate limit
# ended (hooks.json's matcher). It signs the session up for the notifier's
# usage-limit reset wake (#367): a session that a usage limit cuts off gets no
# turn of its own, so the sign-up happens here, at the cut-off, rather than
# being left to the model.
#
# It writes one small file, <state>/signups/<session id>.json, which the
# notifier's next check takes in as a usage watch (bin/pr-notifier,
# usage_signups). It never waits for the notifier's lock, which a check can
# hold for minutes, and never runs the notifier: a StopFailure hook is
# fire-and-forget, with a short timeout. Whether the limit was a usage limit
# at all (an API 429 is a rate_limit too) is the notifier's to read, from the
# session's transcript; a watch that never sees a cut-off is dropped.
#
# The input is the hook's JSON on stdin: session_id, transcript_path, cwd,
# error, last_assistant_message (read on Claude Code 2.1.332). Its
# environment is the session's own: CLAUDE_CODE_SESSION_ID, CLAUDE_CONFIG_DIR
# when that is set, and the session's PATH, which a resume passes back in.
#
# Nothing here may fail the session's turn, so every path exits 0.
set -u

state=${PR_NOTIFIER_HOME:-$HOME/.local/state/pr-notifier}
# No state directory: the notifier isn't installed here, or has never run.
[ -d "$state" ] || exit 0
command -v jq >/dev/null 2>&1 || exit 0

# Quick, in one jq: a headless session (claude -p) exits right after its
# failed turn and cuts its hooks short, which a background session, whose
# process outlives the turn, doesn't (checked on 2.1.332).
#
# As subscribe records them: the default root (set to ~/.claude, or not set)
# as none, and the PATH only when this is the session's own environment.
cfg=${CLAUDE_CONFIG_DIR:-}
cfg=${cfg%/}
[ "$cfg" != "$HOME/.claude" ] || cfg=
# PR_NOTIFIER_NOW fixes the clock for tests, as it does bin/pr-notifier's.
at=${PR_NOTIFIER_NOW:-$(date -u +%s)}
case $at in '' | *[!0-9]*) exit 0 ;; esac
out=$(jq -c --arg me "${CLAUDE_CODE_SESSION_ID:-}" --arg cfg "$cfg" --arg path "${PATH:-}" --argjson at "$at" '
	select(.error == "rate_limit"
	       and ((.session_id // "") | type == "string"
	            and test("\\A[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\\z")))
	| (.session_id | ascii_downcase) as $s
	| {session_id: $s, config_dir: (if $cfg == "" then null else $cfg end),
	   path: (if ($me | ascii_downcase) == $s and $path != "" then $path else null end), at: $at}' 2>/dev/null) || exit 0
[ -n "$out" ] || exit 0
sid=${out#*\"session_id\":\"}
sid=${sid%%\"*}
[[ $sid =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]] || exit 0
dir=$state/signups
mkdir -p "$dir" 2>/dev/null || exit 0
tmp=$dir/.$sid.$$
printf '%s\n' "$out" >"$tmp" 2>/dev/null && mv -f "$tmp" "$dir/$sid.json" 2>/dev/null
rm -f "$tmp" 2>/dev/null
exit 0
