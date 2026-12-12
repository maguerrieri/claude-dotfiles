#!/usr/bin/env bash
# Tests for hooks/antigravity-hook.sh, the role hooks on Antigravity (#395):
# stubbed Antigravity payloads (camelCase, conversationId, toolCall.args,
# invocationNum) piped in with an isolated roles directory, checking what it
# prints. No output is Antigravity's "no opinion". Then the plugin's
# Antigravity form: the root hooks.json and .antigravity-plugin/plugin.json,
# checked against the Claude Code plugin they sit beside, so a change to the
# Claude Code hooks that the Antigravity side doesn't follow fails here.
# Needs jq, like the hooks. Run it under macOS's bash 3.2 too:
#
#   bash plugins/ticket-workflow/tests/test-antigravity-hooks.sh
#   PATH=/bin:/usr/bin:<a dir holding only jq> /bin/bash plugins/ticket-workflow/tests/test-antigravity-hooks.sh
set -u

# Real paths, since the hook names its plugin root by its real path (macOS's
# temporary directory is behind the /var symlink).
here=$(cd "$(dirname "$0")" && pwd -P)
plugin=$(cd "$here/.." && pwd -P)
hook="$plugin/hooks/antigravity-hook.sh"
tmp=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$tmp"' EXIT
roles_dir="$tmp/roles"
cid=6f1c2a9e-0b7d-4c55-9e1a-1d2f3a4b5c6d
. "$here/lib.sh"

# Runs the hook for <event> on <payload>, with <marker> as this conversation's
# marker (none: no marker, and no roles directory). Prints its output and
# keeps its exit status in $tmp/status. The hook gets neither Claude Code
# session variable, whatever this test inherited, unless inherit_sid (or
# inherit_old_sid) names one to give it as CLAUDE_CODE_SESSION_ID (or
# CLAUDE_SESSION_ID), as agy started from a Claude Code session passes it on.
inherit_sid= inherit_old_sid=
run_hook() { # run_hook <marker | none> <event> <payload>
	rm -rf "$roles_dir"
	if [ "$1" != none ]; then
		mkdir -p "$roles_dir"
		printf '%s\n' "$1" >"$roles_dir/$cid"
	fi
	printf '%s' "$3" | (
		cd "$plugin" || exit 1
		unset CLAUDE_CODE_SESSION_ID CLAUDE_SESSION_ID
		[ -z "$inherit_sid" ] || export CLAUDE_CODE_SESSION_ID="$inherit_sid"
		[ -z "$inherit_old_sid" ] || export CLAUDE_SESSION_ID="$inherit_old_sid"
		CLAUDE_SESSION_ROLES_DIR="$roles_dir" PLUGIN_ROOT="$plugin" bash ./hooks/antigravity-hook.sh "$2"
	)
	echo $? >"$tmp/status"
}

# An Antigravity PreToolUse payload for <tool> with <args> (a JSON object),
# with every common field, lastUserInput <prompt> included.
tool_payload() { # tool_payload <tool> <args json> [prompt] [conversation id]
	jq -nc --arg cid "${4:-$cid}" --arg tool "$1" --argjson args "$2" --arg prompt "${3:-Fix the failing unit test}" '{
		conversationId: $cid, workspacePaths: ["/w"], transcriptPath: "/nonexistent/transcript.jsonl",
		artifactDirectoryPath: "/w/a", modelName: "auto", lastUserInput: $prompt,
		hookEventName: "PreToolUse", cwd: "/w", stepIdx: 7,
		toolCall: {id: "call_1", name: $tool, args: $args}}'
}

command_payload() { # command_payload <command line> [prompt]
	tool_payload run_command "$(jq -nc --arg c "$1" '{CommandLine: $c, WaitMsBeforeAsync: 5000, toolSummary: "x"}')" "${2:-}"
}

# A PreInvocation payload; <num> "none" leaves invocationNum out, as protojson
# does for a zero.
invocation_payload() { # invocation_payload <num | none> [transcript path]
	jq -nc --arg cid "$cid" --arg num "$1" --arg t "${2:-/nonexistent/transcript.jsonl}" '{
		conversationId: $cid, workspacePaths: ["/w"], transcriptPath: $t,
		artifactDirectoryPath: "/w/a", modelName: "auto", lastUserInput: "/start-ticket 5",
		hookEventName: "PreInvocation", cwd: "/w", initialNumSteps: 5}
		+ (if $num == "none" then {} else {invocationNum: ($num | tonumber)} end)'
}

# The decision a PreToolUse answer carries: allow for no output.
decision() { # decision <output>
	if [ -z "$1" ]; then echo allow; else printf '%s' "$1" | jq -r '.decision // "BAD"'; fi
}

# The injected text of a PreInvocation answer, or nothing.
injected() { # injected <output>
	[ -z "$1" ] || printf '%s' "$1" | jq -r '.injectSteps[0].systemMessage.systemMessage'
}

spawn='claude --bg --name "repo #52: fix x" "/start-ticket 52 Implement and test.  Role: implementer"'
helper='claude --bg --name "helper: flaky build" "Investigate the flaky build for #147; report findings back only."'

# --- Inert without a marker --------------------------------------------------
# A reviewer run, or any agy session that never pinned a role: no output, exit
# 0, and nothing on disk changes.

record "" "unpinned PreToolUse: an issue spawn prints nothing" "$(run_hook none PreToolUse "$(command_payload "$spawn")")"
record 0 "unpinned PreToolUse: exit 0" "$(cat "$tmp/status")"
record "" "unpinned PreInvocation: nothing injected" "$(run_hook none PreInvocation "$(invocation_payload 0)")"
record 0 "unpinned PreInvocation: exit 0" "$(cat "$tmp/status")"
record "" "unpinned write_file prints nothing" "$(run_hook none PreToolUse "$(tool_payload write_file '{"Path":"/repo/x","Content":"x"}')")"

# Another conversation's marker doesn't count.
mkdir -p "$roles_dir"
other=$(
	rm -rf "$roles_dir"
	mkdir -p "$roles_dir"
	printf 'implementer\n' >"$roles_dir/other-conversation"
	printf '%s' "$(command_payload "$spawn")" | (cd "$plugin" && CLAUDE_SESSION_ROLES_DIR="$roles_dir" PLUGIN_ROOT="$plugin" bash ./hooks/antigravity-hook.sh PreToolUse)
)
record "" "unpinned: another conversation's marker doesn't apply" "$other"

# No side effect: the default roles directory (under HOME), with a stale marker
# of another session's that the Claude Code SessionStart hook would reap, is
# left exactly as it was, and no directory is created where there was none.
home="$tmp/home"
mkdir -p "$home/.claude/session-roles"
printf 'planner\n' >"$home/.claude/session-roles/stale-session"
touch -t 202001010000 "$home/.claude/session-roles/stale-session"
before=$(ls -la "$home/.claude/session-roles")
for event in PreInvocation PreToolUse; do
	payload=$(invocation_payload 0)
	[ "$event" = PreToolUse ] && payload=$(command_payload "$spawn")
	printf '%s' "$payload" | (cd "$plugin" && env -u CLAUDE_SESSION_ROLES_DIR HOME="$home" PLUGIN_ROOT="$plugin" bash ./hooks/antigravity-hook.sh "$event") >"$tmp/out" 2>&1
	record "0 " "unpinned $event in the default roles dir: exit 0, no output" "$? $(cat "$tmp/out")"
done
record "$before" "unpinned: the default roles dir is untouched (no GC, no new file)" "$(ls -la "$home/.claude/session-roles")"
empty_home="$tmp/empty-home"
mkdir -p "$empty_home"
printf '%s' "$(invocation_payload 0)" | (cd "$plugin" && env -u CLAUDE_SESSION_ROLES_DIR HOME="$empty_home" PLUGIN_ROOT="$plugin" bash ./hooks/antigravity-hook.sh PreInvocation)
record "" "unpinned: no roles dir is created" "$(ls -A "$empty_home")"
# The one exception: a role-marker.sh write in Claude Code's form is denied in
# an unpinned conversation whose agy inherited a Claude Code session id, since
# the script would key on it and write the spawner's marker. With neither
# variable the script writes nothing, so nothing is denied: not the write, and
# not a read-only command the write rule would flag (the rule's header). The
# --antigravity form and a read print nothing either way, and so does a prompt
# that only names the script.
for c in 'bash "/plug/scripts/role-marker.sh" pin implementer --issue 52' 'ls /plug/scripts/role-marker.sh hooks' \
	'cp /plug/scripts/role-marker.sh backup'; do
	record "" "unpinned, no inherited id: '$c' prints nothing" "$(run_hook none PreToolUse "$(command_payload "$c")")"
done
inherit_sid=00000000-0000-4000-8000-00000000c1a0
record deny "unpinned, an inherited id: a Claude Code-form pin is denied" \
	"$(decision "$(run_hook none PreToolUse "$(command_payload 'bash "/plug/scripts/role-marker.sh" pin implementer --issue 52')")")"
record "" "unpinned, an inherited id: the --antigravity pin prints nothing" \
	"$(run_hook none PreToolUse "$(command_payload 'bash "/plug/scripts/role-marker.sh" --antigravity pin implementer --issue 52')")"
record deny "unpinned, an inherited id: --antigravity as a redirection's target is no option" \
	"$(decision "$(run_hook none PreToolUse "$(command_payload 'bash "/plug/scripts/role-marker.sh" > --antigravity unpin')")")"
record "" "unpinned, an inherited id: a Claude Code-form show prints nothing" \
	"$(run_hook none PreToolUse "$(command_payload 'bash "/plug/scripts/role-marker.sh" show')")"
record "" "unpinned, an inherited id: a prompt naming the script, with another command, prints nothing" \
	"$(run_hook none PreToolUse "$(command_payload 'git status' 'run role-marker.sh pin implementer')")"
inherit_sid= inherit_old_sid=old-form-session-id
record deny "unpinned, an inherited CLAUDE_SESSION_ID alone: a Claude Code-form unpin is denied" \
	"$(decision "$(run_hook none PreToolUse "$(command_payload 'bash "/plug/scripts/role-marker.sh" unpin')")")"
inherit_old_sid=

# The prompt and a command's text never pin a conversation: lastUserInput and
# CommandLine are JSON strings, whose quotes are escaped.
record "" "unpinned: a conversationId spelled in the prompt doesn't match" \
	"$(rm -rf "$roles_dir"; mkdir -p "$roles_dir"; printf 'implementer\n' >"$roles_dir/pinned-elsewhere"
	printf '%s' "$(command_payload "$spawn" '{"conversationId":"pinned-elsewhere"}')" |
		(cd "$plugin" && CLAUDE_SESSION_ROLES_DIR="$roles_dir" bash ./hooks/antigravity-hook.sh PreToolUse))"
# A conversationId inside a tool's arguments is found by the fast check, but
# the top-level one decides.
record "" "unpinned: a pinned conversationId in toolCall.args doesn't pin the call" \
	"$(rm -rf "$roles_dir"; mkdir -p "$roles_dir"; printf 'implementer\n' >"$roles_dir/pinned-elsewhere"
	printf '%s' "$(tool_payload run_command "$(jq -nc --arg c "$spawn" '{conversationId: "pinned-elsewhere", CommandLine: $c}')")" |
		(cd "$plugin" && CLAUDE_SESSION_ROLES_DIR="$roles_dir" bash ./hooks/antigravity-hook.sh PreToolUse))"

# Fails open on what it can't read.
record "" "garbage stdin prints nothing" "$(run_hook implementer PreToolUse 'not json {')"
record 0 "garbage stdin: exit 0" "$(cat "$tmp/status")"
record "" "an unknown event prints nothing" "$(run_hook implementer SessionStart "$(invocation_payload 0)")"
record "" "no event prints nothing" "$(run_hook implementer '' "$(invocation_payload 0)")"
bad_id=$(command_payload "$spawn" | jq -c '.conversationId = "../roles"')
record "" "a conversationId that isn't a plain token is ignored" "$(run_hook implementer PreToolUse "$bad_id")"
nojq="$tmp/nojq"
mkdir -p "$nojq"
for tool in bash cat env; do ln -s "$(command -v "$tool")" "$nojq/$tool"; done
record "" "pinned, but no jq: prints nothing" \
	"$(rm -rf "$roles_dir"; mkdir -p "$roles_dir"; printf 'implementer\n' >"$roles_dir/$cid"
	printf '%s' "$(command_payload "$spawn")" | (cd "$plugin" && PATH="$nojq" CLAUDE_SESSION_ROLES_DIR="$roles_dir" "$nojq/bash" ./hooks/antigravity-hook.sh PreToolUse))"

# --- PreToolUse: the implementer spawn guard ---------------------------------

out=$(run_hook implementer PreToolUse "$(command_payload "$spawn")")
record deny "implementer: an issue spawn is denied" "$(decision "$out")"
record '["decision","reason"]' "implementer: the deny is Antigravity's shape, nothing else" "$(printf '%s' "$out" | jq -c 'keys')"
record 1 "implementer: the reason is role-guard.sh's" "$(printf '%s' "$out" | jq -r .reason | grep -c 'pinned to the implementer charter')"
record 1 "implementer: the reason names the foreign-implementer skill" "$(printf '%s' "$out" | jq -r .reason | grep -c 'skills/foreign-implementer/SKILL.md')"
record deny "implementer: a namespaced /ticket-workflow:spawn-epic" \
	"$(decision "$(run_hook implementer PreToolUse "$(command_payload 'claude -p "/ticket-workflow:spawn-epic 40"')")")"
record deny "implementer: claude by path, after cd" \
	"$(decision "$(run_hook implementer PreToolUse "$(command_payload 'cd /repo && ~/.local/bin/claude --bg "/start-ticket 7"')")")"
record allow "implementer: a helper launch passes" "$(decision "$(run_hook implementer PreToolUse "$(command_payload "$helper")")")"
record allow "implementer: an ordinary command passes" "$(decision "$(run_hook implementer PreToolUse "$(command_payload 'git status')")")"
record allow "implementer: the prompt is never the command" \
	"$(decision "$(run_hook implementer PreToolUse "$(command_payload 'ls' "$spawn")")")"
record allow "implementer: a commit message quoting a spawn passes" \
	"$(decision "$(run_hook implementer PreToolUse "$(command_payload "git commit -m 'never run claude --bg \"/start-ticket 7\" here'")")")"
record allow "implementer: file edits pass" \
	"$(decision "$(run_hook implementer PreToolUse "$(tool_payload edit_file '{"Path":"/repo/x","Target":"a","Replacement":"b"}')")")"
record allow "implementer: a tool the guards don't watch" \
	"$(decision "$(run_hook implementer PreToolUse "$(tool_payload view_file '{"AbsolutePath":"/repo/x"}')")")"
record allow "implementer with its issue and notify lines: still read by its first line" \
	"$(decision "$(run_hook $'implementer\nissue: 395\nnotify: x' PreToolUse "$(command_payload "$helper")")")"
record deny "implementer with its issue line: a spawn is still denied" \
	"$(decision "$(run_hook $'implementer\nissue: 395' PreToolUse "$(command_payload "$spawn")")")"
# Every issue-spawning entry point, bare and namespaced: each is a skill
# (#322), and the guard reads the launch's prompt, not how the plugin ships
# it. /role and /finish-ticket start no issue, so they pass.
for entry in 'start-ticket 7' 'spawn-tickets 3 5' 'start-epic 40' 'spawn-epic 40' 'make-ticket --spawn fix x' 'make-ticket --start fix x'; do
	for ns in '' 'ticket-workflow:'; do
		record deny "implementer: a launch of /$ns$entry" \
			"$(decision "$(run_hook implementer PreToolUse "$(command_payload "claude --bg \"/$ns$entry\"")")")"
	done
done
for entry in 'role none' 'finish-ticket 7' 'make-ticket fix x'; do
	record allow "implementer: a launch of /$entry starts no issue" \
		"$(decision "$(run_hook implementer PreToolUse "$(command_payload "claude --bg \"/$entry\"")")")"
done
# The Antigravity runner's launch of another foreign implementer (#396) is an
# issue spawn on this side too; the runner's other commands pass.
foreign_launch=$(printf '%s\n' "\"\$HOME/.local/bin/pr-notifier\" antigravity launch --dir /repo <<'LAUNCH_PROMPT_EOF_k3v9'" \
	'Read ~/.gemini/config/plugins/ticket-workflow/skills/foreign-implementer/SKILL.md whole, and follow it to work issue 7 as a ticket-workflow implementer.' \
	'LAUNCH_PROMPT_EOF_k3v9')
record deny "implementer: the runner's launch of another foreign implementer" \
	"$(decision "$(run_hook implementer PreToolUse "$(command_payload "$foreign_launch")")")"
record allow "implementer: the runner's status passes" \
	"$(decision "$(run_hook implementer PreToolUse "$(command_payload '"$HOME/.local/bin/pr-notifier" antigravity status')")")"

# A marker write in Claude Code's form, without --antigravity, is denied once
# pinned, even with no inherited Claude Code id (run_hook gives none): the
# deny names the form to run, where an agy shell started from a Claude Code
# session would key the script on the spawner's id. The --antigravity form
# passes, and so do reads.
rm_path='"/plug/scripts/role-marker.sh"'
n=0
for c in "bash $rm_path pin implementer --issue 52" "bash $rm_path unpin" \
	"bash $rm_path notify <<'NOTIFY_NAME_EOF'"$'\n'"repo planning"$'\n'"NOTIFY_NAME_EOF"; do
	n=$((n + 1))
	out=$(run_hook implementer PreToolUse "$(command_payload "$c")")
	record deny "implementer: Claude Code-form marker write $n is denied" "$(decision "$out")"
done
record 1 "implementer: that deny names the --antigravity form" \
	"$(printf '%s' "$out" | jq -r .reason | grep -c "role-marker.sh\" --antigravity <subcommand>, the foreign-implementer skill's form")"
for c in "bash $rm_path --antigravity pin implementer --issue 395" "bash $rm_path --antigravity show" "bash $rm_path show"; do
	record allow "implementer: '$c' passes" "$(decision "$(run_hook implementer PreToolUse "$(command_payload "$c")")")"
done
record deny "planner: a Claude Code-form unpin is denied" \
	"$(decision "$(run_hook planner PreToolUse "$(command_payload "bash $rm_path unpin")")")"

# --- A marker that holds no role ---------------------------------------------
# roles/reviewer.md is a charter beside the three tiers, never one a marker
# pins (role-marker.sh refuses it), so a hand-written reviewer marker gets
# nothing here, like any other first line that names no role, and is left as
# it is.
for role in reviewer bogus; do
	record "" "$role marker: an issue spawn prints nothing" "$(run_hook "$role" PreToolUse "$(command_payload "$spawn")")"
	record "" "$role marker: an edit prints nothing" "$(run_hook "$role" PreToolUse "$(tool_payload write_file '{"Path":"/repo/x","Content":"x"}')")"
	record "" "$role marker: a Claude Code-form marker write prints nothing with no inherited id" "$(run_hook "$role" PreToolUse "$(command_payload "bash $rm_path unpin")")"
	inherit_sid=00000000-0000-4000-8000-00000000c1a0
	record deny "$role marker: a Claude Code-form marker write is denied with an inherited id, as in an unpinned conversation" "$(decision "$(run_hook "$role" PreToolUse "$(command_payload "bash $rm_path unpin")")")"
	inherit_sid=
	record "" "$role marker: nothing injected" "$(run_hook "$role" PreInvocation "$(invocation_payload 0)")"
	record 0 "$role marker: exit 0" "$(cat "$tmp/status")"
	record "$cid=$role|" "$role marker: the roles dir holds the marker alone, unchanged" \
		"$(for f in "$roles_dir"/*; do printf '%s=%s' "$(basename "$f")" "$(tr '\n' '|' <"$f")"; done)"
	# Not even touched: role-session-start.sh, which refreshes a pinned
	# marker's time, never runs for a marker that names no role.
	rm -rf "$roles_dir" && mkdir -p "$roles_dir" && printf '%s\n' "$role" >"$roles_dir/$cid"
	touch -t 200001010000 "$roles_dir/$cid"
	touch -t 200101010000 "$tmp/ref"
	printf '%s' "$(invocation_payload 0)" | (cd "$plugin" && CLAUDE_SESSION_ROLES_DIR="$roles_dir" PLUGIN_ROOT="$plugin" bash ./hooks/antigravity-hook.sh PreInvocation) >/dev/null
	record old "$role marker: PreInvocation leaves its time alone" "$(if [ "$roles_dir/$cid" -nt "$tmp/ref" ]; then echo touched; else echo old; fi)"
done

# --- PreToolUse: the planner's edit gate -------------------------------------
# No foreign planner exists yet, but the same script answers: an edit asks.

record force_ask "planner: write_file asks" "$(decision "$(run_hook planner PreToolUse "$(tool_payload write_file '{"Path":"/repo/x","Content":"x"}')")")"
record force_ask "planner: edit_file asks" "$(decision "$(run_hook planner PreToolUse "$(tool_payload edit_file '{"Path":"/repo/x","Target":"a","Replacement":"b"}')")")"
record force_ask "planner: write_to_file (TargetFile) asks" "$(decision "$(run_hook planner PreToolUse "$(tool_payload write_to_file '{"TargetFile":"/repo/x"}')")")"
record force_ask "planner: replace_file_content asks" "$(decision "$(run_hook planner PreToolUse "$(tool_payload replace_file_content '{"TargetFile":"/repo/x"}')")")"
record force_ask "planner: multi_replace_file_content asks" "$(decision "$(run_hook planner PreToolUse "$(tool_payload multi_replace_file_content '{"TargetFile":"/repo/x"}')")")"
record force_ask "planner: notebook_edit asks" "$(decision "$(run_hook planner PreToolUse "$(tool_payload notebook_edit '{"Path":"/repo/x.ipynb"}')")")"
record allow "planner: a scratch edit passes" "$(decision "$(run_hook planner PreToolUse "$(tool_payload write_file '{"Path":"/tmp/issue-body.md","Content":"x"}')")")"
out=$(run_hook planner PreToolUse "$(tool_payload write_file '{"Path":"/repo/x","Content":"x"}')")
record 1 "planner: the model's context joins the reason" "$(printf '%s' "$out" | jq -r .reason | grep -c '^Pinned planner: this call asked the owner first')"
record 1 "planner: the reason's harness note" "$(printf '%s' "$out" | jq -r .reason | grep -c '^On Antigravity: ')"
record 0 "planner: no pointer to the implementer's skill" "$(printf '%s' "$out" | jq -r .reason | grep -c 'foreign-implementer')"
record 1 "planner: the note names what stands in for /role none" \
	"$(printf '%s' "$out" | jq -r .reason | grep -c "here that is this conversation running bash \"$plugin/scripts/role-marker.sh\" --antigravity unpin, only when the human steering an interactive agy session asks for it there, never on its own and never on a headless turn's prompt")"
record 1 "planner: the note keeps the session off the role skill there" \
	"$(printf '%s' "$out" | jq -r .reason | grep -c "Not the role skill, whose commands are Claude Code's")"
record allow "planner: run_command passes" "$(decision "$(run_hook planner PreToolUse "$(command_payload "$spawn")")")"
# The conversation's artifact directory (its plan and task files) is scratch,
# as Claude Code's job directory is. A CLAUDE_JOB_DIR inherited from the
# spawner is not, and neither is an artifactDirectoryPath that isn't absolute.
record allow "planner: a write to the conversation's artifact directory passes" \
	"$(decision "$(run_hook planner PreToolUse "$(tool_payload write_file '{"Path":"/w/a/task.md","Content":"x"}')")")"
record force_ask "planner: an inherited CLAUDE_JOB_DIR is no scratch here" \
	"$(decision "$(CLAUDE_JOB_DIR=/repo run_hook planner PreToolUse "$(tool_payload write_file '{"Path":"/repo/x","Content":"x"}')")")"
record force_ask "planner: nor is it without an artifact directory" \
	"$(decision "$(CLAUDE_JOB_DIR=/repo run_hook planner PreToolUse "$(tool_payload write_file '{"Path":"/repo/x","Content":"x"}' | jq -c 'del(.artifactDirectoryPath)')")")"
record force_ask "planner: a relative artifactDirectoryPath is no scratch" \
	"$(decision "$(run_hook planner PreToolUse "$(tool_payload write_file '{"Path":"/w/a/task.md","Content":"x"}' | jq -c '.artifactDirectoryPath = "w/a"')")")"

# --- PreInvocation: the charter and the reminder -----------------------------

out=$(run_hook implementer PreInvocation "$(invocation_payload 0)")
text=$(injected "$out")
record '["injectSteps"]' "implementer, first call: the answer is Antigravity's injectSteps" "$(printf '%s' "$out" | jq -c 'keys')"
record 1 "implementer, first call: the charter's opening" "$(printf '%s\n' "$text" | grep -c '^This session is pinned to the \*\*implementer\*\* role charter')"
record 1 "implementer, first call: the charter itself" "$(printf '%s\n' "$text" | grep -c '^# Role: Implementer')"
record 1 "implementer, first call: the skill files' directory is the plugin's" "$(printf '%s\n' "$text" | grep -cF "under \`$plugin/skills/ticket-workflow/\`")"
record 1 "implementer, first call: the harness note" "$(printf '%s\n' "$text" | grep -c '^On Antigravity: ')"
record 1 "implementer, first call: the note names the foreign skill by path" "$(printf '%s\n' "$text" | grep -cF "$plugin/skills/foreign-implementer/SKILL.md")"
# The preamble is said for this harness: a self-pin, not /role, and files read
# by path, not with a Read tool.
record 1 "implementer, first call: the opening line names the self-pin" \
	"$(printf '%s\n' "$text" | head -n 1 | grep -c "^This session is pinned to the \*\*implementer\*\* role charter (pinned by this conversation's self-pin;")"
record 0 "implementer, first call: no /role in the opening line" "$(printf '%s\n' "$text" | head -n 1 | grep -c '/role')"
record 0 "implementer, first call: no Read tool" "$(printf '%s\n' "$text" | grep -c 'Read tool')"
record 1 "implementer, first call: skill files read by their path" "$(printf '%s\n' "$text" | grep -c 'Read each one whole, by its path\.$')"
record 0 "implementer, first call: no planner reminder" "$(printf '%s\n' "$text" | grep -c '^Pinned role:')"
record 0 "implementer, first call: no Notify: line without a notify record" "$(printf '%s\n' "$text" | grep -c 'Notify:` target')"
record "" "implementer, a later call: nothing" "$(run_hook implementer PreInvocation "$(invocation_payload 1)")"
record "" "implementer, a later call (as a string): nothing" "$(run_hook implementer PreInvocation "$(invocation_payload 3 | jq -c '.invocationNum = "3"')")"
record 1 "implementer, invocationNum left out: a first call" "$(injected "$(run_hook implementer PreInvocation "$(invocation_payload none)")" | grep -c '^# Role: Implementer')"
# Only the top-level field counts: a nested one that comes first doesn't make
# a first call a later one.
nested=$(printf '{"meta":{"invocationNum":2},%s' "$(invocation_payload 0 | cut -c2-)")
record 1 "implementer: a nested invocationNum before the top-level 0 doesn't hide a first call" \
	"$(injected "$(run_hook implementer PreInvocation "$nested")" | grep -c '^# Role: Implementer')"
# A plugin root whose path holds a backslash keeps it in the injected text.
odd="$tmp/odd\\tdir"
mkdir -p "$odd"
cp -R "$plugin/hooks" "$plugin/scripts" "$plugin/skills" "$odd/"
out=$(rm -rf "$roles_dir"; mkdir -p "$roles_dir"; printf 'implementer\n' >"$roles_dir/$cid"
	printf '%s' "$(invocation_payload 0)" | (cd "$odd" && CLAUDE_SESSION_ROLES_DIR="$roles_dir" bash ./hooks/antigravity-hook.sh PreInvocation))
record 1 "a plugin root with a backslash in its path stays as written" \
	"$(injected "$out" | grep -cF "live under \`$odd/skills/ticket-workflow/\`")"
# The plugin root is named by its real path, the one a foreign runner's allow
# list names (pr-notifier's agy-runner.sh), even when the hook runs from a
# path through a symlink.
ln -s "$plugin" "$tmp/plugin-link"
out=$(rm -rf "$roles_dir"; mkdir -p "$roles_dir"; printf 'implementer\n' >"$roles_dir/$cid"
	printf '%s' "$(invocation_payload 0)" | (cd "$tmp/plugin-link" && CLAUDE_SESSION_ROLES_DIR="$roles_dir" bash ./hooks/antigravity-hook.sh PreInvocation))
record 1 "a plugin reached through a symlink: its real path in the injected text" \
	"$(injected "$out" | grep -cF "live under \`$plugin/skills/ticket-workflow/\`")"
record 1 "a marker with a notify line: re-injected too" \
	"$(injected "$(run_hook $'implementer\nissue: 395\nnotify: repo #374: epic' PreInvocation "$(invocation_payload 0)")" | grep -c 'Your `Notify:` target is `repo #374: epic`')"
record "" "a role that isn't one: nothing" "$(run_hook wizard PreInvocation "$(invocation_payload 0)")"

# The charter isn't injected again while the transcript still holds it.
transcript="$tmp/transcript.jsonl"
printf '%s\n' '{"type":"USER_INPUT","content":"hi"}' >"$transcript"
record 1 "implementer: a transcript without the charter gets it" \
	"$(injected "$(run_hook implementer PreInvocation "$(invocation_payload 0 "$transcript")")" | grep -c '^# Role: Implementer')"
jq -nc --arg c "$text" '{type: "SYSTEM_MESSAGE", source: "SYSTEM_SDK", content: ("The following system message was injected by a PreInvocation hook: " + $c)}' >>"$transcript"
record "" "implementer: a transcript holding the charter gets nothing" "$(run_hook implementer PreInvocation "$(invocation_payload 0 "$transcript")")"
record 0 "implementer: exit 0 then" "$(cat "$tmp/status")"
# An old copy counts until 256 KiB of conversation has followed it.
filler=$(head -c 200000 /dev/zero | tr '\0' x)
printf '{"type":"PLANNER_RESPONSE","content":"%s"}\n' "$filler" >>"$transcript"
record "" "implementer: under 256 KiB after the charter, nothing" "$(run_hook implementer PreInvocation "$(invocation_payload 0 "$transcript")")"
printf '{"type":"PLANNER_RESPONSE","content":"%s"}\n' "$filler" >>"$transcript"
record 1 "implementer: past 256 KiB after the charter, injected again" \
	"$(injected "$(run_hook implementer PreInvocation "$(invocation_payload 0 "$transcript")")" | grep -c '^# Role: Implementer')"
jq -nc --arg c "$text" '{type: "SYSTEM_MESSAGE", content: $c}' >>"$transcript"
record "" "implementer: a newer copy at the end counts again" "$(run_hook implementer PreInvocation "$(invocation_payload 0 "$transcript")")"
# Only an injected record counts: the charter's words in the model's reply, or
# in a command's output, don't.
jq -nc --arg c "$text" '{type: "PLANNER_RESPONSE", content: ("It says: " + $c)}' >"$transcript"
jq -nc --arg c "$text" '{type: "GENERIC", content: $c}' >>"$transcript"
record 1 "implementer: the charter quoted in a reply or a command's output doesn't count" \
	"$(injected "$(run_hook implementer PreInvocation "$(invocation_payload 0 "$transcript")")" | grep -c '^# Role: Implementer')"
jq -nc --arg c "$(jq -nc --arg c "$text" '{type: "SYSTEM_MESSAGE", content: $c}')" '{type: "PLANNER_RESPONSE", content: $c}' >"$transcript"
record 1 "implementer: a quoted system-message record doesn't count" \
	"$(injected "$(run_hook implementer PreInvocation "$(invocation_payload 0 "$transcript")")" | grep -c '^# Role: Implementer')"
# A record written with spaces around its colon counts too.
jq -n --arg c "$text" '{type: "SYSTEM_MESSAGE", content: $c}' | tr -d '\n' | sed 's/"type":"SYSTEM_MESSAGE"/"type" : "SYSTEM_MESSAGE"/' >"$transcript"
printf '\n' >>"$transcript"
record "" "implementer: a system-message record with spaces around its colon counts" "$(run_hook implementer PreInvocation "$(invocation_payload 0 "$transcript")")"
# A transcript holding a NUL is still read.
printf 'x\000y\n' >"$transcript"
jq -nc --arg c "$text" '{type: "SYSTEM_MESSAGE", content: $c}' >>"$transcript"
record "" "implementer: a transcript holding a NUL is still read" "$(run_hook implementer PreInvocation "$(invocation_payload 0 "$transcript")")"
# An unreadable transcript injects.
chmod 000 "$transcript"
record 1 "implementer: an unreadable transcript injects" \
	"$(injected "$(run_hook implementer PreInvocation "$(invocation_payload 0 "$transcript")")" | grep -c '^# Role: Implementer')"
chmod 600 "$transcript"
# Only an absolute transcriptPath is read. A relative one, here naming a
# transcript that holds the charter in the hook's working directory, is no
# transcript, so the charter goes in; so does one that would read as an option.
mkdir -p "$tmp/ws"
jq -nc --arg c "$text" '{type: "SYSTEM_MESSAGE", content: $c}' >"$tmp/ws/t.jsonl"
cp "$tmp/ws/t.jsonl" "$tmp/ws/-n"
for rel in t.jsonl ./t.jsonl -n; do
	rm -rf "$roles_dir" && mkdir -p "$roles_dir" && printf 'implementer\n' >"$roles_dir/$cid"
	out=$(invocation_payload 0 "$rel" | (cd "$tmp/ws" && CLAUDE_SESSION_ROLES_DIR="$roles_dir" bash "$hook" PreInvocation))
	record 1 "implementer: a transcriptPath of '$rel' isn't read, so the charter goes in" \
		"$(injected "$out" | grep -c '^# Role: Implementer')"
done
out=$(invocation_payload 0 "$tmp/ws/t.jsonl" | (cd "$tmp/ws" && CLAUDE_SESSION_ROLES_DIR="$roles_dir" bash "$hook" PreInvocation))
record "" "implementer: the same transcript by its absolute path is read" "$out"

# A planner or coordinator also gets its one-line reminder, every turn.
out=$(injected "$(run_hook planner PreInvocation "$(invocation_payload 0)")")
record 1 "planner, first call: the charter" "$(printf '%s\n' "$out" | grep -c '^# Role: Planner')"
record 1 "planner, first call: the reminder" "$(printf '%s\n' "$out" | grep -c '^Pinned role: planner\.')"
record 0 "planner, first call: no pointer to the implementer's skill" "$(printf '%s\n' "$out" | grep -c 'foreign-implementer')"
printf '%s\n' '{"type":"SYSTEM_MESSAGE","content":"This session is pinned to the **epic-coordinator** role charter (set earlier"}' >"$transcript"
out=$(injected "$(run_hook epic-coordinator PreInvocation "$(invocation_payload 0 "$transcript")")")
record 1 "coordinator, charter in the transcript: the reminder alone" "$(printf '%s\n' "$out" | grep -c '^Pinned role: epic-coordinator\.')"
record 0 "coordinator, charter in the transcript: no charter" "$(printf '%s\n' "$out" | grep -c '^# Role:')"

# --- role-marker.sh writes the marker these read -----------------------------

# As the foreign-implementer skill runs it: --antigravity, with the spawner's
# Claude Code ids inherited, keys on the conversation (test-session-identity.sh
# runs the skill's own lines).
rm -rf "$roles_dir"
env -i PATH="$PATH" HOME="$tmp/home" CLAUDE_SESSION_ROLES_DIR="$roles_dir" ANTIGRAVITY_CONVERSATION_ID="$cid" \
	CLAUDE_CODE_SESSION_ID=the-spawner CLAUDE_SESSION_ID=the-spawner \
	"$BASH" "$plugin/scripts/role-marker.sh" --antigravity pin implementer --issue 395
record "implementer|issue: 395|" "role-marker.sh --antigravity keys on ANTIGRAVITY_CONVERSATION_ID" \
	"$(tr '\n' '|' <"$roles_dir/$cid" 2>/dev/null)"
record no "role-marker.sh then leaves the spawner's marker alone" "$([ -e "$roles_dir/the-spawner" ] && echo yes || echo no)"
out=$(printf '%s' "$(command_payload "$spawn")" | (cd "$plugin" && CLAUDE_SESSION_ROLES_DIR="$roles_dir" PLUGIN_ROOT="$plugin" bash ./hooks/antigravity-hook.sh PreToolUse))
record deny "round trip: a self-pin, then the guard" "$(decision "$out")"

# --- The Antigravity form ------------------------------------------------------
# Antigravity loads this directory as a native plugin: .antigravity-plugin/
# plugin.json marks it, and only the root hooks.json is read (hooks/hooks.json
# is Claude Code's). These keep that side in step with the Claude Code plugin.

claude_manifest="$plugin/.claude-plugin/plugin.json"
agy_manifest="$plugin/.antigravity-plugin/plugin.json"
for field in name description; do
	record "$(jq -c ".$field" "$claude_manifest")" "form: the Antigravity manifest's $field matches Claude Code's" \
		"$(jq -c ".$field" "$agy_manifest" 2>/dev/null)"
done
record no "form: no MCP config" "$([ -e "$plugin/mcp_config.json" ] && echo yes || echo no)"

agy_hooks="$plugin/hooks.json"
record ok "form: the root hooks.json is JSON" "$(jq -e . "$agy_hooks" >/dev/null 2>&1 && echo ok)"
# Two named hooks: the role hooks' adapter, and #447's gh api guard, which
# test-gh-api-guard.sh checks (its group is the one pr-notifier's runner looks
# for before it grants a turn gh api).
record '["gh-api-guard","ticket-workflow"]' "form: two named hooks, the role hooks and the gh api guard" "$(jq -c 'keys' "$agy_hooks")"
record '["PreInvocation","PreToolUse"]' "form: the events it registers" "$(jq -c '.["ticket-workflow"] | keys' "$agy_hooks")"
# Every command runs the adapter, by a path relative to the plugin folder, for
# the event it is registered under.
record "" "form: every command is 'bash ./hooks/antigravity-hook.sh <its event>'" "$(jq -r '
	.["ticket-workflow"] | to_entries[] | .key as $e
	| (.value[] | (.hooks // [.])[] | .command)
	| select(. != "bash ./hooks/antigravity-hook.sh " + $e)' "$agy_hooks")"
record yes "form: the adapter exists where the commands look" "$([ -f "$plugin/hooks/antigravity-hook.sh" ] && echo yes || echo no)"

# Each Claude Code hook event has its Antigravity counterpart, and each script
# Claude Code runs is one the adapter runs. A new event or script fails here
# until it's mapped.
for event in $(jq -r '.hooks | keys[]' "$plugin/hooks/hooks.json"); do
	case "$event" in
	SessionStart | UserPromptSubmit) want=PreInvocation ;;
	PreToolUse) want=PreToolUse ;;
	*) want="unmapped: map Claude Code's $event in hooks/antigravity-hook.sh and the root hooks.json" ;;
	esac
	record "$want" "form: Claude Code's $event has an Antigravity counterpart" \
		"$(jq -r --arg w "$want" '.["ticket-workflow"] | keys[] | select(. == $w)' "$agy_hooks")"
done
for script in $(jq -r '.hooks[][].hooks[].command' "$plugin/hooks/hooks.json" | sed -n 's|.*/hooks/\([A-Za-z0-9_.-]*\.sh\).*|\1|p'); do
	record 1 "form: the adapter runs $script" "$(grep -c "\"\$hook_dir/$script\"" "$hook")"
done

# Each tool Claude Code's PreToolUse matcher names has its Antigravity tools,
# translated by the adapter and in the root matcher, or is listed here as
# having none. A tool added to Claude Code's matcher fails here until it's
# mapped or listed.
agy_matcher=$(jq -r '.["ticket-workflow"].PreToolUse[0].matcher' "$agy_hooks")
claude_matcher=$(jq -r '.hooks.PreToolUse[0].matcher' "$plugin/hooks/hooks.json")
claude_tools=${claude_matcher#^(}
claude_tools=${claude_tools%)\$}
for tool in $(printf '%s' "$claude_tools" | tr '|' ' '); do
	case "$tool" in
	Bash) agy=run_command ;;
	Write) agy="write_file write_to_file" ;;
	Edit | MultiEdit) agy="edit_file replace_file_content multi_replace_file_content" ;;
	NotebookEdit) agy=notebook_edit ;;
	# Claude Code's own tool and its cloud launcher: Antigravity has neither.
	EnterWorktree | create_session | 'mcp__.*__create_session') agy= ;;
	*) agy="unmapped:$tool" ;;
	esac
	for name in $agy; do
		record "$name in the matcher and the adapter" "form: Claude Code's $tool is Antigravity's $name" \
			"$(printf '%s' "|$agy_matcher|" | grep -q "|$name|" && grep -q "\"$name\"" "$hook" && echo "$name in the matcher and the adapter")"
	done
done

finish
