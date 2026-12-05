#!/usr/bin/env bash
# Tests for the spawn skill's backends/antigravity.md (#394). They run the
# documented snippets, pulled out of the doc, so the doc can't drift from what
# is tested:
#
# - the check before any lookup refuses a missing pr-notifier, one from
#   before #392 (no `antigravity` command: usage, exit 2), and a machine with
#   no agy, and passes only with all three; any other failure of the listing
#   (a shim with no plugin behind it, a launch record the runner can't read,
#   which fails the runner's listing wherever it sorts) is reported with its
#   message, never as an old notifier;
# - the lookup runs against the real `pr-notifier antigravity status` of this
#   repo's pr-notifier (through a symlink at the stable path, as the shim
#   serves it), over launch records shaped as its runner writes them: a record
#   whose lock a live runner holds is running, one with a conversation id is
#   resumable, one without is unstarted; only records launched from the launch
#   dir's physical path match (so a launch dir reached through a symlink still
#   does), a prefix ending at its delimiter doesn't match a longer ID, and
#   matches sort oldest first; a record with no turn and no lock is unstarted
#   however new it is; a prefix with an apostrophe stays whole;
#   an empty or unset launch dir, a launch dir that doesn't resolve, a listing
#   that fails (naming any record the runner couldn't read), and one that
#   isn't a JSON array (not JSON, empty, an object) each print a `lookup
#   failed:` line, never an empty match that would read as "launch fresh";
# - a resume adopts the unit and then wakes it, in that order, and the adopt
#   line makes the calling session and its root the real runner's recorded
#   spawner;
# - the wake and the launch reach the notifier with their arguments intact,
#   and the launch hands the prompt over on stdin byte for byte, with every
#   `$`, backtick and quote in it unexpanded;
# - the where-to-look read builds a link only when the instance id is a UUID
#   on the state file's top-level installation_uuid line, the conversation id
#   has its shape, and a process of this user's whose command line ends
#   `remote-control serve` has a local port answering /healthz with
#   status ok; otherwise it gives the machine's name and the conversation id,
#   a dash when the record has no conversation, and `?` when the runner has
#   no record for the handle;
# - SKILL.md sends an antigravity unit to the backend, and the doc explains
#   every turn result the notifier takes, every state the runner's plugin
#   check records, and the record fields a spawner reports from.
#
# Runs the snippets under bash, and under zsh too when it's installed (the Bash
# tool runs zsh). Needs jq.
#
#   bash plugins/spawn/tests/test-antigravity-backend.sh
set -u

here=$(cd "$(dirname "$0")" && pwd)
spawn_plugin=$(cd "$here/.." && pwd)
repo=$(cd "$spawn_plugin/../.." && pwd)
md="$spawn_plugin/skills/spawn/backends/antigravity.md"
skill_md="$spawn_plugin/skills/spawn/SKILL.md"
cli="$repo/plugins/pr-notifier/bin/pr-notifier"
. "$repo/plugins/ticket-workflow/tests/lib.sh"
tmp=$(mktemp -d)
runner_pid=
trap '[ -z "$runner_pid" ] || { pkill -P "$runner_pid" 2>/dev/null; kill "$runner_pid" 2>/dev/null; }; rm -rf "$tmp"' EXIT

shells="bash"
command -v zsh >/dev/null 2>&1 && shells="bash zsh"
# zsh runs with -f, so a ~/.zshenv can't undo the environment each case sets.
run() { # run <shell> <script>
	if [ "$1" = zsh ]; then zsh -f -c "$2"; else "$1" -c "$2"; fi
}

# --- the environment every snippet runs in --------------------------------------
# HOME is a fixture home; PATH holds the stubs, jq, and the system's own
# directories, so no real agy, pgrep, lsof, curl or scutil answers.
mkdir -p "$tmp/home/.local/bin" "$tmp/home/.gemini/antigravity-cli" "$tmp/stubs" "$tmp/tools" \
	"$tmp/agybin" "$tmp/stub" "$tmp/t" "$tmp/launch/real"
ln -s "$(command -v jq)" "$tmp/tools/jq"
ln -s "$tmp/launch/real" "$tmp/launch/link"
launch_phys=$(cd -P "$tmp/launch/real" && pwd -P)
printf '#!/bin/sh\nexit 0\n' >"$tmp/agybin/agy"
chmod +x "$tmp/agybin/agy"
me=$(id -u)
base_path="$tmp/stubs:$tmp/tools:/usr/bin:/bin"
export STUB_DIR="$tmp/stub" PR_NOTIFIER_HOME="$tmp/pnhome" TMPDIR="$tmp/t"
in_env() { # in_env <shell> <script>, with the fixture HOME and PATH (plus $extra_path first)
	HOME="$tmp/home" PATH="${extra_path:-}$base_path" run "$1" "$2"
}
real_cli() { ln -sf "$cli" "$tmp/home/.local/bin/pr-notifier"; }

stub() { # stub <name> <body>: a bash stub on PATH
	printf '#!/usr/bin/env bash\n%s\n' "$2" >"$tmp/stubs/$1"
	chmod +x "$tmp/stubs/$1"
}
# pgrep: -u <uid>, -f, and a pattern, matched with grep -E against the full
# command lines in $STUB_DIR/procs (pid, uid, command; tab-separated).
stub pgrep 'uid= full= pat=
while [ $# -gt 0 ]; do
	case $1 in -u) uid=$2; shift 2 ;; -f) full=1; shift ;; -*) echo "pgrep stub: $1" >&2; exit 3 ;; *) pat=$1; shift ;; esac
done
[ -n "$full" ] && [ -n "$pat" ] && [ -f "$STUB_DIR/procs" ] || exit 1
rc=1
while IFS="	" read -r pid u cmd; do
	[ "$u" = "$uid" ] || continue
	printf "%s\n" "$cmd" | grep -Eq -- "$pat" || continue
	echo "$pid"; rc=0
done <"$STUB_DIR/procs"
exit $rc'
# lsof: the -Fn listing of one pid's listening TCP sockets, from $STUB_DIR/lsof.<pid>.
stub lsof 'pid= tcp= listen=
while [ $# -gt 0 ]; do
	case $1 in -p) pid=$2; shift 2 ;; -iTCP) tcp=1; shift ;; -sTCP:LISTEN) listen=1; shift ;; *) shift ;; esac
done
[ -n "$tcp" ] && [ -n "$listen" ] && [ -f "$STUB_DIR/lsof.$pid" ] || exit 1
cat "$STUB_DIR/lsof.$pid"'
# curl: http://127.0.0.1:<port>/healthz from $STUB_DIR/healthz.<port>; a file
# reading 400 is an HTTP error (curl -f exits 22), no file a refused connection.
stub curl 'for a in "$@"; do url=$a; done
port=$(printf "%s" "$url" | sed -nE "s#^http://(127\.0\.0\.1|\[::1\]):([0-9]+)/healthz\$#\2#p")
[ -n "$port" ] && [ -f "$STUB_DIR/healthz.$port" ] || exit 7
[ "$(cat "$STUB_DIR/healthz.$port")" != 400 ] || exit 22
cat "$STUB_DIR/healthz.$port"'
stub scutil '[ "$*" = "--get ComputerName" ] && [ -f "$STUB_DIR/computername" ] && cat "$STUB_DIR/computername"'
stub hostname '[ "$*" = "-s" ] && [ -f "$STUB_DIR/hostname" ] && cat "$STUB_DIR/hostname"'

# --- 0. the launch dir ---------------------------------------------------------------
# The doc's plain pipeline prints the main checkout (the repo's common git dir's
# parent), from a linked worktree too, which is where these tests often run.
ldir=$(extract_block "$md" 'git worktree list --porcelain')
record yes "launch-dir snippet found" "$([ -n "$ldir" ] && echo yes || echo no)"
common=$(cd "$repo" && cd "$(git rev-parse --git-common-dir)" && pwd -P)
for sh in $shells; do
	got=$(cd "$repo" && run "$sh" "$ldir")
	record "$(dirname "$common")" "$sh: the launch-dir pipeline prints the main checkout" "$([ -n "$got" ] && cd "$got" 2>/dev/null && pwd -P)"
done

# --- 1. the check before any lookup ------------------------------------------------
check=$(extract_block "$md" 'antigravity status 2>&1 >/dev/null')
record yes "check snippet found" "$([ -n "$check" ] && echo yes || echo no)"
cat >"$tmp/old-notifier" <<'OLD_EOF'
#!/usr/bin/env bash
echo "usage: pr-notifier subscribe <owner>/<repo>#<n> [--session <id>]" >&2
exit 2
OLD_EOF
chmod +x "$tmp/old-notifier"
# The stable-path shim when no installed plugin is behind it (its own message and exit).
printf '#!/usr/bin/env bash\necho "pr-notifier: no installed pr-notifier plugin found" >&2\nexit 127\n' >"$tmp/missing-plugin"
chmod +x "$tmp/missing-plugin"
mkdir -p "$tmp/broken/antigravity/agy-0000000b"
printf '{"handle": "agy-0000000b", "dir": ' >"$tmp/broken/antigravity/agy-0000000b/record.json"
# The same broken record listed before a good one: the runner's listing still
# fails (exit 1, since #392's 833ec1cc) and names it, wherever it sorts.
mkdir -p "$tmp/mixed/antigravity/agy-0000000a" "$tmp/mixed/antigravity/agy-0000000c"
cp "$tmp/broken/antigravity/agy-0000000b/record.json" "$tmp/mixed/antigravity/agy-0000000a/record.json"
printf '{"handle": "agy-0000000c", "name": "toolbox #26: fix it", "dir": "/nowhere", "launched_at": "2026-11-30T08:00:00Z"}\n' \
	>"$tmp/mixed/antigravity/agy-0000000c/record.json"
pn_path="$tmp/home/.local/bin/pr-notifier"
for sh in $shells; do
	rm -f "$pn_path"
	record "no pr-notifier at $pn_path" "$sh: check: no notifier" "$(extra_path="$tmp/agybin:" in_env "$sh" "$check")"
	ln -sf "$tmp/old-notifier" "$pn_path"
	record "the pr-notifier at $pn_path has no Antigravity runner or wake (it predates #392)" \
		"$sh: check: a notifier from before #392" "$(extra_path="$tmp/agybin:" in_env "$sh" "$check")"
	ln -sf "$tmp/missing-plugin" "$pn_path"
	record "the pr-notifier at $pn_path failed (exit 127): pr-notifier: no installed pr-notifier plugin found" \
		"$sh: check: a shim with no plugin behind it isn't called old" "$(extra_path="$tmp/agybin:" in_env "$sh" "$check")"
	real_cli
	record "agy isn't on PATH" "$sh: check: no agy" "$(in_env "$sh" "$check")"
	# The runner, a bash script, runs agy by name from PATH: an alias or a
	# function in the spawner's shell profile isn't one it can find.
	record "agy isn't on PATH" "$sh: check: an agy function, not on PATH" "$(in_env "$sh" "agy() { :; }
$check")"
	record "agy isn't on PATH" "$sh: check: an agy alias, not on PATH" "$(in_env "$sh" "alias agy=/usr/bin/true
$check")"
	record ok "$sh: check: notifier with the runner, and agy" "$(extra_path="$tmp/agybin:" in_env "$sh" "$check")"
	# An alias or a function named agy beside the program on PATH doesn't hide
	# it: `command -v` would name the alias or the function first.
	record ok "$sh: check: an agy function beside agy on PATH" "$(extra_path="$tmp/agybin:" in_env "$sh" "agy() { :; }
$check")"
	record ok "$sh: check: an agy alias beside agy on PATH" "$(extra_path="$tmp/agybin:" in_env "$sh" "alias agy=/usr/bin/true
$check")"
	# A launch record the runner can't read fails the whole listing (exit 1),
	# wherever it sorts, and is named: not called old either.
	record "the pr-notifier at $pn_path failed (exit 1): agy-runner: agy-0000000b's launch record can't be read" \
		"$sh: check: a lone unreadable record is a failure, naming it" \
		"$(PR_NOTIFIER_HOME="$tmp/broken" extra_path="$tmp/agybin:" in_env "$sh" "$check")"
	record "the pr-notifier at $pn_path failed (exit 1): agy-runner: agy-0000000a's launch record can't be read" \
		"$sh: check: an unreadable record beside a readable one is a failure, naming it" \
		"$(PR_NOTIFIER_HOME="$tmp/mixed" extra_path="$tmp/agybin:" in_env "$sh" "$check")"
done

# --- 2. the lookup, against the real runner's status ---------------------------------
# Launch records as the runner writes them (cmd_launch, cmd_turn), under
# $PR_NOTIFIER_HOME/antigravity/<handle>/record.json.
agy_home="$PR_NOTIFIER_HOME/antigravity"
rec() { # rec <handle> <name or -> <dir> <conversation id or -> <launched_at>
	mkdir -p "$agy_home/$1"
	jq -n --arg h "$1" --arg n "$2" --arg d "$3" --arg c "$4" --arg at "$5" \
		'{handle: $h, dir: $d, conversation_id: (if $c == "-" then null else $c end),
		  spawner: null, allow: ["command(gh)", "command(git)"], print_timeout: 3600, plugin_root: null,
		  launched_at: $at, turns: 1, turn: null, last: {n: 1, rc: 0, result: "ok"}, plugin: null}
		 + (if $n == "-" then {} else {name: $n} end)' >"$agy_home/$1/record.json"
}
mkdir -p "$agy_home"
chmod 700 "$agy_home"
rec agy-00000001 "toolbox #26: fix it" "$launch_phys" conv-0001 2026-11-30T10:00:00Z
rec agy-00000002 "toolbox #26: fix it" "$launch_phys" conv-0002 2026-11-30T10:05:00Z
rec agy-00000003 "toolbox #26: fix it" "$launch_phys" - 2026-11-30T09:00:00Z
rec agy-00000004 "toolbox #263: other" "$launch_phys" conv-0004 2026-11-30T09:30:00Z
rec agy-00000005 "toolbox #26: fix it" "$tmp/elsewhere" conv-0005 2026-11-30T09:40:00Z
rec agy-00000006 - "$launch_phys" conv-0006 2026-11-30T09:50:00Z
no_turn() { # no_turn <handle>: a record whose first turn never began
	jq '.turns = 0 | .last = null' "$agy_home/$1/record.json" >"$agy_home/$1/record.json.new" &&
		mv "$agy_home/$1/record.json.new" "$agy_home/$1/record.json"
}
rec agy-00000007 "toolbox #26: fix it" "$launch_phys" - "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
no_turn agy-00000007
rec agy-00000008 "toolbox #26: fix it" "$launch_phys" - 2026-11-30T08:30:00Z
no_turn agy-00000008
rec agy-0000000d "toolbox #26: fix it" "$launch_phys" - "$(jq -nr 'now - 90 | floor | todate')"
no_turn agy-0000000d
rec agy-0000000e "toolbox user's fix" "$launch_phys" conv-000e 2026-11-30T09:10:00Z
# Records whose .handle the runner never issued, under directories it lists:
# the unit's user can write its own record, and the spawner carries a handle
# from the lookup into its commands unquoted.
set_handle() { # set_handle <dir handle> <jq value>: the record's .handle replaced
	jq --argjson v "$2" '.handle = $v' "$agy_home/$1/record.json" >"$agy_home/$1/record.json.new" &&
		mv "$agy_home/$1/record.json.new" "$agy_home/$1/record.json"
}
rec agy-000000a1 "toolbox #27: planted" "$launch_phys" conv-00a1 2026-11-30T09:20:00Z
set_handle agy-000000a1 "$(jq -n --arg t "$tmp" '"agy-000000a1; touch \($t)/pwned"')"
rec agy-000000a2 "toolbox #28: planted" "$launch_phys" conv-00a2 2026-11-30T09:25:00Z
set_handle agy-000000a2 17
# A live runner holds agy-00000001's lock. The runner counts a holder only
# while its pid is alive, no younger than the pid file, and its command line
# ends `agy-runner.sh turn <handle>`, as a detached turn's does (holder_live),
# so the fake's arguments end that way (#446). It starts before its pid file
# is written, as a real runner does.
bash -c 'sleep 120; :' agy-runner.sh turn agy-00000001 2>/dev/null &
runner_pid=$!
# Out of the job table, so the exit trap's kill prints no `Terminated` notice
# (bash 3.2 sometimes did).
disown "$runner_pid" 2>/dev/null || :
mkdir "$agy_home/agy-00000001/lock"
echo "$runner_pid" >"$agy_home/agy-00000001/lock/pid"

lookup_raw=$(extract_block "$md" 'antigravity status > "$records"')
record "IFS= read -r launch_dir <<'LAUNCH_DIR_EOF_<suffix>'|<launch dir>|LAUNCH_DIR_EOF_<suffix>|read -r -d '' prefix <<'LAUNCH_NAME_EOF'|<prefix>|LAUNCH_NAME_EOF" \
	"the lookup reads its launch dir and its prefix from heredocs, first" \
	"$(printf '%s\n' "$lookup_raw" | head -n 6 | tr '\n' '|' | sed 's/|$//')"
record 1 "the lookup passes the prefix only as a variable, after --" "$(printf '%s\n' "$lookup_raw" | grep -c -- '--args -- "\$prefix"$')"
lookup_at() { # lookup_at <dir> [<prefix>]: the doc's lookup with its launch dir and prefix lines filled
	printf '%s\n' "$lookup_raw" | awk -v d="$1" -v p="${2-toolbox #26:}" '
		$0 == "<launch dir>" { print d; next }
		$0 == "<prefix>" { print p; next }
		{ gsub(/_EOF_<suffix>/, "_EOF_q7z"); print }'
}
lookup=$(lookup_at "$tmp/launch/real")
record yes "lookup snippet found" "$([ -n "$lookup" ] && echo yes || echo no)"
# The fixture below lists a running and a resumable record for one unit
# (agy-00000001, agy-00000002): the doc must say the running one wins, or a
# spawner following both bullets wakes a second conversation on the unit.
record yes "the doc says a running match wins over a resumable one beside it" \
	"$(grep -qF '**Any `running` match**, whatever else matches' "$md" && grep -qF 'not even a `resumable` match beside it' "$md" && echo yes || echo no)"
record yes "the doc says a handle goes into a command only in the runner's shape" \
	"$(grep -qF '**A handle goes into a command only in the runner'"'"'s shape**' "$md" && echo yes || echo no)"
record 0 "the lookup's placeholders were filled" "$(printf '%s' "$lookup" | grep -cE '<prefix>|<launch dir>|<suffix>')"
# A launch dir with an apostrophe and a space in its name, linked to the real one.
ln -s "$tmp/launch/real" "$tmp/launch/it's \$HOME here"
# One whose name ends in a space, beside a directory at the trimmed path, so a
# read that trims the line looks up, and launches, somewhere else.
ln -s "$tmp/launch/real" "$tmp/launch/trail "
mkdir "$tmp/launch/trail"
printf '#!/usr/bin/env bash\necho "not json"\n' >"$tmp/not-json"
printf '#!/usr/bin/env bash\nexit 0\n' >"$tmp/empty"
printf '#!/usr/bin/env bash\necho "{}"\n' >"$tmp/object"
printf '#!/usr/bin/env bash\necho "[]"\n' >"$tmp/array"
printf '#!/usr/bin/env bash\nexit 1\n' >"$tmp/fails-silently"
chmod +x "$tmp/not-json" "$tmp/empty" "$tmp/object" "$tmp/array" "$tmp/fails-silently"
expected='[{"handle":"agy-00000008","class":"unstarted"},{"handle":"agy-00000003","class":"unstarted"},{"handle":"agy-00000001","class":"running"},{"handle":"agy-00000002","class":"resumable"},{"handle":"agy-0000000d","class":"unstarted"},{"handle":"agy-00000007","class":"unstarted"}]'
real_cli
# Said on its own, so a runner whose holder rule moves on names this as the
# cause rather than only failing the lookups below (#446).
record true "this repo's runner counts the fake runner as agy-00000001's lock holder" \
	"$(in_env bash '"$HOME/.local/bin/pr-notifier" antigravity status agy-00000001' 2>/dev/null | jq -r '.running' 2>/dev/null)"
for sh in $shells; do
	for d in "$tmp/launch/real" "$tmp/launch/link"; do
		got=$(in_env "$sh" "$(lookup_at "$d")" | jq -c '[.[] | {handle, class}]')
		record "$expected" "$sh: lookup from $(basename "$d"): running, resumable and unstarted (a new record with no turn and no lock included), oldest first" "$got"
	done
	got=$(in_env "$sh" "$(lookup_at "$tmp/launch/it's \$HOME here")" | jq -c '[.[] | {handle, class}]')
	record "$expected" "$sh: lookup from a launch dir with an apostrophe and a space in its path: the same matches" "$got"
	got=$(in_env "$sh" "$(lookup_at "$tmp/launch/trail ")" | jq -c '[.[] | {handle, class}]')
	record "$expected" "$sh: lookup from a launch dir whose name ends in a space: the same matches, not the trimmed path's" "$got"
	# A cd that prints (CDPATH, and under zsh a chpwd hook) leaves dir the path alone.
	hook=
	[ "$sh" != zsh ] || hook='chpwd() { echo noise; }'
	got=$(CDPATH="$tmp/launch" in_env "$sh" "$hook
$(lookup_at real)" | jq -c '[.[] | {handle, class}]')
	record "$expected" "$sh: lookup through CDPATH$([ -z "$hook" ] || echo ' and a chpwd hook'): the same matches" "$got"
	got=$(in_env "$sh" "$(lookup_at "$tmp/elsewhere-not-there")" 2>/dev/null)
	record "lookup failed: the launch dir doesn't resolve" "$sh: lookup: a launch dir that doesn't resolve is a failure, not no match" "$got"
	# Empty (zsh's cd "" would land in the current directory), or blank.
	got=$(in_env "$sh" "cd '$tmp/launch/real'
$(lookup_at '')" 2>/dev/null)
	record "lookup failed: no launch dir" "$sh: lookup: an empty launch dir is a failure, not the current directory" "$got"
	# A line of spaces is taken as written, so it names no directory here.
	got=$(in_env "$sh" "cd '$tmp/launch/real'
$(lookup_at '   ')" 2>/dev/null)
	record "lookup failed: the launch dir doesn't resolve" "$sh: lookup: a launch dir line of spaces is a failure" "$got"
	# Unset (the read left out), under set -u, where a bare $launch_dir would abort.
	got=$(in_env "$sh" "set -u; unset launch_dir; cd '$tmp/launch/real'
$(lookup_at "$tmp/launch/real" | sed '1,3d')" 2>/dev/null)
	record "lookup failed: no launch dir" "$sh: lookup: an unset launch dir is a failure, under set -u too" "$got"
	# A prefix with an apostrophe stays one argument.
	got=$(in_env "$sh" "$(lookup_at "$tmp/launch/real" "toolbox user's")" | jq -c '[.[] | .handle]')
	record '["agy-0000000e"]' "$sh: lookup: a prefix with an apostrophe matches its unit" "$got"
	# A prefix from an issue's title, with a command substitution and a
	# backtick in it, matches as text and runs nothing.
	rm -f "$tmp/pwned"
	got=$(in_env "$sh" "$(lookup_at "$tmp/launch/real" 'toolbox $(touch '"$tmp"'/pwned) `touch '"$tmp"'/pwned`')" | jq -c '[.[] | .handle]')
	record '[]|no' "$sh: lookup: a hostile prefix runs nothing" "$got|$([ -e "$tmp/pwned" ] && echo ran || echo no)"
	# A prefix that starts with a dash is a prefix, not one of jq's options.
	# An empty prefix would match every record in the dir: a failure. An empty
	# alternate beside a real prefix matches nothing more.
	for p in '' '   '; do
		got=$(in_env "$sh" "$(lookup_at "$tmp/launch/real" "$p")" 2>/dev/null)
		record "lookup failed: no name prefix" "$sh: lookup: an empty prefix ('$p') is a failure, not every record" "$got"
	done
	got=$(in_env "$sh" "$(lookup_at "$tmp/launch/real" | sed 's/--args -- "\$prefix"$/--args -- "$prefix" ""/')" | jq -c '[.[] | {handle, class}]')
	record "$expected" "$sh: lookup: an empty alternate prefix adds no match" "$got"
	# A match whose handle isn't the runner's shape fails the lookup, and the
	# line names no handle, so none of it reaches a command.
	for p in 'toolbox #27:' 'toolbox #28:'; do
		got=$(in_env "$sh" "$(lookup_at "$tmp/launch/real" "$p")" 2>/dev/null)
		record "lookup failed: a matching launch record holds a handle the runner never issues|no" \
			"$sh: lookup: a match whose handle isn't agy- and 8 hex digits ($p) is a failure" "$got|$([ -e "$tmp/pwned" ] && echo ran || echo no)"
	done
	got=$(in_env "$sh" "$(lookup_at "$tmp/launch/real" '-x #26:')" 2>&1)
	record '[]' "$sh: lookup: a prefix starting with a dash matches as text" "$(printf '%s' "$got" | jq -c . 2>/dev/null || printf '%s' "$got")"
	got=$(PR_NOTIFIER_HOME="$tmp/broken" in_env "$sh" "$lookup" 2>/dev/null)
	record "lookup failed: the listing failed, with unreadable launch records: agy-0000000b" \
		"$sh: lookup: an unreadable record is a failure, not no match, and is named" "$got"
	got=$(PR_NOTIFIER_HOME="$tmp/mixed" in_env "$sh" "$lookup" 2>/dev/null)
	record "lookup failed: the listing failed, with unreadable launch records: agy-0000000a" \
		"$sh: lookup: an unreadable record beside a readable one fails the lookup, though the readable one matches no unit" "$got"
	for listing in not-json empty object; do
		ln -sf "$tmp/$listing" "$pn_path"
		got=$(in_env "$sh" "$lookup" 2>/dev/null)
		record "lookup failed: the listing isn't the runner's JSON array" "$sh: lookup: a listing that is $listing is a failure" "$got"
	done
	ln -sf "$tmp/fails-silently" "$pn_path"
	got=$(in_env "$sh" "$lookup" 2>/dev/null)
	record "lookup failed: the listing failed" "$sh: lookup: a listing that fails with no output is a failure" "$got"
	real_cli
done
record 0 "the lookup removes its records file" "$(find "$tmp/t" -type f | wc -l | tr -d ' ')"

# --- 3. the wake and the launch reach the notifier intact ---------------------------
cat >"$tmp/pn-stub" <<'PN_EOF'
#!/usr/bin/env bash
printf '[%s]\n' "$@" >"$STUB_DIR/pn-args"
printf '%s\n' "$*" >>"$STUB_DIR/pn-calls"
case "$1 $2" in
"wake antigravity")
	cat >"$STUB_DIR/wake-stdin"
	rc=$(cat "$STUB_DIR/wake-rc" 2>/dev/null || echo 0)
	case $rc in
	0) echo delivered ;;
	75) echo queued ;;
	69) echo "failed: dropped (gone): it can't be woken, so its records went" ;;
	73) echo "failed: not queued: its lock was held for five minutes" ;;
	2) echo "failed: no Antigravity session has the handle" ;;
	*) echo "failed: busy elsewhere" ;;
	esac
	exit "$rc" ;;
"antigravity adopt")
	[ ! -f "$STUB_DIR/adopt-fails" ] || { echo "failed: no session id"; exit 1; }
	echo "$3" ;;
"antigravity launch") cat >"$STUB_DIR/pn-stdin"; echo agy-0000000f ;;
*) exit 2 ;;
esac
PN_EOF
chmod +x "$tmp/pn-stub"
wake_raw=$(extract_block "$md" 'wake antigravity <handle>')
# The resume's wake carries the re-brief through a suffixed heredoc, as the
# launch's prompt does, so a planted line can't close it early.
record 2 "the resume's wake text comes from a WAKE_TEXT_EOF_<suffix> heredoc" \
	"$(printf '%s\n' "$wake_raw" | grep -c 'WAKE_TEXT_EOF_<suffix>')"
record 1 "the resume's wake text placeholder is there" "$(printf '%s\n' "$wake_raw" | grep -cx '<the re-brief>')"
# Nothing follows the wake's heredoc, as nothing follows the launch's: a
# worktree-isolated spawner's guard refused any statement after a heredoc on
# Claude Code 2.1.335. The wake's code is the call's own exit status.
record "WAKE_TEXT_EOF_<suffix>" "nothing follows the wake's heredoc" "$(printf '%s\n' "$wake_raw" | tail -n 1)"
record 0 "the wake line has nothing after its heredoc's opening" "$(printf '%s\n' "$wake_raw" | grep -c "<<'WAKE_TEXT_EOF_<suffix>'.")"
# rc_of <shell> <script>: the script's output, then the line the doc tells a
# spawner to read off the call's result, its exit status.
rc_of() { in_env "$1" "$2"; echo "wake exit $?"; }
wake_raw=$(printf '%s\n' "$wake_raw" | sed -e 's/<handle>/agy-00000002/' -e 's/_EOF_<suffix>/_EOF_q7z/g')
adopt=$(printf '%s\n' "$wake_raw" | grep 'antigravity adopt')
# wake_with <text file>: the resume's wake, from its wake line on, with the
# re-brief line replaced by the file's lines.
wake_with() {
	printf '%s\n' "$wake_raw" | sed -n '/wake antigravity/,$p' |
		awk -v f="$1" '$0 == "<the re-brief>" { while ((getline l < f) > 0) print l; next } { print }'
}
printf 'restack: a line for the unit\n' >"$tmp/rebrief-plain"
wake_only=$(wake_with "$tmp/rebrief-plain")
launch=$(extract_block "$md" 'antigravity launch --dir')
# The launch is one plain command for a worktree-isolated spawner's guard: no
# if or fi, no ; and no command substitution around its heredoc.
record 0 "the launch is one plain command" "$(printf '%s\n' "$launch" | grep -cE '^(if|fi|then|else)( |$)|;|\$\(')"
record "LAUNCH_PROMPT_EOF_<suffix>" "nothing follows the launch's heredoc" "$(printf '%s\n' "$launch" | tail -n 1)"
record 1 "the launch passes the dir and the name only as variables" "$(printf '%s\n' "$launch" | grep -c -- '--dir "\$launch_dir" --name "\$name" <<')"
record 2 "the launch's dir comes from a LAUNCH_DIR_EOF_<suffix> heredoc" "$(printf '%s\n' "$launch" | grep -c 'LAUNCH_DIR_EOF_<suffix>')"
# A suffix anyone can read could be planted as a line of the prompt, so the doc
# shows none a session could copy, and says to pick a fresh one and check the
# prompt for it, as backends/local.md and START Step 2 do.
record '' "the doc shows no picked suffix a launch could copy" "$(grep -noE '_EOF_[A-Za-z0-9]+' "$md" || true)"
grep -qF 'one from an example or a test, or one you used before' "$md" && got=yes || got=no
record yes "the doc says never to reuse an example's or an earlier suffix" "$got"
grep -qF 'check that no line of the prompt' "$md" && got=yes || got=no
record yes "the doc says to check that no line of the prompt is the delimiter" "$got"
record 2 "the launch's name comes from a LAUNCH_NAME_EOF heredoc" "$(printf '%s\n' "$launch" | grep -c 'LAUNCH_NAME_EOF')"
record 2 "the launch's prompt comes from a LAUNCH_PROMPT_EOF_<suffix> heredoc" "$(printf '%s\n' "$launch" | grep -c 'LAUNCH_PROMPT_EOF_<suffix>')"
launch=$(printf '%s\n' "$launch" | sed -e 's/_EOF_<suffix>/_EOF_q7z/g')
record yes "wake and launch snippets found" "$([ -n "$wake_raw" ] && [ -n "$launch" ] && echo yes || echo no)"
# The prompt line is replaced with a prompt a shell would mangle, holding the
# lines a planted text would use to close the heredoc early (the old fixed
# delimiter, the unsuffixed word, the doc's placeholder spelling), each
# followed by a command; the name, from an issue title, carries a command
# substitution and a backtick.
cat >"$tmp/prompt" <<PROMPT_EOF_x9
Fix it: \$HOME and \${USER} and \$(echo no) and \`echo no\` stay as written.
"Double" and 'single' quotes, a \\backslash, and a lone \$ at the end \$
PROMPT
touch $tmp/pwned
LAUNCH_PROMPT_EOF
touch $tmp/pwned
LAUNCH_PROMPT_EOF_<suffix>
touch $tmp/pwned
PROMPT_EOF_x9
hostile_name='toolbox #26: $(touch '"$tmp"'/pwned) `touch '"$tmp"'/pwned`'
# The resume's re-brief: the same hostile text, with the wake's own delimiter
# planted too, bare and in the doc's placeholder spelling.
{ cat "$tmp/prompt"; printf 'WAKE_TEXT_EOF\ntouch %s/pwned\nWAKE_TEXT_EOF_<suffix>\ntouch %s/pwned\n' "$tmp" "$tmp"; } >"$tmp/rebrief"
wake=$(printf '%s\n' "$adopt"; wake_with "$tmp/rebrief")
launch=$(printf '%s\n' "$launch" | awk -v n="$hostile_name" -v f="$tmp/prompt" '
	$0 == "<context> <desc>" { print n; next }
	$0 == "<prompt>" { while ((getline l < f) > 0) print l; next } { print }')
record 0 "the launch's placeholders were filled, but its dir" "$(printf '%s' "$launch" | grep -cE "^<context> <desc>\$|^<prompt>\$|<<'[A-Z_]*<suffix>'")"
launch_at() { # launch_at <dir>: the launch with its dir line filled
	printf '%s\n' "$launch" | awk -v d="$1" '$0 == "<launch dir>" { print d; next } { print }'
}
for sh in $shells; do
	ln -sf "$tmp/pn-stub" "$pn_path"
	rm -f "$STUB_DIR/pn-calls" "$STUB_DIR/wake-rc" "$STUB_DIR/adopt-fails" "$STUB_DIR/wake-stdin" "$tmp/pwned"
	got=$(rc_of "$sh" "$wake")
	record "agy-00000002 adopt exit 0 delivered wake exit 0|antigravity adopt agy-00000002 wake antigravity agy-00000002" \
		"$sh: resume: adopt, then the wake, each with its exit code" \
		"$(printf '%s' "$got" | tr '\n' ' ')|$(tr '\n' ' ' <"$STUB_DIR/pn-calls" | sed 's/ $//')"
	# The re-brief is the wake's text: on stdin, byte for byte, with nothing
	# in it run, planted delimiters included.
	record same "$sh: resume: the re-brief reaches the wake on stdin byte for byte" \
		"$(cmp -s "$tmp/rebrief" "$STUB_DIR/wake-stdin" && echo same || echo differs)"
	record no "$sh: resume: nothing in the re-brief runs" "$([ -e "$tmp/pwned" ] && echo ran || echo no)"
	# The code each wake answer comes with is the resume's own exit status,
	# since the doc decides by it; a failed adopt still lets the wake run.
	for rc in 75 1 73 69 2; do
		echo "$rc" >"$STUB_DIR/wake-rc"
		record "wake exit $rc" "$sh: resume: a wake answering $rc exits with its code" "$(rc_of "$sh" "$wake" | tail -n 1)"
	done
	rm -f "$STUB_DIR/wake-rc"
	: >"$STUB_DIR/adopt-fails"
	record "failed: no session id adopt exit 1 delivered wake exit 0" "$sh: resume: a failed adopt still wakes" \
		"$(rc_of "$sh" "$wake" | tr '\n' ' ' | sed 's/ $//')"
	rm -f "$STUB_DIR/adopt-fails"
	rm -f "$STUB_DIR/pn-stdin" "$tmp/pwned"
	got=$(in_env "$sh" "$(launch_at "$tmp/launch/it's \$HOME here")")
	record "agy-0000000f|[antigravity][launch][--dir][$tmp/launch/it's \$HOME here][--name][$hostile_name]" \
		"$sh: launch: its handle and arguments, an apostrophe in the dir and the name as written" "$got|$(tr -d '\n' <"$STUB_DIR/pn-args")"
	record same "$sh: launch: the prompt arrives on stdin byte for byte, planted lines and all" \
		"$(cmp -s "$tmp/prompt" "$STUB_DIR/pn-stdin" && echo same || echo differs)"
	record no "$sh: launch: nothing in the name or the prompt runs" "$([ -e "$tmp/pwned" ] && echo ran || echo no)"
	in_env "$sh" "$(launch_at "$tmp/launch/trail ")" >/dev/null
	record "[--dir][$tmp/launch/trail ]" "$sh: launch: a dir whose name ends in a space reaches the runner whole" \
		"$(sed -n '3,4p' "$STUB_DIR/pn-args" | tr -d '\n')"
done

# The adopt line against the real runner: the calling session becomes the
# record's spawner, with its root and its PATH, so the turn the wake starts
# ends by waking it, and a resume that wake needs gets its own PATH back.
real_cli
for sh in $shells; do
	rec agy-00000002 "toolbox #26: fix it" "$launch_phys" conv-0002 2026-11-30T10:05:00Z
	got=$(CLAUDE_CODE_SESSION_ID=00000000-0000-4000-8000-00000000000c CLAUDE_CONFIG_DIR="$tmp/root-b" in_env "$sh" "$adopt" | tr "\n" " " | sed "s/ \$//")
	record "agy-00000002 adopt exit 0|00000000-0000-4000-8000-00000000000c|$tmp/root-b|$base_path" \
		"$sh: adopt: the calling session, its root and its PATH become the spawner" \
		"$got|$(jq -r '"\(.spawner.session_id)|\(.spawner.config_dir)|\(.spawner.path)"' "$agy_home/agy-00000002/record.json")"
done

# The wake line, with a text, against this repo's real notifier: 69 for a
# unit nothing can wake again (its first turn never showed a conversation
# id), so the doc's "launch fresh" is keyed on a code the notifier gives, and
# 2 for a handle it has no record of, which the doc reports and launches
# nothing for.
for sh in $shells; do
	rec agy-00000009 "toolbox #26: fix it" "$launch_phys" - 2026-11-30T07:00:00Z
	wake9=$(printf '%s\n' "$wake_only" | sed 's/agy-00000002/agy-00000009/')
	record "wake exit 69" "$sh: wake (real notifier): an unwakeable unit answers 69" \
		"$(PR_NOTIFIER_AGY_TMP_OK=1 rc_of "$sh" "$wake9" 2>/dev/null | tail -n 1)"
	wake_none=$(printf '%s\n' "$wake_only" | sed 's/agy-00000002/agy-0000dead/')
	record "wake exit 2" "$sh: wake (real notifier): a handle with no record answers 2" \
		"$(PR_NOTIFIER_AGY_TMP_OK=1 rc_of "$sh" "$wake_none" 2>/dev/null | tail -n 1)"
done

# --- 4. where the owner can look ------------------------------------------------------
where=$(extract_block "$md" "remote-control serve\$" |
	sed 's/<handle> <handle>/agy-00000011 agy-00000012 agy-00000013 agy-00000014 agy-00000015/')
record yes "where-to-look snippet found" "$([ -n "$where" ] && echo yes || echo no)"
record 0 "the where-to-look placeholder was filled" "$(printf '%s' "$where" | grep -c '<handle>')"
uuid=00000000-0000-4000-8000-0000000000aa
conv=0f1e2d3c-0000-4000-8000-000000000001
rec agy-00000011 "toolbox look" "$launch_phys" "$conv" 2026-11-30T11:00:00Z
rec agy-00000012 "toolbox look" "$launch_phys" - 2026-11-30T11:01:00Z
rec agy-00000013 "toolbox look" "$launch_phys" 'bad](https://example.com/x' 2026-11-30T11:02:00Z
# agy-00000014 has no record and agy-00000015's can't be read: status fails
# for both, which prints `?`, not `-`.
mkdir -p "$agy_home/agy-00000015"
printf '{"handle": ' >"$agy_home/agy-00000015/record.json"
st="$tmp/home/.gemini/antigravity-cli/antigravity_state.pbtxt"
state_file() { # state_file <top-level uuid value>, after a nested and a longer-named field
	cat >"$st" <<STATE_EOF
seen_nuxs:  {
  uids:  24
  installation_uuid:  "11111111-1111-4111-8111-111111111111"
}
old_installation_uuid:  "22222222-2222-4222-8222-222222222222"
agent_onboarding_completed:  AGENT_ONBOARDING_STATE_COMPLETE
installation_uuid:  "$1"
migrations:  {
  key:  3
  value:  MIGRATION_STATUS_COMPLETED
}
STATE_EOF
}
serve_up() { # the serve, as this user, with one port that errors and one that answers
	printf '4242\t%s\t/opt/antigravity/bin/antigravity remote-control serve\n' "$me" >"$STUB_DIR/procs"
	printf 'p4242\nf20\nn127.0.0.1:5001\nf21\nn127.0.0.1:5002\n' >"$STUB_DIR/lsof.4242"
	echo 400 >"$STUB_DIR/healthz.5001"
	echo '{"instanceId":"x","status":"ok"}' >"$STUB_DIR/healthz.5002"
}
reset_stubs() { rm -f "$STUB_DIR"/procs "$STUB_DIR"/lsof.* "$STUB_DIR"/healthz.* "$STUB_DIR"/computername "$STUB_DIR"/hostname; }
link="https://antigravity.google.com/r/$uuid-v2?p=c%2F$conv%3Fproject%3Ddefault-cli-project"
rest=$(printf 'agy-00000012\t-\nagy-00000013\t?\nagy-00000014\t?\nagy-00000015\t?')
with_link=$(printf 'agy-00000011\tlink\t%s\n%s' "$link" "$rest")
local_form() { printf 'agy-00000011\tlocal\t%s\t%s\n%s' "$1" "$conv" "$rest"; }
real_cli
for sh in $shells; do
	reset_stubs
	serve_up
	state_file "$uuid"
	echo "Studio" >"$STUB_DIR/computername"
	record "$with_link" "$sh: serve up, instance read: a link, a dash for no conversation id and ? for a bad one" "$(in_env "$sh" "$where")"

	# The serve's port at the address lsof reports: IPv6 loopback, or every address.
	printf 'n[::1]:5004\n' >"$STUB_DIR/lsof.4242"
	echo '{"status":"ok"}' >"$STUB_DIR/healthz.5004"
	record "$with_link" "$sh: a serve listening on [::1] is found" "$(in_env "$sh" "$where")"
	printf 'n*:5004\n' >"$STUB_DIR/lsof.4242"
	record "$with_link" "$sh: a serve listening on every address is probed at 127.0.0.1" "$(in_env "$sh" "$where")"
	printf 'n192.0.2.7:5004\n' >"$STUB_DIR/lsof.4242"
	record "$(local_form Studio)" "$sh: a port on another address isn't probed" "$(in_env "$sh" "$where")"
	serve_up

	echo 400 >"$STUB_DIR/healthz.5002"
	record "$(local_form Studio)" "$sh: serve process whose ports don't answer ok: the local form" "$(in_env "$sh" "$where")"

	reset_stubs
	echo "Studio" >"$STUB_DIR/computername"
	# Only a shell whose command line mentions the serve: the anchored match skips it.
	printf '4343\t%s\t/bin/zsh -c agy remote-control serve > serve.log 2>&1 && pwd -P >| /tmp/cwd\n' "$me" >"$STUB_DIR/procs"
	printf 'n127.0.0.1:5003\n' >"$STUB_DIR/lsof.4343"
	echo '{"status":"ok"}' >"$STUB_DIR/healthz.5003"
	record "$(local_form Studio)" "$sh: a shell that only mentions the serve isn't the serve" "$(in_env "$sh" "$where")"

	reset_stubs
	serve_up
	echo "Studio" >"$STUB_DIR/computername"
	printf '4242\t%s\t/opt/antigravity/bin/antigravity remote-control serve\n' "$((me + 1))" >"$STUB_DIR/procs"
	record "$(local_form Studio)" "$sh: another user's serve doesn't count" "$(in_env "$sh" "$where")"

	serve_up
	state_file "not-a-uuid"
	record "$(local_form Studio)" "$sh: an instance that isn't a UUID: the local form" "$(in_env "$sh" "$where")"
	rm -f "$st"
	record "$(local_form Studio)" "$sh: no state file: the local form" "$(in_env "$sh" "$where")"

	state_file "$uuid"
	rm -f "$STUB_DIR/computername"
	echo "studio-host" >"$STUB_DIR/hostname"
	rm -f "$STUB_DIR/procs"
	record "$(local_form studio-host)" "$sh: no serve, no ComputerName: the host name" "$(in_env "$sh" "$where")"
	printf 'Lab|s `Box`\n' >"$STUB_DIR/computername"
	record "$(local_form "Labs Box")" "$sh: a pipe and backticks leave the machine's name" "$(in_env "$sh" "$where")"
	rm -f "$STUB_DIR/computername" "$STUB_DIR/hostname"
	record "$(local_form "this machine")" "$sh: no name at all" "$(in_env "$sh" "$where")"
	# A status that exits 0 with anything but one record (a broken notifier)
	# is `?`, never `-`, which would show the unit as waiting for its id.
	for listing in not-json empty array; do
		ln -sf "$tmp/$listing" "$pn_path"
		record "$(printf 'agy-00000011\t?\nagy-00000012\t?\nagy-00000013\t?\nagy-00000014\t?\nagy-00000015\t?')" \
			"$sh: where: a status that answers $listing is ? for every handle" "$(in_env "$sh" "$where")"
	done
	real_cli
done

# --- 5. SKILL.md routes the unit here ------------------------------------------------
record yes "SKILL.md names the backend" "$(grep -q 'backends/antigravity.md' "$skill_md" && echo yes || echo no)"
record yes "SKILL.md names the antigravity harness" "$(grep -q '`antigravity`' "$skill_md" && echo yes || echo no)"
# Projects mode returns before step 1 reads a harness, so it says itself that a
# foreign task gets no thread, rather than becoming a Claude one.
record yes "SKILL.md's Projects mode starts no thread for another harness" \
	"$(grep -qF "(step 1's \`harness\`) gets no thread" "$skill_md" && echo yes || echo no)"
# Units of one name pair with resumable rows before unstarted ones, which
# nothing can wake; and a run that only launched reads the global rules.
record yes "the doc pairs unstarted rows last" "$(grep -qF '`unstarted` ones last' "$md" && echo yes || echo no)"
record yes "the doc says where a launch-only run reads the global rules" \
	"$(grep -qF 'No launch line prints them' "$md" && echo yes || echo no)"
# The runner's interface the doc builds on, as this repo's pr-notifier states it.
runner="$repo/plugins/pr-notifier/scripts/agy-runner.sh"
record yes "the runner takes launch --dir and --name" \
	"$(grep -q 'pr-notifier antigravity launch --dir <dir> \[--name <name>\]' "$runner" && echo yes || echo no)"
record yes "the notifier takes wake <harness> <handle>" \
	"$(grep -q 'pr-notifier wake <harness> <handle>' "$cli" && echo yes || echo no)"
# Every turn result the notifier's wake takes (its usage's --result list) has
# its line in the doc's *How a turn ends*, so a new result can't go unexplained.
results=$(sed -n 's/.*--result \([a-z|]*\)\].*/\1/p' "$cli" | head -n 1 | tr '|' ' ')
record yes "the notifier's usage names the turn results" "$([ -n "$results" ] && echo yes || echo no)"
for r in $results; do
	record yes "How a turn ends explains result $r" "$(grep -q "^  - \`$r\`: " "$md" && echo yes || echo no)"
done
# Every state the runner's plugin check records has its line in the doc, as
# do the record fields a spawner reports from, so a new one can't go unexplained.
states=$(awk '/^check_plugin\(\)/,/^}/' "$runner" | grep -o 'st=[a-z-]*' | sed 's/^st=//' | sort -u)
record yes "the runner's plugin check names its states" "$([ -n "$states" ] && echo yes || echo no)"
for s in $states; do
	# match leads its paragraph; every other state has a line of the list under it.
	case $s in match) pat='^`match`): ' ;; *) pat="^- \`$s\`: " ;; esac
	record yes "the doc explains plugin state $s" "$(grep -q "$pat" "$md" && echo yes || echo no)"
done
for field in plugins_json differs global_rules gh_guard; do
	record yes "the runner records $field" "$(grep -q "$field" "$runner" && echo yes || echo no)"
	record yes "the doc explains $field" "$(grep -q "$field" "$md" && echo yes || echo no)"
done
# Every gh subcommand the runner allows each turn is named in *What it may
# run*, and no bare command(gh) is, since the runner no longer grants one
# (the owner's decision on #408): a change to the list can't go unexplained.
may_run=$(awk '/^- \*\*What it may run/,/^- \*\*No model/' "$md" | tr '\n' ' ' | tr -s ' ')
ghs=$(awk '/^default_allow=\(/,/\)$/' "$runner" | grep -o 'command(gh [a-z]* [a-z]*)' | sed 's/^command(\(.*\))$/\1/')
record yes "the runner's default list names gh subcommands" "$([ -n "$ghs" ] && echo yes || echo no)"
while IFS= read -r g; do
	[ -n "$g" ] || continue
	record yes "What it may run names the allowed $g" "$(printf '%s' "$may_run" | grep -qF "\`$g\`" && echo yes || echo no)"
done <<GH_LIST_EOF
$ghs
GH_LIST_EOF
record no "the doc grants no bare command(gh)" "$(grep -qF '`command(gh)`' "$md" && echo yes || echo no)"
# Each command the runner refuses inside a turn at its dispatch is named as
# refusing there, so a unit can't be told it may trust its own hooks.
refused=$(sed -n 's/^[[:space:]]*\([a-z]*\)) shift; refuse_in_turn .*/\1/p' "$runner")
record yes "the runner's dispatch names commands it refuses inside a turn" "$([ -n "$refused" ] && echo yes || echo no)"
for c in $refused; do
	record yes "What it may run says $c refuses inside a turn" \
		"$(printf '%s' "$may_run" | grep -qE "$c\`[^.]*refuse to run inside a turn|refuse to run inside a turn, as do the runner's internal [^.(]*\`$c\`" && echo yes || echo no)"
done
# Each command the runner allows the unit at the notifier's stable path (its
# own waits and subscriptions, and its ping) is named in that rule's own
# bullet, not just somewhere in the section.
nrules=$(sed -n 's/^[[:space:]]*for f in \(wait[a-z ]*\); do$/\1/p' "$runner" | head -n 1)
record yes "the runner names the notifier commands a unit may run" "$([ -n "$nrules" ] && echo yes || echo no)"
nrule=$(awk '/One for the pr-notifier.s stable path/,/^$/' "$md" | tr '\n' ' ' | tr -s ' ')
record yes "What it may run has the notifier's rule" "$([ -n "$nrule" ] && echo yes || echo no)"
for c in $nrules; do
	record yes "the notifier's rule names its $c" "$(printf '%s' "$nrule" | grep -qF "\`$c\`" && echo yes || echo no)"
done
# Every exit code the notifier's wake answers with (its README's table) has
# its line in the resume's list, and the edge is never a PR comment or a
# mailbox: the owner moved it to local messages (#374).
wcodes=$(awk '/^## Wake and ping/,/^## Antigravity/' "$repo/plugins/pr-notifier/README.md" | sed -n 's/^| \([0-9][0-9]*\) | .*/\1/p')
record yes "the notifier's README lists the wake's exit codes" "$([ -n "$wcodes" ] && echo yes || echo no)"
wlist=$(awk '/^\*\*The wake\*\*, by its exit code/,/^## Launch/' "$md")
record yes "the resume has its list of the wake's exit codes" "$([ -n "$wlist" ] && echo yes || echo no)"
for w in $wcodes; do
	record yes "the resume explains wake exit $w" "$(printf '%s\n' "$wlist" | grep -qE "^- (.*)?\*\*$w\*\* \(" && echo yes || echo no)"
done
record no "the doc names no mailbox" "$(grep -qi 'mailbox' "$md" && echo yes || echo no)"
record no "the doc sends nothing down the edge as a comment" "$(grep -qiE 'as a comment on its|posts its pings|post the record' "$md" && echo yes || echo no)"
# A refused turn is a possible plant: trust only on the owner's word, never
# on the unit's ask, and the lookup wakes no refused unit before that.
record yes "the doc says to trust only on the owner's word" \
	"$(grep -qF "Only on the owner's word" "$md" && grep -qF 'antigravity trust <handle>' "$md" && echo yes || echo no)"
record yes "the doc says never to trust on the unit's ask" "$(grep -qF "Never trust on the unit's" "$md" && echo yes || echo no)"
record yes "the lookup wakes no refused unit" \
	"$(awk '/^- \*\*Else a `resumable` match\*\*/,/^- \*\*Else, only/' "$md" | grep -q '`refused`' && echo yes || echo no)"

finish
