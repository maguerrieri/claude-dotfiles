#!/usr/bin/env bash
# Tests for scripts/branch-name.sh, the check every branch name passes before
# the skill puts it into a shell command (START Step 2's *Branch names*): the
# names it lets through, the ones it refuses (shell syntax, a leading dash,
# non-ASCII letters, names git refuses), how it reads stdin, and the heredoc
# the docs show, run as written under bash and zsh with hostile names, to show
# none of them runs. The script runs under the bash running this file, so
# `/bin/bash tests/test-branch-name.sh` checks it under macOS's bash 3.2.
#
#   bash plugins/ticket-workflow/tests/test-branch-name.sh
set -u

here=$(cd "$(dirname "$0")" && pwd)
plugin=$(cd "$here/.." && pwd)
script="$plugin/scripts/branch-name.sh"
skill="$plugin/skills/ticket-workflow"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
. "$here/lib.sh"

# The exit status of the script given <input> exactly (printf %s, so no
# trailing newline unless the input has one), from a directory that isn't a
# git repo. Under a UTF-8 locale where there is one, so the C-locale match is
# what keeps non-ASCII letters out.
utf8=$(locale -a 2>/dev/null | grep -i -m1 -E '^(en_US|C)\.utf-?8$')
check() { # check <input> [args...]
	local input=$1
	shift
	(cd "$tmp" && printf '%s' "$input" | LC_ALL=${utf8:-C} "$BASH" "$script" "$@" >"$tmp/out" 2>"$tmp/err")
	echo $?
}

# Names a branch can have, which pass.
for name in main 358-notifier-held-waits epic-374-393 epic-238-263-base \
	feature/x.y_z release/1.2.3 a A1 Z9/x-y_z.w BRANCH_NAME_EOF 42-fix-flaky-upload-retry; do
	record 0 "accepts $name" "$(check "$name"$'\n')"
done
record 0 'accepts a name with no trailing newline' "$(check main)"
record '' 'prints nothing on success' "$(check main >/dev/null; cat "$tmp/out")"

# Shell syntax, in any position, fails.
for name in 'main; rm -rf ~' 'main && id' 'main || id' 'main | id' '$(id)' 'a$(id)' \
	'`id`' 'a`id`' "main'" '"main"' "it's" 'a b' 'a	b' 'a*' 'a?' 'a[1]' '{a,b}' \
	'~x' 'a~1' 'a^' 'a^{}' 'a:b' 'a=b' '=main' 'a!b' 'a#b' 'a%b' 'a&b' 'a>b' 'a<b' \
	'a(b)' 'a\b' 'a,b' 'a+b' '@' 'a@{1}' '@{-1}'; do
	record 1 "refuses $name" "$(check "$name"$'\n')"
done
# A leading dash, which a command would read as an option, or any start but a
# letter or digit.
for name in -x --upload-pack=id -b .hidden _x /x; do
	record 1 "refuses $name" "$(check "$name"$'\n')"
done
grep -q 'start with a letter or digit' "$tmp/err" && got=yes || got=no
record yes 'says why a bad start fails' "$got"
# Letters outside ASCII, which a UTF-8 [A-Za-z] can match.
for name in café naïve/x Ωmega; do
	record 1 "refuses $name" "$(check "$name"$'\n')"
done
# Names git refuses, though every character is allowed.
for name in HEAD a..b a.lock x/a.lock a/ a//b a/.b a.; do
	record 1 "refuses $name (git)" "$(check "$name"$'\n')"
done
grep -q 'check-ref-format' "$tmp/err" && got=yes || got=no
record yes 'says git refused it' "$got"
# Blank or more than one line: empty, a second line, a CR, a NUL, whitespace
# around the name.
record 1 'refuses empty input' "$(check '')"
record 1 'refuses a blank line' "$(check $'\n')"
record 1 'refuses two lines' "$(check $'main\nrm -rf ~\n')"
record 1 'refuses two newlines at the end' "$(check $'main\n\n')"
record 1 'refuses a CR' "$(check $'main\r\n')"
record 1 'refuses a NUL' "$(cd "$tmp" && printf 'ma\000in\n' | "$BASH" "$script" 2>/dev/null; echo $?)"
record 1 'refuses a trailing space' "$(check 'main '$'\n')"
record 1 'refuses a leading space' "$(check ' main'$'\n')"
# The name is never echoed back.
check $'main; touch pwned\n' >/dev/null
grep -q 'pwned' "$tmp/err" && got=yes || got=no
record no 'does not echo the name' "$got"
# Usage: the name never comes as an argument.
record 2 'refuses an argument' "$(check main main)"
record 2 'refuses an argument even with stdin' "$(check $'main\n' --)"

# The heredoc SKILL.md shows, run as written (only <name> replaced) under bash,
# and zsh where it's installed (the Bash tool runs zsh): a hostile name is
# refused and nothing in it runs.
block=$(extract_block "$skill/SKILL.md" 'scripts/branch-name.sh" <<')
[ -n "$block" ] && got=yes || got=no
record yes 'SKILL.md shows the heredoc' "$got"
shells=(bash)
command -v zsh >/dev/null 2>&1 && shells+=(zsh)
run_block() { # run_block <shell> <name>: the snippet's exit status
	local snippet
	# Through the environment, not awk -v, which would apply backslash escapes.
	snippet=$(printf '%s\n' "$block" | NAME=$2 awk '$0 == "<name>" { print ENVIRON["NAME"]; next } { print }')
	(cd "$tmp" && CLAUDE_TICKET_WORKFLOW_ROOT=$plugin "$1" -c "$snippet" >/dev/null 2>&1)
	echo $?
}
for sh in "${shells[@]}"; do
	record 0 "the snippet passes a good name ($sh)" "$(run_block "$sh" 358-notifier-held-waits)"
	for name in 'main; touch pwned' 'main && touch pwned' '$(touch pwned)' '`touch pwned`' \
		"main'; touch pwned; '" 'main"; touch pwned; "' 'main | touch pwned' 'main\$(touch pwned)' \
		'main\nBRANCH_NAME_EOF (a backslash and an n: no line break)'; do
		rm -f "$tmp/pwned"
		record 1 "the snippet refuses $name ($sh)" "$(run_block "$sh" "$name")"
		[ -e "$tmp/pwned" ] && got=ran || got='did not run'
		record 'did not run' "nothing in $name runs ($sh)" "$got"
	done
	# A real line break is the one thing the heredoc can't hold: the line after
	# it closes the heredoc and the next one runs. This is why SKILL.md says a
	# value with a line break is never pasted, and the case guards that the
	# rule is still needed (if it ever stops running, the rule can go).
	rm -f "$tmp/pwned"
	run_block "$sh" $'main\nBRANCH_NAME_EOF\ntouch pwned' >/dev/null
	[ -e "$tmp/pwned" ] && got=ran || got='did not run'
	record ran "a pasted line break closes the heredoc and runs what follows ($sh)" "$got"
done

# The heredoc holds only while the pasted value is one line: a line break then
# the delimiter would close it and run what follows. The docs say so.
grep -qF 'A value with a line break in it is no name' "$skill/SKILL.md" && got=yes || got=no
record yes 'SKILL.md says a value with a line break is never pasted' "$got"

# Every block in the skill that runs the script feeds it the name in a quoted
# heredoc, never as an argument or a here-string: any command form of the
# script's name (a closing quote, a space or the end of the line after it)
# that isn't followed by <<' is flagged.
bad=$(grep -rnE "branch-name\.sh[\"']?( |\$)" "$plugin/skills" --include='*.md' |
	grep -vE "branch-name\.sh[\"']? <<'" || true)
record '' 'no doc passes the name but in a quoted heredoc' "$bad"
uses=$(grep -rlF 'branch-name.sh" <<' "$plugin/skills" --include='*.md' | wc -l | tr -d ' ')
[ "$uses" -ge 1 ] && got=yes || got=no
record yes 'the docs run it with a heredoc' "$got"
# The rule is stated once: the pattern appears in the skill's docs only in
# SKILL.md, once, next to the script that checks it.
count=$(grep -rhoF '[A-Za-z0-9][A-Za-z0-9._/-]*' "$skill" --include='*.md' | wc -l | tr -d ' ')
record 1 'the pattern is written once in the skill' "$count"
count=$(grep -ohF '[A-Za-z0-9][A-Za-z0-9._/-]*' "$skill/SKILL.md" | wc -l | tr -d ' ')
record 1 'and that once is in SKILL.md' "$count"
# The foreign-implementer skill runs START Step 2's checks as written and
# states no pattern of its own. Check it's where the grep looks first, so a
# moved skill can't pass as zero matches.
[ -f "$plugin/skills/foreign-implementer/SKILL.md" ] && got=yes || got=no
record yes 'the foreign-implementer skill is where the check looks' "$got"
count=$(grep -rhoF '[A-Za-z0-9][A-Za-z0-9._/-]*' "$plugin/skills/foreign-implementer" --include='*.md' | wc -l | tr -d ' ')
record 0 'the foreign-implementer skill writes no pattern' "$count"

finish
