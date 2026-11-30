#!/usr/bin/env bash
# Tests for how a session finds the identity its role marker is keyed on (the
# skill's role-marker.md, *Session identity*). They run the real one-liners,
# pulled out of the docs, so the docs can't drift from what is tested:
#
# - START Step 1's self-pin, run as a child session, pins the child's own
#   marker: scripts/role-marker.sh prefers the harness's CLAUDE_CODE_SESSION_ID
#   over the CLAUDE_SESSION_ID this plugin exports, and a child launched through
#   the spawn edge's `env -u CLAUDE_SESSION_ID` can't write its parent's marker
#   (test-role-marker.sh covers the lookup in full);
# - the SessionStart hook exports CLAUDE_SESSION_ID only when the harness
#   doesn't set CLAUDE_CODE_SESSION_ID;
# - in every code block of the ticket-workflow and spawn docs, each claude
#   launch strips CLAUDE_SESSION_ID, and the marker is reached only through
#   role-marker.sh: no block names the roles directory or a session-id
#   variable (Antigravity's included), and each run of the script is a
#   documented form (the foreign-implementer skill's names the root <root>);
# - the FINISH intro's read of the recorded spawner (the marker's notify:
#   line, which a finish: clearance is checked against) is role-marker.sh
#   show, as in both charters, and returns what role-marker.sh notify wrote,
#   keyed the same way; no doc line, inline code included, reads the marker by
#   hand;
# - the SessionStart matcher covers every documented source.
#
#   bash plugins/ticket-workflow/tests/test-session-identity.sh
set -u

here=$(cd "$(dirname "$0")" && pwd)
plugin=$(cd "$here/.." && pwd)
spawn_plugin=$(cd "$plugin/../spawn" && pwd)
skill="$plugin/skills/ticket-workflow"
roles_dir=$(mktemp -d)
fixture_dir=$(mktemp -d)
trap 'rm -rf "$roles_dir" "$fixture_dir"' EXIT
. "$here/lib.sh"

# The one form every doc runs the script in, and the foreign-implementer
# skill's, allowed in that skill only. It names the plugin root <root>, since
# no hook sets the variable on another harness, and strips Claude Code's
# session ids, which an agy shell can inherit from its spawner, so that the
# script keys on Antigravity's conversation id or writes nothing.
run_prefix='bash "${CLAUDE_TICKET_WORKFLOW_ROOT:?}/scripts/role-marker.sh" '
foreign_env='env -u CLAUDE_CODE_SESSION_ID -u CLAUDE_SESSION_ID '
foreign_prefix="${foreign_env}"'bash "<root>/scripts/role-marker.sh" '
foreign_doc='skills/foreign-implementer/SKILL[.]md$'

# --- The self-pin, run as a child session --------------------------------

# START Step 1's self-pin, as an implementer recording issue 52.
self_pin=$(extract_block "$skill/SKILL.md" 'role-marker.sh" pin <role> --issue <id>' |
	sed -e "s/<role>/implementer/g" -e "s/<id>/52/g")
record yes "self-pin one-liner found in SKILL.md" "$([ -n "$self_pin" ] && echo yes || echo no)"

# Runs the self-pin as a child whose environment holds only the given
# variables, with the parent's marker (named `parent`) pinned as planner, then
# prints each marker as <name>=<content>, newlines as |. Arguments after the
# assignments are a launch prefix the child runs under, as env(1) takes them.
pin_as_child() { # pin_as_child [VAR=value ...] [prefix command ...]
	rm -f "$roles_dir"/*
	printf 'planner\n' >"$roles_dir/parent"
	env -i PATH="$PATH" CLAUDE_SESSION_ROLES_DIR="$roles_dir" CLAUDE_TICKET_WORKFLOW_ROOT="$plugin" \
		"$@" bash -c "$self_pin" 2>/dev/null
	for f in "$roles_dir"/*; do
		[ -f "$f" ] && printf '%s=%s ' "$(basename "$f")" "$(tr '\n' '|' <"$f")"
	done
}

# A current CLI sets CLAUDE_CODE_SESSION_ID per session (overriding an inherited
# one), so a child pins its own marker even with the parent's export inherited.
record "child=implementer|issue: 52| parent=planner| " "native id wins over an inherited export" \
	"$(pin_as_child CLAUDE_CODE_SESSION_ID=child CLAUDE_SESSION_ID=parent)"

# The bug the spawn edge closes: an older CLI (no native id) whose hook didn't
# run, with the parent's export inherited, overwrites the parent's marker.
record "parent=implementer|issue: 52| " "unstripped inherited export overwrites the parent" \
	"$(pin_as_child CLAUDE_SESSION_ID=parent)"

# The same child launched through the spawn edge's prefix: it has no id at all,
# so it skips the pin and the parent's marker survives.
record "parent=planner| " "child launched through env -u CLAUDE_SESSION_ID can't write the parent's marker" \
	"$(pin_as_child CLAUDE_SESSION_ID=parent env -u CLAUDE_SESSION_ID)"

# An older CLI whose own hook ran: its export is its own id.
record "child=implementer|issue: 52| parent=planner| " "hook-exported id on an older CLI" \
	"$(pin_as_child CLAUDE_SESSION_ID=child)"

# No id at all: nothing is written.
record "parent=planner| " "no session id skips the write" "$(pin_as_child)"

# --- The foreign implementer's self-pin, on Antigravity --------------------

# The foreign-implementer skill's Step 1, pin and show, run as an agy shell
# would: the spawner's Claude Code ids inherited, and Antigravity's
# conversation id set or not.
foreign_pin=$(extract_block "$plugin/skills/foreign-implementer/SKILL.md" 'role-marker.sh" pin implementer --issue <id>' |
	sed -e "s|<root>|$plugin|g" -e "s/<id>/52/g")
record yes "foreign self-pin found in the foreign-implementer skill" "$([ -n "$foreign_pin" ] && echo yes || echo no)"
foreign_pin_as() { # foreign_pin_as [VAR=value ...]
	rm -f "$roles_dir"/*
	printf 'epic-coordinator\nnotify: repo planning\n' >"$roles_dir/parent"
	env -i PATH="$PATH" CLAUDE_SESSION_ROLES_DIR="$roles_dir" \
		CLAUDE_CODE_SESSION_ID=parent CLAUDE_SESSION_ID=parent "$@" bash -c "$foreign_pin" >"$roles_dir/.out" 2>/dev/null
	for f in "$roles_dir"/*; do
		[ -f "$f" ] && printf '%s=%s ' "$(basename "$f")" "$(tr '\n' '|' <"$f")"
	done
}
record "conv=implementer|issue: 52| parent=epic-coordinator|notify: repo planning| " \
	"foreign self-pin: the conversation's marker, the spawner's untouched" "$(foreign_pin_as ANTIGRAVITY_CONVERSATION_ID=conv)"
record $'implementer\nissue: 52' "foreign self-pin: its show prints the pin" "$(cat "$roles_dir/.out")"
record "parent=epic-coordinator|notify: repo planning| " \
	"foreign self-pin without the conversation id writes nothing, and never the spawner's marker" "$(foreign_pin_as)"

# --- The SessionStart hook's export --------------------------------------

# Prints the variable names the hook appends to CLAUDE_ENV_FILE for session s1.
hook_exports() { # hook_exports [VAR=value ...]
	env_file="$roles_dir/env-file"
	: >"$env_file"
	jq -n '{session_id: "s1", source: "startup"}' |
		env -i PATH="$PATH" CLAUDE_SESSION_ROLES_DIR="$roles_dir" CLAUDE_ENV_FILE="$env_file" \
			CLAUDE_PLUGIN_ROOT="$plugin" "$@" bash "$plugin/hooks/role-session-start.sh" >/dev/null
	sed -n 's/^export \([A-Z_]*\)=.*/\1/p' "$env_file" | tr '\n' ' '
}

record "CLAUDE_TICKET_WORKFLOW_ROOT " "hook skips the export when the harness sets the id" \
	"$(hook_exports CLAUDE_CODE_SESSION_ID=s1)"
record "CLAUDE_SESSION_ID CLAUDE_TICKET_WORKFLOW_ROOT " "hook exports the id on an older CLI" \
	"$(hook_exports)"

# --- The docs' code blocks -----------------------------------------------

# Scans every fenced code block in the given files and prints one line per
# violation, then `launches=<n>` and `marker_runs=<n>`:
# - each command (split on ; && || | ( ) and backticks, with line continuations
#   joined) that runs claude with --bg, --background, -p or --print is a
#   launch, and must strip CLAUDE_SESSION_ID;
# - no line names CLAUDE_SESSION_ID, CLAUDE_CODE_SESSION_ID or
#   ANTIGRAVITY_CONVERSATION_ID (but for that env -u, and the foreign form's
#   in the foreign-implementer skill) or the roles directory (session-roles,
#   CLAUDE_SESSION_ROLES_DIR, roles_dir): role-marker.sh finds both, so a
#   block that names them is reading or writing the marker by hand;
# - each line naming role-marker.sh runs it in the documented form, with a
#   subcommand the script has, or, in the foreign-implementer skill only, in
#   its foreign form, pinning an implementer with its issue or showing;
# - a block must be closed.
scan_blocks() { # scan_blocks <file> ...
	# The documented commands, each to the end of its command; notify's quoted
	# heredoc can't sit inside the single-quoted program, so it comes in here.
	awk -v prefix="$run_prefix" -v foreign_prefix="$foreign_prefix" -v foreign_env="$foreign_env" \
		-v foreign_doc="$foreign_doc" \
		-v commands="^(show|unpin|pin <role>|pin <role> --issue <id>|notify <<'NOTIFY_NAME_EOF')[ \t]*(;|&&|[|][|]|\$)" \
		-v foreign_commands="^(show|pin implementer --issue <id>)[ \t]*(;|&&|[|][|]|\$)" '
		# Does the role-marker.sh at index i of line run as <pre> and <cmds>
		# document it?
		function runs_as(line, i, pre, cmds,   p, rest) {
			p = i - (index(pre, "role-marker.sh") - 1)
			rest = substr(line, p + length(pre))
			return p >= 1 && substr(line, p, length(pre)) == pre && rest ~ cmds
		}
		function check_line(text, at,   segs, k, i, cmd, rest, line) {
			k = split(text, segs, /;|&&|\|\||\||\(|\)|`/)
			for (i = 1; i <= k; i++) {
				cmd = " " segs[i] " "
				if (cmd !~ /[ \t\/]claude[ \t]/ || cmd !~ /[ \t](--bg|--background|-p|--print)[ \t]/) continue
				launches++
				if (cmd !~ /env -u CLAUDE_SESSION_ID[ \t]+[^ \t]*claude[ \t]/)
					printf "%s:%d: launch without env -u CLAUDE_SESSION_ID\n", file, at
			}
			foreign = file ~ foreign_doc
			rest = text
			# The foreign form names both Claude Code ids, only to strip them.
			if (foreign)
				while ((i = index(rest, foreign_prefix)))
					rest = substr(rest, 1, i - 1) substr(rest, i + length(foreign_env))
			gsub(/env -u CLAUDE_SESSION_ID/, "", rest)
			if (rest ~ /CLAUDE_(CODE_)?SESSION_ID|ANTIGRAVITY_CONVERSATION_ID/)
				printf "%s:%d: session id named outside role-marker.sh\n", file, at
			if (text ~ /session-roles|CLAUDE_SESSION_ROLES_DIR|roles_dir/)
				printf "%s:%d: roles directory named outside role-marker.sh\n", file, at
			# Every role-marker.sh on the line, not just the first, must end a
			# documented prefix and be followed by exactly a documented command:
			# its arguments, then the end of the line or a separator (notify
			# with its documented heredoc).
			line = text
			while ((i = index(line, "role-marker.sh"))) {
				if (runs_as(line, i, prefix, commands) ||
					(foreign && runs_as(line, i, foreign_prefix, foreign_commands))) marker_runs++
				else printf "%s:%d: role-marker.sh not run as documented\n", file, at
				line = substr(line, i + length("role-marker.sh"))
			}
		}
		FNR == 1 && in_block { printf "%s:%d: unterminated code block\n", file, start; in_block = 0 }
		/^[ \t]*```/ {
			if (in_block) in_block = 0
			else { in_block = 1; start = FNR; file = FILENAME; pending = "" }
			next
		}
		in_block {
			if (pending == "") pending_at = FNR
			if ($0 ~ /\\$/) { pending = pending substr($0, 1, length($0) - 1) " "; next }
			check_line(pending $0, pending_at)
			pending = ""
		}
		END {
			if (in_block) printf "%s:%d: unterminated code block\n", file, start
			printf "launches=%d\nmarker_runs=%d\n", launches, marker_runs
		}
	' "$@"
}

# The scanner itself, on fixtures: each prints the number of violations.
fixture="$roles_dir/fixture.md"
scan_fixture() { # scan_fixture <block text>
	printf '```bash\n%s\n```\n' "$1" >"$fixture"
	scan_blocks "$fixture" | grep -vc '^launches=\|^marker_runs='
}
record 0 "scan: a stripped launch passes" "$(scan_fixture 'env -u CLAUDE_SESSION_ID claude --bg "a"')"
record 1 "scan: an unstripped launch" "$(scan_fixture 'claude --bg "a"')"
record 1 "scan: --bg after other flags" "$(scan_fixture 'claude --name "x" --bg "$p"')"
record 1 "scan: a launch split across lines" "$(scan_fixture "$(printf 'claude \\\n  --bg "$p"')")"
record 1 "scan: a second launch on a stripped line" \
	"$(scan_fixture 'env -u CLAUDE_SESSION_ID claude --bg "a"; claude -p "b"')"
record 0 "scan: mkdir -p and .claude paths are not launches" "$(scan_fixture 'mkdir -p "$HOME/.claude/x" --bg')"
record 0 "scan: a documented run passes" "$(scan_fixture "${run_prefix}pin <role> --issue <id>")"
record 0 "scan: a documented notify run passes" \
	"$(scan_fixture "$(printf '%s\n' "${run_prefix}notify <<'NOTIFY_NAME_EOF'" '<session name>' 'NOTIFY_NAME_EOF')")"
record 2 "scan: a hand-written marker read" "$(scan_fixture 'cat "$roles_dir/$CLAUDE_CODE_SESSION_ID"')"
record 1 "scan: a hand-written marker write" "$(scan_fixture "printf 'planner\\n' >~/.claude/session-roles/x")"
record 1 "scan: the old session-id lookup" "$(scan_fixture 'sid="${CLAUDE_CODE_SESSION_ID:-${CLAUDE_SESSION_ID:-}}"')"
record 1 "scan: Antigravity's conversation id named" "$(scan_fixture '[ -n "$ANTIGRAVITY_CONVERSATION_ID" ] && echo pinned')"
# The foreign form, in a file at the foreign-implementer skill's path and in
# any other.
foreign_fixture="$fixture_dir/skills/foreign-implementer/SKILL.md"
mkdir -p "${foreign_fixture%/*}"
scan_foreign_fixture() { # scan_foreign_fixture <block text>
	printf '```bash\n%s\n```\n' "$1" >"$foreign_fixture"
	scan_blocks "$foreign_fixture" | grep -vc '^launches=\|^marker_runs='
}
record 0 "scan: the foreign skill's pin passes there" "$(scan_foreign_fixture "${foreign_prefix}pin implementer --issue <id>")"
record 0 "scan: the foreign skill's show passes there" "$(scan_foreign_fixture "${foreign_prefix}show")"
record 0 "scan: the documented form passes there too" "$(scan_foreign_fixture "${run_prefix}show")"
record 2 "scan: the foreign form anywhere else" "$(scan_fixture "${foreign_prefix}pin implementer --issue <id>")"
record 1 "scan: the foreign form without its env -u" "$(scan_foreign_fixture 'bash "<root>/scripts/role-marker.sh" pin implementer --issue <id>')"
record 1 "scan: the foreign form pinning another role" "$(scan_foreign_fixture "${foreign_prefix}pin planner")"
record 1 "scan: the foreign form unpinning" "$(scan_foreign_fixture "${foreign_prefix}unpin")"
record 2 "scan: the foreign form, then a hand-written read (roles dir and id named)" \
	"$(scan_foreign_fixture "${foreign_prefix}show; cat \"\$HOME/.claude/session-roles/\$ANTIGRAVITY_CONVERSATION_ID\"")"
record 1 "scan: the documented form with a literal role" "$(scan_fixture "${run_prefix}pin implementer")"
record 1 "scan: the roles-dir override" "$(scan_fixture 'echo "$CLAUDE_SESSION_ROLES_DIR"')"
record 1 "scan: the script run another way" "$(scan_fixture 'bash "$CLAUDE_TICKET_WORKFLOW_ROOT/scripts/role-marker.sh" show')"
record 1 "scan: a subcommand the script lacks" "$(scan_fixture "${run_prefix}set planner")"
record 1 "scan: a documented run, then another kind on the same line" \
	"$(scan_fixture "${run_prefix}show; bash \"\$CLAUDE_TICKET_WORKFLOW_ROOT/scripts/role-marker.sh\" pin planner")"
record 0 "scan: two documented runs on one line" "$(scan_fixture "${run_prefix}show; ${run_prefix}pin <role>")"
record 1 "scan: show with an extra argument" "$(scan_fixture "${run_prefix}show extra")"
record 1 "scan: pin with an undocumented option" "$(scan_fixture "${run_prefix}pin <role> --bogus")"
record 1 "scan: notify without its heredoc" "$(scan_fixture "${run_prefix}notify extra")"
printf '```bash\n%s\n' "${run_prefix}show" >"$fixture"
record 1 "scan: an unterminated block" "$(scan_blocks "$fixture" | grep -vc '^launches=\|^marker_runs=')"
printf 'text\n\n```bash\n%s\n' "${run_prefix}show" >"$fixture"
record 1 "scan: an unterminated block is reported at its opening fence" \
	"$(scan_blocks "$fixture" | grep -c "fixture.md:3: unterminated code block")"

docs=()
while IFS= read -r f; do docs+=("$f"); done < <(find "$plugin" "$spawn_plugin" -name '*.md' | sort)
scan=$(scan_blocks "${docs[@]}")
record "" "doc code-block violations" "$(printf '%s\n' "$scan" | grep -v '^launches=\|^marker_runs=')"
launches=$(printf '%s\n' "$scan" | sed -n 's/^launches=//p')
record yes "doc code blocks hold the local launches (found $launches)" "$([ "$launches" -ge 5 ] && echo yes || echo no)"
marker_runs=$(printf '%s\n' "$scan" | sed -n 's/^marker_runs=//p')
record yes "doc code blocks hold the marker runs (found $marker_runs)" "$([ "$marker_runs" -ge 8 ] && echo yes || echo no)"

# Each known launch site still has its launch in a code block, and each known
# marker site its run, so moving one into prose can't pass the scan vacuously.
for f in "$skill/phases/spawn.md" "$skill/phases/epic.md" "$plugin/skills/spawn-epic/SKILL.md" "$spawn_plugin/skills/spawn/backends/local.md"; do
	record yes "${f#"$plugin/../"} has a launch in a code block" \
		"$([ "$(scan_blocks "$f" | sed -n 's/^launches=//p')" -gt 0 ] && echo yes || echo no)"
done
for f in "$skill/SKILL.md" "$plugin/skills/role/SKILL.md" "$plugin/skills/spawn-epic/SKILL.md"; do
	record yes "${f#"$plugin/../"} runs role-marker.sh in a code block" \
		"$([ "$(scan_blocks "$f" | sed -n 's/^marker_runs=//p')" -gt 0 ] && echo yes || echo no)"
done

# --- The recorded spawner a finish: clearance is checked against ----------

# The FINISH intro reads the marker's notify: line with the documented `show`,
# in an inline code span, and the two charters that check a clearance carry the
# same read. The code-block scan above can't see an inline span, so check the
# span where each file reads the line, and that no doc line, inline code
# included, reads the marker by hand (a session-id variable and the roles
# directory together).
read_notify="${run_prefix}show"
record 1 "phases/finish.md's FINISH intro reads the notify line through role-marker.sh show" \
	"$(grep '^\*\*Delegation: a `finish:` clearance' "$skill/phases/finish.md" | grep -cF "\`$read_notify\`")"
for f in "$skill/roles/implementer.md" "$skill/roles/epic-coordinator.md"; do
	record 1 "${f#"$skill/"} reads the notify line through role-marker.sh show" \
		"$(grep -A1 'have replaced it:$' "$f" | grep -cF "\`$read_notify\`")"
done
record "" "no doc line reads the marker by hand" \
	"$(grep -nE 'CLAUDE_(CODE_)?SESSION_ID' "${docs[@]}" | grep -E 'session-roles|CLAUDE_SESSION_ROLES_DIR|roles_dir')"

# Writes each given name in turn into session `child`'s marker through
# role-marker.sh notify (session `parent` already records its own spawner), then
# prints the notify: line the read returns under the environment after `--`.
notify_seen() { # notify_seen [name ...] -- [VAR=value ...]
	rm -f "$roles_dir"/*
	printf 'implementer\nissue: 52\n' >"$roles_dir/child"
	printf 'implementer\nissue: 7\nnotify: the parent'\''s spawner\n' >"$roles_dir/parent"
	while [ "$1" != -- ]; do
		printf '%s\n' "$1" | env -i PATH="$PATH" CLAUDE_SESSION_ROLES_DIR="$roles_dir" \
			CLAUDE_CODE_SESSION_ID=child bash "$plugin/scripts/role-marker.sh" notify 2>/dev/null
		shift
	done
	shift
	env -i PATH="$PATH" CLAUDE_SESSION_ROLES_DIR="$roles_dir" CLAUDE_TICKET_WORKFLOW_ROOT="$plugin" "$@" \
		bash -c "$read_notify" 2>/dev/null | sed -n 's/^notify: //p'
}
name="widgets epic #40 — o'brien [ad63a1]"
record "$name" "the read returns the recorded name" "$(notify_seen "$name" -- CLAUDE_CODE_SESSION_ID=child)"
record "second" "a re-brief's name replaces the earlier one" \
	"$(notify_seen first second -- CLAUDE_CODE_SESSION_ID=child)"
record "" "no notify: line, no recorded spawner" "$(notify_seen -- CLAUDE_CODE_SESSION_ID=child)"
record "$name" "the native id wins over an inherited export" \
	"$(notify_seen "$name" -- CLAUDE_CODE_SESSION_ID=child CLAUDE_SESSION_ID=parent)"
record "$name" "hook-exported id on an older CLI" "$(notify_seen "$name" -- CLAUDE_SESSION_ID=child)"
record "" "no session id reads nothing" "$(notify_seen "$name" --)"
# With the plugin root unset, the read fails rather than reading as no line.
record fails "the read fails with the plugin root unset" \
	"$(env -i PATH="$PATH" CLAUDE_SESSION_ROLES_DIR="$roles_dir" CLAUDE_CODE_SESSION_ID=child \
		bash -c "$read_notify" >/dev/null 2>&1 && echo reads || echo fails)"

# --- The SessionStart matcher ----------------------------------------------

# The sources Claude Code documents as of 2.1.282. A new one needs adding here
# and to hooks.json by hand: this can't discover it.
matcher=$(jq -r '.hooks.SessionStart[0].matcher' "$plugin/hooks/hooks.json")
for source in startup resume clear compact fork; do
	record yes "SessionStart matcher covers documented source $source" \
		"$(printf '%s' "$source" | grep -qxE "$matcher" && echo yes || echo no)"
done

finish
