#!/usr/bin/env bash
# Tests for scripts/pr-subscription.sh, which subscribes a session's PR to the
# pr-notifier (START Step 9) and unsubscribes it (FINISH Step 3), dropping the
# session's usage watch with it (#367), through the notifier's stable path. The
# notifier is replaced by a stub:
#   STUB_OUT     what the stub prints
#   STUB_RC      the exit code it gives
#   STUB_OLD     play a notifier older than 0.7.0: a usage error (exit 2) for
#                usage-unwatch, for unsubscribe --with-usage-watch, and for
#                wait (older than 0.8.0)
# Every call is logged as "<args> sid=<CLAUDE_CODE_SESSION_ID>" to $STUB_ARGS.
# claude is replaced by one that serves `agents --json --all`:
#   STUB_KIND    this session's row's kind (default background; none: no row
#                for it; null: a row with no kind)
#   STUB_AGENTS_RC  its exit code (0 by default)
#   STUB_NAME    this session's row's name (none by default)
#   STUB_AGENTS_JUNK  print something that isn't JSON instead
# The doc cases run the one-liners the docs show, pulled out of them. Runs
# under macOS's bash 3.2 as well as a current bash.
#
#   bash plugins/ticket-workflow/tests/test-pr-subscription.sh
set -u

here=$(cd "$(dirname "$0")" && pwd)
plugin=$(cd "$here/.." && pwd)
skill="$plugin/skills/ticket-workflow"
script="$plugin/scripts/pr-subscription.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
. "$here/lib.sh"

mkdir -p "$tmp/home/.local/bin"
stub="$tmp/home/.local/bin/pr-notifier"
cat >"$stub" <<'STUB_EOF'
#!/usr/bin/env bash
printf '%s sid=%s\n' "$*" "${CLAUDE_CODE_SESSION_ID:-}" >>"$STUB_ARGS"
[ -z "${STUB_OUT:-}" ] || printf '%s\n' "$STUB_OUT"
case $1 in
usage-* | wait) [ -z "${STUB_OLD:-}" ] || exit 2 ;;
unsubscribe) case " $* " in *" --with-usage-watch "*) [ -z "${STUB_OLD:-}" ] || exit 2 ;; esac ;;
esac
exit "${STUB_RC:-0}"
STUB_EOF
chmod +x "$stub"
cat >"$tmp/claude" <<'STUB_EOF'
#!/usr/bin/env bash
[ "$*" = "agents --json --all" ] || { echo "unexpected claude $*" >&2; exit 2; }
[ "${STUB_AGENTS_RC:-0}" -eq 0 ] || exit "$STUB_AGENTS_RC"
[ -z "${STUB_AGENTS_JUNK:-}" ] || { echo "not json"; exit 0; }
other='{"sessionId": "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee", "kind": "background"}'
case ${STUB_KIND:-background} in
none) printf '[%s]\n' "$other" ;;
null) printf '[%s, {"sessionId": "%s"}]\n' "$other" "$CLAUDE_CODE_SESSION_ID" ;;
*) printf '[%s, {"sessionId": "%s", "kind": "%s", "name": "%s"}]\n' "$other" "$CLAUDE_CODE_SESSION_ID" "${STUB_KIND:-background}" "${STUB_NAME:-}" ;;
esac
STUB_EOF
chmod +x "$tmp/claude"
export STUB_ARGS="$tmp/args"
sid=0b2c4d6e-1111-4222-8333-444455556666

# run [VAR=value ...] -- [script args...]: runs the script in a clean
# environment (HOME is the fixture home, where the stub sits at the stable
# path), and leaves its exit code in $rc, its stdout in $out, and the stub's
# calls in $calls (one per line).
run() {
	local -a vars=()
	while [ $# -gt 0 ] && [ "$1" != -- ]; do vars+=("$1"); shift; done
	shift
	: >"$STUB_ARGS"
	# ${vars[@]+...}: bash 3.2 calls an empty array unbound under set -u.
	out=$(env -i PATH="$PATH" HOME="$tmp/home" STUB_ARGS="$STUB_ARGS" PR_SUBSCRIPTION_CLAUDE="$tmp/claude" \
		${vars[@]+"${vars[@]}"} \
		bash "$script" "$@" 2>"$tmp/err")
	rc=$?
	calls=$(cat "$STUB_ARGS")
}
lines() { printf '%s' "$1" | grep -c ''; }
nl=$'\n'

# --- subscribe ------------------------------------------------------------

run CLAUDE_CODE_SESSION_ID=$sid STUB_OUT="pr-notifier: subscribed 0b2c4d6e to maguerrieri/claude-toolbox#301" \
	-- subscribe https://github.com/maguerrieri/claude-toolbox/pull/301
record 0 "subscribe by URL: exit" "$rc"
record "subscribe maguerrieri/claude-toolbox#301 sid=$sid" "subscribe by URL: the notifier gets the ref, with the session's id" "$calls"
record "pr-subscription: pr-notifier: subscribed 0b2c4d6e to maguerrieri/claude-toolbox#301" \
	"subscribe by URL: relays the notifier's line" "$out"

run CLAUDE_CODE_SESSION_ID=$sid -- subscribe https://github.com/o/r/pull/7/
record "subscribe o/r#7 sid=$sid" "a trailing slash on the URL" "$calls"
record "pr-subscription: pr-notifier subscribe o/r#7: done" "a notifier that prints nothing still reads as done" "$out"

run CLAUDE_CODE_SESSION_ID=$sid -- subscribe Some-Org/repo.name#12
record "subscribe Some-Org/repo.name#12 sid=$sid" "subscribe by <owner>/<repo>#<n>" "$calls"

# Not a PR this notifier watches, or not a PR at all: a usage error, and the
# notifier never runs.
for bad in https://github.example.com/o/r/pull/7 https://github.com/o/r/issues/7 \
	https://github.com/o/r/pull/7/files 'o/r#7; rm -rf x' o/r 'o/.#7' 'o/..#7' '-o/r#7' ''; do
	run CLAUDE_CODE_SESSION_ID=$sid -- subscribe "$bad"
	record "2 0" "rejects '$bad'" "$rc $(lines "$calls")"
done
run CLAUDE_CODE_SESSION_ID=$sid -- subscribe o/r#1 o/r#2
record 2 "two PRs" "$rc"
run CLAUDE_CODE_SESSION_ID=$sid -- unsubscribe o/r#1 --all
record "2 0" "an option, such as the old --all" "$rc $(lines "$calls")"
run CLAUDE_CODE_SESSION_ID=$sid -- resubscribe o/r#1
record 2 "an unknown subcommand" "$rc"

# --- skips: nothing to do, and nothing alarming ---------------------------

run CLAUDE_CODE_SESSION_ID=$sid CLAUDE_CODE_REMOTE=true -- subscribe o/r#1
record "0 0" "a cloud session skips, without calling the notifier" "$rc $(lines "$calls")"
cloud_said=no
case $out in *"cloud session"*) cloud_said=yes ;; esac
record yes "the cloud skip says why" "$cloud_said"

mv "$stub" "$tmp/stub.away"
run CLAUDE_CODE_SESSION_ID=$sid -- subscribe o/r#1
record 0 "no notifier installed: exit 0" "$rc"
record "pr-subscription: pr-notifier isn't installed here ($tmp/home/.local/bin/pr-notifier), so o/r#1 wasn't subscribed; nothing wakes this session on it" \
	"no notifier installed: one plain line" "$out"
record "" "no notifier installed: nothing on stderr" "$(cat "$tmp/err")"
run CLAUDE_CODE_SESSION_ID=$sid -- unsubscribe o/r#1
record 0 "no notifier installed: unsubscribe skips too" "$rc"
run CLAUDE_CODE_SESSION_ID=$sid -- usage-unwatch
record "0 pr-subscription: pr-notifier isn't installed here ($tmp/home/.local/bin/pr-notifier), so the usage watch wasn't dropped" \
	"no notifier installed: usage-unwatch says so, with no PR wording" "$rc $out"
mv "$tmp/stub.away" "$stub"

# The stable path, and only the stable path: no notifier there means none.
run CLAUDE_CODE_SESSION_ID=$sid PR_SUBSCRIPTION_CLI="$tmp/nowhere" -- subscribe o/r#1
record "0 0" "the override path missing reads as not installed" "$rc $(lines "$calls")"
mkdir -p "$tmp/a-directory"
run CLAUDE_CODE_SESSION_ID=$sid PR_SUBSCRIPTION_CLI="$tmp/a-directory" -- subscribe o/r#1
record "0 0" "a directory at the path reads as not installed, not as a failed notifier" "$rc $(lines "$calls")"

# --- only a background session subscribes --------------------------------

run CLAUDE_CODE_SESSION_ID=$sid STUB_KIND=interactive -- subscribe o/r#1
record "0 0" "a terminal session skips subscribe, without calling the notifier" "$rc $(lines "$calls")"
record "pr-subscription: this session's kind is interactive, not background, so o/r#1 wasn't subscribed: the notifier would resume it in the background once it's closed (#312)" \
	"a terminal session: says why" "$out"
run CLAUDE_CODE_SESSION_ID=$sid STUB_KIND=null -- subscribe o/r#1
record "0 0" "a row with no kind is not a background one" "$rc $(lines "$calls")"
run CLAUDE_CODE_SESSION_ID=$sid STUB_KIND=none -- subscribe o/r#1
record "1 0" "no row for this session: exit 1, not subscribed" "$rc $(lines "$calls")"
run CLAUDE_CODE_SESSION_ID=$sid STUB_AGENTS_RC=1 -- subscribe o/r#1
record "1 0" "claude agents fails: exit 1, not subscribed" "$rc $(lines "$calls")"
record "pr-subscription: claude agents --json --all failed, so this session's kind can't be read and o/r#1 wasn't subscribed (only a background session subscribes)" \
	"claude agents fails: says so, not that the session is missing" "$out"
run CLAUDE_CODE_SESSION_ID=$sid STUB_AGENTS_JUNK=1 -- subscribe o/r#1
record "1 0" "a listing jq can't read: exit 1, not subscribed" "$rc $(lines "$calls")"
record "pr-subscription: claude agents --json --all printed nothing jq could read, so o/r#1 wasn't subscribed (only a background session subscribes)" \
	"a listing jq can't read: says so" "$out"
run CLAUDE_CODE_SESSION_ID=$sid STUB_KIND=interactive -- unsubscribe o/r#1
record "0 unsubscribe o/r#1 --with-usage-watch sid=$sid" "unsubscribe doesn't ask what kind of session this is" "$rc $calls"

# The name rides along from the same listing, so the notifier needn't list
# the sessions again.
run CLAUDE_CODE_SESSION_ID=$sid STUB_NAME="claude-toolbox #294: notifier hookup" -- subscribe o/r#1
record "0 subscribe o/r#1 --name claude-toolbox #294: notifier hookup sid=$sid" "subscribe passes the session's name" "$rc $calls"

# --- unsubscribe --session: another session's subscription ---------------

other_sid=aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee
run -- unsubscribe o/r#9 --session $other_sid
record "0 unsubscribe o/r#9 --with-usage-watch --session $other_sid sid=" "unsubscribe --session drops another session's, with no id of its own" "$rc $calls"
run CLAUDE_CODE_SESSION_ID=$sid -- unsubscribe --session $other_sid https://github.com/o/r/pull/9
record "0 unsubscribe o/r#9 --with-usage-watch --session $other_sid sid=$sid" "--session before the PR" "$rc $calls"
for bad in "unsubscribe o/r#9 --session" "unsubscribe o/r#9 --session abc" "unsubscribe o/r#9 --session $other_sid --session $other_sid" \
	"subscribe o/r#9 --session $other_sid" "unsubscribe --session $other_sid"; do
	run CLAUDE_CODE_SESSION_ID=$sid -- ${bad}
	record "2 0" "rejects: $bad" "$rc $(lines "$calls")"
done

# --- failures -------------------------------------------------------------

run -- subscribe o/r#1
record "1 0" "no session id: exit 1, the notifier never runs" "$rc $(lines "$calls")"
record "pr-subscription: no session id (CLAUDE_CODE_SESSION_ID), so o/r#1 wasn't subscribed" "no session id: says so" "$out"

run CLAUDE_CODE_SESSION_ID=$sid STUB_RC=1 STUB_OUT=$'pr-notifier: another pr-notifier command has held the lock\nfor five minutes' \
	-- subscribe o/r#1
record 1 "the notifier fails: exit 1" "$rc"
record "pr-subscription: pr-notifier subscribe o/r#1 failed (exit 1): pr-notifier: another pr-notifier command has held the lock for five minutes" \
	"the notifier fails: its output on one line" "$out"

# --- unsubscribe ----------------------------------------------------------

run CLAUDE_CODE_SESSION_ID=$sid -- unsubscribe https://github.com/o/r/pull/9
record "0 unsubscribe o/r#9 --with-usage-watch sid=$sid" "unsubscribe this session" "$rc $calls"

# --- usage-unwatch (#367) ----------------------------------------------------

# The pr-notifier plugin's StopFailure hook signs a session up, so the
# script has no usage-watch; it only drops a watch.
run CLAUDE_CODE_SESSION_ID=$sid -- usage-watch
record "2 0" "there is no usage-watch to run" "$rc $(lines "$calls")"
run CLAUDE_CODE_SESSION_ID=$sid STUB_OUT="pr-notifier: stopped watching 0b2c4d6e for a usage-limit reset" -- usage-unwatch
record "0 usage-unwatch sid=$sid" "usage-unwatch drops this session's watch, whatever its kind" "$rc $calls"
record "pr-subscription: pr-notifier: stopped watching 0b2c4d6e for a usage-limit reset" "and relays the notifier's line" "$out"
run -- usage-unwatch --session $other_sid
record "0 usage-unwatch --session $other_sid sid=" "usage-unwatch --session drops another session's" "$rc $calls"
run CLAUDE_CODE_SESSION_ID=$sid STUB_OLD=1 -- usage-unwatch
record "0 pr-subscription: this pr-notifier has no usage watch (an install older than 0.7.0), so the usage watch wasn't dropped" \
	"a notifier too old for usage watches has nothing to drop, which is no failure" "$rc $out"
run CLAUDE_CODE_SESSION_ID=$sid STUB_RC=1 STUB_OUT=boom -- usage-unwatch
record "1 pr-subscription: pr-notifier usage-unwatch failed (exit 1): boom" "a failed usage-unwatch says so" "$rc $out"
run CLAUDE_CODE_SESSION_ID=$sid CLAUDE_CODE_REMOTE=true -- usage-unwatch
record "0 0" "a cloud session skips it" "$rc $(lines "$calls")"
for bad in "usage-unwatch o/r#1" "usage-unwatch --session abc"; do
	run CLAUDE_CODE_SESSION_ID=$sid -- $bad
	record "2 0" "usage error: $bad" "$rc $(lines "$calls")"
done
run CLAUDE_CODE_SESSION_ID=$sid STUB_OLD=1 STUB_OUT="pr-notifier: unsubscribed" -- unsubscribe o/r#1
record "0 unsubscribe o/r#1 --with-usage-watch sid=$sid${nl}unsubscribe o/r#1 sid=$sid" \
	"a notifier too old for usage watches gets a plain unsubscribe" "$rc $calls"
record "pr-subscription: pr-notifier: unsubscribed" "which reports as done" "$out"
run CLAUDE_CODE_SESSION_ID=$sid STUB_RC=1 STUB_OUT=x -- unsubscribe o/r#1
record "1 1" "a failed unsubscribe fails once, with no fallback" "$rc $(lines "$calls")"

# --- every run prints exactly one line ------------------------------------

for args in "subscribe o/r#1" "unsubscribe o/r#1" "usage-unwatch"; do
	run CLAUDE_CODE_SESSION_ID=$sid STUB_OUT=$'line one\nline two' -- ${args}
	record 1 "one line of output: $args" "$(lines "$out")"
done

# --- wait (#358): 0 only when the notifier holds it --------------------------

A=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
run CLAUDE_CODE_SESSION_ID=$sid STUB_NAME='r #7: x' STUB_OUT="pr-notifier: waiting on ci for o/r#7" \
	-- wait https://github.com/o/r/pull/7 --for ci --head "$A"
record 0 "wait: registered is exit 0" "$rc"
record "wait o/r#7 --for ci --head $A --name r #7: x sid=$sid" "wait: a background session's wait, with its name" "$calls"
record "pr-subscription: pr-notifier: waiting on ci for o/r#7" "wait: relays the notifier's line" "$out"
run CLAUDE_CODE_SESSION_ID=$sid -- wait o/r#7 --for review --head "$A" --timeout 45m
record "wait o/r#7 --for review --head $A --timeout 45m sid=$sid" "wait: passes --timeout" "$calls"
run CLAUDE_CODE_SESSION_ID=$sid STUB_KIND=interactive -- wait o/r#7 --for ci --head "$A"
record "0 wait o/r#7 --for ci --head $A --in-place" "wait: a terminal session waits in place" "$rc ${calls% sid=*}"
# A kind that can't be read passes nothing: the notifier reads the row's kind
# when it delivers, so a background session isn't left unwakeable.
for k in none null; do
	run CLAUDE_CODE_SESSION_ID=$sid STUB_KIND=$k -- wait o/r#7 --for ci --head "$A"
	record "0 wait o/r#7 --for ci --head $A" "wait: a session whose kind reads $k isn't marked in place" "$rc ${calls% sid=*}"
done
run CLAUDE_CODE_SESSION_ID=$sid STUB_AGENTS_RC=1 -- wait o/r#7 --for ci --head "$A"
record "0 wait o/r#7 --for ci --head $A" "wait: nor is one whose listing fails" "$rc ${calls% sid=*}"

# Anything but 0 means wait in-turn, and each line says so.
run CLAUDE_CODE_SESSION_ID=$sid STUB_RC=1 STUB_OUT="pr-notifier: the notifier's check hasn't run yet, so no wake can be promised; wait in-turn instead" \
	-- wait o/r#7 --for ci --head "$A"
record 1 "wait: a refusal is exit 1" "$rc"
record "pr-subscription: pr-notifier wait o/r#7 failed (exit 1): pr-notifier: the notifier's check hasn't run yet, so no wake can be promised; wait in-turn instead; wait in-turn with pr-wait.sh" \
	"wait: and says so" "$out"
run CLAUDE_CODE_SESSION_ID=$sid STUB_OLD=1 -- wait o/r#7 --for ci --head "$A"
record 3 "wait: a notifier too old for waits is a skip, exit 3" "$rc"
record "pr-subscription: this pr-notifier doesn't hold waits (an install older than 0.8.0), so the ci wait on o/r#7 wasn't registered; wait in-turn with pr-wait.sh" \
	"wait: which says to wait in-turn" "$out"
run CLAUDE_CODE_SESSION_ID=$sid CLAUDE_CODE_REMOTE=true -- wait o/r#7 --for ci --head "$A"
record "3 0" "wait: a cloud session skips, exit 3, without calling the notifier" "$rc $(lines "$calls")"
mv "$stub" "$tmp/stub.away"
run CLAUDE_CODE_SESSION_ID=$sid -- wait o/r#7 --for ci --head "$A"
record 3 "wait: no notifier installed is exit 3" "$rc"
mv "$tmp/stub.away" "$stub"
run -- wait o/r#7 --for ci --head "$A"
record "1 0" "wait: no session id is exit 1" "$rc $(lines "$calls")"
case $out in *"wait in-turn with pr-wait.sh") said=yes ;; *) said=no ;; esac
record yes "wait: and its line says to wait in-turn" "$said"
for bad in "--for lint --head $A" "--head $A" "--for ci" "--for ci --head aaaa" "--for ci --head $A --timeout soon" "--for ci --head $A --session $sid"; do
	# shellcheck disable=SC2086
	run CLAUDE_CODE_SESSION_ID=$sid -- wait o/r#7 $bad
	record "2 0" "wait: rejects '$bad'" "$rc $(lines "$calls")"
done
run CLAUDE_CODE_SESSION_ID=$sid -- subscribe o/r#7 --for ci
record 2 "--for is for wait only" "$rc"
# --bot names the engaged review bot, and the notifier judges it: a bot
# pr-wait.sh can't read (Codex, until #260) is refused, to be waited in-turn.
run CLAUDE_CODE_SESSION_ID=$sid -- wait o/r#7 --for review --head "$A" --bot codex
record "wait o/r#7 --for review --head $A --bot codex sid=$sid" "wait: passes --bot" "$calls"
run CLAUDE_CODE_SESSION_ID=$sid STUB_RC=1 STUB_OUT="pr-notifier: pr-wait.sh has no wait for the bot 'codex', so its review can't be held; wait in-turn instead" \
	-- wait o/r#7 --for review --head "$A" --bot codex
case $out in *"has no wait for the bot 'codex'"*"wait in-turn with pr-wait.sh") said=yes ;; *) said=no ;; esac
record "1 yes" "wait: a bot the notifier can't hold is exit 1, and says to wait in-turn" "$rc $said"
for bad in "--for ci --head $A --bot copilot" "--for review --head $A --bot Codex!" "--for review --head $A --bot"; do
	# shellcheck disable=SC2086
	run CLAUDE_CODE_SESSION_ID=$sid -- wait o/r#7 $bad
	record "2 0" "wait: rejects '$bad'" "$rc $(lines "$calls")"
done

# --- the docs' one-liners --------------------------------------------------

# Prints the first line, in any fenced code block of <file>, that ends with
# <text> (so `unsubscribe <pr url>` skips the --session form, whichever block
# each is in).
fenced_line_ending() { # fenced_line_ending <file> <text>
	awk -v t="$2" '
		/^[ \t]*```/ { in_block = !in_block; next }
		in_block && length($0) >= length(t) && substr($0, length($0) - length(t) + 1) == t { print; exit }
	' "$1"
}

# Runs that line as the docs show it, with its placeholders filled in and the
# plugin root pointing at this checkout.
run_doc() { # run_doc <file> <text> [VAR=value ...]
	local file=$1 text=$2 line
	shift 2
	line=$(fenced_line_ending "$file" "$text" |
		sed -e 's|<pr url>|https://github.com/o/r/pull/5|g' -e "s|<session id>|$other_sid|g" -e "s|<sha>|$A|g" -e 's|<bot>|copilot|g')
	record yes "doc line found: $text in ${file#"$skill"/}" "$([ -n "$line" ] && echo yes || echo no)"
	: >"$STUB_ARGS"
	env -i PATH="$PATH" HOME="$tmp/home" STUB_ARGS="$STUB_ARGS" CLAUDE_TICKET_WORKFLOW_ROOT="$plugin" \
		PR_SUBSCRIPTION_CLAUDE="$tmp/claude" "$@" \
		bash -c "$line" >/dev/null 2>&1
	calls=$(cat "$STUB_ARGS")
}

run_doc "$skill/SKILL.md" 'pr-subscription.sh" subscribe <pr url>' CLAUDE_CODE_SESSION_ID=$sid
record "subscribe o/r#5 sid=$sid" "START Step 9's subscribe runs as documented" "$calls"
run_doc "$skill/notifier.md" 'pr-subscription.sh" subscribe <pr url>' CLAUDE_CODE_SESSION_ID=$sid
record "subscribe o/r#5 sid=$sid" "notifier.md's subscribe runs as documented" "$calls"
run_doc "$skill/notifier.md" 'pr-subscription.sh" unsubscribe <pr url>' CLAUDE_CODE_SESSION_ID=$sid
record "unsubscribe o/r#5 --with-usage-watch sid=$sid" "notifier.md's unsubscribe runs as documented" "$calls"
run_doc "$skill/notifier.md" 'pr-subscription.sh" unsubscribe <pr url> --session <session id>' CLAUDE_CODE_SESSION_ID=$sid
record "unsubscribe o/r#5 --with-usage-watch --session $other_sid sid=$sid" "notifier.md's unsubscribe --session runs as documented" "$calls"
run_doc "$skill/phases/finish.md" 'pr-subscription.sh" unsubscribe <pr url>' CLAUDE_CODE_SESSION_ID=$sid
record "unsubscribe o/r#5 --with-usage-watch sid=$sid" "FINISH Step 3's unsubscribe runs as documented" "$calls"
run_doc "$skill/phases/finish.md" 'pr-subscription.sh" unsubscribe <pr url> --session <session id>' CLAUDE_CODE_SESSION_ID=$sid
record "unsubscribe o/r#5 --with-usage-watch --session $other_sid sid=$sid" "FINISH Step 2's unsubscribe of the child runs as documented" "$calls"
head_now=$(git -C "$plugin" rev-parse HEAD)
run_doc "$skill/SKILL.md" 'wait <pr url> --for ci --head "$(git rev-parse HEAD)"' CLAUDE_CODE_SESSION_ID=$sid
record "wait o/r#5 --for ci --head $head_now sid=$sid" "START Step 8's park on CI runs as documented" "$calls"
run_doc "$skill/notifier.md" 'pr-subscription.sh" wait <pr url> --for ci --head <sha>' CLAUDE_CODE_SESSION_ID=$sid
record "wait o/r#5 --for ci --head $A sid=$sid" "notifier.md's park on CI runs as documented" "$calls"
run_doc "$skill/notifier.md" 'pr-subscription.sh" wait <pr url> --for review --head <sha> --bot <bot>' CLAUDE_CODE_SESSION_ID=$sid
record "wait o/r#5 --for review --head $A --bot copilot sid=$sid" "notifier.md's park on a review runs as documented" "$calls"
run_doc "$skill/notifier.md" 'pr-subscription.sh" usage-unwatch --session <session id>' CLAUDE_CODE_SESSION_ID=$sid
record "usage-unwatch --session $other_sid sid=$sid" "notifier.md's usage-unwatch --session runs as documented" "$calls"

finish
