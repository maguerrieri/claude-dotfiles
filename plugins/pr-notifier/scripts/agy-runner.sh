#!/usr/bin/env bash
# agy-runner.sh: runs Antigravity (agy) turns detached, one per conversation
# at a time, and wakes the session that spawned it when each turn ends
# (#374, #392). The plugin's README, *Antigravity*, has the design.
#
#   pr-notifier antigravity launch --dir <dir> [--name <name>] [--spawner <session id> [--spawner-root <dir>]]
#                                  [--allow <rule>]... [--print-timeout <dur>] [--plugin-root <dir>]
#       starts a conversation in <dir> with the prompt on stdin, prints its
#       handle once the first turn is seen to start, and exits 0; or prints
#       failed: <why> and exits 1
#   pr-notifier antigravity status [<handle>]
#       its launch record (or every one), as JSON, with running and pending;
#       exit 1 when any record can't be read (listed as {handle, unreadable})
#   pr-notifier antigravity adopt <handle> [--spawner <session id> [--spawner-root <dir>]]
#       a new spawner takes the session over: its turn ends wake that one
#       (the calling session, with its root, unless --spawner)
#   pr-notifier antigravity trust <handle>
#       records the workspace's hooks as they are now, after a review, so a
#       turn refused for changed hooks can run again (the spawner on the
#       owner's word, or the owner; never on the child's ask)
#   The spawner's root is the caller's only when the spawner is the calling
#   session; another named by --spawner is looked up in --spawner-root, or
#   in the default root.
#
# And, for lib/harness-antigravity.sh only:
#   agy-runner.sh known <handle>     0 when a launch record has that handle
#   agy-runner.sh deliver <handle>   the wake text on stdin, as the next
#                                    turn's prompt: 0 once that turn is seen
#                                    to start, 75 while a turn is running
#                                    (marked pending), 69 when nothing can
#                                    wake it again (its launch directory or
#                                    record gone, or no conversation id),
#                                    anything else failed
#   agy-runner.sh turn <handle>      one turn, detached; never by hand
#
# And, for bin/pr-notifier's ping only:
#   agy-runner.sh ping <handle> <kind>
#                                    the ping's cleaned text on stdin: notes
#                                    it on the running turn and prints the
#                                    spawner to wake ({spawner, n}, JSON); 2
#                                    when that handle has no turn running
#
# A handle is issued here, before the first turn, since agy reveals its
# conversation id only once that turn is under way: agy-<8 hex>. Each turn is
# `agy -p '' --input-format stream-json [--conversation <id>] --output-format
# stream-json --print-timeout <dur> --settings <allow list>`, its prompt on
# stdin (never in a command line), run in the launch directory,
# under a lock only one runner holds per conversation. Its outcome comes from
# agy's exit code, never from its output: 0 ok, 3 timeout (agy's print
# timeout fired; the conversation resumes), anything else failed. The only
# thing read from the output is the stream's first event, init, for the
# conversation id and the moment the turn started; the rest is dropped
# unread, so no message content is kept anywhere.
#
# State: one directory per user, mode 700, never under /tmp (agy's sandboxed
# terminal can write there and swap a file for a symlink):
# $PR_NOTIFIER_AGY_HOME, default $PR_NOTIFIER_HOME/antigravity (and that
# ~/.local/state/pr-notifier/antigravity). Per handle: record.json (the
# launch record), lock/ (held by the runner running a turn, its pid inside),
# pending (a wake came during the turn) and runner.log (one line a turn).
# The one message text kept is a ping's, the child's own words to its
# spawner, in the record's .pings (cmd_ping says why).
#
# Test seams: PR_NOTIFIER_AGY replaces agy; PR_NOTIFIER_CLI is the
# pr-notifier the turn-end wake runs (bin/pr-notifier sets it);
# PR_NOTIFIER_AGY_CONFIG replaces agy's config directory (~/.gemini/config),
# where the installed ticket-workflow plugin is read; PR_NOTIFIER_AGY_START_WAIT
# is how many seconds a deliver or launch waits for its turn to start (60);
# PR_NOTIFIER_AGY_TMP_OK allows a state directory under /tmp (a Linux CI's
# temp directory); PR_NOTIFIER_AGY_HOOKS_MAX is the most files the hooks
# record lists under .agents/ (2000).
set -uo pipefail

self=${BASH_SOURCE[0]}
case $self in /*) ;; *) self=$(cd "$(dirname "$self")" && pwd)/$(basename "$self") ;; esac
agy_bin=${PR_NOTIFIER_AGY:-agy}
cli=${PR_NOTIFIER_CLI:-$(cd "$(dirname "$self")/.." && pwd)/bin/pr-notifier}
state=${PR_NOTIFIER_AGY_HOME:-${PR_NOTIFIER_HOME:-$HOME/.local/state/pr-notifier}/antigravity}
agy_config=${PR_NOTIFIER_AGY_CONFIG:-$HOME/.gemini/config}
start_wait=${PR_NOTIFIER_AGY_START_WAIT:-60}
case $start_wait in '' | *[!0-9]*) start_wait=60 ;; esac
wake_retry=${PR_NOTIFIER_AGY_WAKE_RETRY:-20} # seconds between tries of a failed turn-end wake
case $wake_retry in '' | *[!0-9]*) wake_retry=20 ;; esac
hooks_max=${PR_NOTIFIER_AGY_HOOKS_MAX:-2000} # the most files hooks_files lists under .agents/
case $hooks_max in '' | 0* | *[!0-9]* | ????????*) hooks_max=2000 ;; esac # base 10, 1 to 7 digits
# Every turn's allow list, before --allow's and the script rules (the
# owner's decision on #408): git, and the gh subcommands a ticket-workflow
# child runs (the README's *What the rules approve* names the step each
# serves). Never gh pr merge, close or reopen, gh issue close, gh pr review,
# or a bare command(gh). gh api is added per turn only while the guard is
# current (gh_guard).
default_allow=('command(git)'
	'command(gh pr view)' 'command(gh pr list)' 'command(gh pr create)' 'command(gh pr edit)'
	'command(gh pr comment)' 'command(gh pr checks)' 'command(gh pr diff)'
	'command(gh issue view)' 'command(gh issue list)' 'command(gh issue comment)'
	'command(gh issue edit)' 'command(gh issue create)'
	'command(gh repo view)' 'command(gh run list)' 'command(gh run view)')

handle_re='^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$'
session_re='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
conv_re='^[A-Za-z0-9][A-Za-z0-9-]{0,63}$'
version_re='^[0-9A-Za-z.+-]{1,40}$'
rule_re='^[a-z_]+\(.{1,200}\)$' # a permission rule, such as command(npm test)
# What a Claude Code session sets for what it starts. None of it may reach
# agy, whose commands would otherwise act as the spawner (a `pr-notifier
# subscribe` with no --session, say), or the turn-end wake. Nor may a turn's
# own mark (PR_NOTIFIER_AGY_TURN), which only that turn's agy gets.
session_vars=(CLAUDE_SESSION_ID CLAUDE_CODE_SESSION_ID CLAUDE_CODE_MESSAGING_SOCKET
	CLAUDE_CODE_MESSAGING_TOKEN CLAUDE_CODE_BRIDGE_SESSION_ID CLAUDE_CODE_CHILD_SESSION
	CLAUDE_CODE_SESSION_ATTENDED CLAUDE_PID CLAUDECODE CLAUDE_JOB_DIR PR_NOTIFIER_AGY_TURN)
# Nor, in a turn, a GitHub Enterprise token (Codex's security review of
# ddf9b7d): gh sends one to any host that isn't github.com, so a child's
# allowed `gh pr view -R <host>/…` or `gh-rest-list.sh --hostname <host>`
# would hand it to a host the child names. A child on an Enterprise host
# signs in with gh's own store (`gh auth login --hostname`), whose token gh
# sends to that host alone. Nor CODESPACES, under which gh sends
# GITHUB_TOKEN to an Enterprise host too. GH_TOKEN and GITHUB_TOKEN stay:
# gh sends them only to github.com and to a GHE.com tenant (a *.ghe.com
# host), which GitHub runs. Nor the spawner's Claude root or plugin root
# (CLAUDE_CONFIG_DIR, CLAUDE_TICKET_WORKFLOW_ROOT; the Gemini local review
# of ec5542f): a turn the notifier starts never had them, so one the
# spawner starts mustn't either. The launch record keeps both.
turn_unset_vars=(GH_ENTERPRISE_TOKEN GITHUB_ENTERPRISE_TOKEN CODESPACES CLAUDE_CONFIG_DIR CLAUDE_TICKET_WORKFLOW_ROOT)

usage() {
	sed -n '/^#   pr-notifier antigravity launch/,/^#   in the default root\./p' "$self" | sed 's/^#//' >&2
	exit 2
}
fail() { echo "failed: $*"; exit 1; }
now_iso() { date -u +%Y-%m-%dT%H:%M:%SZ; }
lc() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }
# one_line <value>: 0 when it holds no control character. A shell pattern
# sees every character; grep reads by line and never sees a newline (#437).
# Checked on the value as given, before a $(…) that drops trailing newlines
# (lc, basename, pwd) can turn it into another value that passes.
one_line() { case $1 in *[[:cntrl:]]*) return 1 ;; esac; }
log() { printf '%s %s\n' "$(now_iso)" "$2" >>"$state/$1/runner.log"; } # log <handle> <line>: never message content

# --- state ---------------------------------------------------------------------

private_state() { # private_state: creates the state directory mode 700, or fails if it can't be private
	local parent real
	parent=$(dirname "$state")
	mkdir -p "$parent" 2>/dev/null || return 1
	real=$(cd -P "$parent" && pwd -P)/$(basename "$state") || return 1
	if [ -z "${PR_NOTIFIER_AGY_TMP_OK:-}" ]; then
		case $real/ in /tmp/* | /private/tmp/* | /var/tmp/* | /private/var/tmp/*) return 1 ;; esac
	fi
	[ -d "$state" ] || (umask 077 && mkdir "$state") 2>/dev/null || return 1
	[ ! -L "$state" ] && [ -O "$state" ] || return 1
	chmod 700 "$state" 2>/dev/null || return 1
	[ -z "$(find "$state" -maxdepth 0 \( -perm -001 -o -perm -002 -o -perm -004 -o -perm -010 -o -perm -020 -o -perm -040 \) 2>/dev/null)" ]
}

record() { printf '%s' "$state/$1/record.json"; } # record <handle>: its launch record's path

edit_record() { # edit_record <handle> <jq args...>: rewrites the launch record atomically, one writer at a time
	# Writers overlap: a turn's init watcher, and a finished turn's runner
	# recording its turn-end wake while the next turn's runner starts. So each
	# edit holds record.lock, briefly; one a dead writer left (over a minute
	# old) is taken over, so an edit waits up to 75 seconds, long enough for
	# that, and only then goes ahead without it.
	local f l i=0 got= rc
	f=$(record "$1")
	l=$state/$1/record.lock
	shift
	while :; do
		if mkdir "$l" 2>/dev/null; then got=1; break; fi
		[ -z "$(find "$l" -maxdepth 0 -mmin +1 2>/dev/null)" ] || rmdir "$l" 2>/dev/null
		[ "$i" -lt 750 ] || break
		sleep 0.1
		i=$((i + 1))
	done
	jq "$@" "$f" >"$f.new.$$" && mv -f "$f.new.$$" "$f"
	rc=$?
	# A filter that failed (cmd_ping's, with no turn running) leaves its
	# output behind; one that worked moved it already.
	rm -f "$f.new.$$"
	[ -z "$got" ] || rmdir "$l" 2>/dev/null
	return "$rc"
}

known() { [[ $1 =~ $handle_re ]] && [ -f "$(record "$1")" ]; } # known <handle>

holder_live() { # holder_live <handle>: 0 while the conversation's lock is held by a live runner, or by the agy its turn started
	# A runner killed alone (not its process group) leaves its agy running
	# the turn: the lock is still held until that agy ends too, or the next
	# turn would share the conversation with it. A pid another process took
	# since (a reboot) is neither: the runner's must be this handle's own
	# turn, and either must be at least as old as the file that names it,
	# since each process wrote its own pid once it was running. ps -ww: Linux
	# procps cuts a piped command line at 80 columns, which would cut the
	# handle off the runner's (macOS's ps doesn't).
	local d=$state/$1/lock pid
	pid=$(cat "$d/pid" 2>/dev/null) || pid=
	if [[ $pid =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null && ! pid_reused "$pid" "$d/pid"; then
		case $(ps -ww -o command= -p "$pid" 2>/dev/null) in *"agy-runner.sh turn $1") return 0 ;; esac
	fi
	pid=$(cat "$d/agy-pid" 2>/dev/null) || return 1
	[[ $pid =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null || return 1
	! pid_reused "$pid" "$d/agy-pid" || return 1
	case $(ps -ww -o command= -p "$pid" 2>/dev/null) in *agy* | *antigravity*) return 0 ;; esac
	return 1
}

pid_reused() { # pid_reused <pid> <file>: 0 when the process is provably younger than the file that names it
	# Its age from ps (etime: [[dd-]hh:]mm:ss), the file's from its mtime,
	# two seconds' slack. Either unreadable says nothing, so the pid is
	# taken as the file's: a live holder must never read as gone.
	local e f
	e=$(ps -o etime= -p "$1" 2>/dev/null | awk '{ n = split($1, a, /[-:]/); s = 0
		if (n == 4) s = a[1] * 86400 + a[2] * 3600 + a[3] * 60 + a[4]
		else if (n == 3) s = a[1] * 3600 + a[2] * 60 + a[3]
		else if (n == 2) s = a[1] * 60 + a[2]
		else s = -1
		print s }')
	f=$(perl -e 'my @s = stat $ARGV[0]; print @s ? time - $s[9] : -1' "$2" 2>/dev/null)
	[[ $e =~ ^[0-9]+$ ]] && [[ $f =~ ^[0-9]+$ ]] && [ $((e + 2)) -lt "$f" ]
}

spawner_cfg() { # spawner_cfg <spawner id, lowercased> <--spawner-root's value or "">: the spawner's root to record, empty for the default one
	# The caller's root (CLAUDE_CONFIG_DIR, the notifier's rule: the default
	# root named explicitly counts as unset) is the spawner's only when the
	# spawner is the caller. Another session named by --spawner is in
	# --spawner-root, or the default root.
	# Stored as an absolute path: the turn-end wake's claude runs from /
	# (claude_env), where a relative one would name another directory.
	local c=
	if [ -n "$2" ]; then c=$2
	elif [ -n "$1" ] && [ "$1" = "$(lc "${CLAUDE_CODE_SESSION_ID:-}")" ]; then c=${CLAUDE_CONFIG_DIR:-}
	fi
	case $c in '' | /*) ;; *) c=$(cd "$c" 2>/dev/null && pwd) || c= ;; esac
	[ "${c%/}" != "$HOME/.claude" ] || c=
	printf '%s' "$c"
}

spawner_path() { # spawner_path <spawner id, lowercased>: the spawner's own PATH to record, empty unless the spawner is the caller
	# subscribe's rule: a session's PATH is recorded only from that session.
	# A turn-ended wake to the spawner reads it from this record (the
	# harness's spawner_path_antigravity), so a spawner with no record of its
	# own resumes with its own toolchain, not wake_path alone.
	if [ -n "$1" ] && [ "$1" = "$(lc "${CLAUDE_CODE_SESSION_ID:-}")" ]; then printf '%s' "${PATH:-}"; fi
}

release_lock() { # release_lock <handle>: frees the conversation's lock, unless the agy its turn started still runs
	# The EXIT trap's: bash runs it when a plain SIGTERM ends the runner
	# (wait_start's stop, say), and an agy left running holds the
	# conversation until it ends (holder_live), as with a runner killed alone.
	local d=$state/$1/lock pid
	pid=$(cat "$d/agy-pid" 2>/dev/null) || pid=
	if [[ $pid =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null; then
		case $(ps -ww -o command= -p "$pid" 2>/dev/null) in *agy* | *antigravity*) return 0 ;; esac
	fi
	rm -rf "$d"
}

take_lock() { # take_lock <handle>: 0 once this process holds the conversation's lock, 1 if a live runner does
	local d=$state/$1
	if ! mkdir "$d/lock" 2>/dev/null; then
		holder_live "$1" && return 1
		# One with no pid, under a minute old, is being taken right now.
		[ -f "$d/lock/pid" ] || [ -n "$(find "$d/lock" -maxdepth 0 -mmin +1 2>/dev/null)" ] || return 1
		# Its runner died mid-turn (a reboot, a kill): taken over.
		rm -rf "$d/lock"
		mkdir "$d/lock" 2>/dev/null || return 1
	fi
	echo $$ >"$d/lock/pid"
}

# --- the installed plugin ----------------------------------------------------------

plugin_version() { # plugin_version <manifest>: its version, ? for one that isn't a version, nothing for none
	local v
	v=$(jq -r '.version // empty' "$1" 2>/dev/null) || return 0
	[ -n "$v" ] || return 0
	if [[ $v =~ $version_re ]]; then printf '%s' "$v"; else printf '?'; fi
}

check_plugin() { # check_plugin <handle>: records the installed ticket-workflow's version beside the current one
	# The global install (agy plugin install) runs this plugin's skills and
	# hooks in every turn, so a stale one runs old text: the record says so.
	# current is the copy the spawner ran (its CLAUDE_TICKET_WORKFLOW_ROOT, or
	# --plugin-root), else the launch directory's own checkout of it.
	# It reads the folder itself, never `agy plugin list`, which doesn't list
	# all agy loads: a copy registered through a plugins.json in the plugins
	# directory is loaded but not listed (#400's live run). That copy reads
	# not-installed here, so the record notes the plugins.json. And match
	# means provably the current copy's scripts: the versions agree, and every
	# script the install has is byte-identical to the current copy's of that
	# name. A version alone can't say so (a folder placed by hand, an install
	# from a branch that didn't bump it): that is modified, and only match
	# earns the install's scripts their allow rules (script_rules).
	local h=$1 dir installed= current= root st f differs= pj=false
	dir=$agy_config/plugins/ticket-workflow
	if [ -d "$dir" ]; then
		installed=$(plugin_version "$dir/plugin.json")
		[ -n "$installed" ] || installed=$(plugin_version "$dir/.claude-plugin/plugin.json")
		[ -n "$installed" ] || installed=unknown
	fi
	[ ! -e "$agy_config/plugins/plugins.json" ] || pj=true
	root=$(jq -r '.plugin_root // empty' "$(record "$h")")
	[ -z "$root" ] || current=$(plugin_version "$root/.claude-plugin/plugin.json")
	if [ -z "$installed" ]; then st=not-installed
	elif [ "$installed" = unknown ] || [ "$installed" = '?' ] || [ -z "$current" ] || [ "$current" = '?' ]; then st=unknown
	elif [ "$installed" = "$current" ]; then
		for f in "$dir"/scripts/*.sh; do
			[ -e "$f" ] || continue
			[ -f "$f" ] && [ ! -L "$f" ] && cmp -s "$f" "$root/scripts/${f##*/}" || differs="$differs${f##*/}
"
		done
		if [ -z "$differs" ]; then st=match; else st=modified; fi
	else st=mismatch; fi
	edit_record "$h" --arg i "$installed" --arg c "$current" --arg s "$st" --arg at "$(now_iso)" \
		--arg d "$differs" --argjson pj "$pj" \
		--arg g "$(gh_guard "$dir" "$st" "$root" "$(cd -P "$(jq -r '.dir' "$(record "$h")")" 2>/dev/null && pwd -P)")" \
		'.plugin = {name: "ticket-workflow", installed: (if $i == "" then null else $i end),
		            current: (if $c == "" then null else $c end), state: $s, checked_at: $at,
		            plugins_json: $pj, gh_guard: $g}
		 + (if $d == "" then {} else {differs: ($d | split("\n") | map(select(. != "")) | .[0:20])} end)'
}

gh_guard() { # gh_guard <installed dir> <plugin state> <current root> <launch dir>: whether the gh api guard is installed and current
	# The contract #447's guard meets (the owner's decision on #408): a turn
	# gets command(gh api) only when agy's installed ticket-workflow reads
	# match, its root hooks.json (agy's format) parses, carries a top-level
	# "gh-api-guard" object that isn't disabled and has PreToolUse handlers,
	# and is byte-identical to the current copy's root hooks.json; and the
	# install's hooks/ and scripts/ (where a guard's logic may live, and what
	# a hook sources) hold the same files as the current copy's, each
	# byte-identical, compared both ways, so an install missing the guard's
	# own file isn't current. Neither copy may be one the child can write:
	# one at or under the launch directory (plugin_root's fallback, or an
	# install symlinked into the checkout) is untrusted-root, as script_rules
	# treats it, and so is an install with a symlink among the files compared.
	# The guard denies
	# every gh api call but the review loop's own; without it, gh api goes
	# to agy's confirmation like any unlisted command. Prints current, or
	# the first condition that failed, in the README's order: no-install,
	# not-match, no-current (no current copy to compare with), untrusted-root,
	# unparsed (the install's hooks.json missing or not a JSON object),
	# no-guard or stale.
	local dir=$1 st=$2 root=$3 ws=$4 hj=$1/hooks.json real= ireal= f d
	[ -z "$root" ] || real=$(cd -P "$root" 2>/dev/null && pwd -P) || real=
	ireal=$(cd -P "$dir" 2>/dev/null && pwd -P) || ireal=
	if [ ! -d "$dir" ]; then echo no-install
	elif [ "$st" != match ]; then echo not-match
	elif [ -z "$real" ]; then echo no-current
	elif [ -n "$ws" ] && case $real/ in "$ws"/*) true ;; *) false ;; esac; then echo untrusted-root
	# Nor the install the child can write (the Gemini local review of
	# ec5542f): one whose real path is at or under the launch directory (an
	# install symlinked into the checkout it works on), or whose hooks.json,
	# hooks/ or scripts/ holds a symlink, which cmp would follow to wherever
	# it names. agy plugin install copies the tree, so its copy has none.
	elif [ -n "$ws" ] && case $ireal/ in "$ws"/*) true ;; *) false ;; esac; then echo untrusted-root
	elif [ -L "$hj" ] || [ -n "$(find "$dir/hooks" "$dir/scripts" -type l 2>/dev/null | head -n 1)" ]; then echo untrusted-root
	elif [ ! -f "$hj" ] || ! jq -e 'type == "object"' "$hj" >/dev/null 2>&1; then echo unparsed
	elif ! jq -e '.["gh-api-guard"] | type == "object" and .enabled != false
		and ((.PreToolUse // null) | type == "array" and length > 0)' "$hj" >/dev/null 2>&1; then echo no-guard
	elif [ ! -f "$real/hooks.json" ] || ! cmp -s "$hj" "$real/hooks.json"; then echo stale
	else
		# Every file either side's hooks/ or scripts/ has, compared with the
		# other's: one missing on a side fails cmp as a difference does. The
		# match compares only the install's own *.sh scripts, and a hook that
		# sources a script with `|| exit 0`, as the role hooks do, would let
		# everything through on an install missing it.
		while IFS= read -r f; do
			[ -n "$f" ] || continue
			cmp -s "$dir/$f" "$real/$f" || { echo stale; return; }
		done < <(for d in hooks scripts; do
			for f in "$dir/$d" "$real/$d"; do
				[ ! -d "$f" ] || (cd "$f" && find . \( -type f -o -type l \) | sed "s|^\./|$d/|")
			done
		done | LC_ALL=C sort -u)
		echo current
	fi
}

note_rules() { # note_rules <handle>: records which of agy's global rule files exist, by path only
	# agy loads each of these into every turn beside the skills and hooks,
	# whoever wrote it (tested on 1.5.20 for #374; another name under
	# config/rules isn't loaded). That is the trust a Claude session gives
	# its user's CLAUDE.md, so nothing is refused or warned of; the record
	# only lets a spawner see what steers its child. Never their contents.
	local g f found=
	g=$(dirname "$agy_config")
	for f in "$g/GEMINI.md" "$g/AGENTS.md" "$agy_config/GEMINI.md" "$agy_config/AGENTS.md" "$agy_config/rules/AGENTS.md"; do
		[ ! -e "$f" ] || found="$found$f
"
	done
	edit_record "$1" --arg f "$found" '.global_rules = ($f | split("\n") | map(select(. != "")))'
}

script_rules() { # script_rules <handle>: an allow rule per ticket-workflow script the child may run, one a line
	# START runs the workflow's own scripts as `bash <root>/scripts/<name>.sh`,
	# which the git and gh rules don't match, so each went to
	# agy's reviewers, whose refusal cuts the turn off (#417). A rule matches
	# a call's leading tokens, a quoted path included (tested), but a token is
	# a whole path, so each script gets a rule of its own, from the copies
	# the child may run outside its own workspace: agy's global install (the
	# owner's choice on #374) and the spawner's own (plugin_root). Never a
	# copy inside the launch directory (.agents/plugins/), which the agent
	# can write without review: a script it put there would run unreviewed
	# on the next turn. Built each turn, so a plugin update's new scripts are
	# covered. A root with whitespace in it can't be one token, so it gets
	# none. A root at or under the launch directory, by its real path, gets
	# none either, whichever way it was named (plugin_root falls back to the
	# launch directory's own checkout, for the plugin check alone). And the
	# notifier's stable path, for the child's own waits and subscriptions
	# only: never its antigravity commands, through which a child could start
	# a turn under rules of its own choosing or with a prompt of its own
	# (refuse_in_turn), nor wake, which the notifier refuses to carry text
	# from inside a turn and whose textless form is left to agy's reviewers,
	# as a Claude child's is to its own permission mode.
	# And ping (#392's message edge): the child's pings to its spawner, which
	# the notifier takes only from inside a running turn, its spawner from
	# the turn's own record, never from the command line.
	# The rules name only a root's real path, never a name a symlink could
	# later point elsewhere, and a root whose name sits under the launch
	# directory is skipped as well as one whose real path does.
	# The global install counts only while the plugin check reads it as the
	# current version (match): a stale or unversioned install isn't the copy
	# to run, so its scripts go to agy's reviewers like any other command.
	local h=$1 root real f seen= dir install=
	dir=$(cd -P "$(jq -r '.dir' "$(record "$h")")" 2>/dev/null && pwd -P) || return 0
	[ "$(jq -r '.plugin.state // empty' "$(record "$h")")" != match ] || install=$agy_config/plugins/ticket-workflow
	for root in "$install" "$(jq -r '.plugin_root // empty' "$(record "$h")")"; do
		[ -n "$root" ] && [ -d "$root/scripts" ] || continue
		real=$(cd -P "$root" 2>/dev/null && pwd -P) || continue
		case $real/ in "$dir"/*) continue ;; esac
		case $root/ in "$dir"/*) continue ;; esac
		case $real in *[[:space:]]*) continue ;; esac
		case " $seen " in *" $real "*) continue ;; esac
		seen="$seen $real"
		for f in "$real"/scripts/*.sh; do
			[ -f "$f" ] && [ ! -L "$f" ] && echo "command(bash $f)"
		done
	done
	# Not status, which lists every session's records, nor the antigravity
	# commands or wake (above).
	for f in wait unwait subscribe unsubscribe ping; do
		echo "command($HOME/.local/bin/pr-notifier $f)"
	done
}

turn_path() { # turn_path <handle>: the PATH it launched with, then any of this caller's entries it lacks, less what a turn could write to, each by its real path
	# As the notifier's resume_path merges a Claude session's. The caller's
	# entries pass the same check as the recorded ones, every turn: a
	# spawner's wake would otherwise bring back an entry its launch left out.
	# Each goes in by its real path as it is when the turn starts, not as
	# written, since a spelling can pass through a place a turn writes (a
	# symlink in /tmp, //tmp/…, /TMP/… on macOS) that the turn could then
	# repoint while it runs. A launch record from before #398 has no PATH, so
	# its turns get the caller's alone. Nothing printed (no entry left, or a
	# record it can't read) refuses the turn (cmd_turn): an empty PATH would
	# have the exec search the turn's directory, which a turn writes.
	local f dir p
	f=$(record "$1")
	dir=$(jq -r '.dir // empty | strings' "$f" 2>/dev/null) && [ -n "$dir" ] || return 0
	p=$(jq -r '.path // empty | strings' "$f" 2>/dev/null) || return 0
	safe_path "$dir" "$p:${PATH:-}" real
}

# launch_path <dir>: this caller's PATH less what a turn could write to, as
# written, so a symlink such as a tool's current version resolves afresh at
# each turn (turn_path).
launch_path() { safe_path "$1" "${PATH:-}"; }

safe_path() { # safe_path <dir> <path> [real]: <path>'s absolute directories, each once, less each one a turn could write to; with real, each by its real path
	# That is one under the launch directory or a temporary one (agy's
	# sandboxed terminal writes both), where a program a turn left would run in
	# place of a rule-allowed one, such as command(git), on a later turn
	# (#398's self-review). An entry is checked as written and by its real
	# path, against each such place as given, in its /private form and by its
	# real path, so a symlink, a .. or macOS's /tmp and /var can't carry one
	# past the check. A real path is /bin/pwd's, which names each directory
	# as the disk does: bash's own pwd -P keeps the case it was given, which
	# a case-insensitive disk (macOS's default) would let past. An entry
	# that isn't a directory yet is left out, since a turn might make it one
	# somewhere it writes, as is a relative one, and so is one whose real
	# path holds a colon, which a PATH would split. If one of those places is
	# the root, as given or by its real path, every directory is under it,
	# and nothing is printed.
	local d=$1 rest=$2: how=${3:-} e r n v bad out= seen=:
	local no
	no=()
	for n in "$d" "${TMPDIR:-}" /tmp /var/tmp; do
		case $n in /*) ;; *) continue ;; esac
		one_line "$n" || continue
		while [ "${n%/}" != "$n" ]; do n=${n%/}; done
		[ -n "$n" ] || return 0
		no+=("$n" "/private$n")
		if r=$(cd -P "$n" 2>/dev/null && /bin/pwd -P); then
			[ "$r" != / ] || return 0
			no+=("$r")
		fi
	done
	while [ -n "$rest" ]; do
		e=${rest%%:*}
		rest=${rest#*:}
		case $e in /*) ;; *) continue ;; esac
		one_line "$e" || continue
		[ -d "$e" ] || continue
		r=$(cd -P "$e" 2>/dev/null && /bin/pwd -P) || continue
		one_line "$r" || continue
		case $r in *:*) continue ;; esac
		bad=
		for n in "${no[@]}"; do
			case $e in "$n" | "$n"/*) bad=1 ;; esac
			case $r in "$n" | "$n"/*) bad=1 ;; esac
		done
		[ -z "$bad" ] || continue
		v=$e
		[ "$how" != real ] || v=$r
		case $seen in *":$v:"*) continue ;; esac
		seen=$seen$v:
		out=${out:+$out:}$v
	done
	printf '%s' "$out"
}

refuse_in_turn() { # refuse_in_turn <what>: a command an Antigravity turn's own calls may never run
	# Every turn marks agy's environment (PR_NOTIFIER_AGY_TURN), so a call the
	# agent makes can't launch a session or adopt one, under rules of its
	# own choosing, nor run a turn itself (deliver, turn), with a prompt of
	# its own under another session's rules. The allow list never names
	# these, so such a call goes to agy's reviewers anyway; this is the
	# second line. The notifier's own deliveries strip the mark
	# (harness-antigravity.sh), since their prompt is a rendered wake. It
	# stops a child's mistakes, not a hostile child: while the bare
	# command(git) rule stands, an approved `git -c alias.x='!…' x` runs any
	# shell command unreviewed, this mark's removal included (it stays, under
	# #374's standing rule; the README's *What the rules approve*).
	[ -z "${PR_NOTIFIER_AGY_TURN:-}" ] || fail "$1 refused inside an Antigravity turn"
}

# --- starting a turn -------------------------------------------------------------

detach_turn() { # detach_turn <handle>: starts `turn <handle>` in a session of its own, stdin passed on; prints its pid
	# A session of its own (setsid), so neither the caller's exit nor the
	# launchd job's cleanup of its process group ends the turn, and its own
	# output goes to its log, so no caller waits on it.
	perl -MPOSIX -e '
		my ($log, @cmd) = @ARGV;
		my $p = fork;
		defined $p or die "fork: $!\n";
		if ($p) { print "$p\n"; exit 0 }
		POSIX::setsid();
		open(STDOUT, ">>", $log) or die "$log: $!\n";
		open(STDERR, ">&STDOUT") or die "stderr: $!\n";
		exec @cmd or die "exec: $!\n";' "$state/$1/runner.log" bash "$self" turn "$1"
}

wait_start() { # wait_start <handle> <turns before> <runner pid>: 0 once its turn is seen to start, 75 if another runner has the conversation, 1 if it failed
	# Seen to start: agy's stream opened with its init event; or, past the
	# wait, agy is still running the turn (a slow start must never read as a
	# failure while the turn goes on, or the wake would go again as a second
	# turn); or the turn has already ended the way a turn that ran does (exit
	# 0 or 3). A failure is a turn that ended any other way with no init, or
	# a runner that never took the conversation. A first turn (a launch) that
	# ended without showing its conversation id is one too, however it ended:
	# nothing could resume it, so a wake would only drop it. So is a first
	# turn whose init carried no id the runner can use (watch_init keeps only
	# one conv_re accepts): it is stopped, its process group with it.
	local h=$1 before=$2 pid=$3 waited=0 rec first=false
	[ "$before" -ne 0 ] || first=true
	while :; do
		rec=$(cat "$(record "$h")" 2>/dev/null) || rec='{}'
		if [ "$(jq -r '.turns // 0' <<<"$rec")" -gt "$before" ]; then
			if jq -e --argjson first "$first" '(($first | not) or .conversation_id != null)
				and ((.turn.init_at // null) != null
				     or (.turn == null and ((.last.init_at // null) != null or .last.rc == 0 or .last.rc == 3)))' <<<"$rec" >/dev/null; then
				return 0
			fi
			if jq -e '.turn == null and .last.result == "refused"' <<<"$rec" >/dev/null; then
				echo "its turn was refused: $(jq -r '.last.error // "no reason recorded"' <<<"$rec")"
				return 1
			fi
			if [ "$first" = true ] && jq -e '(.turn.init_at // null) != null and .conversation_id == null' <<<"$rec" >/dev/null; then
				kill -TERM -- "-$pid" 2>/dev/null || kill -TERM "$pid" 2>/dev/null
				echo "its first turn's init showed no conversation id the runner can use, so nothing could resume it; its turn was stopped"
				return 1
			fi
			if [ "$before" -eq 0 ] && jq -e '.turn == null and .conversation_id == null' <<<"$rec" >/dev/null; then
				echo "its first turn ended (agy exit $(jq -r '.last.rc // "?"' <<<"$rec")) without showing a conversation id, so nothing could resume it: $(jq -r '.last.error // "no error line"' <<<"$rec")"
				return 1
			fi
			if jq -e '.turn == null' <<<"$rec" >/dev/null; then
				echo "its turn ended (agy exit $(jq -r '.last.rc // "?"' <<<"$rec")) before it started: $(jq -r '.last.error // "no error line"' <<<"$rec")"
				return 1
			fi
			# A turn recorded as running counts only while its runner lives:
			# one killed before init (a reboot) leaves the record behind, and
			# its wake must stay held. A runner that ended normally updated the
			# record before freeing the lock, so the record is read again first.
			if ! holder_live "$h" && jq -e '.turn != null' "$(record "$h")" >/dev/null 2>&1; then
				echo "its runner died before its turn showed it started (see $state/$h/runner.log)"
				return 1
			fi
			[ "$waited" -lt "$start_wait" ] || return 0
		elif ! kill -0 "$pid" 2>/dev/null; then
			if holder_live "$h"; then
				: >"$state/$h/pending"
				return 75
			fi
			echo "its runner exited before its turn started (see $state/$h/runner.log)"
			return 1
		elif [ "$waited" -ge "$start_wait" ]; then
			# Reported failed, so it must not start the turn later: a retry or
			# a second launch would then share the work with it.
			kill "$pid" 2>/dev/null
			echo "its runner hadn't started its turn after ${start_wait}s, and was stopped"
			return 1
		fi
		sleep 1
		waited=$((waited + 1))
	done
}

# --- commands --------------------------------------------------------------------

dur() { # dur <value>: seconds, from a whole number of seconds or a number with s, m or h
	[[ $1 =~ ^([0-9]{1,6})([smh]?)$ ]] || return 1
	local n=$((10#${BASH_REMATCH[1]}))
	case ${BASH_REMATCH[2]} in m) n=$((n * 60)) ;; h) n=$((n * 3600)) ;; esac
	echo "$n"
}

cmd_launch() {
	local dir= name= spawner=${CLAUDE_CODE_SESSION_ID:-} pt=3600 plugin_root=${CLAUDE_TICKET_WORKFLOW_ROOT:-} cfg h pid rc rule why st sroot=
	local hk hf
	local rules
	rules=()
	while [ $# -gt 0 ]; do
		[ $# -ge 2 ] || usage
		case $1 in
		--dir) dir=$2 ;;
		--name) name=$2 ;;
		--spawner) spawner=$2 ;;
		--spawner-root)
			sroot=$2
			one_line "$2" || fail "--spawner-root must be one line"
			[ -d "$2" ] || fail "--spawner-root '$2' isn't a directory"
			;;
		--allow) rules+=("$2") ;;
		--print-timeout) pt=$(dur "$2") || fail "--print-timeout '$2' isn't a duration (seconds, or a number with s, m or h)" ;;
		--plugin-root)
			plugin_root=$2
			one_line "$2" || fail "--plugin-root must be one line"
			[ -d "$2" ] || fail "--plugin-root '$2' isn't a directory"
			;;
		*) usage ;;
		esac
		shift 2
	done
	[ -n "$dir" ] || usage
	one_line "$dir" || fail "--dir must be one line"
	[ -d "$dir" ] || fail "--dir '$dir' isn't a directory"
	dir=$(cd -P "$dir" && pwd -P) || fail "can't enter '$dir'"
	# Its real path can still hold one, through a symlink.
	one_line "$dir" || fail "--dir's real path must be one line"
	[ -n "$name" ] || name=$(basename "$dir")
	[ "${#name}" -le 200 ] && one_line "$name" || fail "--name must be one line of at most 200 characters"
	one_line "$spawner" || fail "--spawner must be one line"
	spawner=$(lc "$spawner")
	[ -z "$spawner" ] || [[ $spawner =~ $session_re ]] || fail "--spawner '$spawner' isn't a Claude Code session's full id"
	[ "$pt" -ge 60 ] && [ "$pt" -le 21600 ] || fail "--print-timeout must be from 1m to 6h"
	# The allow list a headless agy needs to run START's commands at all
	# (default_allow: git, and the gh subcommands a ticket-workflow child
	# runs), which its print mode otherwise sends to its confirmation and
	# soft-denies, ending the turn (#383, #408's live probes), plus what
	# --allow adds, such as the repo's test runner. No deny list: a foreign
	# child is held as a Claude one is, by its briefing.
	for rule in ${rules[@]+"${rules[@]}"}; do
		one_line "$rule" || fail "an --allow rule must be one line"
		[[ $rule =~ $rule_re ]] ||
			fail "--allow '$rule' isn't a permission rule such as command(npm test)"
	done
	# Stored by its real path, as --dir is: later turns start from the
	# notifier's check, which runs from /, so a relative one would name
	# nothing there. A session's CLAUDE_TICKET_WORKFLOW_ROOT can name a cache
	# directory a plugin update has since pruned: that counts as none, as
	# does one that isn't one line, as given or by its real path.
	if [ -n "$plugin_root" ]; then
		one_line "$plugin_root" && plugin_root=$(cd -P "$plugin_root" 2>/dev/null && pwd -P) && one_line "$plugin_root" || plugin_root=
	fi
	if [ -z "$plugin_root" ] && [ -f "$dir/plugins/ticket-workflow/.claude-plugin/plugin.json" ]; then
		plugin_root=$dir/plugins/ticket-workflow
	fi
	[ -z "$sroot" ] || [ -n "$spawner" ] || fail "--spawner-root needs a spawner"
	cfg=$(spawner_cfg "$spawner" "$sroot")
	private_state || fail "$state can't be made private (mode 700, this user's, not a symlink, not under /tmp)"
	hk=$(hooks_files "$dir") || fail "its workspace's .agents/ can't be recorded: $hk"
	h=agy-$(od -An -N4 -tx1 /dev/urandom | tr -d ' \n')
	[[ $h =~ ^agy-[0-9a-f]{8}$ ]] || fail "can't make a handle"
	(umask 077 && mkdir "$state/$h") || fail "can't make $state/$h"
	hf=$(files_file "$h" "$hk") || fail "can't write its launch record"
	# The launching session's PATH, which every turn runs under (turn_path), as
	# the notifier resumes a Claude session under the PATH it recorded: a turn
	# a check starts, with no spawner alive (#398), would otherwise get the
	# launchd job's PATH, and every other turn its waker's. Less what a turn
	# could write to (launch_path). (spawner.path is another thing: the
	# spawner's own, for resuming it.)
	jq -n --arg h "$h" --arg name "$name" --arg dir "$dir" --arg sp "$spawner" --arg cfg "$cfg" \
		--arg sppath "$(spawner_path "$spawner")" \
		--arg pr "$plugin_root" --argjson pt "$pt" --arg at "$(now_iso)" --arg path "$(launch_path "$dir")" \
		--argjson d "$(printf '%s\n' "${default_allow[@]}" | jq -Rsc 'split("\n") | map(select(. != ""))')" \
		--slurpfile hk "$hf" \
		--args '{handle: $h, name: $name, dir: $dir, conversation_id: null,
		         spawner: (if $sp == "" then null else {session_id: $sp, config_dir: (if $cfg == "" then null else $cfg end),
		                                                path: (if $sppath == "" then null else $sppath end)} end),
		         allow: ($d + $ARGS.positional | unique),
		         print_timeout: $pt, plugin_root: (if $pr == "" then null else $pr end),
		         path: (if $path == "" then null else $path end),
		         launched_at: $at, turns: 0, turn: null, last: null, plugin: null, allow_version: 2,
		         hooks: {files: $hk[0], recorded_at: $at}}' \
		${rules[@]+"${rules[@]}"} >"$(record "$h")" || { rm -f "$hf"; fail "can't write its launch record"; }
	rm -f "$hf"
	log "$h" "launch dir=$dir spawner=${spawner:-none}"
	# The plugin check runs each turn; here too, so the spawner hears of an
	# install that isn't the current version now, not from a cut-off turn.
	# The launch goes ahead: agy still loads that install's skills and hooks
	# into every turn, and only its scripts lose their allow rules.
	check_plugin "$h"
	note_rules "$h"
	st=$(jq -r '.plugin.state // "unknown"' "$(record "$h")")
	case $st in
	match) ;;
	not-installed)
		if jq -e '.plugin.plugins_json == true' "$(record "$h")" >/dev/null; then
			echo "pr-notifier: $h: agy has no ticket-workflow in its plugins folder, but a plugins.json there may register one elsewhere, which agy loads and this check can't see; no copy but the spawner's gets script allow rules, so a call to another goes to agy's reviewers" >&2
		else
			echo "pr-notifier: $h: agy has no ticket-workflow installed, so its turns load the workflow only from a workspace copy, whose scripts get no allow rule: a call to one goes to agy's reviewers" >&2
		fi
		;;
	*)
		echo "pr-notifier: $h: agy's installed ticket-workflow is $(jq -r '.plugin.installed' "$(record "$h")"), the current one $(jq -r '.plugin.current // "unknown"' "$(record "$h")") ($st$(jq -r 'if .plugin.differs then ": its scripts differ" else "" end' "$(record "$h")")), so its turns run that install's skills and hooks, and its scripts get no allow rule: a call to one goes to agy's reviewers" >&2
		;;
	esac
	pid=$(detach_turn "$h") || fail "can't start its runner"
	why=$(wait_start "$h" 0 "$pid")
	rc=$?
	if [ "$rc" -ne 0 ]; then
		# The handle stays, its runner.log with it, but its record says it
		# never started, so status can't list it as a session to resume.
		edit_record "$h" --arg w "${why:-another runner has its conversation}" '.launch_failed = $w'
		fail "$h: ${why:-another runner has its conversation}"
	fi
	echo "$h"
}

cmd_deliver() {
	local h=${1:-} before pid pt m
	[ $# -eq 1 ] || usage
	refuse_in_turn deliver
	# No launch record (its state removed): nothing can wake it again (69).
	known "$h" || { echo "no Antigravity session has the handle '$h'"; exit 69; }
	private_state || { echo "$state can't be made private"; exit 1; }
	# A record that can't be read says nothing about the session, so nothing
	# below may read it as gone: a failure, retried.
	jq -e 'type == "object"' "$(record "$h")" >/dev/null 2>&1 || { echo "its launch record can't be read"; exit 1; }
	# A turn is running: the wake waits for it, so two turns never share the
	# conversation. pending tells the runner, at its turn's end, that one did.
	if holder_live "$h"; then
		# Past the turn's hard stop (its print timeout, five minutes more, and
		# a minute's grace) the holder is no turn of ours: an agy that outlived
		# its alarm, or a pid another process took since (a reboot). That is a
		# failure, retried and in time reported stale, never a hold as busy
		# for good. The lock stays: whatever holds it may still be running in
		# the conversation.
		pt=$(jq -r '.print_timeout // 3600' "$(record "$h")")
		[[ $pt =~ ^[0-9]+$ ]] || pt=3600
		m=$(((pt + 360 + 59) / 60))
		if [ -n "$(find "$state/$h/lock" -maxdepth 0 -mmin +"$m" 2>/dev/null)" ]; then
			echo "its conversation's lock has been held for over ${m}m, past its turn's hard stop (see $state/$h/runner.log)"
			exit 1
		fi
		# A check retries a held wake every 15 seconds: logged once a turn.
		[ -f "$state/$h/pending" ] || log "$h" "pending: a wake came during the turn"
		: >"$state/$h/pending"
		exit 75
	fi
	# Its launch directory gone (a removed checkout): no turn can run there
	# again, so the notifier drops the session (69), as it drops a stopped
	# Claude session whose cwd is gone.
	if [ ! -d "$(jq -r '.dir' "$(record "$h")")" ]; then
		echo "its launch directory is gone"
		exit 69
	fi
	# No conversation id, with no turn running: its first turn ended without
	# showing one, so there is nothing to resume, now or later (69).
	if [ -z "$(jq -r '.conversation_id // empty' "$(record "$h")")" ]; then
		echo "no conversation to resume: its first turn never showed one"
		exit 69
	fi
	before=$(jq -r '.turns // 0' "$(record "$h")")
	pid=$(detach_turn "$h") || { echo "can't start its runner"; exit 1; }
	wait_start "$h" "$before" "$pid"
}

cmd_turn() {
	local h=${1:-} d prompt conv settings pt tp dir args rc result err sp cfg out wrc word pending=no started n input tries cur changes hf
	refuse_in_turn turn
	[ $# -eq 1 ] && known "$h" || exit 1
	d=$state/$h
	# The prompt (the first one, or a wake's text) is read into memory only.
	prompt=$(cat)
	[ -n "$prompt" ] || { log "$h" "turn-refused reason=empty-prompt"; exit 1; }
	take_lock "$h" || { log "$h" "turn-refused reason=locked"; exit 75; }
	trap 'release_lock "$h"' EXIT
	# The workspace's hooks as recorded at launch or by the last trust (the
	# planner's disposition on #408): agy runs a workspace hook unsandboxed
	# and with no review at its next start, and the agent writes its
	# workspace without review, so one it planted in turn N would run in
	# turn N+1. A turn whose hooks differ is refused before agy starts. A
	# record from before this check takes its hooks as they are now.
	dir=$(jq -r '.dir' "$(record "$h")")
	if ! cur=$(hooks_files "$dir"); then
		refuse_hooks "$h" "its workspace's .agents/ couldn't be checked ($cur); fix that, then: pr-notifier antigravity trust $h"
		exit 1
	fi
	# A comparison that fails (a record or a listing jq can't read, or no
	# file to pass the listing in) refuses the turn too: no check must read
	# as no change. Hooks back as recorded (a reverted file) clear the
	# refusal mark, so the next change wakes the spawner again.
	if hf=$(files_file "$h" "$cur"); then
		if jq -e '.hooks == null' "$(record "$h")" >/dev/null 2>&1; then
			edit_record "$h" --slurpfile c "$hf" --arg at "$(now_iso)" '.hooks = {files: $c[0], recorded_at: $at}'
		fi
		changes=$(hooks_changes "$h" "$hf") || changes="its hooks record couldn't be compared"
		rm -f "$hf"
	else
		changes="its hooks record couldn't be compared"
	fi
	# Its reason goes into the record as one jq argument, so it is cut
	# short: a whole tree added would otherwise pass the limit --argjson did.
	[ "${#changes}" -le 2000 ] || changes="${changes:0:2000}, and more"
	if [ -n "$changes" ]; then
		refuse_hooks "$h" "its workspace's .agents/, which holds its hooks, changed since it was recorded ($changes); review it, then: pr-notifier antigravity trust $h"
		exit 1
	fi
	if jq -e '.hooks.refused_at != null' "$(record "$h")" >/dev/null 2>&1; then
		edit_record "$h" 'del(.hooks.refused_at)'
	fi
	check_plugin "$h"
	note_rules "$h"
	conv=$(jq -r '.conversation_id // empty' "$(record "$h")")
	# The launch prompt's last two lines name this conversation as the
	# notifier knows it, the directives ticket-workflow's foreign-implementer
	# skill reads (#393): only the runner can write them, since the handle is
	# issued here, after the spawner composed the prompt.
	if [ -z "$conv" ] && [ "$(jq -r '.turns // 0' "$(record "$h")")" -eq 0 ]; then
		prompt="$prompt

Harness: antigravity
Session handle: $h"
	fi
	[ -z "$conv" ] || [[ $conv =~ $conv_re ]] || { log "$h" "turn-refused reason=bad-conversation-id"; exit 1; }
	# The one stream-json message agy reads, built from stdin too, so the
	# prompt is never in a command line or the environment, whatever its
	# size. A turn never starts without it.
	input=$(printf '%s' "$prompt" | jq -Rsc '{event: "user", message: {role: "user", content: .}}') && [ -n "$input" ] ||
		{ log "$h" "turn-refused reason=unserializable-prompt"; exit 1; }
	# Its PATH (turn_path), worked out before it starts: with no entry left,
	# an empty PATH would have the exec below search its directory, which a
	# turn writes, so a program left there would run outside the sandbox
	# (the push's code review on #398).
	tp=$(turn_path "$h")
	[ -n "$tp" ] || { log "$h" "turn-refused reason=no-safe-path"; exit 1; }
	pt=$(jq -r '.print_timeout // 3600' "$(record "$h")")
	# gh api only while #447's guard is installed and current (gh_guard, the
	# owner's decision on #408): the guard denies every gh api call but the
	# review loop's own, and a rule can't tell those apart by prefix.
	# A record from before the narrowed list (no allow_version) carries the
	# old bare command(gh), which approved gh pr merge and every gh api call:
	# it gets the default list in its place.
	settings=$(script_rules "$h" | jq -ncR --slurpfile r "$(record "$h")" \
		--argjson d "$(printf '%s\n' "${default_allow[@]}" | jq -Rsc 'split("\n") | map(select(. != ""))')" \
		'[inputs] as $s | ($r[0].allow | if ($r[0].allow_version // 1) < 2 then map(select(. != "command(gh)")) + $d else . end) as $a
		| {permissions: {allow: ($a + $s
			+ (if $r[0].plugin.gh_guard == "current" then ["command(gh api)"] else [] end) | unique)}}')
	started=$(now_iso)
	edit_record "$h" --arg at "$started" '.turns = ((.turns // 0) + 1) | .turn = {n: .turns, started_at: $at, init_at: null}'
	n=$(jq -r '.turn.n' "$(record "$h")")
	log "$h" "turn-start n=$n conversation=${conv:-new}"
	# The prompt never goes in a command line, where any local user's ps
	# would show it for the whole turn: agy takes it on stdin, as one
	# stream-json message ({"event":"user","message":{"role":"user",
	# "content":…}}, with -p '' and --input-format stream-json; tested on
	# 1.5.20, a resumed conversation included). printf, a builtin, writes it
	# into the pipe that every step of the exec chain passes on to agy as
	# stdin.
	args=(-p '' --input-format stream-json --output-format stream-json --print-timeout "${pt}s" --settings "$settings")
	[ -z "$conv" ] || args+=(--conversation "$conv")
	# sh and env by absolute path: they start in the turn's directory, still
	# under this caller's PATH, which can hold an entry a turn writes (the
	# push's local review on #398). perl and agy are looked up under the
	# turn's own (turn_path).
	local env_cmd=(/usr/bin/env) v
	for v in "${session_vars[@]}" "${turn_unset_vars[@]}"; do env_cmd+=(-u "$v"); done
	env_cmd+=("PR_NOTIFIER_AGY_TURN=$h" "PATH=$tp") # refuse_in_turn; turn_path
	# agy's own print timeout ends the turn; a hard stop five minutes past it
	# keeps a hung agy from holding the conversation for good. Every step
	# execs, so the pid sh writes to the lock is agy's own (holder_live).
	printf '%s\n' "$input" | (cd "$dir" && exec /bin/sh -c 'echo $$ >"$1"; shift; exec "$@"' sh "$d/lock/agy-pid" \
		"${env_cmd[@]}" perl -e 'alarm shift; exec @ARGV or die "exec: $!\n"' $((pt + 300)) \
		"$agy_bin" "${args[@]}" 2>"$d/turn.err") | watch_init "$h"
	rc=${PIPESTATUS[1]}
	# The exit code decides, except that 0 can't tell a finished turn from
	# one print mode cut off (#418): there the result event's denied_actions
	# does (watch_init), and the turn is cutoff.
	case $rc in
	0)
		if [ "$(jq -r '.turn.denied // 0' "$(record "$h")")" -gt 0 ]; then result=cutoff; else result=ok; fi
		;;
	3) result=timeout ;;
	*) result=failed ;;
	esac
	# For people to read, never for a decision: agy's error line (it can print
	# warnings first), else its last line.
	err=
	if [ "$rc" -ne 0 ]; then
		err=$(grep -m 1 '^error' "$d/turn.err" 2>/dev/null || grep -v '^[[:space:]]*$' "$d/turn.err" 2>/dev/null | tail -n 1)
		err=$(printf '%s' "$err" | head -c 200 | LC_ALL=C tr -d '\000-\037\177')
	fi
	rm -f "$d/turn.err"
	edit_record "$h" --argjson rc "$rc" --arg r "$result" --arg e "$err" --arg at "$(now_iso)" '
		.last = ((.turn // {}) + {ended_at: $at, rc: $rc, result: $r} + (if $e == "" then {} else {error: $e} end))
		| .turn = null'
	# A first turn that launch counted as started while it ran (a slow
	# start), and that ended without a conversation id: nothing can resume
	# it, and the record says so, as a failed launch's does.
	if [ "$n" -eq 1 ] && jq -e '.conversation_id == null and .launch_failed == null' "$(record "$h")" >/dev/null 2>&1; then
		edit_record "$h" '.launch_failed = "its first turn ended without showing a conversation id, so nothing can resume it"'
	fi
	# The conversation is free before anyone is woken: a wake that came
	# during the turn is delivered now, as a turn of its own.
	rm -rf "$d/lock"
	trap - EXIT
	if [ -f "$d/pending" ]; then
		rm -f "$d/pending"
		pending=yes
	fi
	sp=$(jq -r '.spawner.session_id // empty' "$(record "$h")")
	word=none
	if [ -n "$sp" ]; then
		word=$(spawner_wake "$h" "$result")
	elif [ "$pending" = yes ]; then
		# No spawner to wake, so no turn-end wake to carry the pending one: a
		# check delivers it (or the next one, if one is running now).
		run_cli "" check >/dev/null 2>&1
	fi
	# The next turn may have started by now (this wake delivered it), and even
	# ended: the word goes on this turn's record only.
	edit_record "$h" --arg w "$word" --argjson n "$n" '.last |= (if .n == $n then .spawner_wake = $w else . end)'
	log "$h" "turn-end n=$n rc=$rc result=$result pending=$pending spawner-wake=$word"
}

spawner_wake() { # spawner_wake <handle> <result>: wakes the session's spawner with a turn-ended wake; prints delivered, queued, dropped or failed
	# The turn-end wake, which also delivers what this conversation holds
	# (pending). Its answer is its exit code. One the notifier didn't queue
	# (73: its lock never free, say), or that ended some other way, goes
	# again, twice at most, since nothing else would retry it. One it holds
	# (1: held, and retried after a backoff), delivered, queued, dropped, or
	# refused as a usage error (2), goes once.
	# It says which pings the turn sent (pinged=, from .last.pings, which the
	# turn's end moved from .turn) and the newest the session ever sent
	# (.last_ping), so the spawner needn't know whether a ping's own wake
	# landed first.
	local h=$1 result=$2 sp cfg out wrc tries=0 pinged lk la
	local last=()
	sp=$(jq -r '.spawner.session_id // empty' "$(record "$h")")
	cfg=$(jq -r '.spawner.config_dir // empty' "$(record "$h")")
	pinged=$(jq -r '(.last.pings // []) | if length == 0 then "none" else join(",") end' "$(record "$h")")
	lk=$(jq -r '.last_ping.kind // empty' "$(record "$h")")
	la=$(jq -r '.last_ping.at // empty' "$(record "$h")")
	[ -z "$lk" ] || last=(--last-ping "$lk" --last-ping-at "$la")
	while :; do
		out=$(run_cli "$cfg" wake claude "$sp" --turn-ended "antigravity:$h" --result "$result" \
			--pinged "$pinged" ${last[@]+"${last[@]}"} 2>&1)
		wrc=$?
		tries=$((tries + 1))
		case $wrc in 0 | 75 | 1 | 69 | 2) break ;; esac
		log "$h" "spawner-wake-failed rc=$wrc try=$tries detail=$(printf '%s' "$out" | head -n 1 | head -c 200 | jq -Rrs '@json')"
		[ "$tries" -lt 3 ] || break
		sleep "$wake_retry"
	done
	case $wrc in 0) echo delivered ;; 75) echo queued ;; 69) echo dropped ;; *) echo failed ;; esac
}

hooks_walk() { # hooks_walk <start>: every file and symlink under <start>, one a line, through no link below it; a name with a control character prints /cntrl in its place, unwalked
	find "$1" \( -name '*[[:cntrl:]]*' -exec printf '%s\n' /cntrl \; -prune \) -o \( -type f -o -type l \) -print
}

hooks_files() ( # hooks_files <launch dir>: the workspace files that decide which hooks agy runs, as a JSON array of {path, sha256} by path; or why they can't be listed, and status 1
	# The paths agy loads hooks from: .agents/hooks.json and each workspace
	# plugin's root hooks.json (.agents/plugins/<name>/hooks.json, a
	# dot-named <name> included, whether or not agy loads one: recording
	# more only fails closed), read through a symlink at those paths, as agy
	# reads them. A .agents/plugins/plugins.json, which can register a plugin
	# kept elsewhere (as a global one can, #400's live run): writing or
	# changing one is a change, though the hooks of a plugin it registers
	# aren't followed. And every other file under .agents/, any of which a
	# hook's command can run (#449's first option, which fails closed: a
	# hook body beside hooks.json, as Codex's reproduction had it, or under
	# hooks/ or scripts/), and every file of a workspace plugin that is a
	# symlink to a directory elsewhere (or of every plugin, when
	# .agents/plugins is one), read through that link, as agy loads it; so
	# is all of .agents when it is a symlink itself. Any other symlink is
	# hashed by the file it names, or, naming no regular file (a directory,
	# or nothing), by its target's text, and is never walked. A listing that
	# can't be trusted is no listing, and its caller refuses: more than
	# hooks_max files (a link to / or a home directory, say, whose walk would
	# hold a turn's start), a name with a control character (which a
	# line-per-file list can't carry), or a file or directory this user
	# can't read. agy wrote nothing under .agents/ in #392's probe turns
	# (1.5.20), so a turn doesn't trip this on its own. A hook whose command
	# runs a file anywhere else (the repo's own scripts/, a directory a
	# symlink there names) is only as safe as that file: keep a gate inline,
	# as #388's is.
	a=$1/.agents
	[ -d "$a" ] || { echo '[]'; exit 0; }
	err=$(mktemp "$state/.hooks-err.XXXXXX") || { echo "a scratch file in $state can't be made"; exit 1; }
	trap 'rm -f "$err"' EXIT
	n=$((hooks_max + 1)) || { echo "its file cap can't be read"; exit 1; }
	# The walks never overlap, so no path is listed twice: the top one stops
	# at every link, a symlinked plugins/ is walked once, through its link,
	# and each plugin that is a link, through its own. A hooks.json at a
	# path agy loads one from is among them, and a link there is hashed by
	# the file it names. find tests each name below a start, never the
	# start's own, so a plugin's name is tested here.
	list=$({ cd "$a" && shopt -s dotglob && {
		hooks_walk . | sed 's|^\./||'
		if [ -L plugins ] && [ -d plugins ]; then
			hooks_walk plugins/. | sed 's|^plugins/\./|plugins/|'
		fi
		for f in plugins/*; do
			[[ $f != *[[:cntrl:]]* ]] || { printf '%s\n' /cntrl; continue; }
			if [ -L "$f" ] && [ -d "$f" ]; then
				hooks_walk "$f/." | sed 's|/\./|/|'
			fi
		done
	}; } 2>"$err" | head -n "$n"; [ "${PIPESTATUS[1]}" = 0 ] || printf '%s\n' /failed)
	# Past the cap the list was cut short.
	[ -z "$list" ] || [ "$(grep -c '' <<<"$list")" -le "$hooks_max" ] || { echo "more than $hooks_max files under .agents/"; exit 1; }
	case $'\n'$list$'\n' in *$'\n'/cntrl$'\n'*) echo "a name under .agents/ has a control character"; exit 1 ;; esac
	case $'\n'$list$'\n' in *$'\n'/failed$'\n'*) echo ".agents/ couldn't be listed"; exit 1 ;; esac
	[ ! -s "$err" ] || { echo "part of .agents/ couldn't be listed: $(head -n 1 "$err" | tr -d '[:cntrl:]' | cut -c1-200)"; exit 1; }
	sorted=$(LC_ALL=C sort -u <<<"$list") || { echo ".agents/'s listing couldn't be sorted"; exit 1; }
	cd "$a" || { echo ".agents/ can't be entered"; exit 1; }
	tsv=
	while IFS= read -r f; do
		[ -n "$f" ] || continue
		if [ -f "$f" ]; then
			s=$(shasum -a 256 2>/dev/null <"$f") && [ -n "$s" ] || { echo "can't read .agents/$f"; exit 1; }
			s=${s%% *}
		else
			# Read as ./<name>, since a name such as -n reads as an option
			# (the Gemini local review of ec5542f), and failing closed.
			t=$(readlink "./$f") || { echo "can't read the link .agents/$f"; exit 1; }
			s=$(printf '%s\n' "$t" | shasum -a 256)
			s=link:${s%% *}
		fi
		tsv=$tsv$f$'\t'$s$'\n'
	done <<<"$sorted"
	printf '%s' "$tsv" | jq -Rsc 'split("\n") | map(select(. != "") | split("\t") | {path: .[0], sha256: .[1]})'
)

refuse_hooks() { # refuse_hooks <handle> <why>: records a turn refused for its workspace's hooks, frees the lock, and wakes the spawner the first time
	# The turn counts, with result refused, so a deliver reads it as a
	# failure with the reason (wait_start) and the spawner's wake says what
	# happened. Only the first refusal since the hooks were last recorded
	# wakes the spawner: the notifier retries a failed wake, and each retry
	# would wake it again for the same change. A pending flag stays: the
	# notifier still holds the events that set it and retries them, and the
	# next turn that runs consumes it at its end.
	local h=$1 why=$2 at first word=none n
	at=$(now_iso)
	first=$(jq -r '.hooks.refused_at == null' "$(record "$h")")
	edit_record "$h" --arg at "$at" --arg why "$why" \
		'.turns = ((.turns // 0) + 1)
		 | .last = {n: .turns, started_at: $at, init_at: null, ended_at: $at, rc: null, result: "refused", error: $why}
		 | .turn = null | .hooks.refused_at = (.hooks.refused_at // $at)'
	n=$(jq -r '.last.n' "$(record "$h")")
	log "$h" "turn-refused n=$n reason=hooks why=$(printf '%s' "$why" | head -c 300 | jq -Rrs '@json')"
	rm -rf "$state/$h/lock"
	trap - EXIT
	if [ "$first" = true ] && [ -n "$(jq -r '.spawner.session_id // empty' "$(record "$h")")" ]; then
		word=$(spawner_wake "$h" refused)
	fi
	edit_record "$h" --arg w "$word" --argjson n "$n" '.last |= (if .n == $n then .spawner_wake = $w else . end)'
}

files_file() { # files_file <handle> <files, a JSON array>: prints a new private file in the handle's state directory holding them, for jq --slurpfile; the caller removes it
	# Never --argjson: one argument is limited (128 KiB on Linux), and a
	# listing within the 2000-file cap can pass that (Codex's review of
	# 7678ff6). printf is a builtin, so it isn't bound by that limit.
	local m
	m=$(umask 077 && mktemp "$state/$1/.files.XXXXXX") || return 1
	printf '%s\n' "$2" >"$m" || { rm -f "$m"; return 1; }
	printf '%s\n' "$m"
}

hooks_changes() { # hooks_changes <handle> <a file from files_file>: what differs from the record's, as "added a, changed b, removed c"; empty for none
	jq -r --slurpfile c "$2" '$c[0] as $c | (.hooks.files // []) as $o
		| [($c | map(.path)) - ($o | map(.path)) | .[] | "added \(.)"]
		  + [$c[] as $n | $o[] | select(.path == $n.path and .sha256 != $n.sha256) | "changed \(.path)"]
		  + [($o | map(.path)) - ($c | map(.path)) | .[] | "removed \(.)"]
		| join(", ")' "$(record "$1")"
}

watch_init() { # watch_init <handle>: reads agy's stream-json for two structured fields, and drops the rest unread
	# The init event's conversation id, and the moment the turn started. And
	# the result event's denied_actions: how many calls print mode refused for
	# want of a confirmation it can't ask for, which ends the turn there
	# (CancelCascadeInvocation) while agy still exits 0 (#418). A refusal by a
	# deny rule leaves it null and the turn goes on. Neither is message text:
	# a cheap match picks the line, and jq reads one field of it. A quote
	# inside a text value is escaped, so the match can't come from one.
	local h=$1 line id n
	while IFS= read -r line; do
		case $line in
		*'"event":"init"'*)
			jq -e '.event == "init"' <<<"$line" >/dev/null 2>&1 || continue
			id=$(jq -r '.conversation_id // empty' <<<"$line" 2>/dev/null)
			[[ $id =~ $conv_re ]] || id=
			edit_record "$h" --arg id "$id" --arg at "$(now_iso)" '
				(if .conversation_id == null and $id != "" then .conversation_id = $id else . end)
				| .turn.init_at = $at'
			;;
		*'"event":"result"'*)
			n=$(jq -r 'select(.event == "result") | .result.denied_actions | if type == "array" then length else 0 end' <<<"$line" 2>/dev/null)
			[[ $n =~ ^[0-9]+$ ]] || continue
			edit_record "$h" --argjson n "$n" '.turn.denied = $n'
			;;
		esac
	done
}

run_cli() { # run_cli <config dir or ""> <pr-notifier args...>: as the spawner's root says, and as no Claude session
	local cfg=$1 cmd=(env) v c=$cli
	shift
	# A turn lasts up to six hours, and a plugin update can prune the
	# versioned directory it started from meanwhile: the stable path then.
	[ -f "$c" ] || c=$HOME/.local/bin/pr-notifier
	for v in "${session_vars[@]}"; do cmd+=(-u "$v"); done
	if [ -n "$cfg" ]; then cmd+=(CLAUDE_CONFIG_DIR="$cfg"); else cmd+=(-u CLAUDE_CONFIG_DIR); fi
	"${cmd[@]}" bash "$c" "$@" </dev/null
}

status_of() { # status_of <handle>: its launch record, with running (a live runner holds its lock) and pending; 1 if it can't be read
	jq -e --argjson run "$(holder_live "$1" && echo true || echo false)" \
		--argjson p "$([ -f "$state/$1/pending" ] && echo true || echo false)" \
		'select(type == "object") | . + {running: $run, pending: $p}' "$(record "$1")" 2>/dev/null
}

cmd_status() {
	# Its exit code is its answer, as everywhere here: 1 when any launch
	# record can't be read, which the listing also shows, as {handle,
	# unreadable: true}. A caller that finds and resumes from the listing
	# must never read a record it couldn't read as "no session", and launch
	# a second one over a live one.
	local f h out bad=0 all='[]'
	[ $# -le 1 ] || usage
	if [ $# -eq 1 ]; then
		known "$1" || fail "no Antigravity session has the handle '$1'"
		status_of "$1" || fail "$1's launch record can't be read"
		return
	fi
	for f in "$state"/*/record.json; do
		[ -f "$f" ] || continue
		h=$(basename "$(dirname "$f")")
		known "$h" || continue
		if out=$(status_of "$h"); then
			all=$(jq -c --argjson r "$out" '. + [$r]' <<<"$all")
		else
			bad=1
			echo "agy-runner: $h's launch record can't be read" >&2
			all=$(jq -c --arg h "$h" '. + [{handle: $h, unreadable: true}]' <<<"$all")
		fi
	done
	jq 'sort_by(.launched_at // "")' <<<"$all"
	return "$bad"
}

cmd_trust() { # trust <handle>: records the workspace's hooks as they are now, once someone has reviewed them
	# A legitimate change (the repo's own hooks updated by a pull, say) needs
	# this before the session's next turn runs. It's for the spawner on the
	# owner's word, or the owner, never on the child's ask: a child that
	# planted a hook would ask for exactly this. Refused inside a turn, and
	# while one runs (#449): it would record whatever that turn just wrote.
	local h=${1:-} cur changes hf
	[ $# -eq 1 ] || usage
	known "$h" || fail "no Antigravity session has the handle '$h'"
	jq -e 'type == "object"' "$(record "$h")" >/dev/null 2>&1 || fail "$h's launch record can't be read"
	private_state || fail "$state can't be made private"
	! holder_live "$h" || fail "$h has a turn running: review its hooks and trust them once it has ended"
	cur=$(hooks_files "$(jq -r '.dir' "$(record "$h")")") || fail "its workspace's .agents/ can't be recorded: $cur"
	hf=$(files_file "$h" "$cur") || fail "can't write its launch record"
	changes=$(hooks_changes "$h" "$hf")
	edit_record "$h" --slurpfile c "$hf" --arg at "$(now_iso)" '.hooks = {files: $c[0], recorded_at: $at}' ||
		{ rm -f "$hf"; fail "can't write its launch record"; }
	rm -f "$hf"
	log "$h" "trust changes=$(printf '%s' "${changes:-none}" | head -c 300 | jq -Rrs '@json')"
	echo "$h: its workspace hooks are recorded as they are now (${changes:-no change since the last record})"
	jq -r '.[] | "  .agents/\(.path) sha256:\(.sha256)"' <<<"$cur"
}

cmd_ping() { # ping <handle> <kind>: the cleaned text on stdin; notes the ping on the running turn and prints {spawner, n}
	# bin/pr-notifier's ping runs this, with the handle from the turn's mark
	# and the mark dropped, so a call with the mark set (an agent's own) is
	# refused (refuse_in_turn, at the dispatch below). The turn must be
	# running: a live runner, or the agy it started, holds the lock, and the
	# record has a turn, which the edit checks as it writes. The kind goes on
	# the turn (.turn.pings, which its end moves to .last, and spawner_wake
	# passes on as pinged=) and as the newest ping (.last_ping, which outlives
	# the turn). The text goes in .pings, the last ten, the one message text
	# kept here: a ping relayed to a live spawner can't carry it (a relay's
	# model copies the wake, and #354 keeps free text out of its prompt), so
	# the spawner reads it here, with status. It arrives cleaned as the wake
	# prompt's quotes are (lib/text.jq), so status prints no control
	# character of it.
	local h=${1:-} kind=${2:-} at f rc
	[ $# -eq 2 ] || usage
	case $kind in pushed | done | blocked | filed | resumed | merged | declined) ;;
	*) echo "failed: '$kind' isn't a ping kind"; exit 2 ;;
	esac
	known "$h" || { echo "failed: no Antigravity session has the handle '$h'"; exit 2; }
	private_state || fail "$state can't be made private"
	jq -e 'type == "object"' "$(record "$h")" >/dev/null 2>&1 || fail "$h's launch record can't be read"
	holder_live "$h" || { echo "failed: $h has no turn running"; exit 2; }
	# The text goes to jq from a file in the private state directory, never
	# in a command line.
	f=$state/$h/ping.$$
	(umask 077 && cat >"$f") || { rm -f "$f"; fail "can't keep its text"; }
	at=$(now_iso)
	# The same kind and text again in the same turn is a resend (the
	# notifier answered 73, not queued, and the child sent it again), so
	# it isn't noted twice.
	edit_record "$h" --arg k "$kind" --arg at "$at" --rawfile t "$f" '
		if .turn == null then error("no turn running") else . end
		| ((.pings // []) | last) as $p
		| if $p != null and $p.n == .turn.n and $p.kind == $k and $p.text == $t then .
		  else .turn.pings = ((.turn.pings // []) + [$k])
		    | .last_ping = {kind: $k, at: $at, n: .turn.n}
		    | .pings = (((.pings // []) + [{kind: $k, at: $at, n: .turn.n, text: $t}]) | .[-10:])
		  end' 2>/dev/null
	rc=$?
	rm -f "$f"
	[ "$rc" -eq 0 ] || { echo "failed: $h has no turn running"; exit 2; }
	log "$h" "ping n=$(jq -r '.last_ping.n' "$(record "$h")") kind=$kind"
	jq -c '{spawner, n: .last_ping.n}' "$(record "$h")"
}

cmd_adopt() { # adopt <handle> [--spawner <session id> [--spawner-root <dir>]]: a session takes over as the one its turn ends wake
	# A fresh coordinator taking over an epic, say: the launch record names the
	# session that launched the child, which may be gone, so the new one
	# records itself (the calling session, with its root, unless --spawner).
	# Each turn's end reads the record afresh, so a turn running now wakes
	# the new spawner when it ends.
	local h=${1:-} spawner=${CLAUDE_CODE_SESSION_ID:-} cfg old sroot=
	[ $# -ge 1 ] || usage
	shift
	while [ $# -gt 0 ]; do
		[ $# -ge 2 ] || usage
		case $1 in
		--spawner) spawner=$2 ;;
		--spawner-root)
			sroot=$2
			one_line "$2" || fail "--spawner-root must be one line"
			[ -d "$2" ] || fail "--spawner-root '$2' isn't a directory"
			;;
		*) usage ;;
		esac
		shift 2
	done
	known "$h" || fail "no Antigravity session has the handle '$h'"
	jq -e 'type == "object"' "$(record "$h")" >/dev/null 2>&1 || fail "$h's launch record can't be read"
	one_line "$spawner" || fail "--spawner must be one line"
	spawner=$(lc "$spawner")
	[[ $spawner =~ $session_re ]] || fail "--spawner '$spawner' isn't a Claude Code session's full id (none from CLAUDE_CODE_SESSION_ID either)"
	cfg=$(spawner_cfg "$spawner" "$sroot")
	old=$(jq -r '.spawner.session_id // "none"' "$(record "$h")")
	edit_record "$h" --arg sp "$spawner" --arg cfg "$cfg" --arg sppath "$(spawner_path "$spawner")" \
		'.spawner = {session_id: $sp, config_dir: (if $cfg == "" then null else $cfg end),
		             path: (if $sppath == "" then null else $sppath end)}' || fail "can't write its launch record"
	log "$h" "adopt spawner=$spawner was=$old"
	echo "$h"
}

command -v jq >/dev/null 2>&1 || { echo "agy-runner: jq not found on PATH" >&2; exit 2; }
case ${1:-} in
launch) shift; refuse_in_turn launch; cmd_launch "$@" ;;
status) shift; cmd_status "$@" ;;
adopt) shift; refuse_in_turn adopt; cmd_adopt "$@" ;;
trust) shift; refuse_in_turn trust; cmd_trust "$@" ;;
known) shift; [ $# -eq 1 ] && known "$1" ;;
deliver) shift; cmd_deliver "$@" ;;
turn) shift; cmd_turn "$@" ;;
ping) shift; refuse_in_turn ping; cmd_ping "$@" ;;
*) usage ;;
esac
