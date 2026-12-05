#!/usr/bin/env bash
# antigravity-hook.sh — the role hooks on Antigravity (#395). The plugin's root
# hooks.json, which only Antigravity reads (Claude Code reads hooks/hooks.json),
# runs it as `bash ./hooks/antigravity-hook.sh <event>`, with the plugin folder
# as the working directory and PLUGIN_ROOT set. It translates Antigravity's hook
# payload into Claude Code's, runs this plugin's own Claude Code hook script on
# it, and translates the answer back, so the guards and the re-injected text are
# the same scripts on both harnesses:
#
#   PreToolUse     role-guard.sh, on run_command (as Bash) and the file-edit
#                  tools (as Edit, Write or NotebookEdit). A deny comes back
#                  as {"decision":"deny","reason":…}, an ask as force_ask.
#   PreInvocation  on a turn's first model call (invocationNum 0) only:
#                  role-prompt-reminder.sh's line, and role-session-start.sh's
#                  charter unless the transcript holds a recent copy, as
#                  {"injectSteps":[{"systemMessage":{"systemMessage":…}}]}.
#
# Antigravity has no UserPromptSubmit, and its SessionStart fires only for a new
# conversation, never on a resume (agy --conversation) or after `agy
# conversations compact`. A new conversation has no marker yet (the marker is
# keyed on its id, and the session self-pins during its first turn), so the
# root hooks.json registers no SessionStart. The first model call of each turn
# stands in for both: every headless turn is a resume.
#
# Inert without a marker. Every agy run on the machine runs this, so a
# conversation with no role marker must not be able to tell it is installed:
# no output, no injected text, no file touched, exit 0. The check uses bash
# builtins only, so an unpinned run starts no jq. A marker whose first line is
# none of the three roles (a hand-written `reviewer` one: roles/reviewer.md is
# a charter, not a role, and role-marker.sh won't pin it) gets nothing either,
# not even the touch and cleanup role-session-start.sh gives a pinned marker.
# The one exception is a role-marker.sh write in Claude Code's form (below),
# denied in a conversation that inherited a Claude Code session id as well as
# a pinned one; a payload that never names the script starts no jq for it.
# Antigravity reads any JSON object without a "decision" from a PreToolUse hook
# as a deny, so this prints nothing at all when it has no opinion.
#
# The payload's session key is conversationId (scripts/role-marker.sh keys the
# marker on ANTIGRAVITY_CONVERSATION_ID, the same id in run_command's
# environment). Every payload also carries lastUserInput, the prompt text,
# which nothing here reads: the command is toolCall.args.CommandLine only.
#
# Fails open, like the hooks it runs: a missing jq, an unreadable marker or an
# unparseable payload prints nothing and exits 0.
# shellcheck source-path=SCRIPTDIR
set -uo pipefail

event=${1:-}
input=$(cat)

hook_dir=${BASH_SOURCE[0]%/*}
[ "$hook_dir" != "${BASH_SOURCE[0]}" ] || hook_dir=.

# shellcheck source=../scripts/marker-lib.sh
. "$hook_dir/../scripts/marker-lib.sh" 2>/dev/null || exit 0
marker_roles_dir || exit 0

case "$event" in
PreToolUse | PreInvocation) ;;
*) exit 0 ;;
esac

# Is this conversation pinned? Every "conversationId" field the payload holds
# is tried, since a tool's arguments could carry one too, and jq then reads the
# top-level one below. A JSON string can't hold the unescaped quotes the
# pattern needs, so the prompt and a command's text can't supply a match.
id_re='"conversationId"[[:space:]]*:[[:space:]]*"([A-Za-z0-9._-]+)"'
pinned=
rest=$input
while [[ $rest =~ $id_re ]]; do
	if marker_id_ok "${BASH_REMATCH[1]}" && [ -f "$roles_dir/${BASH_REMATCH[1]}" ]; then
		pinned=yes
		break
	fi
	rest=${rest#*"${BASH_REMATCH[0]}"}
done
cid= marker= role=
if [ -n "$pinned" ] && command -v jq >/dev/null 2>&1; then
	cid=$(printf '%s' "$input" | jq -r '.conversationId // empty' 2>/dev/null) || cid=
	if marker_id_ok "$cid" && [ -f "$roles_dir/$cid" ]; then
		marker="$roles_dir/$cid"
		case "$(marker_role "$marker")" in planner | epic-coordinator | implementer) role=yes ;; esac
	fi
fi

# The plugin root, from this script's own place rather than PLUGIN_ROOT, which
# could name another plugin. Its real path, since that is the one a foreign
# runner's allow list names (pr-notifier's agy-runner.sh).
plugin_root() { cd -P "$hook_dir/.." 2>/dev/null && pwd -P; }

# A marker write in Claude Code's form, without --antigravity, is denied
# wherever it could reach a Claude Code session's marker: when this agy has a
# Claude Code session id in its environment, which its shells inherit (a hook
# sees the same variables a run_command shell does, tested on agy 1.5.20), as
# an agy started from a Claude Code session has, before this conversation's
# first pin as much as after. The script would take that id and write the
# spawner's marker. pr-notifier's agy-runner.sh clears both variables when it
# launches a foreign implementer, so there the write would find no session id
# and write nothing, but a pinned conversation is denied it too, since START's
# own Step 1, the role skill and the charter this injects all show the script
# in that form, and the deny says which form to run instead. Any other
# conversation, which neither inherited an id nor holds a role, gets nothing,
# so a read-only command that names the script (ls …/role-marker.sh hooks)
# isn't denied there. The shared write rule (role-guard-marker-write.jq, run
# as for a subagent's call) flags the script's path followed by a word that
# isn't `show`, a path or an option, so the --antigravity form, whose first
# word is that option, passes, and so do reads. The substring test comes
# before jq, so a payload that never names the script starts no jq here.
if [ "$event" = PreToolUse ] && [[ $input == *role-marker.sh* ]] &&
	{ [ -n "$role" ] || [ -n "${CLAUDE_CODE_SESSION_ID:-}${CLAUDE_SESSION_ID:-}" ]; } && command -v jq >/dev/null 2>&1 &&
	printf '%s' "$input" | jq -c '(.toolCall // {}) as $t | select($t.name == "run_command")
		| {tool_name: "Bash", agent_id: "antigravity", tool_input: {command: ($t.args.CommandLine // "")}}' 2>/dev/null |
	jq -e -f "$hook_dir/role-guard-marker-write.jq" >/dev/null 2>&1; then
	root=$(plugin_root) || exit 0
	jq -nc --arg r "On Antigravity, run the role-marker script only as bash \"$root/scripts/role-marker.sh\" --antigravity <subcommand>, the foreign-implementer skill's form. Without --antigravity it keys on the Claude Code session id this shell may have inherited from your spawner, so it would write your spawner's marker, not this conversation's. Where START, the role skill or a charter shows the script without it, that is Claude Code's form." \
		'{decision: "deny", reason: $r}'
	exit 0
fi

[ -n "$marker" ] || exit 0
root=$(plugin_root) || exit 0

# What the Claude Code text can't say for this harness. Only an implementer
# has a skill for Antigravity (foreign-implementer); the other roles get the
# warning alone.
harness_note="On Antigravity: this was written for Claude Code, so its Claude Code tools (SendMessage and Notify:, the Skill and Read tools, helper sessions, /role, clearances) aren't here."
if [ "$(marker_role "$marker")" = implementer ]; then
	harness_note="On Antigravity: this was written for Claude Code. The plugin's foreign-implementer skill ($root/skills/foreign-implementer/SKILL.md) says what replaces the Claude Code mechanics it names (SendMessage and Notify:, helper sessions, /role, clearances): read it whole by that path if it isn't already in this conversation."
fi
# /role none, the human's override, has no command here, so say what stands
# in. Antigravity lists the plugin's `role` skill too (#322 made it a skill),
# but its commands are Claude Code's: in this shell they could take the
# spawner's inherited session id and reach the spawner's marker.
harness_note="$harness_note Where it names '/role none' as the human's override, here that is this conversation running bash \"$root/scripts/role-marker.sh\" --antigravity unpin, only when the human steering an interactive agy session asks for it there, never on its own and never on a headless turn's prompt, which can be your spawner's. Not the role skill, whose commands are Claude Code's and could reach your spawner's marker from this shell."

case "$event" in
PreToolUse)
	# Antigravity's tools in Claude Code's names. write_file and edit_file take
	# Path (tested on agy 1.5.20); write_to_file, replace_file_content and
	# multi_replace_file_content, the editor's tools, take TargetFile.
	claude_input=$(printf '%s' "$input" | jq -c --arg cid "$cid" '
		(.toolCall // {}) as $t | ($t.args // {}) as $a
		| ($a.Path // $a.TargetFile // $a.AbsolutePath // "") as $p
		| if $t.name == "run_command" then {tool_name: "Bash", tool_input: {command: ($a.CommandLine // "")}}
		  elif $t.name == "write_file" or $t.name == "write_to_file" then {tool_name: "Write", tool_input: {file_path: $p}}
		  elif $t.name == "edit_file" or $t.name == "replace_file_content" or $t.name == "multi_replace_file_content"
		    then {tool_name: "Edit", tool_input: {file_path: $p}}
		  elif $t.name == "notebook_edit" then {tool_name: "NotebookEdit", tool_input: {notebook_path: $p}}
		  else empty end
		| . + {session_id: $cid, hook_event_name: "PreToolUse"}' 2>/dev/null) || exit 0
	[ -n "$claude_input" ] || exit 0
	# The planner's edit gate exempts scratch, Claude Code's job directory
	# among it. Here that is the conversation's own artifact directory, where
	# agy keeps its plan and task files. An inherited CLAUDE_JOB_DIR names the
	# spawner's job, not this conversation's, so it never counts, and neither
	# does an artifactDirectoryPath that isn't absolute: CLAUDE_JOB_DIR is then
	# set empty, which role-guard.sh skips.
	artifact_dir=$(printf '%s' "$input" | jq -r '.artifactDirectoryPath // empty' 2>/dev/null)
	case "$artifact_dir" in /*) ;; *) artifact_dir= ;; esac
	out=$(printf '%s' "$claude_input" | env -u CLAUDE_ENV_FILE CLAUDE_JOB_DIR="$artifact_dir" bash "$hook_dir/role-guard.sh" 2>/dev/null) || exit 0
	[ -n "$out" ] || exit 0
	# Claude Code's additionalContext has no PreToolUse counterpart here, so it
	# joins the reason. Anything but deny or ask prints nothing. An ask (the
	# planner's edit gate) becomes force_ask: Antigravity's ask honors a
	# permission already granted, and a workspace file write always is one. A
	# headless agy run auto-approves the file write either way ("auto mode:
	# auto-approving file write", agy 1.5.20), so there the gate stops nothing;
	# it prompts only in an interactive agy.
	printf '%s' "$out" | jq -c --arg note "$harness_note" '
		.hookSpecificOutput // {}
		| select(.permissionDecision == "deny" or .permissionDecision == "ask")
		| {decision: (if .permissionDecision == "ask" then "force_ask" else "deny" end),
		   reason: ([.permissionDecisionReason // "", .additionalContext // "", $note]
		            | map(select(. != "")) | join("\n\n"))}' 2>/dev/null
	;;
PreInvocation)
	# Only a turn's first model call injects, read from the top-level field.
	# protojson leaves out a zero, so a payload without it is a first call too.
	invocation=$(printf '%s' "$input" | jq -r '.invocationNum // 0' 2>/dev/null) || exit 0
	[ "$invocation" = 0 ] || exit 0
	text=
	# The charter, unless this conversation already holds it. An injected
	# system message stays in the conversation across turns, and every headless
	# turn is a resume, so without this check each turn would add the whole
	# charter again. The transcript (transcriptPath) is Antigravity's log of the
	# conversation, one JSON record per line, an injected message as a
	# "type":"SYSTEM_MESSAGE" record. Such a record holding the charter's
	# opening words means the charter was injected; the same words quoted in
	# the model's reply or a command's output don't count, and neither does a
	# quoted record, whose quotes are escaped. The words are plain ASCII ("This
	# session is pinned to the **implementer** role charter"), so the log's
	# JSON escaping can't hide them. Nothing shows whether the model still sees
	# an old copy (`agy conversations compact` shrinks an idle conversation's
	# storage between turns, and what it keeps couldn't be observed on agy
	# 1.5.20), so a copy counts only while less than recharter_bytes of
	# transcript follows its record: past that the charter is injected again,
	# at most one copy per that much conversation. No transcript, or one that
	# can't be read, injects.
	recharter_bytes=262144
	# Only for one of the three roles: role-session-start.sh touches the marker
	# and runs its 30-day cleanup before it reads the role, and a marker that
	# names none is left as it is.
	charter=
	case "$(marker_role "$marker")" in
	planner | epic-coordinator | implementer)
		charter=$(printf '{"session_id":"%s","source":"resume","hook_event_name":"SessionStart"}' "$cid" |
			env -u CLAUDE_ENV_FILE CLAUDE_PLUGIN_ROOT="$root" bash "$hook_dir/role-session-start.sh" 2>/dev/null)
		;;
	esac
	if [ -n "$charter" ]; then
		opening=${charter%%$'\n'*}
		opening=${opening%% (*}
		transcript=$(printf '%s' "$input" | jq -r '.transcriptPath // empty' 2>/dev/null)
		# Antigravity gives an absolute path. Anything else is no transcript, so
		# no relative path is read from the plugin folder and no path reaches
		# grep or tail as an option.
		case "$transcript" in /*) ;; *) transcript= ;; esac
		since=$recharter_bytes
		if [ -n "$transcript" ] && [ -f "$transcript" ]; then
			# -a: a transcript grep would call binary is still read.
			last=$(grep -anF -- "$opening" "$transcript" 2>/dev/null |
				grep -aE '"type"[[:space:]]*:[[:space:]]*"SYSTEM_MESSAGE"' | tail -n 1)
			case "${last%%:*}" in
			'' | *[!0-9]*) ;;
			*) since=$(tail -n +"$((${last%%:*} + 1))" "$transcript" 2>/dev/null | wc -c | tr -d ' ') ;;
			esac
			case "$since" in '' | *[!0-9]*) since=$recharter_bytes ;; esac
		fi
		if [ "$since" -ge "$recharter_bytes" ]; then
			# The preamble's Claude Code lines, said for this harness: the pin
			# came from a self-pin, not /role, and there is no Read tool, so the
			# skill files are read by path. The opening words stay as they are,
			# since the check above finds a copy by them.
			rest=${charter#*$'\n'}
			first="$opening (pinned by this conversation's self-pin; attached again on a turn's first model call when the conversation holds no recent copy). It governs this conversation."
			# The root reaches awk through the environment, which keeps its
			# backslashes, where -v would read them as escapes.
			rest=$(printf '%s\n' "$rest" | AGY_HOOK_ROOT="$root" awk '
				/^Skill files the charter names/ {
					print "Skill files the charter names (`messaging.md`, `phases/…`, `roles/…`) live under `" ENVIRON["AGY_HOOK_ROOT"] "/skills/ticket-workflow/`. Read each one whole, by its path."
					next
				}
				{ print }')
			text="$first"$'\n'"$rest"$'\n\n'"$harness_note"
		fi
	fi
	# The planner's or coordinator's one-line reminder goes in on every turn,
	# not deduped like the charter: Claude Code's UserPromptSubmit adds the same
	# line to every prompt.
	reminder=$(printf '{"session_id":"%s","hook_event_name":"UserPromptSubmit"}' "$cid" |
		bash "$hook_dir/role-prompt-reminder.sh" 2>/dev/null)
	if [ -n "$reminder" ]; then
		text="${text:+$text$'\n\n'}$reminder"
	fi
	[ -n "$text" ] || exit 0
	jq -nc --arg m "$text" '{injectSteps: [{systemMessage: {systemMessage: $m}}]}'
	;;
esac
exit 0
