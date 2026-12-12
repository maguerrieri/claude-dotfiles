#!/usr/bin/env bash
# Tests for scripts/text-value.sh, the check a number, a Jira key or a login
# taken from fetched text passes before the skill puts it into a shell command
# (START Step 2's *Values from text*): the values each kind lets through, the
# ones it refuses, how it reads stdin and its one argument, and the heredoc the
# docs show, run as written under bash and zsh with hostile values, to show
# none of them runs. Then the docs: no doc hands the script a value but in a
# quoted heredoc, the sites #409 moved off fetched text read the API field or
# the author they now read, and every local launch the skills show passes its
# name and prompt only through quoted heredocs. The same shape as
# test-branch-name.sh, and the case names describe a hostile value's shape
# rather than spell it. The script runs under the bash running this file, so
# `/bin/bash tests/test-text-value.sh` checks it under macOS's bash 3.2.
#
#   bash plugins/ticket-workflow/tests/test-text-value.sh
set -u

here=$(cd "$(dirname "$0")" && pwd)
plugin=$(cd "$here/.." && pwd)
script="$plugin/scripts/text-value.sh"
skill="$plugin/skills/ticket-workflow"
spawn_skill="$plugin/../spawn/skills/spawn"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
. "$here/lib.sh"

# The exit status of the script given <input> exactly (printf %s), from a
# directory that isn't a git repo, under a UTF-8 locale where there is one, so
# the C-locale match is what keeps non-ASCII digits and letters out.
utf8=$(locale -a 2>/dev/null | grep -i -m1 -E '^(en_US|C)\.utf-?8$')
check() { # check <input> [args...]
	local input=$1
	shift
	(cd "$tmp" && printf '%s' "$input" | LC_ALL=${utf8:-C} "$BASH" "$script" "$@" >"$tmp/out" 2>"$tmp/err")
	echo $?
}

# --- number ------------------------------------------------------------------
for v in 1 7 42 409 2147483648 5285530608 9999999999999999; do
	record 0 "number: accepts $v" "$(check "$v"$'\n' number)"
done
record 0 'number: accepts a value with no trailing newline' "$(check 42 number)"
record '' 'prints nothing on success' "$(check 42 number >/dev/null; cat "$tmp/out")"
record 1 'number: refuses zero' "$(check $'0\n' number)"
record 1 'number: refuses a leading zero' "$(check $'042\n' number)"
record 1 'number: refuses a hash sign before it' "$(check $'#42\n' number)"
record 1 'number: refuses a sign' "$(check $'-42\n' number)"
record 1 'number: refuses a plus sign' "$(check $'+42\n' number)"
record 1 'number: refuses 17 digits' "$(check $'12345678901234567\n' number)"
record 1 'number: refuses a decimal point' "$(check $'4.2\n' number)"
record 1 'number: refuses hex' "$(check $'0x2a\n' number)"
record 1 'number: refuses a letter after it' "$(check $'42a\n' number)"
grep -q 'not starting with 0' "$tmp/err" && got=yes || got=no
record yes 'number: says why' "$got"
record 1 'number: refuses a command separator after it' "$(check $'42; touch pwned\n' number)"
record 1 'number: refuses an and-list after it' "$(check $'42 && touch pwned\n' number)"
record 1 'number: refuses a pipe after it' "$(check $'42|touch pwned\n' number)"
record 1 'number: refuses a command substitution' "$(check '$(touch pwned)'$'\n' number)"
record 1 'number: refuses a backtick substitution' "$(check '`touch pwned`'$'\n' number)"
record 1 'number: refuses a quote breakout' "$(check $'42"; touch pwned; "\n' number)"
record 1 'number: refuses a space inside' "$(check $'4 2\n' number)"
record 1 'number: refuses a glob' "$(check $'4*\n' number)"
record 1 'number: refuses Arabic-Indic digits' "$(check $'\xd9\xa4\xd9\xa2\n' number)"
record 1 'number: refuses fullwidth digits' "$(check $'\xef\xbc\x94\xef\xbc\x92\n' number)"

# --- jira-key ----------------------------------------------------------------
for v in ABC-12 WEB-1024 abc-12 A1-7 Ab2C-0; do
	record 0 "jira-key: accepts $v" "$(check "$v"$'\n' jira-key)"
done
record 1 'jira-key: refuses a bare number' "$(check $'12\n' jira-key)"
record 1 'jira-key: refuses a one-letter project' "$(check $'A-12\n' jira-key)"
record 1 'jira-key: refuses a project starting with a digit' "$(check $'1AB-12\n' jira-key)"
record 1 'jira-key: refuses no number' "$(check $'ABC-\n' jira-key)"
record 1 'jira-key: refuses an underscore' "$(check $'AB_C-12\n' jira-key)"
record 1 'jira-key: refuses a command separator after it' "$(check $'ABC-12; touch pwned\n' jira-key)"
record 1 'jira-key: refuses a command substitution inside' "$(check 'ABC-$(touch pwned)'$'\n' jira-key)"
record 1 'jira-key: refuses a non-ASCII letter' "$(check $'\xc3\x89BC-12\n' jira-key)"
grep -q 'a Jira key' "$tmp/err" && got=yes || got=no
record yes 'jira-key: says why' "$got"

# --- login -------------------------------------------------------------------
for v in octocat a A1 sprue-works-bot owner-x 0day "$(printf 'a%.0s' $(seq 39))"; do
	record 0 "login: accepts a ${#v}-character login" "$(check "$v"$'\n' login)"
done
record 1 'login: refuses 40 characters' "$(check "$(printf 'a%.0s' $(seq 40))"$'\n' login)"
record 1 'login: refuses a leading dash' "$(check $'-octocat\n' login)"
record 1 'login: refuses an at sign' "$(check $'@octocat\n' login)"
record 1 "login: refuses an app's bracketed suffix" "$(check $'octocat[bot]\n' login)"
record 1 'login: refuses an underscore' "$(check $'octo_cat\n' login)"
record 1 'login: refuses a dot' "$(check $'octo.cat\n' login)"
record 1 'login: refuses a slash' "$(check $'octo/cat\n' login)"
record 1 'login: refuses a command separator after it' "$(check $'octocat; touch pwned\n' login)"
record 1 'login: refuses a command substitution' "$(check '$(touch pwned)'$'\n' login)"
record 1 'login: refuses a quote breakout' "$(check $'octocat\x27; touch pwned; \x27\n' login)"
record 1 'login: refuses a non-ASCII letter' "$(check $'oct\xc3\xb3cat\n' login)"
grep -q 'a GitHub login' "$tmp/err" && got=yes || got=no
record yes 'login: says why' "$got"

# --- every kind: blank, more than one line, the value never echoed ------------
for kind in number jira-key login; do
	case $kind in number) good=42 ;; jira-key) good=ABC-12 ;; login) good=octocat ;; esac
	record 1 "$kind: refuses empty input" "$(check '' "$kind")"
	record 1 "$kind: refuses a blank line" "$(check $'\n' "$kind")"
	record 1 "$kind: refuses a second line" "$(check "$good"$'\nrm -rf ~\n' "$kind")"
	record 1 "$kind: refuses two newlines at the end" "$(check "$good"$'\n\n' "$kind")"
	record 1 "$kind: refuses a CR" "$(check "$good"$'\r\n' "$kind")"
	record 1 "$kind: refuses a NUL" "$(cd "$tmp" && printf '%s\000x\n' "$good" | "$BASH" "$script" "$kind" 2>/dev/null; echo $?)"
	record 1 "$kind: refuses a trailing space" "$(check "$good "$'\n' "$kind")"
	record 1 "$kind: refuses a leading space" "$(check " $good"$'\n' "$kind")"
	check "$good; touch pwned"$'\n' "$kind" >/dev/null
	grep -q 'pwned' "$tmp/err" && got=yes || got=no
	record no "$kind: does not echo the value" "$got"
done

# --- usage: the one argument is the kind, never the value ---------------------
record 2 'refuses no kind' "$(check $'42\n')"
record 2 'refuses an unknown kind' "$(check $'42\n' sha)"
record 2 'refuses the value as the argument' "$(check '' 42)"
record 2 'refuses a second argument' "$(check $'42\n' number 42)"
record 2 'refuses an option before the kind' "$(check $'42\n' -- number)"
grep -q 'usage' "$tmp/err" && got=yes || got=no
record yes 'says how to call it' "$got"

# --- the heredoc SKILL.md shows, run as written --------------------------------
# Only <kind> and <value> replaced, under bash, and zsh where it's installed
# (the Bash tool runs zsh): a hostile value is refused and nothing in it runs.
block=$(extract_block "$skill/SKILL.md" 'scripts/text-value.sh" <kind> <<')
[ -n "$block" ] && got=yes || got=no
record yes 'SKILL.md shows the heredoc' "$got"
shells=(bash)
command -v zsh >/dev/null 2>&1 && shells+=(zsh)
run_block() { # run_block <shell> <kind> <value>: the snippet's exit status
	local snippet
	# Through the environment, not awk -v, which would apply backslash escapes.
	snippet=$(printf '%s\n' "$block" | KIND=$2 VALUE=$3 awk '
		$0 == "<value>" { print ENVIRON["VALUE"]; next }
		{ gsub(/<kind>/, ENVIRON["KIND"]); print }')
	(cd "$tmp" && CLAUDE_TICKET_WORKFLOW_ROOT=$plugin "$1" -c "$snippet" >/dev/null 2>&1)
	echo $?
}
hostile_shapes=(
	'a separator, then a command|42; touch pwned'
	'an and-list|42 && touch pwned'
	'a command substitution|$(touch pwned)'
	'a backtick substitution|`touch pwned`'
	"a single-quote breakout|42'; touch pwned; '"
	'a double-quote breakout|42"; touch pwned; "'
	'a pipe|42 | touch pwned'
	'an escaped substitution|42\$(touch pwned)'
)
for sh in "${shells[@]}"; do
	record 0 "the snippet passes a number ($sh)" "$(run_block "$sh" number 409)"
	record 0 "the snippet passes a login ($sh)" "$(run_block "$sh" login octocat)"
	for entry in "${hostile_shapes[@]}"; do
		shape=${entry%%|*}
		value=${entry#*|}
		for kind in number login; do
			rm -f "$tmp/pwned"
			record 1 "the snippet refuses $shape as a $kind ($sh)" "$(run_block "$sh" "$kind" "$value")"
			[ -e "$tmp/pwned" ] && got=ran || got='did not run'
			record 'did not run' "nothing in $shape runs as a $kind ($sh)" "$got"
		done
	done
done
grep -qF 'A value with a line break in it, or one the step can'"'"'t cut' "$skill/SKILL.md" && got=yes || got=no
record yes 'SKILL.md says a value with a line break is never pasted' "$got"

# --- the docs ----------------------------------------------------------------
# Every command form of the script in the skills (its name followed by a
# closing quote, a space or the end of the line) gives it a kind and then a
# quoted heredoc, never the value as an argument or a here-string.
bad=$(grep -rnE "text-value\.sh[\"']?( |\$)" "$plugin/skills" --include='*.md' |
	grep -vE "text-value\.sh[\"']? (number|jira-key|login|<kind>) <<'" || true)
record '' 'no doc passes the value but in a quoted heredoc' "$bad"
uses=$(grep -rhoE "text-value\.sh\" (number|jira-key|login|<kind>) <<'" "$plugin/skills" --include='*.md' | wc -l | tr -d ' ')
[ "$uses" -ge 2 ] && got=yes || got=no
record yes 'a phase runs it with a kind and a heredoc' "$got"
# The patterns live in the script; the docs state them in words.
count=$(grep -rhoF '[1-9][0-9]{0,15}' "$skill" --include='*.md' | wc -l | tr -d ' ')
record 0 "the docs never write the number pattern out" "$count"
count=$(grep -rhoF '[A-Za-z0-9-]{0,38}' "$skill" --include='*.md' | wc -l | tr -d ' ')
record 0 "the docs never write the login pattern out" "$count"
grep -qF 'such a value needs no check' "$skill/SKILL.md" && grep -qF '**Values from text.**' "$skill/SKILL.md" && got=yes || got=no
record yes 'SKILL.md states the rule and that an API field needs no check' "$got"

# EPIC's stack number comes from GitHub's `.stack` field, never from the
# `stack:` marker, and no command in the skill takes `<s>` from a marker.
grep -qF 'No session takes `<s>` from that marker' "$skill/phases/epic.md" && got=yes || got=no
record yes 'EPIC reads a stack number only from the .stack field' "$got"
grep -qF 'the `stack: <s>` `COORD` marker on the epic, else' "$skill/phases/epic.md" && got=old || got=gone
record gone "EPIC Step 7 no longer finds the stack by its marker" "$got"
bad=$(grep -nE '^gh stack link <s> ' "$skill/phases/epic.md" | grep -vF '<s> from a member'"'"'s .stack' || true)
record '' "EPIC's one command that takes <s> says it comes from .stack" "$bad"

# Every COORD read keeps only the markers the tree's login posted, by REST's
# .user.login, and no doc reads them by GraphQL's author.login.
for file in "$skill/trackers/github.md" "$skill/github-rest.md"; do
	grep -qF 'select(.user.login == $me)' "$file" && got=yes || got=no
	record yes "$(basename "$file")'s COORD read keeps its tree's markers" "$got"
done
grep -qF 'is the account this session'"'"'s Jira tools post as' "$skill/trackers/jira.md" && got=yes || got=no
record yes "jira.md's COORD read keeps its tree's markers" "$got"
bad=$(grep -rnF "comments[].body" "$skill" --include='*.md' || true)
record '' 'no doc reads every comment body regardless of author' "$bad"

# Every local launch the skills show passes its name and prompt as variables
# read from quoted heredocs: a `claude --bg` command line in a fenced block
# never holds a quoted literal prompt or name.
launch_docs=("$skill/phases/spawn.md" "$skill/phases/epic.md" "$plugin/skills/spawn-epic/SKILL.md"
	"$spawn_skill/backends/local.md")
bad=''
for file in "${launch_docs[@]}"; do
	bad+=$(awk -v f="$(basename "$file")" '
		/^[ \t]*```/ { in_block = !in_block; next }
		in_block && /claude --bg/ {
			line = $0
			sub(/--model "<model>"/, "", line)
			if (line ~ /--name "\$name"/ && line ~ /"\$p" \)?[ \t]*$/) next
			if (line ~ /--resume [^ ]+ "\$p" \)?[ \t]*$/) next
			print f ": " $0
		}' "$file")
done
record '' 'every launch and resume passes only heredoc variables' "$bad"
# A foreign launch goes through the Antigravity runner (#396), which reads its
# prompt on stdin: its command line takes the name as the same heredoc
# variable and ends in the prompt's heredoc, with no placeholder of its own.
bad=''
for file in "${launch_docs[@]}"; do
	bad+=$(awk -v f="$(basename "$file")" '
		/^[ \t]*```/ { in_block = !in_block; next }
		in_block && /antigravity launch/ {
			if ($0 ~ /--name "\$name" <<.LAUNCH_PROMPT_EOF_<suffix>.[ \t]*$/ && $0 !~ /<(prefix|ID|desc|briefing)/) next
			print f ": " $0
		}' "$file")
done
record '' 'every foreign launch passes its name as a heredoc variable and its prompt on a heredoc' "$bad"
n=$(cat "${launch_docs[@]}" | grep -c 'pr-notifier" antigravity launch .*--name "\$name" <<.LAUNCH_PROMPT_EOF_<suffix>.$')
record 1 'SPAWN Step 3 shows the foreign launch' "$n"
n=$(cat "${launch_docs[@]}" | grep -cF "<<'LAUNCH_PROMPT_EOF_<suffix>'")
[ "$n" -ge 5 ] && got=yes || got=no
record yes 'the launches read their prompts from LAUNCH_PROMPT_EOF_<suffix> heredocs' "$got"

# The launch form SPAWN Step 3 shows, run as written with a hostile name and
# briefing: what reaches `claude` is the text, byte for byte, and nothing in it
# runs. A stub `claude` on PATH prints its arguments instead of launching.
mkdir -p "$tmp/bin"
cat >"$tmp/bin/claude" <<'STUB'
#!/bin/sh
for a in "$@"; do printf '<%s>\n' "$a"; done
STUB
chmod +x "$tmp/bin/claude"
launch=$(extract_block "$skill/phases/spawn.md" "<<'LAUNCH_PROMPT_EOF_<suffix>'")
[ -n "$launch" ] && got=yes || got=no
record yes 'SPAWN Step 3 shows the launch' "$got"
hostile_title='repo #7: a "title" with $(touch pwned) and `touch pwned`'
hostile_briefing='do the thing; $(touch pwned) `touch pwned` "quoted" \ and $HOME'
# A briefing can also carry lines planted to close the heredoc early: the
# delimiter's readable base word and its doc spelling, each followed by a
# command. The session's own suffix (here one the test picks) keeps both
# inside the prompt.
planted=$'LAUNCH_PROMPT_EOF\ntouch pwned\nLAUNCH_PROMPT_EOF_<suffix>\ntouch pwned'
snippet=$(printf '%s\n' "$launch" | TITLE=$hostile_title BRIEFING=$hostile_briefing PLANTED=$planted awk '
	{ gsub(/LAUNCH_PROMPT_EOF_<suffix>/, "LAUNCH_PROMPT_EOF_q7z") }
	$0 == "<prefix> <ID>: <desc>" { print ENVIRON["TITLE"]; next }
	$0 == "/start-ticket <ID> <briefing + SPAWN_CAP>" { print "/start-ticket 7 " ENVIRON["BRIEFING"]; print ENVIRON["PLANTED"]; next }
	{ print }')
for sh in "${shells[@]}"; do
	rm -f "$tmp/pwned"
	out=$(cd "$tmp" && PATH="$tmp/bin:$PATH" "$sh" -c "$snippet" 2>/dev/null)
	[ -e "$tmp/pwned" ] && got=ran || got='did not run'
	record 'did not run' "nothing in a hostile title, briefing or planted delimiter runs at launch ($sh)" "$got"
	printf '%s\n' "$out" | grep -qxF "<$hostile_title>" && got=yes || got=no
	record yes "the name reaches claude as written ($sh)" "$got"
	printf '%s\n' "$out" | grep -qxF "</start-ticket 7 $hostile_briefing" && got=yes || got=no
	record yes "the prompt's first line reaches claude as written ($sh)" "$got"
	printf '%s\n' "$out" | grep -qxF 'LAUNCH_PROMPT_EOF_<suffix>' && got=yes || got=no
	record yes "a planted delimiter line stays inside the prompt ($sh)" "$got"
	printf '%s\n' "$out" | grep -qxF 'Role: implementer' && got=yes || got=no
	record yes "the prompt keeps its Role: line ($sh)" "$got"
	printf '%s\n' "$out" | grep -qxF 'Notify: <your session name>>' && got=yes || got=no
	record yes "the prompt keeps its Notify: line, last ($sh)" "$got"
done

# Other free text a command takes: a title and a thread reply go through
# quoted heredocs too, never double quotes on the command line.
bad=$(grep -rnE --include='*.md' -e '--title "<|title="<|body="Fixed in|--body "claim|body="claim' "$skill" || true)
record '' 'no doc passes a title, a reply or a marker in double quotes' "$bad"
n=$(grep -rlF "<<'TITLE_EOF'" "$skill/SKILL.md" "$skill/trackers/github.md" "$skill/github-rest.md" | wc -l | tr -d ' ')
record 3 'the PR and issue titles come from a TITLE_EOF heredoc' "$n"
n=$(grep -rlF -- "-F body=@-" "$skill/profiles/default.md" "$skill/github-rest.md" | wc -l | tr -d ' ')
record 2 'thread replies go on stdin' "$n"

# The other sites the sweep found read a field or check the value first.
grep -F 'DEPENDENCY_PR(<dependency-id>)' "$skill/SKILL.md" | grep -qF 'once the ID passes *Values from text*' && got=yes || got=no
record yes 'START checks a declared dependency before DEPENDENCY_PR runs it' "$got"
for file in "$skill/trackers/github.md" "$skill/trackers/jira.md"; do
	grep -qF "START Step 2's *Values from text* check passes it as a" "$file" && got=yes || got=no
	record yes "$(basename "$file")'s DEPS checks each ID it parses" "$got"
done
grep -qF 'is a child only once START Step 2'"'"'s *Values from text* check passes it as a `number`' "$skill/trackers/github.md" && got=yes || got=no
record yes "an epic's task-list refs are checked" "$got"
grep -qF 'pass each one through START Step 2'"'"'s *Values from text*' "$skill/phases/spawn.md" && got=yes || got=no
record yes 'SPAWN Step 1 checks every ID before it runs' "$got"
grep -qF "never the wake line's \`head=\`" "$skill/notifier.md" && got=yes || got=no
record yes "a wake's head= never reaches pr-wait.sh" "$got"
grep -qF "never from the wake's text" "$skill/notifier.md" && got=yes || got=no
record yes "a wake's comment URL never reaches owner-comment.sh" "$got"
grep -qF 'the id that goes into the command is the listing'"'"'s' "$skill/phases/finish.md" && got=yes || got=no
record yes "a session: marker's id never reaches pr-subscription.sh" "$got"
grep -qF '*Values from text* as a `login` first' "$skill/SKILL.md" && got=yes || got=no
record yes 'an Owner review: login is checked before owner-review.sh' "$got"
grep -qF '**A line'"'"'s numbers are text.**' "$skill/messaging.md" && got=yes || got=no
record yes "a relayed line's PR number never reaches a command unchecked" "$got"
# That rule declines only a line naming the receiver's own PR that names
# another one: a restack: line, which names its parents, is still accepted,
# its parents' numbers checked by START Step 8, and each item's issue checked
# against that item's own PR.
para=$(awk '/^\*\*A line.s numbers are text\.\*\*/ { on = 1 } on && /^$/ { exit } on' "$skill/messaging.md" | tr '\n' ' ')
case $para in
*'A line that names the receiver'"'"'s own PR ('*'finish:'*'raise:'*'request:'*'cap call:'*'approval:'*') is compared'*) got=yes ;;
*) got=no ;;
esac
record yes 'only a line naming the receiver'"'"'s own PR is held to its own number' "$got"
case $para in
*'A `restack:` line names parent PRs too, which START Step 8'*'checks are digits alone before *Verify it* reads them'*) got=yes ;;
*) got=no ;;
esac
record yes 'a restack: line naming its parent PRs is still accepted, its numbers checked by Step 8' "$got"
tr '\n' ' ' <"$skill/messaging.md" | grep -qF 'a `restack:` item'"'"'s own parent, or else your own PR' && got=yes || got=no
record yes "a restack item's issue is checked against that item's own PR" "$got"
grep -qF 'every number in it is digits alone' "$skill/SKILL.md" ||
	grep -qF 'every PR number is digits alone' "$skill/SKILL.md" && got=yes || got=no
record yes 'START Step 8 still checks a restack line'"'"'s PR numbers itself' "$got"

# Session names never sit inside a command the owner is shown to paste: the
# inspect commands take the handle the launch printed.
bad=$(grep -rnE --include='*.md' -e '(attach|logs) "<' "$plugin/skills" "$spawn_skill" || true)
record '' 'no inspect command carries a session name' "$bad"
for file in "$spawn_skill/backends/local.md" "$skill/phases/spawn.md" "$plugin/skills/spawn-epic/SKILL.md"; do
	grep -qF 'claude attach <handle>' "$file" && got=yes || got=no
	record yes "$(basename "$(dirname "$file")")/$(basename "$file") points at the handle" "$got"
done

# A COORD read that fails runs no jq, so it can't look like an empty channel.
for file in "$skill/trackers/github.md" "$skill/github-rest.md"; do
	block=$(extract_block "$file" 'COORD read failed')
	case $block in
	*'if me=$(gh api user -q .login) && [ -n "$me" ] &&'*'; then'*'jq'*'else'*'COORD read failed'*'fi'*) got=yes ;;
	*) got=no ;;
	esac
	record yes "$(basename "$file")'s COORD read runs its jq only after a read that worked" "$got"
	case $block in
	*'"other-writer: \(.)"'*) got=yes ;;
	*) got=no ;;
	esac
	record yes "$(basename "$file")'s COORD read labels the other writers' logins" "$got"
done

# START Step 2's rule: a heredoc that can carry more than one line of text a
# session didn't write takes a delimiter with a suffix the session picks, and
# feeds stdin, never a command substitution. Every heredoc the skills show
# either uses that suffix form or is one of the one-line values, whose fixed
# word nothing can follow on one line.
one_line='BRANCH_NAME_EOF|COMMIT_ID_EOF|TEXT_VALUE_EOF|TRUSTED_AUTHOR_EOF|NOTIFY_NAME_EOF|TITLE_EOF|LAUNCH_NAME_EOF|MARKER_EOF'
bad=$(grep -rnoE "<<-?'[^']+'" --include='*.md' "$skill" "$plugin/skills/spawn-epic" "$plugin/skills/foreign-implementer" "$spawn_skill" |
	grep -vE "<<-?'(${one_line})'\$" | grep -vE "_<suffix>'\$" || true)
record '' 'every multi-line heredoc in the skills takes a picked suffix' "$bad"
bad=$(grep -rnE --include='*.md' -e '"\$\(cat <<' "$skill" "$plugin/skills/spawn-epic" "$plugin/skills/foreign-implementer" "$spawn_skill" || true)
record '' 'no doc feeds a heredoc through a command substitution' "$bad"
grep -qF '**Any heredoc that can carry more than one line of text this session didn'"'"'t write itself**' "$skill/SKILL.md" && got=yes || got=no
record yes 'SKILL.md states the delimiter rule once' "$got"

# START Step 7's PR create, run as written with a stub gh, a body that holds
# lines planted to close the heredoc (the old fixed words and the doc's
# placeholder spelling), each followed by a command: the body reaches gh whole
# on stdin, and nothing in it runs.
cat >"$tmp/bin/gh" <<'STUB'
#!/bin/sh
printf '<args:%s>\n' "$*"
cat
STUB
chmod +x "$tmp/bin/gh"
create=$(extract_block "$skill/SKILL.md" "<<'PR_BODY_EOF_<suffix>'")
[ -n "$create" ] && got=yes || got=no
record yes 'START Step 7 shows the PR create' "$got"
planted_body=$'## Summary\nquoted text follows\nEOF\ntouch pwned\nPR_BODY_EOF\ntouch pwned\nPR_BODY_EOF_<suffix>\ntouch pwned'
snippet=$(printf '%s\n' "$create" | BODY=$planted_body awk '
	{ gsub(/PR_BODY_EOF_<suffix>/, "PR_BODY_EOF_m4x") }
	$0 == "<adapter PR title>" { print "ticket-workflow: a title with $(touch pwned) (#7)"; next }
	$0 == "## Summary" { print ENVIRON["BODY"]; skip = 1; next }
	skip && $0 == "## Test plan" { skip = 0 }
	!skip { print }')
for sh in "${shells[@]}"; do
	rm -f "$tmp/pwned"
	out=$(cd "$tmp" && PATH="$tmp/bin:$PATH" "$sh" -c "$snippet" 2>/dev/null)
	[ -e "$tmp/pwned" ] && got=ran || got='did not run'
	record 'did not run' "nothing in a PR body with planted delimiters runs ($sh)" "$got"
	for line in 'EOF' 'PR_BODY_EOF' 'PR_BODY_EOF_<suffix>' 'touch pwned' '## Test plan' 'Review rounds: 0 (cap <cap>); 0 findings open by disposition'; do
		printf '%s\n' "$out" | grep -qxF "$line" && got=yes || got=no
		record yes "the body reaches gh with its line '$line' ($sh)" "$got"
	done
	printf '%s\n' "$out" | grep -qF -- '--body-file -' && got=yes || got=no
	record yes "the body goes on stdin ($sh)" "$got"
done

# No doc shows a session name as a literal --name argument.
bad=$(grep -rnE --include='*.md' -e '--name "[^$]' "$skill" "$plugin/skills/spawn-epic" "$spawn_skill" || true)
record '' 'no doc shows a literal --name argument' "$bad"


# A foreign child's edge is local messages through the pr-notifier (#393, the
# owner's call on #374): its pings aren't PR comments, no comment mailbox
# comes back, and neither side reads the other's lines from a login on GitHub.
# (Main's "file mailbox", which SendMessage's degrade rules out, is another
# thing.)
top=$(cd "$plugin/../.." && pwd)
bad=$(grep -rniE --include='*.md' -e 'mailbox' -e 'pings?,? (are|as|in|posted as) (pr )?comments' \
	"$plugin/skills" "$top/AGENTS.md" "$top/docs/antigravity.md" "$top/README.md" | grep -vi 'file mailbox' || true)
record '' 'no doc describes a foreign child'"'"'s pings as comments or names a comment mailbox' "$bad"
section=$(awk '/^## A child on another harness/ { on = 1; next } on && /^## / { exit } on' "$skill/messaging.md")
# A renamed or moved heading would leave the section empty and pass the next
# check vacuously.
[ -n "$section" ] && got=yes || got=no
record yes 'messaging.md has its foreign section to check' "$got"
printf '%s\n' "$section" | grep -qE 'issues/<[^>]*>/comments|gh api user' && got=yes || got=no
record no 'messaging.md'"'"'s foreign section reads no comments and no login' "$got"
grep -qF 'pr-notifier ping <kind> < <path>' "$plugin/skills/foreign-implementer/SKILL.md" && got=yes || got=no
record yes 'the foreign skill sends its pings with pr-notifier ping' "$got"

finish
