#!/usr/bin/env bash
# Tests for scripts/commit-id.sh, the check a commit id taken from fetched
# text passes before the skill puts it into a shell command (START Step 2's
# *Commit ids*): the ids it lets through, the ones it refuses (shell syntax,
# revisions that aren't plain ids, non-ASCII digits), how it reads stdin, and
# the heredoc the docs show, run as written under bash and zsh with hostile
# ids, to show none of them runs. The same shape as test-branch-name.sh. The
# script runs under the bash running this file, so
# `/bin/bash tests/test-commit-id.sh` checks it under macOS's bash 3.2.
#
#   bash plugins/ticket-workflow/tests/test-commit-id.sh
set -u

here=$(cd "$(dirname "$0")" && pwd)
plugin=$(cd "$here/.." && pwd)
script="$plugin/scripts/commit-id.sh"
skill="$plugin/skills/ticket-workflow"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
. "$here/lib.sh"

# The exit status of the script given <input> exactly, from a directory that
# isn't a git repo, under a UTF-8 locale where there is one.
utf8=$(locale -a 2>/dev/null | grep -i -m1 -E '^(en_US|C)\.utf-?8$')
check() { # check <input> [args...]
	local input=$1
	shift
	(cd "$tmp" && printf '%s' "$input" | LC_ALL=${utf8:-C} "$BASH" "$script" "$@" >"$tmp/out" 2>"$tmp/err")
	echo $?
}

full=d87bd6b61c5224d414f1ffec7b576ac29804dff1
for id in abc1234 d87bd6b "$full" ABCDEF1 AbC1234dEf 0000000; do
	record 0 "accepts $id" "$(check "$id"$'\n')"
done
record 0 'accepts an id with no trailing newline' "$(check abc1234)"
record '' 'prints nothing on success' "$(check abc1234 >/dev/null; cat "$tmp/out")"

# Too short, too long, not hex.
for id in abc123 "${full}0" abc123g ghijklm main HEAD COMMIT_ID_EOF; do
	record 1 "refuses $id" "$(check "$id"$'\n')"
done
grep -q '7 to 40 hex digits' "$tmp/err" && got=yes || got=no
record yes 'says why' "$got"
# Shell syntax, and revisions that aren't a plain id.
for id in 'abc1234; id' 'abc1234 && id' '$(id)' '`id`' "abc1234'" '"abc1234"' 'abc1234|id' \
	-abc1234 abc1234^ abc1234~1 abc1234..def5678 'abc1234^{tree}' '@{1}' 'abc1234:path' 'abc 1234'; do
	record 1 "refuses $id" "$(check "$id"$'\n')"
done
# Digits outside ASCII.
record 1 'refuses Arabic-Indic digits' "$(check $'\xd9\xa1\xd9\xa2\xd9\xa3\xd9\xa4\xd9\xa5\xd9\xa6\xd9\xa7\n')"
record 1 'refuses fullwidth digits' "$(check $'\xef\xbc\x91\xef\xbc\x92\xef\xbc\x93abcd\n')"
# Blank or more than one line.
record 1 'refuses empty input' "$(check '')"
record 1 'refuses a blank line' "$(check $'\n')"
record 1 'refuses two lines' "$(check $'abc1234\nrm -rf ~\n')"
record 1 'refuses two newlines at the end' "$(check $'abc1234\n\n')"
record 1 'refuses a CR' "$(check $'abc1234\r\n')"
record 1 'refuses a NUL' "$(cd "$tmp" && printf 'abc\000234\n' | "$BASH" "$script" 2>/dev/null; echo $?)"
record 1 'refuses a trailing space' "$(check 'abc1234 '$'\n')"
check $'abc1234; touch pwned\n' >/dev/null
grep -q 'pwned' "$tmp/err" && got=yes || got=no
record no 'does not echo the id' "$got"
record 2 'refuses an argument' "$(check abc1234 abc1234)"

# The heredoc SKILL.md shows, run as written (only <sha> replaced) under bash,
# and zsh where it's installed.
block=$(extract_block "$skill/SKILL.md" 'scripts/commit-id.sh" <<')
[ -n "$block" ] && got=yes || got=no
record yes 'SKILL.md shows the heredoc' "$got"
shells=(bash)
command -v zsh >/dev/null 2>&1 && shells+=(zsh)
run_block() { # run_block <shell> <id>: the snippet's exit status
	local snippet
	snippet=$(printf '%s\n' "$block" | ID=$2 awk '$0 == "<sha>" { print ENVIRON["ID"]; next } { print }')
	(cd "$tmp" && CLAUDE_TICKET_WORKFLOW_ROOT=$plugin "$1" -c "$snippet" >/dev/null 2>&1)
	echo $?
}
for sh in "${shells[@]}"; do
	record 0 "the snippet passes a good id ($sh)" "$(run_block "$sh" "$full")"
	for id in 'abc1234; touch pwned' '$(touch pwned)' '`touch pwned`' "abc1234'; touch pwned; '" \
		'abc1234"; touch pwned; "' 'abc1234 | touch pwned' 'abc1234\$(touch pwned)'; do
		rm -f "$tmp/pwned"
		record 1 "the snippet refuses $id ($sh)" "$(run_block "$sh" "$id")"
		[ -e "$tmp/pwned" ] && got=ran || got='did not run'
		record 'did not run' "nothing in $id runs ($sh)" "$got"
	done
done

# The docs feed it ids only in a quoted heredoc, and the one place that runs a
# fetched id through git (notifier.md's fixed in <sha>) checks it first.
bad=$(grep -rnE "commit-id\.sh[\"']?( |\$)" "$plugin/skills" --include='*.md' |
	grep -vE "commit-id\.sh[\"']? <<'" || true)
record '' 'no doc passes the id but in a quoted heredoc' "$bad"
grep -F 'fixed in <sha>' "$skill/notifier.md" | grep -qF 'commit-id.sh' && got=yes || got=no
record yes "notifier.md checks a fixed-in sha before git sees it" "$got"
grep -qF 'needs no check' "$skill/SKILL.md" && got=yes || got=no
record yes 'SKILL.md says an id from an API field needs no check' "$got"
# The pattern lives in the script; the docs state it in words.
count=$(grep -rhoF '[0-9a-fA-F]{7,40}' "$skill" --include='*.md' | wc -l | tr -d ' ')
record 0 'the docs never write the pattern out' "$count"

finish
