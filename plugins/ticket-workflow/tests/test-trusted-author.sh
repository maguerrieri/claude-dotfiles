#!/usr/bin/env bash
# Tests for scripts/trusted-author.sh, START Step 2's *Trusted text*: a login is
# trusted when it is the tree's own or owner-check.sh exits 0 for it, and an
# issue's text when its author and every login in its edit history are. Exit 0
# (trusted; an issue's body printed from the same read), 1 (not, or can't
# tell), 2 (a usage error). owner-check.sh runs for real, and gh is a stub
# that answers each read with JSON and applies the caller's --jq filter with jq:
#   STUB_ME, STUB_PERMS   the tree's login, and "login=permission ..." pairs
#   STUB_ME_FAIL          set: `gh api user` fails
#   STUB_AUTHOR, STUB_AUTHOR_TYPE
#                         the issue's author (an empty login: a deleted account)
#   STUB_EDITOR, STUB_EDITOR_TYPE, STUB_EDITED_AT
#                         GraphQL's last-edit fields (an empty time: unedited)
#   STUB_HISTORY          the edit history, newest first, "Type/login@time ..."
#                         (an empty Type or login: that field null)
#   STUB_TOTAL            the history's totalCount (default: its entries)
#   STUB_BODY             the issue's body
#   STUB_NOT_ISSUE        set: the number is no issue (GraphQL's issue is null)
#   STUB_GQL_FAIL         set: GraphQL is refused, as behind the cloud proxy
# Then the docs: the heredoc SKILL.md shows, run as written under bash and zsh
# with hostile values (nothing runs), and the sites that must name the check.
# The case names describe a hostile value's shape rather than spell it. The
# script runs under the bash running this file, so `/bin/bash
# tests/test-trusted-author.sh` checks it under macOS's bash 3.2.
#
#   bash plugins/ticket-workflow/tests/test-trusted-author.sh
set -u

here=$(cd "$(dirname "$0")" && pwd)
plugin=$(cd "$here/.." && pwd)
script="$plugin/scripts/trusted-author.sh"
skill="$plugin/skills/ticket-workflow"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
. "$here/lib.sh"

command -v jq >/dev/null || {
	echo 'test-trusted-author.sh needs jq' >&2
	exit 1
}

cat >"$tmp/gh" <<'STUB_EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$STUB_ARGS"
lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }
endpoint=$2
filter=.
shift 2
while [ $# -gt 0 ]; do
	case $1 in
	--jq) filter=$2; shift 2 ;;
	*) shift ;;
	esac
done
answer() { jq -r "$filter" <<<"$1"; }
case $endpoint in
user)
	[ -z "${STUB_ME_FAIL:-}" ] || { echo '{"message": "Bad credentials"}'; exit 1; }
	answer "$(jq -n --arg l "${STUB_ME:-}" '{login: $l}')"
	;;
repos/*/collaborators/*/permission)
	who=${endpoint%/permission}
	who=$(lower "${who##*/}")
	for pair in ${STUB_PERMS:-}; do
		[ "$(lower "${pair%%=*}")" = "$who" ] && { answer "$(jq -n --arg p "${pair#*=}" '{permission: $p}')"; exit 0; }
	done
	answer '{"permission": "none"}'
	;;
graphql)
	[ -z "${STUB_GQL_FAIL:-}" ] || {
		echo 'HTTP 403: GitHub GraphQL is not available from Claude Code sessions' >&2
		exit 1
	}
	[ -z "${STUB_NOT_ISSUE:-}" ] || { answer '{"data": {"repository": {"issue": null}}}'; exit 0; }
	hist='[]'
	for entry in ${STUB_HISTORY:-}; do
		who=${entry%@*}
		hist=$(jq -c --arg t "${who%%/*}" --arg l "${who#*/}" --arg at "${entry##*@}" \
			'. + [{editedAt: $at, editor: (if $t == "" or $l == "" then null else {__typename: $t, login: $l} end)}]' <<<"$hist")
	done
	answer "$(jq -n --arg at "${STUB_AUTHOR_TYPE-User}" --arg al "${STUB_AUTHOR-maguerrieri}" \
		--arg et "${STUB_EDITOR_TYPE-User}" --arg el "${STUB_EDITOR:-}" --arg eat "${STUB_EDITED_AT:-}" \
		--argjson hist "$hist" --arg total "${STUB_TOTAL:-}" --arg body "${STUB_BODY-Base branch: dev}" \
		'def actor($type; $login): if $login == "" or $type == "" then null else {__typename: $type, login: $login} end;
		 {data: {repository: {issue: {__typename: "Issue", author: actor($at; $al),
		  lastEditedAt: (if $eat == "" then null else $eat end), editor: actor($et; $el),
		  userContentEdits: {totalCount: (if $total == "" then ($hist | length) else ($total | tonumber) end), nodes: $hist},
		  body: $body}}}}')"
	;;
*) echo "unexpected endpoint $endpoint" >&2; exit 1 ;;
esac
STUB_EOF
chmod +x "$tmp/gh"
export OWNER_CHECK_GH="$tmp/gh" STUB_ARGS="$tmp/args"

run_raw() { # run_raw <stdin> [args...]: "<exit>", then " <stdout>" when it printed any
	local input=$1 out code
	shift
	: >"$tmp/args"
	out=$(cd "$tmp" && printf '%s' "$input" | "$BASH" "$script" "$@" 2>"$tmp/err")
	code=$?
	printf '%s%s' "$code" "${out:+ $out}"
}
login() { run_raw "$1"$'\n' -R "${REPO-github.com/o/r}" login; }
issue() { run_raw "${1-7}"$'\n' -R "${REPO-github.com/o/r}" issue; }
calls() { # calls <pattern>: how many stub calls of the last run matched it
	grep -c -- "$1" "$tmp/args"
}
said() { # said <text>: yes when the last run's stderr has it
	grep -qF -- "$1" "$tmp/err" && echo yes || echo no
}

# The usual setup: the owner is an admin, the tree's own login (a bot user) has
# write, and so does a collaborator.
export STUB_ME=sprue-works-bot STUB_PERMS='maguerrieri=admin coadmin=admin sprue-works-bot=write mate=write reader=read'

# --- login ---------------------------------------------------------------------
record 0 'login: the tree'"'"'s own login is trusted' "$(login sprue-works-bot)"
record 0 'and no permission is read for it' "$(calls 'collaborators/')"
record 0 'login: the tree'"'"'s own login in another case' "$(login Sprue-Works-Bot)"
record 0 'login: the owner (an admin) is trusted' "$(login maguerrieri)"
record 0 'login: another admin, while the tree'"'"'s login is no admin' "$(login coadmin)"
record 1 'login: a collaborator with write is not' "$(login mate)"
record yes 'and it says why' "$(said 'neither the tree')"
record 1 'login: a reader is not' "$(login reader)"
record 1 'login: a stranger is not' "$(login octocat)"
record 1 "login: an app's bracketed login is not" "$(login 'dependabot[bot]')"
record 0 'and nothing was read for it' "$(calls .)"
record 1 "login: gh's app/ form of a bot author is not" "$(login app/dependabot)"
record 1 'login: an at sign before it is not' "$(login @maguerrieri)"
record 1 'login: a command after it is not' "$(login 'maguerrieri; touch pwned')"
record no 'and the value is not echoed' "$(said pwned)"
record 1 'login: two lines are not' "$(run_raw $'maguerrieri\nsprue-works-bot\n' -R github.com/o/r login)"
record 1 'login: empty input is not' "$(run_raw '' -R github.com/o/r login)"
record 1 'login: a CR is not' "$(run_raw $'maguerrieri\r\n' -R github.com/o/r login)"
record 1 'login: a NUL is not' "$(cd "$tmp" && printf 'maguerrieri\000x\n' | "$BASH" "$script" -R github.com/o/r login 2>/dev/null; echo $?)"
record 1 'login: an unreadable tree login trusts nobody' "$(STUB_ME_FAIL=1 login maguerrieri)"
record yes 'and it says why' "$(said "can't read the tree's own login")"
record 1 'login: a malformed tree login trusts nobody' "$(STUB_ME='x;y' login maguerrieri)"

# Same-account mode: the tree's own login is the owner's, an admin, so no
# other admin is trusted (owner-check.sh exits 1 for them).
export STUB_PERMS='maguerrieri=admin coadmin=admin mate=write'
record 0 'same account: the tree'"'"'s own admin login is trusted' "$(STUB_ME=maguerrieri login maguerrieri)"
record 1 'same account: another admin is not' "$(STUB_ME=maguerrieri login coadmin)"
export STUB_PERMS='maguerrieri=admin coadmin=admin sprue-works-bot=write mate=write reader=read'

# Every read goes to -R's host.
record 0 'login: on another host' "$(REPO=ghe.example/o/r login maguerrieri)"
record 0 'and every read named that host' "$(grep -vc -- '--hostname ghe.example' "$tmp/args")"

# --- issue: its author ---------------------------------------------------------
record '0 Base branch: dev' 'issue: an unedited issue the owner wrote is trusted, its body printed' "$(issue)"
record 1 'and it read the issue once' "$(calls graphql)"
record '0 Base branch: dev' 'issue: an unedited issue the tree wrote is trusted' "$(STUB_AUTHOR=sprue-works-bot issue)"
record 1 'issue: one a collaborator wrote is not' "$(STUB_AUTHOR=mate issue)"
record '' 'and prints nothing' "$(STUB_AUTHOR=mate issue | cut -c3-)"
record yes 'and it says who wrote it' "$(said 'written by mate')"
record 1 'issue: one a stranger wrote is not' "$(STUB_AUTHOR=octocat issue)"
record 1 'issue: one a Bot wrote is not, even under the owner'"'"'s name' "$(STUB_AUTHOR_TYPE=Bot issue)"
record 0 'and the Bot is never checked by login' "$(STUB_AUTHOR_TYPE=Bot issue >/dev/null; calls 'collaborators/')"
record 1 'issue: one a deleted account wrote is not' "$(STUB_AUTHOR= issue)"
record 1 'issue: one a Mannequin wrote is not' "$(STUB_AUTHOR_TYPE=Mannequin issue)"

# --- issue: its edit history ---------------------------------------------------
c=2026-11-01T00:00:00Z e1=2026-11-02T00:00:00Z e2=2026-11-03T00:00:00Z e3=2026-11-04T00:00:00Z
record '0 Base branch: dev' 'issue: the owner'"'"'s issue, edited by the owner, is trusted' \
	"$(STUB_EDITOR=maguerrieri STUB_EDITED_AT=$e1 STUB_HISTORY="User/maguerrieri@$e1 User/maguerrieri@$c" issue)"
record 1 'and the owner was checked once' "$(calls 'collaborators/maguerrieri/')"
record '0 Base branch: dev' 'issue: the tree filed it and the owner edited it' \
	"$(STUB_AUTHOR=sprue-works-bot STUB_EDITOR=maguerrieri STUB_EDITED_AT=$e1 STUB_HISTORY="User/maguerrieri@$e1 User/sprue-works-bot@$c" issue)"
record '0 Base branch: dev' 'issue: the owner filed it and the tree edited it' \
	"$(STUB_EDITOR=sprue-works-bot STUB_EDITED_AT=$e1 STUB_HISTORY="User/sprue-works-bot@$e1 User/maguerrieri@$c" issue)"
record 1 'issue: the tree filed it and a collaborator edited it' \
	"$(STUB_AUTHOR=sprue-works-bot STUB_EDITOR=mate STUB_EDITED_AT=$e1 STUB_HISTORY="User/mate@$e1 User/sprue-works-bot@$c" issue)"
record yes 'and it says who edited it' "$(said 'edited by mate')"
record 1 'issue: a collaborator'"'"'s edit counts even when the owner edited it after' \
	"$(STUB_AUTHOR=sprue-works-bot STUB_EDITOR=maguerrieri STUB_EDITED_AT=$e2 STUB_HISTORY="User/maguerrieri@$e2 User/mate@$e1 User/sprue-works-bot@$c" issue)"
record 1 'issue: so does a reader'"'"'s, two edits back' \
	"$(STUB_EDITOR=maguerrieri STUB_EDITED_AT=$e3 STUB_HISTORY="User/maguerrieri@$e3 User/maguerrieri@$e2 User/reader@$e1 User/maguerrieri@$c" issue)"
record 1 'issue: an edit by a Bot, even under the owner'"'"'s name' \
	"$(STUB_EDITOR=maguerrieri STUB_EDITED_AT=$e2 STUB_HISTORY="User/maguerrieri@$e2 Bot/maguerrieri@$e1 User/maguerrieri@$c" issue)"
record 1 'issue: an edit GitHub names no editor for (a deleted account)' \
	"$(STUB_EDITOR=maguerrieri STUB_EDITED_AT=$e2 STUB_HISTORY="User/maguerrieri@$e2 /@$e1 User/maguerrieri@$c" issue)"
record 1 'issue: a last editor that is a Bot' \
	"$(STUB_EDITOR=maguerrieri STUB_EDITOR_TYPE=Bot STUB_EDITED_AT=$e1 STUB_HISTORY="Bot/maguerrieri@$e1 User/maguerrieri@$c" issue)"
record 1 'issue: a last editor GitHub names no one for' \
	"$(STUB_EDITOR_TYPE= STUB_EDITED_AT=$e1 STUB_HISTORY="User/maguerrieri@$e1 User/maguerrieri@$c" issue)"

# The history's newest entry must agree with GraphQL's editor fields, and the
# history must be whole.
record 1 'issue: editor says the owner, but the newest edit is a collaborator'"'"'s' \
	"$(STUB_EDITOR=maguerrieri STUB_EDITED_AT=$e2 STUB_HISTORY="User/mate@$e2 User/maguerrieri@$c" issue)"
record 1 'issue: the newest edit is at another time than lastEditedAt' \
	"$(STUB_EDITOR=maguerrieri STUB_EDITED_AT=$e2 STUB_HISTORY="User/maguerrieri@$e1 User/maguerrieri@$c" issue)"
record 1 'issue: a last edit with an empty history' "$(STUB_EDITOR=maguerrieri STUB_EDITED_AT=$e1 issue)"
record 1 'issue: no last edit, but a history' "$(STUB_HISTORY="User/mate@$e1 User/maguerrieri@$c" issue)"
record 1 'issue: more than 100 edits' \
	"$(STUB_EDITOR=maguerrieri STUB_EDITED_AT=$e1 STUB_HISTORY="User/maguerrieri@$e1 User/maguerrieri@$c" STUB_TOTAL=101 issue)"
record yes 'and it says why' "$(said 'more than one read holds')"
record 1 'issue: a history that lists fewer edits than it counts' \
	"$(STUB_EDITOR=maguerrieri STUB_EDITED_AT=$e1 STUB_HISTORY="User/maguerrieri@$e1 User/maguerrieri@$c" STUB_TOTAL=3 issue)"
# An editor's login that would glob to a trusted one, where the script runs:
# it must be read as written, which no login can be.
mkdir -p "$tmp/User" && touch "$tmp/User/maguerrieri"
record 1 'issue: an editor login that would glob is never expanded' \
	"$(STUB_EDITOR='maguerri*' STUB_EDITED_AT=$e1 STUB_HISTORY="User/maguerri*@$e1 User/maguerrieri@$c" issue)"
rm -rf "$tmp/User"

# --- issue: the body it prints, and reads that fail ----------------------------
body=$'Base branch: dev\nDepends on #12\nISSUE_BODY_EOF\ntouch pwned'
record "0 $body" 'issue: prints the whole body from the same read, as data' "$(STUB_BODY=$body issue)"
[ -e "$tmp/pwned" ] && got=ran || got='did not run'
record 'did not run' 'and nothing in it runs' "$got"
record 0 'issue: an empty body prints nothing more' "$(STUB_BODY= issue)"
record 1 'issue: GraphQL refused, as behind the cloud proxy' "$(STUB_GQL_FAIL=1 issue)"
record yes 'and it names #419' "$(said '#419')"
record 1 'issue: a number that is no issue (a PR'"'"'s, say)' "$(STUB_NOT_ISSUE=1 issue)"
record 1 'issue: an unreadable tree login trusts no issue' "$(STUB_ME_FAIL=1 issue)"
record 0 'and nothing past the login was read' "$(STUB_ME_FAIL=1 issue >/dev/null; calls graphql)"
record 1 'issue: zero is no issue number' "$(issue 0)"
record 1 'issue: a leading zero' "$(issue 07)"
record 1 'issue: a hash sign before it' "$(issue '#7')"
record 1 'issue: eleven digits' "$(issue 12345678901)"
record 1 'issue: a command after it' "$(issue '7; touch pwned')"
record 0 'and nothing was read for it' "$(calls .)"
record 1 'issue: two lines' "$(run_raw $'7\n8\n' -R github.com/o/r issue)"
record '0 Base branch: dev' 'issue: reads it on the host and repo -R names' "$(REPO=ghe.example/acme/widgets issue)"
record 1 'and GraphQL went to that host' "$(calls 'graphql --hostname ghe.example -f owner=acme -f repo=widgets')"

# --- usage ---------------------------------------------------------------------
record 2 'usage: no -R' "$(run_raw $'7\n' issue)"
record yes 'and it says how to call it' "$(said usage)"
record 2 'usage: -R with no host' "$(run_raw $'7\n' -R o/r issue)"
record 2 'usage: -R with no value' "$(run_raw $'7\n' issue -R)"
record 2 'usage: no kind' "$(run_raw $'7\n' -R github.com/o/r)"
record 2 'usage: an unknown kind' "$(run_raw $'7\n' -R github.com/o/r pr)"
record 2 'usage: the value as an argument' "$(run_raw '' -R github.com/o/r issue 7)"
record 2 'usage: a repo named ..' "$(run_raw $'7\n' -R github.com/o/.. issue)"

# --- the heredoc SKILL.md shows, run as written ---------------------------------
# Only the repo, <kind> and <value> replaced, under bash, and zsh where it's
# installed (the Bash tool runs zsh): a hostile value is refused and nothing in
# it runs.
block=$(extract_block "$skill/SKILL.md" 'scripts/trusted-author.sh" -R HOST/OWNER/REPO <kind> <<')
[ -n "$block" ] && got=yes || got=no
record yes 'SKILL.md shows the heredoc' "$got"
shells=(bash)
command -v zsh >/dev/null 2>&1 && shells+=(zsh)
run_block() { # run_block <shell> <kind> <value>: the snippet's exit status
	local snippet
	snippet=$(printf '%s\n' "$block" | KIND=$2 VALUE=$3 awk '
		$0 == "<value>" { print ENVIRON["VALUE"]; next }
		{ gsub(/<kind>/, ENVIRON["KIND"]); gsub(/HOST\/OWNER\/REPO/, "github.com/o/r"); print }')
	(cd "$tmp" && CLAUDE_TICKET_WORKFLOW_ROOT=$plugin "$1" -c "$snippet" >/dev/null 2>&1)
	echo $?
}
hostile_shapes=(
	'a separator, then a command|maguerrieri; touch pwned'
	'an and-list|7 && touch pwned'
	'a command substitution|$(touch pwned)'
	'a backtick substitution|`touch pwned`'
	"a single-quote breakout|7'; touch pwned; '"
	'a double-quote breakout|7"; touch pwned; "'
	'an escaped substitution|7\$(touch pwned)'
)
for sh in "${shells[@]}"; do
	record 0 "the snippet passes the owner's login ($sh)" "$(run_block "$sh" login maguerrieri)"
	record 0 "the snippet passes the owner's issue ($sh)" "$(run_block "$sh" issue 7)"
	for entry in "${hostile_shapes[@]}"; do
		shape=${entry%%|*}
		value=${entry#*|}
		for kind in login issue; do
			rm -f "$tmp/pwned"
			record 1 "the snippet refuses $shape as a $kind ($sh)" "$(run_block "$sh" "$kind" "$value")"
			[ -e "$tmp/pwned" ] && got=ran || got='did not run'
			record 'did not run' "nothing in $shape runs as a $kind ($sh)" "$got"
		done
	done
done

# --- the docs ------------------------------------------------------------------
# Every command form of the script in the skills gives it -R, a kind and then a
# quoted heredoc, never the value as an argument or a here-string.
bad=$(grep -rnE "trusted-author\.sh[\"']?( |\$)" "$plugin/skills" --include='*.md' |
	grep -vE "trusted-author\.sh[\"']? -R [^ ]+ (login|issue|<kind>) <<'" || true)
record '' 'no doc passes the value but in a quoted heredoc' "$bad"
grep -qF '**Trusted text.**' "$skill/SKILL.md" && got=yes || got=no
record yes 'START Step 2 defines Trusted text' "$got"
for file in phases/spawn.md phases/epic.md trackers/github.md trackers/jira.md github-rest.md; do
	grep -qF '*Trusted text*' "$skill/$file" && got=yes || got=no
	record yes "$file points to Trusted text" "$got"
done
# Projects mode and FILE name the rule where they handle an issue's base.
grep -E '^- \*\*START\*\* runs Step 1' "$skill/SKILL.md" | grep -qF '*Trusted text*' && got=yes || got=no
record yes "Projects mode's START takes the issue's base only through Trusted text" "$got"
# A spawner that stacks a child by its dependency line runs the check first,
# since the child takes no line from text that fails it.
grep -qF "run that check's \`issue\` form on the issue yourself" "$skill/phases/spawn.md" && got=yes || got=no
record yes "SPAWN Step 1 runs the issue form before relying on a dependency line" "$got"
grep -qF '*Trusted text* check' "$skill/roles/planner.md" && got=yes || got=no
record yes "the planner's stacking route names the check" "$got"
grep -qF 'launder' "$skill/SKILL.md" && got=yes || got=no
record yes 'FILE writes no base copied from fetched text' "$got"
# The trusted-author definition lives in one place: the old prose pair is gone.
count=$(grep -rcF 'or a login `scripts/owner-check.sh` exits 0 for' "$skill" --include='*.md' | awk -F: '{ s += $2 } END { print s + 0 }')
record 0 'no phase restates the trusted-author check by hand' "$count"

finish
