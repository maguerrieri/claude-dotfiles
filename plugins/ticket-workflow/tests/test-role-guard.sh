#!/usr/bin/env bash
# Tests for hooks/role-guard.sh: pipe crafted PreToolUse payloads in, with an
# isolated CLAUDE_SESSION_ROLES_DIR, and check the decision it prints (no
# output = allow). The last sections check that hooks/role-session-start.sh
# reads the role, and the Notify: target, from the same markers, and that
# hooks/role-prompt-reminder.sh reminds only a pinned planner or coordinator.
# scripts/role-marker.sh, which writes them, has its own tests
# (test-role-marker.sh). Needs jq, like the hooks.
#
#   bash plugins/ticket-workflow/tests/test-role-guard.sh
set -u

here=$(cd "$(dirname "$0")" && pwd)
guard="$here/../hooks/role-guard.sh"
roles_dir=$(mktemp -d)
trap 'rm -rf "$roles_dir"' EXIT
sid=test-session
. "$here/lib.sh"

# The marker is written with this format; '%s' drops the trailing newline.
marker_fmt='%s\n'

# Prints the guard's raw output for a raw payload, with <role> pinned (or
# none). <role> is the whole marker content, so it can carry an issue line.
run_guard() { # run_guard <role> <payload>
	rm -f "$roles_dir/$sid"
	[ "$1" = none ] || printf "$marker_fmt" "$1" >"$roles_dir/$sid"
	printf '%s' "$2" | CLAUDE_SESSION_ROLES_DIR="$roles_dir" bash "$guard"
}

# Prints allow, ask, or deny for a raw payload, as run_guard runs it.
decide_raw() {
	out=$(run_guard "$1" "$2")
	if [ -z "$out" ]; then
		echo allow
	else
		printf '%s' "$out" | jq -r '.hookSpecificOutput.permissionDecision'
	fi
}

payload() { # payload <tool> <input field> <value>
	jq -n --arg sid "$sid" --arg tool "$1" --arg field "$2" --arg value "$3" \
		'{session_id: $sid, tool_name: $tool, tool_input: {($field): $value}}'
}

# decide <role> <tool> <input field> <value>
decide() {
	decide_raw "$1" "$(payload "$2" "$3" "$4")"
}

bash_case() { # bash_case <expected> <role> <label> <command>
	record "$1" "$2 Bash: $3" "$(decide "$2" Bash command "$4")"
}

cloud_case() { # cloud_case <expected> <role> <label> <prompt>
	record "$1" "$2 create_session: $3" "$(decide "$2" mcp__Claude_Code_Remote__create_session prompt "$4")"
}

spawn_ticket='( cd "/repo" && claude --bg --name "repo #52: fix x" "/start-ticket 52 Implement and test.  Role: implementer" )'
helper='( cd "/repo" && claude --bg --name "helper: flaky build" "Investigate the flaky build for #147 (it fails under /start-ticket); report findings back only. Notify: repo #147: guard" )'

# Implementer: issue-spawning launches are denied.
bash_case deny implementer "claude --bg leading with /start-ticket" "$spawn_ticket"
bash_case deny implementer "namespaced /ticket-workflow:start-epic" 'claude --bg "/ticket-workflow:start-epic 40"'
bash_case deny implementer "single-quoted /spawn-tickets" "claude --bg --name x '/spawn-tickets 3 5'"
bash_case deny implementer "/spawn-epic" 'claude --bg "/spawn-epic 40 --finish"'
bash_case deny implementer "heredoc prompt in a variable" "$(printf '%s\n' "read -r -d '' p <<'PROMPT'" '/start-epic 40' 'Role: epic-coordinator' 'PROMPT' 'claude --bg --name "repo 40: epic" "$p"')"
bash_case deny implementer "line continuations" "$(printf '%s\n' 'claude \' '  --bg \' '  --name "x" \' '  "/start-ticket 7"')"
bash_case deny implementer "claude by path" '~/.local/bin/claude --bg "/start-ticket 7"'
bash_case deny implementer "prompt assigned to a variable first" 'p="/start-ticket 7"; claude --bg --name x "$p"'
bash_case deny implementer "env prefix and assignment" 'env FOO=1 BAR=2 claude --bg "/start-ticket 7"'
# The Antigravity runner's launch of a foreign implementer (SPAWN Step 3's
# foreign block, #396) is an issue spawn too: its prompt, on stdin, sends the
# child to the foreign-implementer skill.
foreign_launch=$(printf '%s\n' "read -r -d '' name <<'LAUNCH_NAME_EOF'" 'repo #52: fix x' 'LAUNCH_NAME_EOF' \
	'"$HOME/.local/bin/pr-notifier" antigravity launch --dir "/repo" --name "$name" <<'"'"'LAUNCH_PROMPT_EOF_k3v9'"'"'' \
	'Read ~/.gemini/config/plugins/ticket-workflow/skills/foreign-implementer/SKILL.md whole, and follow it to work issue 52 as a ticket-workflow implementer.' \
	'Role: implementer' 'LAUNCH_PROMPT_EOF_k3v9')
bash_case deny implementer "the Antigravity runner launching a foreign implementer" "$foreign_launch"
bash_case deny implementer "a foreign launch's prompt piped to the runner" \
	"printf '%s' 'Read /x/foreign-implementer/SKILL.md whole, and follow it to work issue 7.' | pr-notifier antigravity launch --dir /repo"
bash_case deny implementer "a foreign launch's prompt as a here-string" \
	"pr-notifier antigravity launch --dir /repo <<< 'Read /x/foreign-implementer/SKILL.md whole, and follow it to work issue 7.'"
bash_case allow implementer "the runner launching a helper's task" \
	"$(printf '%s\n' "pr-notifier antigravity launch --dir /repo <<'LAUNCH_PROMPT_EOF_k3v9'" 'Investigate the flaky build for #7; report back only.' 'LAUNCH_PROMPT_EOF_k3v9')"
bash_case allow implementer "the runner's status" '"$HOME/.local/bin/pr-notifier" antigravity status'
bash_case deny implementer "a redirection before the runner's subcommand" \
	"$(printf '%s\n' "pr-notifier 2>/dev/null antigravity launch --dir /r <<'E'" 'Read /x/foreign-implementer/SKILL.md whole, and follow it to work issue 7.' 'E')"
bash_case deny implementer "a runner launch whose prompt is a file the command can't show" \
	'pr-notifier antigravity launch --dir /r < /tmp/prompt.txt'
bash_case deny implementer "the runner's own script, launched directly" \
	"$(printf '%s\n' "bash /x/scripts/agy-runner.sh launch --dir /r <<'E'" 'Read /x/foreign-implementer/SKILL.md whole, and follow it to work issue 7.' 'E')"
bash_case deny implementer "the skill named past the prompt's first line" \
	"$(printf '%s\n' "pr-notifier antigravity launch --dir /r <<'E'" 'Role: implementer' 'Read ~/.gemini/config/plugins/ticket-workflow/skills/foreign-implementer/SKILL.md whole.' 'E')"
bash_case deny implementer "the skill named in other words" \
	"$(printf '%s\n' "pr-notifier antigravity launch --dir /r <<'E'" 'Read the skill at ~/.gemini/config/plugins/ticket-workflow/skills/foreign-implementer/SKILL.md whole.' 'E')"
# An entry point as the prompt's lead: Antigravity lists `start-ticket` and the
# rest as skills, which hand off to the ticket-workflow skill, and that sends a
# session on another harness to the foreign-implementer skill.
bash_case deny implementer "a runner launch whose prompt leads with /start-ticket" \
	"$(printf '%s\n' "pr-notifier antigravity launch --dir /r --name x <<'E'" '/start-ticket 42' 'Role: implementer' 'E')"
bash_case deny implementer "a runner launch whose piped prompt leads with /spawn-tickets" \
	"printf '%s' '/spawn-tickets 3 5' | pr-notifier antigravity launch --dir /r"
# A prompt read into a variable first, then fed as a here-string of it.
bash_case deny implementer "a runner launch fed a here-string of a variable" \
	"$(printf '%s\n' "read -r -d '' p <<'E'" 'Read ~/.gemini/config/plugins/ticket-workflow/skills/foreign-implementer/SKILL.md whole.' 'E' \
		'pr-notifier antigravity launch --dir /r --name x <<< "$p"')"
bash_case deny implementer "a runner launch fed a here-string of a substituted variable" \
	"$(printf '%s\n' "p=\"\$(cat <<'E'" 'Read ~/.gemini/config/plugins/ticket-workflow/skills/foreign-implementer/SKILL.md whole.' 'E' ')"' \
		'pr-notifier antigravity launch --dir /r --name x <<< "$p"')"
bash_case deny implementer "claude -p fed a here-string of a variable" \
	"$(printf '%s\n' "read -r -d '' p <<'E'" '/start-ticket 7' 'E' 'claude -p <<< "$p"')"
# A pipe from a command whose words aren't the prompt (a file's cat) hides
# stdin as a < redirect does, so it is denied as that is.
bash_case deny implementer "a runner launch piped a file" \
	'cat /tmp/prompt.txt | "$HOME/.local/bin/pr-notifier" antigravity launch --dir /r --name x'
bash_case allow implementer "a runner launch piped a helper's task by printf" \
	"printf '%s' 'Investigate the flaky build for #7; report back only.' | pr-notifier antigravity launch --dir /r"
bash_case allow implementer "a runner launch fed a helper's task as a here-string of a variable" \
	"$(printf '%s\n' "read -r -d '' p <<'E'" 'Investigate the flaky build for #7; report back only.' 'E' \
		'pr-notifier antigravity launch --dir /r --name x <<< "$p"')"
# Stdin wherever the simple command sets it, before the command's name too,
# and a here-string on fd 0 (a local review's findings on #396).
bash_case deny implementer "a runner launch with a file on stdin before its name" \
	'< /tmp/prompt.txt pr-notifier antigravity launch --dir /r'
bash_case deny implementer "a runner launch with a here-string before its name" \
	"<<< 'Read /x/foreign-implementer/SKILL.md whole, and follow it to work issue 7.' pr-notifier antigravity launch --dir /r"
bash_case deny implementer "a runner launch with a heredoc before its name" \
	"$(printf '%s\n' "<<'E' pr-notifier antigravity launch --dir /r" 'Read /x/foreign-implementer/SKILL.md whole, and follow it to work issue 7.' 'E')"
bash_case deny implementer "a runner launch fed a here-string on fd 0" \
	"pr-notifier antigravity launch --dir /r 0<<<'Read /x/foreign-implementer/SKILL.md whole, and follow it to work issue 7.'"
bash_case deny implementer "a claude -p fed a here-string on fd 0" \
	"claude -p 0<<<'/start-ticket 7'"
bash_case deny implementer "a claude -p with its here-string before its name" \
	"<<< '/start-ticket 7' claude -p"
# A pipe whose line ends after the |, a |&, and a piped command whose stdin
# doc isn't what it prints (a cat of a file, an echo's words).
bash_case deny implementer "a runner launch piped a file over a line break" \
	"$(printf '%s\n' 'cat /tmp/prompt.txt |' '  pr-notifier antigravity launch --dir /r')"
bash_case deny implementer "a runner launch piped a file by |&" \
	'cat /tmp/prompt.txt |& pr-notifier antigravity launch --dir /r'
bash_case deny implementer "a runner launch piped a file's cat beside a dummy here-string" \
	"cat /tmp/prompt.txt <<<'' | pr-notifier antigravity launch --dir /r"
bash_case deny implementer "a runner launch piped an echo of the skill beside a dummy here-string" \
	"echo 'Read /x/foreign-implementer/SKILL.md whole, and follow it to work issue 7.' <<<'' | pr-notifier antigravity launch --dir /r"
bash_case deny implementer "a runner launch piped a heredoc's cat naming the skill" \
	"$(printf '%s\n' "cat <<'E' | pr-notifier antigravity launch --dir /r" 'Read /x/foreign-implementer/SKILL.md whole, and follow it to work issue 7.' 'E')"
bash_case allow implementer "a runner launch piped a heredoc's cat of a helper's task" \
	"$(printf '%s\n' "cat <<'E' | pr-notifier antigravity launch --dir /r" 'Investigate the flaky build for #7; report back only.' 'E')"
bash_case allow implementer "a runner launch piped a helper's task by printf over a line break" \
	"$(printf '%s\n' "printf '%s' 'Investigate the flaky build for #7; report back only.' |" '  pr-notifier antigravity launch --dir /r')"
bash_case deny implementer "a claude -p piped the lead over a line break" \
	"$(printf '%s\n' "printf '%s' '/start-ticket 7' |" '  claude -p')"
# The launcher by any path and quoting.
bash_case deny implementer "a runner launch by a single-quoted path" \
	"'/u/me/.local/bin/pr-notifier' antigravity launch --dir /r < /tmp/prompt.txt"
bash_case deny implementer "a runner launch by a partly quoted path" \
	'"$HOME"/.local/bin/pr-notifier antigravity launch --dir /r < /tmp/prompt.txt'
bash_case deny implementer "a claude launch by a quoted path with a space" \
	"\"/Users/Jane Doe/bin/claude\" -p '/start-ticket 7'"
# The delimiter forms the Claude Code launch cases below loop over (#409): the
# template's placeholder copied as written, and a suffix with a hyphen.
for delim in 'LAUNCH_PROMPT_EOF_<suffix>' LAUNCH_PROMPT_EOF_a-9; do
	bash_case deny implementer "a foreign launch's prompt delimited by $delim" \
		"$(printf '%s\n' "\"\$HOME/.local/bin/pr-notifier\" antigravity launch --dir /r --name \"\$name\" <<'$delim'" \
			'Read ~/.gemini/config/plugins/ticket-workflow/skills/foreign-implementer/SKILL.md whole, and follow it to work issue 7.' "$delim")"
done
bash_case allow implementer "a Claude Code helper that reads the foreign skill passes" \
	"claude --bg 'Read plugins/ticket-workflow/skills/foreign-implementer/SKILL.md and list typos in it'"
bash_case allow implementer "a wake of a foreign session" '"$HOME/.local/bin/pr-notifier" wake antigravity agy-0123abcd --pr o/r#7'
bash_case allow implementer "a commit message that quotes a foreign launch" \
	"git commit -m 'Read /x/foreign-implementer/SKILL.md whole, and follow it to work issue 7.'"
bash_case allow planner "the guard leaves a planner's launches alone, foreign ones too" "$foreign_launch"
bash_case deny implementer "spawn edge's env -u prefix" 'env -u CLAUDE_SESSION_ID claude --bg --name x "/start-ticket 7"'
bash_case deny implementer "after then" 'if true; then claude --bg "/start-ticket 7"; fi'
bash_case deny implementer "command substitution" 'out=$(claude --bg "/start-ticket 7")'
bash_case deny implementer "backtick substitution" 'x=`claude --bg "/start-ticket 5"`'
bash_case deny implementer "unquoted prompt" 'claude --bg /start-ticket 5'
bash_case deny implementer "prompt after --" 'claude --bg -- /start-ticket 5'
bash_case deny implementer "wrapper command" 'caffeinate -i nice claude --bg "/start-ticket 5"'
bash_case deny implementer "negation" '! claude --bg "/start-ticket 5"'
bash_case deny implementer "separators inside a quoted --name" 'claude --name "fix a|b; c&d" --bg "/start-ticket 5"'
bash_case deny implementer "colon after the command" 'claude --bg "/start-ticket: 5"'
bash_case deny implementer "/make-ticket --start" 'claude --bg "/make-ticket Fix flaky CI --start"'
bash_case deny implementer "/make-ticket --spawn right after the command" 'claude --bg "/make-ticket --spawn Fix flaky CI"'
bash_case deny implementer "prompt from a command-substitution heredoc" "$(printf '%s\n' 'p="$(cat <<'"'"'EOF'"'"'' '/spawn-tickets 3 5' 'EOF' ')"' 'claude --bg "$p"')"
bash_case deny implementer "inline command-substitution heredoc prompt" "$(printf '%s\n' 'claude --bg "$(cat <<'"'"'EOF'"'"'' '/start-ticket 5 Role: implementer' 'EOF' ')"')"
bash_case deny implementer "apostrophe in an earlier comment" "$(printf '%s\n' "# don't do this" "claude --bg '/start-ticket 5'")"
bash_case deny implementer "last assignment wins (spawn)" 'p="Investigate X"; p="/start-ticket 5"; claude --bg "$p"'
bash_case deny implementer "claude through a \$HOME path" '$HOME/.local/bin/claude --bg "/start-ticket 5"'
bash_case deny implementer "quoted \$HOME path" '"$HOME/.local/bin/claude" --bg "/start-ticket 5"'
bash_case deny implementer "claude -p" 'claude -p "/start-ticket 5"'
bash_case deny implementer "backgrounded claude -p" 'nohup claude -p "/start-ticket 5" &'
bash_case deny implementer "prompt after a variadic option and another flag" 'claude --add-dir a b --bg "/start-ticket 5"'
bash_case deny implementer "unquoted command-substitution heredoc" "$(printf '%s\n' "p=\$(cat <<'EOF'" '/spawn-tickets 3 5' 'EOF' ')' 'claude --bg "$p"')"
bash_case deny implementer "prompt from a stdin heredoc" "$(printf '%s\n' "claude -p <<'EOF'" '/start-ticket 5' 'EOF')"
bash_case deny implementer "stdin heredoc with a redirect on its line" "$(printf '%s\n' "claude -p <<'EOF' 2>/dev/null" '/start-ticket 5' 'EOF')"
bash_case deny implementer "prompt from a here-string" 'claude -p <<< "/start-ticket 5"'
bash_case deny implementer "prompt read from a here-string" 'read -r p <<< "/start-ticket 5"; claude --bg "$p"'
bash_case deny implementer "prompt piped from echo" 'echo "/start-ticket 5" | claude -p'
bash_case deny implementer "prompt piped from printf" "printf '%s\\n' '/start-ticket 5' | claude -p --output-format json"
bash_case deny implementer "prompt piped from a heredoc" "$(printf '%s\n' "cat <<'EOF' | claude -p" '/start-ticket 5' 'EOF')"
bash_case deny implementer "redirect before the prompt" 'claude --bg 2>/dev/null "/start-ticket 5"'
bash_case deny implementer "spaced redirects before the prompt" 'claude --bg > /tmp/log 2>&1 "/start-ticket 5"'
bash_case deny implementer "value of an option --help doesn't list" 'claude --bg --max-turns 5 "/start-ticket 5"'
bash_case deny implementer "partly quoted prompt" 'for id in 3 5; do claude --bg "/start-ticket "$id; done'
bash_case deny implementer "variable followed by more text" 'cmd=/spawn-tickets; claude --bg "$cmd 3 5"'
bash_case deny implementer "/make-ticket --spawn with directive lines after it" "$(printf '%s\n' 'claude --bg "/make-ticket Fix flaky CI --spawn' 'Notify: repo x"')"
bash_case deny implementer "stripped-identity launch" 'env -u CLAUDE_SESSION_ID claude --bg --name "x" "/start-ticket 5"'

# A launch that carries a model (the Session model: lines, the skill's launch-model.md) puts
# --model "<model>" right after --bg. Its value is skipped like --name's, so
# the prompt after it is still the one tested.
bash_case deny implementer "SPAWN launch with a model" '( cd "/repo" && env -u CLAUDE_SESSION_ID claude --bg --model "sonnet" --name "repo #52: fix x" "/start-ticket 52 Implement and test.  Role: implementer" )'
bash_case deny implementer "model with a bracketed suffix" 'claude --bg --model "claude-opus-5-5[1m]" --name x "/start-ticket 7"'
bash_case deny implementer "unquoted model" 'claude --bg --model sonnet "/start-ticket 7"'
bash_case deny implementer "--model=<model> form" 'claude --bg --model=opus --name x "/start-ticket 7"'
bash_case deny implementer "model after the name" 'claude --bg --name x --model opus "/spawn-tickets 3 5"'
bash_case deny implementer "/spawn-epic launch with a model" "$(printf '%s\n' "read -r -d '' p <<'PROMPT'" '/start-epic 40' 'Role: epic-coordinator' 'PROMPT' '( cd "$launch_dir" && env -u CLAUDE_SESSION_ID claude --bg --model "opus" --name "repo 40: epic" "$p" )')"
# SPAWN Step 3's and EPIC Step 5's launch (#409): the name and the prompt each
# in a heredoc of its own, the command passing only the two variables.
heredoc_launch=$(printf '%s\n' "read -r -d '' name <<'LAUNCH_NAME_EOF'" 'repo #7: fix it' 'LAUNCH_NAME_EOF' \
	"read -r -d '' p <<'LAUNCH_PROMPT_EOF'" '/start-ticket 7 the briefing' 'Role: implementer' 'Notify: repo planning' 'LAUNCH_PROMPT_EOF' \
	'( cd "$launch_dir" && env -u CLAUDE_SESSION_ID claude --bg --name "$name" "$p" )')
bash_case deny implementer "name and prompt in heredocs" "$heredoc_launch"
# The templates give the prompt's delimiter a suffix the session picks; the
# guard reads the heredoc whatever the delimiter holds, including the
# template's placeholder copied as written, and a suffix with a hyphen.
for delim in LAUNCH_PROMPT_EOF_q7z 'LAUNCH_PROMPT_EOF_<suffix>' LAUNCH_PROMPT_EOF_a-9 'LAUNCH PROMPT EOF'; do
	bash_case deny implementer "prompt heredoc delimited by $delim" "$(printf '%s\n' "read -r -d '' name <<'LAUNCH_NAME_EOF'" 'repo #7: fix it' 'LAUNCH_NAME_EOF' \
		"read -r -d '' p <<'$delim'" '/start-ticket 7 the briefing' 'Role: implementer' "$delim" \
		'( cd "$launch_dir" && env -u CLAUDE_SESSION_ID claude --bg --name "$name" "$p" )')"
done
bash_case deny implementer "double-quoted delimiter with a placeholder" "$(printf '%s\n' 'read -r -d "" p <<"LAUNCH_PROMPT_EOF_<suffix>"' '/spawn-tickets 3 5' 'LAUNCH_PROMPT_EOF_<suffix>' 'claude --bg --name x "$p"')"
bash_case deny implementer "unquoted hyphenated delimiter" "$(printf '%s\n' 'read -r -d "" p <<EOF-7' '/start-ticket 7' 'EOF-7' 'claude --bg --name x "$p"')"
# A line that only starts like the delimiter doesn't close the heredoc for the
# guard either: the issue-spawning launch written after it stays text inside a
# helper's prompt. A guard that closed the heredoc there would read that line
# as a command and deny.
bash_case allow implementer "a line that only starts like the delimiter" "$(printf '%s\n' "read -r -d '' p <<'LAUNCH_PROMPT_EOF_q7z'" 'Investigate the flaky build for #7; report back only.' 'LAUNCH_PROMPT_EOF_q7zz' 'claude --bg "/start-ticket 7"' 'LAUNCH_PROMPT_EOF_q7z' 'claude --bg --name x "$p"')"
# Every launch shape the templates show reads the prompt into "$p" from a
# heredoc, and the guard follows "$p" to that text: with a model flag, and on
# a resume whose re-brief leads with an issue-spawning command.
bash_case deny implementer "template launch with a model" "$(printf '%s\n' "read -r -d '' name <<'LAUNCH_NAME_EOF'" 'repo #7: fix it' 'LAUNCH_NAME_EOF' \
	"read -r -d '' p <<'LAUNCH_PROMPT_EOF_q7z'" '/start-ticket 7 the briefing' 'LAUNCH_PROMPT_EOF_q7z' \
	'( cd "$launch_dir" && env -u CLAUDE_SESSION_ID claude --bg --model "opus" --name "$name" "$p" )')"
bash_case deny implementer "template resume whose re-brief leads with /start-ticket" "$(printf '%s\n' "read -r -d '' p <<'LAUNCH_PROMPT_EOF_q7z'" '/start-ticket 8 resumed' 'LAUNCH_PROMPT_EOF_q7z' \
	'( cd "/repo" && env -u CLAUDE_SESSION_ID claude --bg --resume 5f0c2a9e-3b1d-4c7a-9e21-6d8f0b4a7c13 "$p" )')"
bash_case allow implementer "a helper's prompt in a suffixed heredoc" "$(printf '%s\n' "read -r -d '' p <<'LAUNCH_PROMPT_EOF_q7z'" 'Investigate the flaky build for #7 (it fails under /start-ticket); report back only.' 'LAUNCH_PROMPT_EOF_q7z' 'claude --bg --name x "$p"')"
bash_case allow epic-coordinator "name and prompt in heredocs, coordinator" "$heredoc_launch"
bash_case allow implementer "a helper's name and prompt in heredocs" "$(printf '%s\n' "read -r -d '' name <<'LAUNCH_NAME_EOF'" 'helper: flaky build' 'LAUNCH_NAME_EOF' \
	"read -r -d '' p <<'LAUNCH_PROMPT_EOF'" 'Investigate the flaky build for #7; report findings back only.' 'LAUNCH_PROMPT_EOF' \
	'( cd "/repo" && claude --bg --name "$name" "$p" )')"

# Implementer: helpers and everything else pass.
bash_case allow implementer "helper launched on a model" 'env -u CLAUDE_SESSION_ID claude --bg --model "sonnet" --name "helper: flaky build" "Investigate the flaky build; report back only."'
bash_case allow implementer "issue command as a --model value" 'claude --bg --model "/start-ticket" "Investigate X"'
bash_case allow implementer "helper whose prompt leads with prose" "$helper"
bash_case allow implementer "helper through the spawn edge's env -u prefix" 'env -u CLAUDE_SESSION_ID claude --bg --name "helper: flaky build" "Investigate the flaky build; report back only."'
bash_case allow implementer "plain command" 'git status'
bash_case allow implementer "claude agents" 'claude agents'
bash_case allow implementer "claude with neither --bg nor -p" 'claude "/start-ticket 5"'
bash_case allow implementer "not a whole command word" 'claude --bg "/start-tickets-report 5"'
bash_case allow implementer ".claude path, not the claude CLI" 'ls .claude --bg "/start-ticket 5"'
bash_case allow implementer "mentions only" 'gh pr comment 5 --body "a claude --bg helper that leads with prose passes"'
bash_case allow implementer "prose mention beside a quoted command" "gh pr comment 5 --body 'denies a \`claude --bg\` launch like \"/start-ticket 5\"'"
bash_case allow implementer "issue command in an earlier command's message" 'git commit -m "/start-ticket docs"; claude --bg "Investigate X, report back"'
bash_case allow implementer "escaped quotes inside a helper prompt" 'claude --bg "Investigate why \"/start-ticket 5\" fails; report back"'
bash_case allow implementer "helper prompt with a line that starts with a command" "$(printf '%s\n' 'claude --bg "Investigate X.' '/start-ticket 5 fails on Y; report back"')"
bash_case allow implementer "launch quoted in a PR body heredoc" "$(printf '%s\n' 'gh pr create --body-file - <<'"'"'EOF'"'"'' 'claude --bg "/start-ticket 5"' 'EOF')"
bash_case allow implementer "plain /make-ticket (filing only)" 'claude --bg "/make-ticket Fix flaky CI"'
bash_case allow implementer "launch nested in bash -c (documented gap)" 'bash -c "claude --bg /start-ticket 5"'
bash_case allow implementer "--spawn mentioned mid-description" 'claude --bg "/make-ticket Document the --spawn flag behavior"'
bash_case allow implementer "--start only inside another option's value" 'claude --bg "/make-ticket X" --name "a --start b"'
bash_case allow implementer "issue command as a --name value" 'claude --bg --name "/start-ticket helper" "Investigate X"'
bash_case allow implementer "unquoted helper prompt mentioning a command" 'claude --bg Investigate why /start-ticket fails'
bash_case allow implementer "last assignment wins (helper)" 'p="/start-ticket 5"; p="Investigate X"; claude --bg "$p"'
bash_case allow implementer "launch only in a trailing comment" 'echo hi # claude --bg "/start-ticket 5"'
bash_case allow implementer "piped input with a positional helper prompt" 'git log -5 | claude -p "Summarize these commits"'
bash_case allow implementer "helper prompt piped from echo" 'echo "Investigate X" | claude -p'
bash_case allow implementer "helper prompt after an unlisted option's value" 'claude --bg --max-turns 5 "Investigate X"'
bash_case allow implementer "helper prompt with a trailing redirect" 'claude --bg "Investigate X" 2>/dev/null'
bash_case allow implementer "variable assigned only after the launch" 'claude --bg "${cmd} 3 5"; cmd=/spawn-tickets'
bash_case allow implementer "launch written to a file by a heredoc" "$(printf '%s\n' "cat <<'EOF' >notes.md" 'claude -p "/start-ticket 5"' 'EOF')"
bash_case allow implementer "process substitutions" 'diff <(sort a) <(sort b)'
cloud_case deny implementer "prompt leading with /start-ticket" '/start-ticket 52 Implement and test.  Role: implementer'
cloud_case deny implementer "leading whitespace, namespaced /spawn-epic" '  /ticket-workflow:spawn-epic 40'
cloud_case deny implementer "/make-ticket --spawn" '/make-ticket Fix flaky CI --spawn'
cloud_case allow implementer "helper prompt" 'Investigate why the build flakes; report findings back only.'
# A cloud launch carries its model as a field beside the prompt.
cloud_model() { # cloud_model <prompt>
	jq -n --arg sid "$sid" --arg prompt "$1" \
		'{session_id: $sid, tool_name: "mcp__Claude_Code_Remote__create_session",
		  tool_input: {prompt: $prompt, title: "repo #52: fix x", model: "sonnet"}}'
}
record deny "implementer create_session: issue spawn with a model field" \
	"$(decide_raw implementer "$(cloud_model '/start-ticket 52 Implement and test.  Role: implementer')")"
record allow "implementer create_session: helper with a model field" \
	"$(decide_raw implementer "$(cloud_model 'Investigate why the build flakes; report findings back only.')")"
cloud_case allow implementer "prose-opened skill prompt (documented gap)" 'Run the epic 40. Read SKILL.md and follow the EPIC phase for: 40'
record allow "implementer bare create_session" "$(decide implementer create_session prompt 'Investigate X; report back only.')"
record deny "implementer bare create_session" "$(decide implementer create_session prompt '/start-ticket 9')"
record allow "implementer Edit" "$(decide implementer Edit file_path /repo/x)"

# A self-pinned implementer's marker records its issue on a second line (START
# Step 1). The role is the first line only, so both guards still fire.
two_line_implementer=$'implementer\nissue: 52'
record deny "two-line implementer marker, spawn" "$(decide "$two_line_implementer" Bash command "$spawn_ticket")"
record allow "two-line implementer marker, helper" "$(decide "$two_line_implementer" Bash command "$helper")"
record allow "two-line implementer marker, Edit" "$(decide "$two_line_implementer" Edit file_path /repo/x)"
record ask "two-line planner marker, Edit" "$(decide $'planner\nissue: 52' Edit file_path /repo/x)"
record deny "implementer marker without a trailing newline" "$(marker_fmt='%s' decide implementer Bash command "$spawn_ticket")"

# START Step 1 also records the session's Notify: target on a third line.
three_line_implementer=$'implementer\nissue: 52\nnotify: repo planning'
record deny "three-line implementer marker, spawn" "$(decide "$three_line_implementer" Bash command "$spawn_ticket")"
record allow "three-line implementer marker, helper" "$(decide "$three_line_implementer" Bash command "$helper")"
record ask "three-line planner marker, Edit" "$(decide $'planner\nnotify: repo planning' Edit file_path /repo/x)"

# Other roles, or no marker: the implementer guard doesn't apply.
bash_case allow none "no marker" "$spawn_ticket"
bash_case allow epic-coordinator "coordinator spawns children" "$spawn_ticket"
bash_case allow planner "planner spawns" "$spawn_ticket"
cloud_case allow epic-coordinator "coordinator cloud spawn" '/start-ticket 52'
record ask "planner Edit (existing guard)" "$(decide planner Edit file_path /repo/x)"
record allow "coordinator Edit" "$(decide epic-coordinator Edit file_path /repo/x)"

# Entering a worktree is the step before a planner's first edit, so it asks
# too. Only the planner: START, an implementer's phase, is what calls it.
record ask "planner EnterWorktree by name" "$(decide planner EnterWorktree name agents-md)"
record ask "planner EnterWorktree by path" "$(decide planner EnterWorktree path /repo/.claude/worktrees/x)"
record ask "two-line planner marker, EnterWorktree" "$(decide $'planner\nnotify: repo planning' EnterWorktree name x)"
record allow "coordinator EnterWorktree" "$(decide epic-coordinator EnterWorktree name x)"
record allow "implementer EnterWorktree" "$(decide $'implementer\nissue: 52' EnterWorktree path /repo/.claude/worktrees/52-x)"
record allow "no marker, EnterWorktree" "$(decide none EnterWorktree name x)"
record allow "planner ExitWorktree" "$(decide planner ExitWorktree action keep)"

# The ask's reason reaches only the human, so the planner gates also carry one
# line of additionalContext for the model. The implementer's deny reason
# already reaches the model, so it carries none.
context_of() { # context_of <role> <tool> <input field> <value>
	run_guard "$1" "$(payload "$2" "$3" "$4")" | jq -r '.hookSpecificOutput.additionalContext // "none"'
}
for tool in Edit Write EnterWorktree; do
	record yes "planner $tool context names the delegation" \
		"$(context_of planner "$tool" file_path /repo/x | grep -q '/make-ticket.*/spawn-epic' && echo yes || echo no)"
done
record yes "planner context lets an approved call go ahead" \
	"$(context_of planner Edit file_path /repo/x | grep -q 'If they approved it, go ahead' && echo yes || echo no)"
record none "implementer deny carries no context" "$(context_of implementer Bash command "$spawn_ticket")"
reason_of() { # reason_of <tool> <input field> <value>: the planner gate's reason
	run_guard planner "$(payload "$1" "$2" "$3")" | jq -r '.hookSpecificOutput.permissionDecisionReason'
}
record yes "planner EnterWorktree reason names the worktree" \
	"$(reason_of EnterWorktree name x | grep -q 'enter this worktree anyway' && echo yes || echo no)"
record yes "planner Edit reason names the edit" \
	"$(reason_of Edit file_path /repo/x | grep -q 'make this one edit anyway' && echo yes || echo no)"

# A planner's edits under a scratch or memory directory get no decision. The
# fixture stands in for a repo, a job directory, $TMPDIR and a Claude config
# reached through a symlink (as ~/.claude is on some machines). It lives
# beside the tests, not in a temp directory, since everything under one is
# exempt.
fx=$(mktemp -d "$here/.scratch-fixture.XXXXXX")
case $(cd -P "$fx" && pwd -P) in
/tmp/* | /private/tmp/*)
	rm -rf "$fx"
	fx=$(mktemp -d "$HOME/.scratch-fixture.XXXXXX")
	;;
esac
trap 'rm -rf "$roles_dir" "$fx"' EXIT
mkdir -p "$fx/home" "$fx/repo/sub" "$fx/tmpdir/sub" "$fx/config/jobs/abc/tmp" "$fx/config/projects/-repo/memory"
: >"$fx/repo/file.txt"
ln -s "$fx/config" "$fx/config-link"
ln -s "$fx/repo" "$fx/tmpdir/repo-link"
ln -s "$fx/repo/sub" "$fx/tmpdir/sub-link"
ln -s "$fx/repo/file.txt" "$fx/tmpdir/file-link"
ln -s "$fx/repo/new.txt" "$fx/tmpdir/dangling-link"
ln -s "$fx/tmpdir/sub" "$fx/repo/scratch-link"
fx_phys=$(cd -P "$fx" && pwd -P)

job="$fx/config-link/jobs/abc" tmpdir="$fx/tmpdir" config="$fx/config-link" home="$fx/home"
planner_edit() { # planner_edit <expected> <label> <tool> <path>
	local field=file_path
	[ "$3" = NotebookEdit ] && field=notebook_path
	printf 'planner\n' >"$roles_dir/$sid"
	out=$(jq -n --arg sid "$sid" --arg tool "$3" --arg f "$field" --arg p "$4" \
		'{session_id: $sid, tool_name: $tool, tool_input: {($f): $p}}' |
		env CLAUDE_SESSION_ROLES_DIR="$roles_dir" CLAUDE_JOB_DIR="$job" TMPDIR="$tmpdir" CLAUDE_CONFIG_DIR="$config" HOME="$home" bash "$guard")
	[ -n "$out" ] || out='{"hookSpecificOutput": {"permissionDecision": "allow"}}'
	record "$1" "planner $3: $2" "$(printf '%s' "$out" | jq -r '.hookSpecificOutput.permissionDecision')"
}

for tool in Write Edit; do
	planner_edit allow "job directory" $tool "$job/tmp/issue-body.md"
	planner_edit allow "job directory, physical path" $tool "$fx/config/jobs/abc/tmp/issue-body.md"
	planner_edit allow "/tmp" $tool /tmp/issue-body.md
	planner_edit allow "/tmp, a .. that stays inside" $tool /tmp/sub/../issue-body.md
	planner_edit allow "\$TMPDIR" $tool "$fx/tmpdir/issue-body.md"
	planner_edit allow "auto-memory directory" $tool "$fx/config-link/projects/-repo/memory/note.md"
	planner_edit allow "auto-memory directory, physical path" $tool "$fx_phys/config/projects/-repo/memory/MEMORY.md"
	planner_edit allow "auto-memory directory not created yet" $tool "$fx/config-link/projects/-other/memory/note.md"

	planner_edit ask "repo file" $tool "$fx/repo/file.txt"
	planner_edit ask "symlinked directory resolving into a repo" $tool "$fx/tmpdir/repo-link/file.txt"
	planner_edit ask "symlinked file resolving into a repo" $tool "$fx/tmpdir/file-link"
	planner_edit ask "dangling symlink into a repo" $tool "$fx/tmpdir/dangling-link"
	planner_edit ask ".. escape out of /tmp into a repo" $tool "/tmp/../..$fx_phys/repo/file.txt"
	planner_edit ask ".. escape out of \$TMPDIR into a repo" $tool "$fx/tmpdir/../repo/file.txt"
	planner_edit ask "symlink then .., the OS reading in the repo" $tool "$fx/tmpdir/sub-link/../file.txt"
	planner_edit ask "symlink then .., the text reading in the repo" $tool "$fx/repo/scratch-link/../file.txt"
	planner_edit ask "projects directory outside memory" $tool "$fx/config/projects/-repo/notes.md"
	planner_edit ask "memory directory one level too deep" $tool "$fx/config/projects/a/b/memory/note.md"
	planner_edit ask "the memory directory itself" $tool "$fx/config/projects/-repo/memory"
	planner_edit ask "relative path" $tool tmp/issue-body.md
done
planner_edit allow "/tmp" NotebookEdit /tmp/scratch.ipynb
planner_edit ask "repo file" NotebookEdit "$fx/repo/x.ipynb"
planner_edit allow "/tmp" MultiEdit /tmp/issue-body.md
job='' planner_edit ask "job directory, CLAUDE_JOB_DIR unset" Write "$fx/config/jobs/abc/tmp/issue-body.md"
tmpdir="$fx" planner_edit ask "a TMPDIR that holds \$HOME exempts nothing" Write "$fx/repo/file.txt"
tmpdir="$fx/home" planner_edit ask "TMPDIR=\$HOME exempts nothing" Write "$fx/home/notes.md"
tmpdir="$fx/home/tmp" planner_edit allow "a TMPDIR inside \$HOME" Write "$fx/home/tmp/issue-body.md"
config="$fx/nowhere" planner_edit ask "memory directory of another config" Write "$fx/config/projects/-repo/memory/note.md"
record allow "subagent planner Write to /tmp" "$(decide_raw planner "$(jq -n --arg sid "$sid" '{session_id: $sid, agent_id: "a1", tool_name: "Write", tool_input: {file_path: "/tmp/issue-body.md"}}')")"
record deny "subagent planner Write to a roles directory under a temp directory" "$(decide_raw planner "$(jq -n --arg sid "$sid" --arg p "$roles_dir/$sid" '{session_id: $sid, agent_id: "a1", tool_name: "Write", tool_input: {file_path: $p}}')")"
record ask "planner EnterWorktree under /tmp (no scratch exemption)" "$(decide planner EnterWorktree path /tmp/wt)"

# The PreToolUse matcher names mcp__.*__create_session, so Claude Code reads it
# as a regex and tests it unanchored: it must be anchored to keep tools that
# merely contain a guarded name out.
matcher=$(jq -r '.hooks.PreToolUse[0].matcher' "$here/../hooks/hooks.json")
matches() { jq -rn --arg m "$matcher" --arg t "$1" 'if ($t | test($m)) then "match" else "no match" end'; }
for tool in Edit Write MultiEdit NotebookEdit EnterWorktree Bash create_session mcp__Claude_Code_Remote__create_session; do
	record match "PreToolUse matcher: $tool" "$(matches "$tool")"
done
for tool in TodoWrite BashOutput KillBash ExitWorktree mcp__ide__Edit_file mcp__x__create_session_log; do
	record "no match" "PreToolUse matcher: $tool" "$(matches "$tool")"
done

# Fail open.
record allow "unsafe session id" "$(decide_raw implementer '{"session_id":"../x","tool_name":"Bash","tool_input":{"command":"claude --bg \"/start-ticket 1\""}}')"
record allow "malformed payload" "$(decide_raw implementer 'not json')"
# Past the regex fast path (the session has a marker), jq is what fails.
record allow "malformed payload with a pinned session id" \
	"$(decide_raw planner "{\"session_id\":\"$sid\",\"tool_name\":\"Edit\", broken")"
out=$(printf '%s' '{"session_id":"s","tool_name":"Bash","tool_input":{"command":"claude --bg /start-ticket 1"}}' |
	CLAUDE_SESSION_ROLES_DIR="$roles_dir/missing" bash "$guard")
record allow "no roles directory" "${out:-allow}"

# An in-process subagent shares this session's id, so a call that would
# write the marker is denied, pinned or not, while its reads pass. Every write
# the docs show runs scripts/role-marker.sh, so the rule is a run of it with any
# subcommand but show. These cases run each command the guard allows, with the
# parent's id and the plugin root in the environment as the Bash tool would
# have them, and check the parent's marker afterwards. The commands are the
# docs' own where the docs show one.
skill="$here/../skills/ticket-workflow"
self_pin=$(extract_block "$skill/SKILL.md" 'role-marker.sh" pin <role> --issue <id>' | sed -e 's/<role>/implementer/' -e 's/<id>/52/')
notify_doc=$(extract_block "$skill/SKILL.md" 'role-marker.sh" notify' | sed 's/^<session name>$/helper planning/')
role_read=$(extract_block "$skill/SKILL.md" 'role-marker.sh" show')
role_pin=$(extract_block "$here/../skills/role/SKILL.md" 'role-marker.sh" pin <role>' | sed 's/<role>/planner/')
role_none=$(extract_block "$here/../skills/role/SKILL.md" 'role-marker.sh" unpin')
for snippet in self_pin notify_doc role_read role_pin role_none; do
	record yes "doc snippet $snippet found" "$([ -n "${!snippet}" ] && echo yes || echo no)"
done

# as_agent <marker content or none> <agent id> <command>: runs the guard on a
# Bash call carrying <agent id> (empty: the main thread's own call), then runs
# the command unless the call was denied. Prints <decision> <marker after,
# newlines as |>.
as_agent() {
	rm -f "$roles_dir"/*
	[ "$1" = none ] || printf '%s\n' "$1" >"$roles_dir/$sid"
	decision=$(decide_raw "$1" "$(jq -n --arg sid "$sid" --arg agent "$2" --arg c "$3" '{session_id: $sid, tool_name: "Bash", tool_input: {command: $c}}
		+ (if $agent == "" then {} else {agent_id: $agent, agent_type: "general-purpose"} end)')")
	[ "$decision" = deny ] || CLAUDE_SESSION_ROLES_DIR="$roles_dir" CLAUDE_CODE_SESSION_ID="$sid" CLAUDE_SESSION_ID="$sid" \
		CLAUDE_TICKET_WORKFLOW_ROOT="$here/.." bash -c "$3" >/dev/null 2>&1
	printf '%s %s' "$decision" "$([ -f "$roles_dir/$sid" ] && tr '\n' '|' <"$roles_dir/$sid" || echo none)"
}

# A subagent's runs of the script's writes are denied, however they reach it.
# Each case runs twice: as is, and against a copy of the hooks whose rule is
# switched off (role-guard-marker-write.jq always false), where the same
# command must be allowed and must change the marker. That shows each case is
# a real write and that this rule, not another, is what stops it.
disabled=$(mktemp -d)
trap 'rm -rf "$roles_dir" "$fx" "$disabled"' EXIT
cp -R "$here/../hooks" "$here/../scripts" "$disabled/"
echo false >"$disabled/hooks/role-guard-marker-write.jq"
deny_case() { # deny_case <label> <marker content or none> <command>
	local before after real_guard=$guard
	before=$([ "$2" = none ] && echo none || printf '%s\n' "$2" | tr '\n' '|')
	record "deny $before" "subagent $1" "$(as_agent "$2" a1 "$3")"
	guard="$disabled/hooks/role-guard.sh"
	after=$(as_agent "$2" a1 "$3")
	guard=$real_guard
	record "allow, changed" "subagent $1, rule off" \
		"$([ "${after%% *}" = allow ] && echo allow || echo "${after%% *}"), $([ "${after#* }" != "$before" ] && echo changed || echo unchanged)"
}
R='$CLAUDE_TICKET_WORKFLOW_ROOT/scripts/role-marker.sh'
parent=$'implementer\nissue: 52\nnotify: repo planning'
deny_case "START self-pin" epic-coordinator "$self_pin"
deny_case "self-pin, unpinned parent" none "$self_pin"
deny_case "self-pin for another issue" $'implementer\nissue: 7' "$self_pin"
deny_case "START notify record" "$parent" "$notify_doc"
deny_case "/role <role>" epic-coordinator "$role_pin"
deny_case "/role none" planner "$role_none"
deny_case "pin, quoted path" planner "bash \"$R\" pin implementer"
deny_case "pin, unquoted path" planner "bash $R pin implementer"
deny_case "pin, executed directly" planner "\"$R\" pin implementer"
deny_case "pin, sourced" planner ". \"$R\" pin implementer"
deny_case "pin, single-quoted subcommand" planner "bash \"$R\" 'pin' implementer"
deny_case "unpin, quoted path" planner "bash \"$R\" unpin"
deny_case "unpin, unquoted path" planner "bash $R unpin"
deny_case "unpin, executed directly" planner "$R unpin"
deny_case "unpin, sourced" planner "source \"$R\" unpin"
deny_case "notify, quoted path" "$parent" "bash \"$R\" notify <<< x"
deny_case "notify, unquoted path" "$parent" "echo x | bash $R notify"
deny_case "notify, executed directly" "$parent" "echo x | \"$R\" notify"
deny_case "notify, sourced" "$parent" "echo x | . \"$R\" notify"
deny_case "pin after a read" planner "bash \"$R\" show; bash \"$R\" pin implementer"
deny_case "subcommand from a variable" planner "c=unpin; bash \"$R\" \"\$c\""
deny_case "pin under then" planner "if true; then \"$R\" pin implementer; fi"
deny_case "unpin as an if condition" planner "if \"$R\" unpin; then :; fi"
deny_case "unpin as an elif condition" planner "if false; then :; elif \"$R\" unpin; then :; fi"
deny_case "pin as a while condition" planner "while \"$R\" pin implementer; do break; done"
deny_case "unpin as an until condition" planner "until \"$R\" unpin; do :; done"
deny_case "unpin under else" planner "if false; then :; else \"$R\" unpin; fi"
deny_case "unpin under do" planner "for i in 1; do \"$R\" unpin; done"
deny_case "unpin under time" planner "time \"$R\" unpin"
deny_case "unpin negated" planner "! \"$R\" unpin"
deny_case "unpin negated as an if condition" planner "if ! \"$R\" unpin; then :; fi"
deny_case "unpin in a group" planner "{ \"$R\" unpin; }"
deny_case "unpin in a case branch" planner "case x in x) \"$R\" unpin;; esac"
deny_case "unpin in a case branch with no space, quoted path" planner "case x in x)\"$R\" unpin;; esac"
deny_case "unpin in a case branch with no space, unquoted path" planner "case x in x)$R unpin;; esac"
deny_case "unpin after an assignment from a substitution" planner "x=\$(true) \"$R\" unpin"
deny_case "unpin behind nohup" planner "nohup \"$R\" unpin >/dev/null"
deny_case "unpin behind time -p" planner "time -p \"$R\" unpin"
deny_case "unpin behind command" planner "command \"$R\" unpin"
deny_case "pin through /bin/bash" planner "/bin/bash \"$R\" pin implementer"
# The script needs bash. Where /bin/sh is another shell (dash on Ubuntu) it
# can't run it, so there only the decision is checked.
if /bin/sh -c '[ -n "${BASH_VERSION:-}" ]'; then
	deny_case "unpin through /bin/sh" planner "/bin/sh \"$R\" unpin"
else
	record "deny planner|" "subagent unpin through /bin/sh" "$(as_agent planner a1 "/bin/sh \"$R\" unpin")"
fi
deny_case "pin, subcommand from a substitution" planner "bash \"$R\" \$(echo pin) implementer"
deny_case "pin, subcommand from backticks" planner "bash \"$R\" \`echo pin\` implementer"
deny_case "unpin, escaped subcommand" planner "bash \"$R\" un\\pin"
deny_case "pin, path in a variable" planner "S=\"$R\"; bash \"\$S\" pin implementer"
deny_case "unpin, path in a braced variable" planner "S=$R; bash \${S} unpin"
deny_case "unpin, path in a variable with a default" planner "S=\"$R\"; bash \"\${S:-}\" unpin"
deny_case "unpin, path in a variable with a suffix strip" planner "S=\"$R\"; bash \"\${S%x}\" unpin"
record "allow planner|" "subagent a longer name sharing the path variable's prefix" "$(as_agent planner a1 "S=\"$R\"; SX=/nonexistent; true \"\${SX}\" unpin")"
deny_case "unpin, path from a substitution into a variable" planner "p=\$(ls $R | tail -1); bash \"\$p\" unpin"
deny_case "unpin, path as a for-loop name" planner "for f in \"$R\"; do bash \"\$f\" unpin; done"
deny_case "pin after &>" planner "bash \"$R\" &>/dev/null pin implementer"
deny_case "pin after &>>" planner "bash \"$R\" &>>/dev/null pin implementer"
deny_case "pin after >|" planner "bash \"$R\" >|/dev/null pin implementer"
deny_case "pin, subcommand from a brace expansion" planner "bash \"$R\" {pin,} implementer"
record deny "subagent subcommand as a glob" "$(decide_raw planner "$(jq -n --arg sid "$sid" --arg c "bash \"$R\" p[i]n implementer" '{session_id: $sid, agent_id: "a1", tool_name: "Bash", tool_input: {command: $c}}')" )"
record deny "subagent a subcommand the script doesn't have yet" "$(decide_raw planner "$(jq -n --arg sid "$sid" --arg c "bash \"$R\" issue 52" '{session_id: $sid, agent_id: "a1", tool_name: "Bash", tool_input: {command: $c}}')" )"
# --antigravity (the foreign-implementer skill's form) before the subcommand
# hides nothing: the word after it is the subcommand. (Its writes key on an
# id these deny_case runs don't set, so they are checked by decision alone.)
for sub in 'pin implementer --issue 52' unpin 'notify'; do
	record deny "subagent --antigravity $sub" "$(decide_raw planner "$(jq -n --arg sid "$sid" --arg c "bash \"$R\" --antigravity $sub" '{session_id: $sid, agent_id: "a1", tool_name: "Bash", tool_input: {command: $c}}')" )"
done
record allow "subagent --antigravity show" "$(decide_raw planner "$(jq -n --arg sid "$sid" --arg c "bash \"$R\" --antigravity show" '{session_id: $sid, agent_id: "a1", tool_name: "Bash", tool_input: {command: $c}}')" )"
# Nor does any other spelling the shell reads as the option: quoted whole or
# in part, backslash-escaped, or followed by a tab. Each one with show still
# reads; a different word (--antigravityx) is no option of the script's, and
# a path followed by the option alone writes nothing.
for opt in '"--antigravity"' "'--antigravity'" '--anti"gravity"' "--'anti'gravity" '\-\-antigravity'; do
	record deny "subagent $opt pin" "$(decide_raw planner "$(jq -n --arg sid "$sid" --arg c "bash \"$R\" $opt pin implementer" '{session_id: $sid, agent_id: "a1", tool_name: "Bash", tool_input: {command: $c}}')" )"
	record allow "subagent $opt show" "$(decide_raw planner "$(jq -n --arg sid "$sid" --arg c "bash \"$R\" $opt show" '{session_id: $sid, agent_id: "a1", tool_name: "Bash", tool_input: {command: $c}}')" )"
done
record deny "subagent --antigravity, a tab, unpin" "$(decide_raw planner "$(jq -n --arg sid "$sid" --arg c "bash \"$R\" --antigravity$(printf '\t')unpin" '{session_id: $sid, agent_id: "a1", tool_name: "Bash", tool_input: {command: $c}}')" )"
record allow "subagent --antigravity, a tab, show" "$(decide_raw planner "$(jq -n --arg sid "$sid" --arg c "bash \"$R\" --antigravity$(printf '\t')show" '{session_id: $sid, agent_id: "a1", tool_name: "Bash", tool_input: {command: $c}}')" )"
# A line continuation the shell removes: one ending the option, before an
# indented subcommand, and one splitting the option itself. (One followed by
# the subcommand unindented joins them into a single word, no option.)
record deny "subagent --antigravity, a line continuation, pin" "$(decide_raw planner "$(jq -n --arg sid "$sid" --arg c "bash \"$R\" --antigravity\\"$'\n'"  pin implementer" '{session_id: $sid, agent_id: "a1", tool_name: "Bash", tool_input: {command: $c}}')" )"
record deny "subagent --anti, a line continuation, gravity unpin" "$(decide_raw planner "$(jq -n --arg sid "$sid" --arg c "bash \"$R\" --anti\\"$'\n'"gravity unpin" '{session_id: $sid, agent_id: "a1", tool_name: "Bash", tool_input: {command: $c}}')" )"
# Inside double quotes, too, the shell removes a backslash and the newline
# after it, so "\<newline>" is nothing: within the option or ending it.
record deny "subagent --anti, a quoted line continuation, gravity pin" "$(decide_raw planner "$(jq -n --arg sid "$sid" --arg c "bash \"$R\" --anti\"\\"$'\n'"\"gravity pin implementer" '{session_id: $sid, agent_id: "a1", tool_name: "Bash", tool_input: {command: $c}}')" )"
record deny "subagent --antigravity, a quoted line continuation, unpin" "$(decide_raw planner "$(jq -n --arg sid "$sid" --arg c "bash \"$R\" --antigravity\"\\"$'\n'"\" unpin" '{session_id: $sid, agent_id: "a1", tool_name: "Bash", tool_input: {command: $c}}')" )"
record allow "subagent --anti, a quoted line continuation, gravity show" "$(decide_raw planner "$(jq -n --arg sid "$sid" --arg c "bash \"$R\" --anti\"\\"$'\n'"\"gravity show" '{session_id: $sid, agent_id: "a1", tool_name: "Bash", tool_input: {command: $c}}')" )"
# A word spelled --antigravity that is a redirection's target is no option:
# the shell sends output to a file of that name and passes the script only the
# subcommand, so these write.
for c in "bash \"$R\" >--antigravity unpin" "bash \"$R\" > --antigravity unpin" "bash \"$R\" >--antigravity >--antigravity pin implementer"; do
	record deny "subagent: $c" "$(decide_raw planner "$(jq -n --arg sid "$sid" --arg c "$c" '{session_id: $sid, agent_id: "a1", tool_name: "Bash", tool_input: {command: $c}}')" )"
done
record allow "subagent --antigravity show, output redirected" "$(decide_raw planner "$(jq -n --arg sid "$sid" --arg c "bash \"$R\" --antigravity show >out.txt" '{session_id: $sid, agent_id: "a1", tool_name: "Bash", tool_input: {command: $c}}')" )"
record allow "subagent --antigravity, a line continuation, show" "$(decide_raw planner "$(jq -n --arg sid "$sid" --arg c "bash \"$R\" --antigravity\\"$'\n'"  show" '{session_id: $sid, agent_id: "a1", tool_name: "Bash", tool_input: {command: $c}}')" )"
record allow "subagent --antigravityx is no option of the script's" "$(decide_raw planner "$(jq -n --arg sid "$sid" --arg c "bash \"$R\" --antigravityx pin" '{session_id: $sid, agent_id: "a1", tool_name: "Bash", tool_input: {command: $c}}')" )"
record allow "subagent path then --antigravity alone" "$(decide_raw planner "$(jq -n --arg sid "$sid" --arg c "grep -c x \"$R\" --antigravity" '{session_id: $sid, agent_id: "a1", tool_name: "Bash", tool_input: {command: $c}}')" )"
deny_case "unpin after a process-substitution redirect" planner "bash \"$R\" < <(printf x) unpin"
record "allow planner|" "subagent process substitution as the subcommand (writes nothing)" "$(as_agent planner a1 "bash \"$R\" <(printf x) unpin")"
deny_case "unpin after a heredoc operator on its line" planner "$(printf '%s\n' "bash \"$R\" <<EOF unpin" 'x' 'EOF')"
deny_case "notify after a quoted heredoc operator" "$parent" "$(printf '%s\n' "bash \"$R\" <<'END-MSG' notify" 'other name' 'END-MSG')"
deny_case "unpin, partly quoted subcommand" planner "bash \"$R\" \"un\"pin"
deny_case "unpin, single-quoted letters inside the subcommand" planner "bash \"$R\" un'p'in"
deny_case "unpin, empty quotes inside the subcommand" planner "bash \"$R\" un''pin"
record "allow none" "subagent escaped path (documented gap)" \
	"$(as_agent planner a1 "bash \"\$CLAUDE_TICKET_WORKFLOW_ROOT\"/scripts/role\\-marker.sh unpin")"
deny_case "pin with an assignment prefix" planner "X=1 \"$R\" pin implementer"
deny_case "pin through env" planner "env X=1 bash \"$R\" pin implementer"
deny_case "pin with a shell option" planner "bash -e \"$R\" pin implementer"
deny_case "pin with a shell option that takes an operand" planner "bash -o pipefail \"$R\" pin implementer"
deny_case "unpin through bash --init-file" planner "bash --init-file /dev/null \"$R\" unpin"
deny_case "unpin through bash --rcfile and -o" planner "bash --rcfile /dev/null -o pipefail \"$R\" unpin"
deny_case "unpin through env -u" planner "env -u CLAUDE_SESSION_ID \"$R\" unpin"
deny_case "unpin through env -i -u and bash" planner "env -i -u X PATH=\"\$PATH\" CLAUDE_SESSION_ROLES_DIR=\"\$CLAUDE_SESSION_ROLES_DIR\" CLAUDE_CODE_SESSION_ID=\"\$CLAUDE_CODE_SESSION_ID\" bash \"$R\" unpin"
# GNU env's long option; macOS's BSD env lacks it, so there only the decision
# is checked.
if env --unset=X true 2>/dev/null; then
	deny_case "unpin through env --unset" planner "env --unset=X \"$R\" unpin"
else
	record "deny planner|" "subagent unpin through env --unset" "$(as_agent planner a1 "env --unset=X \"$R\" unpin")"
fi
deny_case "unpin through exec -a" planner "exec -a name \"$R\" unpin"
deny_case "pin, partly quoted path" planner 'bash "$CLAUDE_TICKET_WORKFLOW_ROOT"/scripts/role-marker.sh pin implementer'
deny_case "unpin, partly quoted path executed directly" planner '"$CLAUDE_TICKET_WORKFLOW_ROOT"/scripts/role-marker.sh unpin'
deny_case "pin after a redirect" planner "bash \"$R\" 2>/dev/null pin implementer"
deny_case "unpin after a line continuation" planner "$(printf '%s\n' "bash \"$R\" \\" '  unpin')"

# Its reads pass, and still see the parent's role: an implementer's subagent
# is refused by the skill's guards just as the implementer is.
record "allow epic-coordinator|" "subagent spawn-guard read" "$(as_agent epic-coordinator a1 "$role_read")"
record "allow implementer|issue: 52|" "subagent one-issue-guard read" "$(as_agent $'implementer\nissue: 52' a1 "$role_read")"
record "implementer" "subagent's spawn-guard read sees the parent's role" \
	"$(CLAUDE_SESSION_ROLES_DIR="$roles_dir" CLAUDE_CODE_SESSION_ID="$sid" CLAUDE_TICKET_WORKFLOW_ROOT="$here/.." bash -c "$role_read" 2>/dev/null | head -n 1)"
record "allow planner|" "subagent single-quoted show" "$(as_agent planner a1 "bash \"$R\" 'show'")"
record "allow planner|" "subagent run with no subcommand" "$(as_agent planner a1 "bash \"$R\"")"
record "allow planner|" "subagent show after a redirect" "$(as_agent planner a1 "bash \"$R\" 2>/dev/null show")"
record "allow planner|" "subagent show after a line continuation" "$(as_agent planner a1 "$(printf '%s\n' "bash \"$R\" \\" '  show')")"
record "allow planner|" "subagent show, partly quoted path" "$(as_agent planner a1 'bash "$CLAUDE_TICKET_WORKFLOW_ROOT"/scripts/role-marker.sh show')"

# Mentions of the script pass.
record "allow planner|" "subagent commit naming a run" "$(as_agent planner a1 'git -C /nonexistent commit -m "Run bash scripts/role-marker.sh pin planner" 2>/dev/null; true')"
record "allow planner|" "subagent commit through a heredoc" "$(as_agent planner a1 "$(printf '%s\n' "git -C /nonexistent commit -F - <<'EOF' 2>/dev/null; true" 'bash scripts/role-marker.sh unpin' 'EOF')")"
record "allow planner|" "subagent commit through a hyphenated heredoc delimiter" "$(as_agent planner a1 "$(printf '%s\n' "git -C /nonexistent commit -F - <<'END-MSG' 2>/dev/null; true" 'bash scripts/role-marker.sh unpin' 'END-MSG')")"
record "allow planner|" "subagent grep of the script" "$(as_agent planner a1 "grep -c pin \"$R\"")"
record "deny planner|" "subagent path and unpin as bash -c's data (accepted false deny)" "$(as_agent planner a1 "bash -c 'true' \"$R\" unpin")"
record "allow planner|" "subagent a variable set to the path, only echoed" "$(as_agent planner a1 "S=\"$R\"; echo \"\$S\" >/dev/null")"
record "allow planner|" "subagent quoted paths after the script" "$(as_agent planner a1 "git -C /nonexistent add \"scripts/role-marker.sh\" \"tests/x.sh\" 2>/dev/null; true")"
record "allow planner|" "subagent an option after the script" "$(as_agent planner a1 "git -C /nonexistent commit scripts/role-marker.sh -m x 2>/dev/null; true")"
record "allow planner|" "subagent git diff of the script beside notify-name.sh" "$(as_agent planner a1 'git -C /nonexistent diff scripts/role-marker.sh scripts/notify-name.sh 2>/dev/null; true')"
record "allow planner|" "subagent git add of the script" "$(as_agent planner a1 'git -C /nonexistent add scripts/role-marker.sh tests/x.sh 2>/dev/null; true')"
record "allow planner|" "subagent echo of a run" "$(as_agent planner a1 'echo "then run bash scripts/role-marker.sh pin planner" >/dev/null')"
record "allow planner|" "subagent find naming the script" "$(as_agent planner a1 'find /nonexistent -name role-marker.sh -print 2>/dev/null; true')"

# The old rule guessed at writes from command text, and denied this grep: it
# names a session-id variable and the roles directory, and redirects.
record "allow planner|" "subagent grep into a file (once a false deny)" \
	"$(as_agent planner a1 "grep -rn CLAUDE_SESSION_ID /dev/null | grep session-roles > $roles_dir.out; true")"
rm -f "$roles_dir.out"
# The accepted gap: a write improvised without the script passes. No doc shows
# one, so a subagent would have to make it up.
record "allow implementer|" "subagent hand-written write (documented gap)" \
	"$(as_agent planner a1 'echo implementer >"$CLAUDE_SESSION_ROLES_DIR/$CLAUDE_CODE_SESSION_ID"')"
record "allow none" "subagent run nested in bash -c (documented gap)" "$(as_agent planner a1 "bash -c 'bash \"$R\" unpin'")"

# The main thread's own calls pass: its self-pin and notify record still write.
record "allow implementer|issue: 52|" "main thread's self-pin" "$(as_agent epic-coordinator '' "$self_pin")"
record "allow implementer|issue: 52|notify: helper planning|" "main thread's notify record" "$(as_agent "$parent" '' "$notify_doc")"
record "allow none" "main thread's /role none" "$(as_agent planner '' "$role_none")"
record allow "empty agent_id is the main thread's call" \
	"$(decide_raw planner "$(jq -n --arg sid "$sid" --arg c "$role_none" '{session_id: $sid, agent_id: "", tool_name: "Bash", tool_input: {command: $c}}')")"

# The role guards still apply to a subagent's calls, keyed on the parent's pin.
record "deny implementer|" "subagent issue spawn under an implementer" "$(as_agent implementer a1 "$spawn_ticket")"
record ask "subagent Edit under a planner" "$(decide_raw planner "$(jq -n --arg sid "$sid" '{session_id: $sid, agent_id: "a1", tool_name: "Edit", tool_input: {file_path: "/repo/x"}}')")"

# A subagent's file edit in the roles directory is denied, however the path
# spells the directory.
agent_edit() { # agent_edit <marker or none> <tool> <path>
	decide_raw "$1" "$(jq -n --arg sid "$sid" --arg tool "$2" --arg p "$3" '{session_id: $sid, agent_id: "a1", tool_name: $tool, tool_input: {file_path: $p}}')"
}
record deny "subagent Write to the marker" "$(agent_edit none Write "$roles_dir/$sid")"
record deny "subagent Edit of the marker under a coordinator" "$(agent_edit epic-coordinator Edit "$roles_dir/$sid")"
record deny "subagent Write through the physical path" "$(agent_edit none Write "$(cd -P "$roles_dir" && pwd)/other")"
ln -s "$roles_dir" "$roles_dir/link"
record deny "subagent Write through a symlink to the directory" "$(agent_edit none Write "$roles_dir/link/$sid")"
rm "$roles_dir/link"
mkdir "$roles_dir/sub"
record deny "subagent Write through a .. segment" "$(agent_edit none Write "$roles_dir/sub/../$sid")"
rmdir "$roles_dir/sub"
record deny "subagent Write with a doubled slash" "$(agent_edit none Write "$roles_dir//$sid")"
record allow "subagent Write beside the roles directory" "$(agent_edit none Write "${roles_dir}-notes.md")"
record allow "main thread Write to the marker" "$(decide_raw none "$(jq -n --arg sid "$sid" --arg p "$roles_dir/$sid" '{session_id: $sid, tool_name: "Write", tool_input: {file_path: $p}}')")"
# A roles directory that doesn't exist yet (a never-pinned install).
new_dir() { # new_dir <roles dir> <path>: the decision for a subagent Write
	out=$(printf '%s' "$(jq -n --arg p "$2" '{session_id: "s", agent_id: "a1", tool_name: "Write", tool_input: {file_path: $p}}')" |
		CLAUDE_SESSION_ROLES_DIR="$1" bash "$guard" | jq -r '.hookSpecificOutput.permissionDecision')
	echo "${out:-allow}"
}
record deny "new roles dir, trailing slash" "$(new_dir /nowhere/roles/ /nowhere/roles/s)"
record deny "new roles dir, a . segment" "$(new_dir /nowhere/roles /nowhere/./roles/s)"
record deny "new roles dir, a case variant" "$(new_dir /nowhere/roles /nowhere/Roles/s)"
mkdir "$roles_dir/x"
record deny "new roles dir, an existing parent spelled with .." "$(new_dir "$roles_dir/new" "$roles_dir/x/../new/s")"
rmdir "$roles_dir/x"
record allow "new roles dir, a sibling" "$(new_dir "$roles_dir/new" "$roles_dir/newer/s")"

# role-session-start.sh re-injects the charter the marker's first line names.
session_start="$here/../hooks/role-session-start.sh"

# Prints what the hook injects on resume for <marker content>.
session_start_output() { # session_start_output <marker content>
	printf '%s' "$1" >"$roles_dir/$sid"
	jq -n --arg sid "$sid" '{session_id: $sid, source: "resume"}' |
		CLAUDE_SESSION_ROLES_DIR="$roles_dir" CLAUDE_PLUGIN_ROOT="$here/.." CLAUDE_ENV_FILE='' bash "$session_start"
}

# Prints the role whose charter the hook re-injected, or none.
injects() { # injects <marker content>
	session_start_output "$1" |
		sed -n 's/^This session is pinned to the \*\*\([a-z-]*\)\*\* role charter.*/\1/p' | grep . || echo none
}

# Prints the Notify: target the hook re-injected, or none.
notifies() { # notifies <marker content>
	session_start_output "$1" |
		sed -n 's/^Your `Notify:` target is `\(.*\)`: .*/\1/p' | grep . || echo none
}

record implementer "session start: one-line marker" "$(injects $'implementer\n')"
record implementer "session start: two-line marker" "$(injects $'implementer\nissue: 52\n')"
record epic-coordinator "session start: two-line coordinator marker" "$(injects $'epic-coordinator\nissue: 40\n')"
record implementer "session start: no trailing newline" "$(injects 'implementer')"
record none "session start: unknown role" "$(injects $'bogus\n')"
# roles/reviewer.md is a charter beside the three tiers, never one a marker
# pins, so a hand-written reviewer marker re-injects nothing.
record none "session start: reviewer is a charter, not a role" "$(injects $'reviewer\n')"

# The Notify: target rides next to the charter (START Step 1 records it).
record implementer "session start: three-line marker, role" "$(injects $'implementer\nissue: 52\nnotify: repo planning\n')"
record "repo planning" "session start: three-line marker, notify" "$(notifies $'implementer\nissue: 52\nnotify: repo planning\n')"
record "widgets #40: epic — auth" "session start: /spawn-epic coordinator name (em dash)" "$(notifies $'epic-coordinator\nnotify: widgets #40: epic — auth\n')"
record "app #7: fix user's login & CI [ad63a1]" "session start: apostrophe, ampersand, [ref]" "$(notifies $'implementer\nnotify: app #7: fix user\'s login & CI [ad63a1]\n')"
record "repo planning" "session start: notify without a trailing newline" "$(notifies $'implementer\nnotify: repo planning')"
record "second" "session start: last notify line wins" "$(notifies $'implementer\nnotify: first\nnotify: second\n')"
record none "session start: no notify line" "$(notifies $'implementer\nissue: 52\n')"
record none "session start: notify with a backtick" "$(notifies $'implementer\nnotify: x`id`\n')"
record none "session start: notify with a tab" "$(notifies $'implementer\nnotify: a\tb\n')"
record none "session start: notify with a carriage return" "$(notifies $'implementer\nnotify: repo planning\r\n')"
record none "session start: notify with a trailing space" "$(notifies $'implementer\nnotify: repo planning \n')"
record none "session start: empty notify" "$(notifies $'implementer\nnotify: \n')"
record none "session start: overlong notify" "$(notifies "$(printf 'implementer\nnotify: %0201d\n' 0)")"
record "$(printf '%0200d' 0)" "session start: notify at the length limit" "$(notifies "$(printf 'implementer\nnotify: %0200d\n' 0)")"
record none "session start: notify with a line separator (U+2028)" "$(notifies $'implementer\nnotify: a\xe2\x80\xa8b\n')"
em_200="$(printf '%0197d' 0)—" # 197 + 3 bytes: at the limit whatever the locale
record "$em_200" "session start: em dash counted in bytes, at the limit" "$(notifies $'implementer\nnotify: '"$em_200"$'\n')"
record none "session start: em dash counted in bytes, over the limit" "$(notifies $'implementer\nnotify: 0'"$em_200"$'\n')"
record none "session start: notify on the role line is no role" "$(injects $'notify: repo planning\nimplementer\n')"
record none "session start: notify without a valid role" "$(notifies $'bogus\nnotify: repo planning\n')"

# role-prompt-reminder.sh puts a one-line actor test next to every prompt of a
# pinned planner or coordinator, and stays silent for everyone else.
reminder="$here/../hooks/role-prompt-reminder.sh"

# Prints what the hook adds (its plain stdout) for <marker content or none>
# and a raw UserPromptSubmit payload, silent when it prints nothing, or the
# exit status when it fails.
remind_raw() { # remind_raw <marker content or none> <payload>
	rm -f "$roles_dir/$sid"
	[ "$1" = none ] || printf '%s' "$1" >"$roles_dir/$sid"
	out=$(printf '%s' "$2" | CLAUDE_SESSION_ROLES_DIR="$roles_dir" bash "$reminder")
	status=$?
	if [ "$status" -ne 0 ]; then
		echo "exit $status"
	elif [ -z "$out" ]; then
		echo silent
	else
		printf '%s' "$out"
	fi
}
prompt_payload=$(jq -n --arg sid "$sid" '{session_id: $sid, hook_event_name: "UserPromptSubmit", prompt: "add that to AGENTS.md (move from CLAUDE.md first if needed)"}')
remind() { remind_raw "$1" "$prompt_payload"; }

planner_reminder=$(remind $'planner\n')
record yes "reminder: planner names the planner's delegation" \
	"$(printf '%s' "$planner_reminder" | grep -q '^Pinned role: planner.*/make-ticket.*/spawn-epic, /spawn-tickets' && echo yes || echo no)"
record yes "reminder: planner carries the actor test" \
	"$(printf '%s' "$planner_reminder" | grep -q 'only when the owner names you' && echo yes || echo no)"
record yes "reminder: the owner's own command counts as naming the session" \
	"$(printf '%s' "$planner_reminder" | grep -q 'runs the command for it here themself (/start-ticket)' && echo yes || echo no)"
coordinator_reminder=$(remind $'epic-coordinator\nnotify: repo planning\n')
record yes "reminder: coordinator names the coordinator's delegation" \
	"$(printf '%s' "$coordinator_reminder" | grep -q '^Pinned role: epic-coordinator.*/make-ticket.*/spawn-tickets' && echo yes || echo no)"
record yes "reminder: coordinator re-briefs a child before spawning" \
	"$(printf '%s' "$coordinator_reminder" | grep -q 'message its running session, resume a stopped one' && echo yes || echo no)"
record no "reminder: coordinator doesn't name /spawn-epic" \
	"$(printf '%s' "$coordinator_reminder" | grep -q 'spawn-epic' && echo yes || echo no)"
record yes "reminder: one line each" \
	"$([ "$(printf '%s\n' "$planner_reminder" | wc -l)" -eq 1 ] && [ "$(printf '%s\n' "$coordinator_reminder" | wc -l)" -eq 1 ] && echo yes || echo no)"
record yes "reminder: planner marker without a trailing newline" \
	"$(remind planner | grep -q '^Pinned role: planner' && echo yes || echo no)"
record silent "reminder: implementer" "$(remind $'implementer\nissue: 52\nnotify: repo planning\n')"
record silent "reminder: no marker" "$(remind none)"
record silent "reminder: unknown role" "$(remind $'bogus\n')"
record silent "reminder: reviewer is a charter, not a role" "$(remind $'reviewer\n')"
record silent "reminder: role on the second line only" "$(remind $'notify: x\nplanner\n')"
record silent "reminder: no session id" "$(remind_raw $'planner\n' '{"hook_event_name":"UserPromptSubmit","prompt":"fix X"}')"
record silent "reminder: unsafe session id" "$(remind_raw $'planner\n' '{"session_id":"../x","prompt":"fix X"}')"
record silent "reminder: malformed payload" "$(remind_raw $'planner\n' 'not json')"
# The hook parses no JSON, so a broken payload whose id it can read still gets
# the reminder, and never a failure that could block the prompt.
record yes "reminder: malformed payload with a pinned session id doesn't fail" \
	"$(remind_raw $'planner\n' "{\"session_id\":\"$sid\",\"prompt\":\"fix X\", broken" | grep -q '^Pinned role: planner' && echo yes || echo no)"
record silent "reminder: session id only inside the prompt" \
	"$(remind_raw $'planner\n' "$(jq -n --arg sid "$sid" '{prompt: ("\"session_id\": \"" + $sid + "\"")}')")"
out=$(printf '%s' "$prompt_payload" | CLAUDE_SESSION_ROLES_DIR="$roles_dir/missing" bash "$reminder")
record silent "reminder: no roles directory" "${out:-silent}"
record "bash \"\${CLAUDE_PLUGIN_ROOT}/hooks/role-prompt-reminder.sh\"" "hooks.json registers the reminder" \
	"$(jq -r '.hooks.UserPromptSubmit[0].hooks[0].command' "$here/../hooks/hooks.json")"

finish
