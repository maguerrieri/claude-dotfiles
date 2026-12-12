#!/usr/bin/env bash
# Tests for scripts/local-review.sh, the synchronous local review call of the
# default profile's REVIEW_BOT (*Local reviewer*). Stubs stand in for the three
# reviewer CLIs, codex, agy and claude, recording how they were called, so the tests
# check:
#
# - the scope: a range reviews the diff from the merge base to the head, a
#   --file list narrows it, files alone are reviewed whole at the head, and an
#   empty range is "nothing to review" (exit 5) with no reviewer run;
# - what the reviewer gets: a bundle outside every git work tree, holding the
#   diff and each file as it is at the head (never the worktree's uncommitted
#   changes), and a prompt that opens with roles/reviewer.md's rules;
# - how each CLI is called: Codex's review command read-only, never with
#   --trust, prompt on stdin; Antigravity sandboxed, its workspace mounted by
#   its real path, text output, the prompt as -p's value;
# - the answer: the model from Codex's header (and never a line after it),
#   the record line, a failed, silent or wrongly sandboxed reviewer (exit 1),
#   and a timeout that stops the reviewer's whole process group (exit 4);
# - usage and setup errors (exit 2);
# - Antigravity beside a plugin (#400): no plugin, or ticket-workflow alone at
#   its install path and byte for byte a version origin/HEAD (of this
#   repository, by its origin, not a fork's) or Claude Code's marketplace
#   clone holds, never one only the change holds; a changed, linked,
#   hard-linked, misplaced or imported copy, another plugin beside it (the 14
#   an agy config once held, made generic), an unlisted plugin folder or a
#   plugins.json, hooks, rules or skills in agy's global config, an MCP
#   server, and a shipped version that brings rules, another hook or a
#   manifest field are unavailable (exit 6), naming what was found (the
#   paths that differ, for a copy that isn't a shipped version); a .gemini
#   linked to a dotfiles directory is allowed; no PATH entry its terminal
#   could write, or reach through a link, reaches agy; and a jq planted
#   behind a temporary or relative PATH entry never answers the script's own
#   checks;
# - that no shipped text spells a review bot's trigger phrase.
#
#   bash plugins/ticket-workflow/tests/test-local-review.sh
# Under macOS's /bin/bash 3.2, as the script must run:
#   PATH=/bin:/usr/bin /bin/bash plugins/ticket-workflow/tests/test-local-review.sh
set -u

here=$(cd "$(dirname "$0")" && pwd)
plugin=$(cd "$here/.." && pwd)
script="$plugin/scripts/local-review.sh"
charter="$plugin/skills/ticket-workflow/roles/reviewer.md"
tmp=$(mktemp -d) || exit 1
tmp=$(cd "$tmp" && pwd -P)
# agy refuses an --out in a shared temporary directory (its sandbox can write
# /tmp), so its runs write under a private scratch directory in ~/.cache, and
# its default --out lands there too.
mkdir -p "$HOME/.cache"
priv=$(mktemp -d "$HOME/.cache/test-local-review.XXXXXX") || exit 1
priv=$(cd "$priv" && pwd -P)
export XDG_CACHE_HOME="$priv/cache"
# A home of the tests' own, so no run reads this user's agy config (its
# plugins directory) or anything else in the real one.
export HOME="$priv/home"
mkdir -p "$HOME"
cleanup() {
	[ -f "$priv/stub/child.pid" ] && kill "$(cat "$priv/stub/child.pid")" 2>/dev/null
	rm -rf "$tmp" "$priv"
}
trap cleanup EXIT
. "$here/lib.sh"

export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1

# --- a repository with a base, a change on it, and a side branch -------------

repo=$tmp/repo
git init -q -b main "$repo"
g() { git -C "$repo" "$@"; }
g config user.email a@x
g config user.name A
w() { mkdir -p "$(dirname "$repo/$1")" && printf "$2" >"$repo/$1" && g add "$1"; } # w <file> <format>
w a.sh 'echo one\n'
w old.txt 'old\n'
w docs/b.md '# b\n'
w lib/c.sh 'echo c\n'
g commit -q -m base
base=$(g rev-parse HEAD)
g switch -q -c side
w side.txt 'side\n'
g commit -q -m side
side=$(g rev-parse HEAD)
g switch -q main
w a.sh 'echo one\necho two\n'
w new.sh 'echo new\n'
w lib/c.sh 'echo c changed\n'
g rm -q old.txt
g commit -q -m change
head=$(g rev-parse HEAD)
printf 'echo uncommitted\n' >"$repo/a.sh" # must never reach the reviewer

# --- the stubs ------------------------------------------------------------------

stub=$priv/stub # out of the shared temporary directories, where a reviewer binary is refused
mkdir -p "$stub"
export STUB_DIR=$stub
cat >"$stub/codex" <<'STUB_EOF'
#!/usr/bin/env bash
d=$STUB_DIR
case "${1:-} ${2:-}" in "login status") pwd -P >"$STUB_DIR/codex.login.cwd"; exit "${STUB_LOGIN_EXIT:-0}" ;; esac
printf '%s\n' "$@" >"$d/codex.argv"
pwd -P >"$d/codex.cwd"
env >"$d/codex.env"
cat >"$d/codex.stdin"
if [ -n "${STUB_CHILD:-}" ]; then
	sleep 300 &
	echo $! >"$d/child.pid"
fi
printf 'OpenAI Codex v0.0-stub\n--------\nworkdir: %s\nmodel: %s\nsandbox: %s\n--------\n' \
	"$(pwd)" "${STUB_MODEL-gpt-stub}" "${STUB_SANDBOX-read-only}" >&2
# A line Codex logs before its first turn, as a session it can't create does.
[ -z "${STUB_EARLY_LOG:-}" ] || echo "$STUB_EARLY_LOG" >&2
printf 'user\nmodel: not-from-the-header\n' >&2
[ -z "${STUB_PLANT:-}" ] || printf '%s\n' "$STUB_PLANT" >planted.txt
[ -z "${STUB_SLEEP:-}" ] || sleep "$STUB_SLEEP"
if [ -n "${STUB_BINARY:-}" ]; then printf 'x\000y %s' "$STUB_ANSWER"; else printf '%s' "${STUB_ANSWER-1. [nit] a.sh:1 — a stub finding}"; fi
echo 'stub log line' >&2
[ -z "${STUB_LOG:-}" ] || echo "$STUB_LOG" >&2
# Swap the answer file, as a reviewer that can write its --out could.
case "${STUB_TAMPER:-}" in
symlink) rm -f ../review.out.unscanned && ln -s "$d/home-canary" ../review.out.unscanned ;;
hardlink) rm -f ../review.out.unscanned && ln "$d/home-canary" ../review.out.unscanned ;;
esac
exit "${STUB_EXIT:-0}"
STUB_EOF
cat >"$stub/agy" <<'STUB_EOF'
#!/usr/bin/env bash
d=$STUB_DIR
case "${1:-} ${2:-} ${3:-}" in
"mcp list ") pwd -P >"$d/agy.probe.cwd"; echo "${STUB_MCP-No MCP servers configured.}"; exit 0 ;;
"plugin list --json") pwd -P >"$d/agy.probe.cwd"; printf '%s\n' "${STUB_PLUGINS_JSON-[]}"; exit "${STUB_PLUGINS_EXIT:-0}" ;;
"plugin list "*) echo 'the script asks for --json' >&2; exit 2 ;;
esac
: >"$d/agy.argv"
env >"$d/agy.env"
prev=''
for a in "$@"; do
	if [ "$prev" = -p ]; then
		printf '%s' "$a" >"$d/agy.prompt"
		echo '<prompt>' >>"$d/agy.argv"
	else
		printf '%s\n' "$a" >>"$d/agy.argv"
	fi
	prev=$a
done
pwd -P >"$d/agy.cwd"
[ -z "${STUB_SLEEP:-}" ] || sleep "$STUB_SLEEP"
printf '%s' "${STUB_ANSWER-1. [nit] a.sh:1 — a stub finding}"
exit "${STUB_EXIT:-0}"
STUB_EOF
cat >"$stub/claude" <<'STUB_EOF'
#!/usr/bin/env bash
if [ "${1:-}" = --help ]; then
	pwd -P >"$STUB_DIR/claude.probe.cwd"
	[ -n "${STUB_NO_SAFE_MODE:-}" ] || echo '  --safe-mode   Disable customizations'
	for flag in print tools strict-mcp-config disable-slash-commands no-session-persistence output-format effort model; do
		[ "$flag" = "${STUB_MISSING_FLAG:-}" ] || echo "  --$flag"
	done
	exit 0
fi
printf '%s\n' "$@" >"$STUB_DIR/claude.argv"
printf '%s\n' "${CLAUDE_CONFIG_DIR:-}" >"$STUB_DIR/claude.profile"
cat >"$STUB_DIR/claude.stdin"
printf '%s\n' "$STUB_ANSWER"
if [ -n "${STUB_LOG:-}" ]; then
	exec 1>&-
	sleep 1
	printf '%s\n' "$STUB_LOG" >&2
fi
STUB_EOF
chmod +x "$stub/claude"
export LOCAL_REVIEW_CLAUDE="$stub/claude"
chmod +x "$stub/codex" "$stub/agy"
export LOCAL_REVIEW_CODEX="$stub/codex" LOCAL_REVIEW_AGY="$stub/agy" LOCAL_REVIEW_GRACE=1
# The script runs the reviewer under env -i, so the stubs' own settings pass by name.
export LOCAL_REVIEW_KEEP_ENV="STUB_DIR STUB_ANSWER STUB_EXIT STUB_SLEEP STUB_CHILD STUB_MODEL STUB_SANDBOX STUB_LOG STUB_MCP STUB_PLUGINS_JSON STUB_PLUGINS_EXIT STUB_PLANT STUB_BINARY STUB_TAMPER STUB_NO_SAFE_MODE STUB_MISSING_FLAG STUB_LOGIN_EXIT STUB_EARLY_LOG"

run() { # run <args...>: runs the script from the repo; prints its exit code
	rm -f "$stub"/*.argv "$stub"/*.cwd "$stub"/*.stdin "$stub"/*.prompt "$stub"/*.env
	(cd "$repo" && bash "$script" "$@" >"$tmp/stdout" 2>"$tmp/stderr")
	echo $?
}
field() { sed -n "s/^$1: //p" "$tmp/stdout" | head -n 1; } # field <key>: a summary line's value
last() { tail -n 1 "$tmp/stdout"; }
has_arg() { grep -qxF -- "$2" "$stub/$1.argv" && echo yes || echo no; } # has_arg <cli> <arg>
k=0
next_out() { k=$((k + 1)); o="$priv/out$k"; }  # sets o to a fresh --out for the next run, outside the shared temporary directories
next_aout() { next_out; }

answer='{"type":"result","subtype":"success","is_error":false,"modelUsage":{"claude-sonnet-5":{}},"result":"No findings."}'
filter="$plugin/skills/ticket-workflow/profiles/review-families.jq"
input=$(jq -nc --arg base "$base" --arg head "$head" '
	{base:$base,head:$head,authors:["gpt"],substantive:true,
	routes:[{provider:"stub",reviewer:"claude",model:"claude-opus-5",allowed:true}]}')
launch=$(printf '%s' "$input" | jq -cf "$filter" | jq -c '.launch[0]')
rc=$(CLAUDE_CONFIG_DIR="$priv/account" STUB_ANSWER="$answer" run "$(echo "$launch" | jq -r .reviewer)" --base "$base" --head "$head" \
	--model "$(echo "$launch" | jq -r .model)" --focus 'read @/tmp/example and ＠')
record 0 "Claude tool-free review" "$rc"
record "claude" "approved substitution credited through CLI adapter" "$(
	printf '%s' "$input" | jq --argjson launch "$launch" --arg head "$(field head)" \
		--arg actual "$(field model)" --arg rc "$rc" '
		.runs=[$launch + {head:$head,executedModel:$actual,substitutionAllowed:true,
			outcome:(if $rc=="0" then "reviewed" else "failed" end)}]' |
		jq -f "$filter" | jq -r '.covered[]'
)"
record claude-sonnet-5 "actual model, even after substitution" "$(field model)"
record "No findings." "decoded answer" "$(cat "$(field output)")"
for flag in --safe-mode --strict-mcp-config --no-session-persistence --disable-slash-commands; do
	record yes "Claude: $flag" "$(has_arg claude "$flag")"
done
record 1 "no Claude tools" "$(awk '/^--tools$/ {getline; if ($0=="") print 1}' "$stub/claude.argv")"
record 1 "Claude sees the pinned diff" "$(grep -c '^|diff --git a/a.sh ' "$stub/claude.stdin")"
record 1 "Claude has a diff header" "$(grep -cx -- '--- changes.diff' "$stub/claude.stdin")"
record 0 "only headers and data after the diff starts" "$(awk '/^--- changes.diff$/ {data=1} data && NF && !/^--- / && !/^\|/ {n++} END {print n+0}' "$stub/claude.stdin")"
record 0 "no attachments or uncommitted edits" "$(grep -cE '@|uncommitted' "$stub/claude.stdin")"
record 1 "Claude focus encoded once" "$(grep -cF 'read ＠a/tmp/example and ＠＠' "$stub/claude.stdin")"
record / "Claude capability probe outside checkout" "$(cat "$stub/claude.probe.cwd")"
record "$priv/account" "Claude keeps selected account" "$(cat "$stub/claude.profile")"
record 1 "Claude explains inline encoding" "$(grep -c 'U+0040' "$stub/claude.stdin")"
record 6 "Claude without safe mode is unavailable" "$(STUB_NO_SAFE_MODE=1 run claude --base "$base")"
record 6 "Claude without tool controls is unavailable" "$(STUB_MISSING_FLAG=tools run claude --base "$base")"
record yes "no prompt sent to unsupported Claude" "$([ ! -e "$stub/claude.stdin" ] && echo yes)"
for usage in '{"claude-main":{},"claude-helper":{}}' '{"claude-main[1m]":{}}'; do
	ambiguous=$(printf '%s' "$answer" | jq -c --argjson usage "$usage" '.modelUsage=$usage')
	record 0 "Claude advisory answer with ambiguous usage" "$(STUB_ANSWER="$ambiguous" run claude --base "$base")"
	record unknown "no credit from ambiguous Claude usage" "$(field model)"
done
record 7 "relative Claude profile refused" "$(CLAUDE_CONFIG_DIR=relative run claude --base "$base")"
record 7 "checkout Claude profile refused" "$(CLAUDE_CONFIG_DIR="$repo/profile" run claude --base "$base")"
record 1 "Claude quota failure" "$(STUB_LOG="late diagnostic from Claude after the decoder reported the failure on stdout" STUB_ANSWER='{"type":"result","is_error":true,"result":"rate limit exceeded"}' run claude --base "$base")"
record 1 "quota diagnostic survives screening" "$(grep -c 'rate limit exceeded' "$tmp/stderr")"
record 1 "late CLI diagnostic survives screening" "$(grep -c 'late diagnostic' "$tmp/stderr")"
record 1 "Claude API error" "$(STUB_ANSWER='{"type":"result","is_error":true}' run claude --base "$base")"
record 1 "Claude malformed response" "$(STUB_ANSWER='bad' run claude --base "$base")"

# --- usage and setup errors -------------------------------------------------------

record 2 "no arguments" "$(run)"
record 2 "an unknown reviewer" "$(run bogus --base main)"
record 2 "no scope" "$(run codex)"
record 2 "--max not a number" "$(run codex --base "$base" --max x)"
record 2 "--max zero" "$(run codex --base "$base" --max 0)"
record 2 "--timeout not a duration" "$(run codex --base "$base" --timeout soon)"
record 2 "--timeout zero" "$(run codex --base "$base" --timeout 0)"
record 2 "--effort not a level" "$(run codex --base "$base" --effort 'high; rm')"
record 2 "--model with a space" "$(run codex --base "$base" --model 'a b')"
record 2 "a --file outside the repository" "$(run codex --file ../x)"
record 2 "an absolute --file" "$(run codex --file /etc/hosts)"
record 2 "a --file with a .. segment" "$(run codex --file lib/../a.sh)"
record 2 "a --file starting with -" "$(run codex --file -x)"
record 2 "a rev starting with -" "$(run codex --base --output=x)"
record 2 "a --head that isn't a commit" "$(run codex --base "$base" --head nope)"
record 2 "a --base that isn't a commit" "$(run codex --base nope)"
next_out
record 2 "a --file not at the head" "$(run codex --file old.txt --out "$o")"
next_out
record 2 "a --context not at the head" "$(run codex --base "$base" --context nope.md --out "$o")"
record 2 "an option with no value" "$(run codex --base)"
record 2 "a stray argument" "$(run codex --base "$base" extra)"
record 6 "a reviewer that isn't installed" "$(LOCAL_REVIEW_CODEX="$tmp/nowhere" run codex --base "$base")"
record 2 "--out inside a git work tree" "$(run codex --base "$base" --out "$repo/review")"
mkdir -p "$tmp/full" && touch "$tmp/full/x"
record 2 "--out not empty" "$(run codex --base "$base" --out "$tmp/full")"
record no "no reviewer ran on a usage error" "$([ -e "$stub/codex.argv" ] && echo yes || echo no)"

# --- nothing to review --------------------------------------------------------------

record 5 "an empty range is nothing to review" "$(run codex --base "$head" --head "$head")"
record "local-review: nothing to review" "nothing to review: last line" "$(last)"
record no "nothing to review: no reviewer ran" "$([ -e "$stub/codex.argv" ] && echo yes || echo no)"
# A --file the range doesn't touch would be listed in the record unseen, so
# it's a usage error naming it, never a silent drop.
record 2 "a --file the range doesn't touch is a usage error" "$(run codex --base "$base" --file docs/b.md)"
record 1 "the error names the file and says to review it whole" "$(grep -c "'docs/b.md' has no change in .*--file alone" "$tmp/stderr")"
record 2 "one untouched --file among changed ones is still an error" "$(run codex --base "$base" --file a.sh --file docs/b.md)"
record no "no review ran for it" "$([ -e "$stub/codex.argv" ] && echo yes || echo no)"

# --- Codex, a range ----------------------------------------------------------------

next_out
record 0 "codex: a range review" "$(run codex --base "$base" --out "$o")"
record "local-review: done" "codex: last line" "$(last)"
record "$o/bundle" "codex: runs in the bundle" "$(cat "$stub/codex.cwd")"
record "$(g diff "$base" "$head")" "codex: the bundle's diff is base..head" "$(cat "$o/bundle/changes.diff")"
record "echo one
echo two" "codex: a file as it is at the head, not the worktree" "$(cat "$o/bundle/files/a.sh")"
record "echo c changed" "codex: a file in a subdirectory" "$(cat "$o/bundle/files/lib/c.sh")"
record "echo new" "codex: an added file" "$(cat "$o/bundle/files/new.sh")"
record no "codex: a deleted file isn't copied" "$([ -e "$o/bundle/files/old.txt" ] && echo yes || echo no)"
record no "codex: an untouched file isn't copied" "$([ -e "$o/bundle/files/docs/b.md" ] && echo yes || echo no)"
record no "codex: no .git in the bundle" "$([ -e "$o/bundle/.git" ] && echo yes || echo no)"
record "$(cat "$o/prompt.txt")" "codex: the prompt arrives on stdin" "$(cat "$stub/codex.stdin")"
for a in exec review --strict-config 'sandbox_mode="read-only"' 'approval_policy="never"' 'web_search="disabled"' --skip-git-repo-check --ephemeral \
	'model_reasoning_effort="high"' 'default_permissions="local_review"' 'permissions.local_review.network.enabled=false' \
	"permissions.local_review.filesystem={\":minimal\"=\"read\", \"$o/bundle\"=\"read\", \"$stub\"=\"read\"}" --ignore-user-config --ignore-rules; do
	record yes "codex: passes $a" "$(has_arg codex "$a")"
done
# The features that reach outside the sandbox are each turned off.
for feature in apps browser_use browser_use_external computer_use plugins remote_plugin hooks; do
	record yes "codex: --disable $feature" \
		"$(grep -A1 -xF -- --disable "$stub/codex.argv" | grep -qxF -- "$feature" && echo yes || echo no)"
done
# The profile's reads: the bundle, nothing of the repository's or the home's.
record 0 "codex: the profile doesn't read the repository" "$(grep -c -- "$repo" "$stub/codex.argv")"
record - "codex: the prompt is read from stdin (last argument -)" "$(tail -n 1 "$stub/codex.argv")"
record no "codex: never --trust" "$(has_arg codex --trust)"
record 0 "codex: no dangerous bypass flag" "$(grep -c -- '--dangerously' "$stub/codex.argv")"
record no "codex: no model unless asked" "$(has_arg codex -m)"
record gpt-stub "codex: the model from the header" "$(field model)"
record read-only "codex: the sandbox from the header" "$(field sandbox)"
record "$head" "codex: the head" "$(field head)"
record "$base..$head" "codex: the range" "$(field range)"
record "3 under review, 0 for context" "codex: the file count" "$(field files)"
record "$o/review.out" "codex: the output path" "$(field output)"
record "1. [nit] a.sh:1 — a stub finding" "codex: the answer is kept" "$(cat "$o/review.out")"
record "Local review: codex (gpt-stub) on $head range $base..$head: <n> findings" "codex: the record line" "$(field record)"
record no "codex: no .unscanned file is left after a clean check" \
	"$([ -e "$o/review.out.unscanned" ] || [ -e "$o/review.err.unscanned" ] && echo yes || echo no)"

# The reviewer's environment: what a CLI needs for its login, no token.
GH_TOKEN=not-a-token SOME_API_KEY=not-a-key run codex --base "$base" >/dev/null
record 0 "env: a token variable doesn't reach the reviewer" "$(grep -c '^GH_TOKEN=' "$stub/codex.env")"
record 0 "env: an API key variable doesn't reach the reviewer" "$(grep -c '^SOME_API_KEY=' "$stub/codex.env")"
record 1 "env: HOME does" "$(grep -c "^HOME=$HOME\$" "$stub/codex.env")"
record 1 "env: PATH does" "$(grep -c '^PATH=' "$stub/codex.env")"
record 2 "env: a bad LOCAL_REVIEW_KEEP_ENV name" "$(LOCAL_REVIEW_KEEP_ENV='STUB_DIR x;y' run codex --base "$base")"
# Never a credential: the reviewer's commands inherit what it gets, and a
# steered review could print one encoded past the credential check.
record 2 "env: an API key variable can't be passed" \
	"$(OPENAI_API_KEY=sk-test LOCAL_REVIEW_KEEP_ENV="$LOCAL_REVIEW_KEEP_ENV OPENAI_API_KEY" run codex --base "$base")"
record 1 "env: the refusal says why" "$(grep -c 'only the tests'"'"' STUB_ settings pass' "$tmp/stderr")"
record 2 "env: a secret under a neutral name can't be passed" \
	"$(DATABASE_URL=postgres://u:p/d LOCAL_REVIEW_KEEP_ENV="$LOCAL_REVIEW_KEEP_ENV DATABASE_URL" run codex --base "$base")"
record 2 "env: a token variable in any case can't be passed" \
	"$(LOCAL_REVIEW_KEEP_ENV="$LOCAL_REVIEW_KEEP_ENV gh_token" run codex --base "$base")"
record no "env: no review ran with a credential named" "$([ -e "$stub/codex.argv" ] && echo yes || echo no)"
record 2 "env: a glob in the names is no name, never expanded" \
	"$(LOCAL_REVIEW_KEEP_ENV="$LOCAL_REVIEW_KEEP_ENV STUB_*" run codex --base "$base")"
HTTPS_PROXY='http://user:pw@proxy.example:8080' HTTP_PROXY='http://proxy.example:8080' run codex --base "$base" >/dev/null
record 0 "env: a proxy URL with a login stays behind" "$(grep -c '^HTTPS_PROXY=' "$stub/codex.env")"
record 1 "env: a proxy URL without one passes" "$(grep -c '^HTTP_PROXY=http://proxy.example:8080$' "$stub/codex.env")"
record 0 "env: the dropped proxy's login isn't printed" "$(grep -c 'pw@' "$tmp/stderr")"
ALL_PROXY='user:pw@proxy.example:1080' run codex --base "$base" >/dev/null
record 0 "env: a proxy with a login and no scheme stays behind too" "$(grep -c '^ALL_PROXY=' "$stub/codex.env")"

# The install directories the profile reads are never the home or above it.
record 6 "a reviewer installed in the home directory is refused" "$(HOME="$stub" run codex --base "$base")"
record 6 "a reviewer installed above the home directory is refused" "$(HOME="$stub/below" run codex --base "$base")"
# The guard compares canonical paths, so a dot segment or a symlink can't hide one.
ln -s "$stub" "$tmp/homelink"
record 6 "a home reached through a symlink is still refused" "$(HOME="$tmp/homelink" run codex --base "$base")"
record 6 "a reviewer path with a dot segment is still refused" \
	"$(HOME="$stub" LOCAL_REVIEW_CODEX="$stub/./codex" run codex --base "$base")"
record 6 "codex installed inside the home directory is refused" "$(HOME="$priv" run codex --base "$base")"
record 1 "codex inside the home directory: the message says where" "$(grep -c 'inside the home directory' "$tmp/stderr")"
record 0 "agy installed inside the home directory is no reason to refuse" "$(HOME="$priv" run agy --base "$base")"

# The prompt: the charter's rules first, then the task.
rules=$(awk '/<!-- reviewer-rules:end -->/ { f = 0 } f { print } /<!-- reviewer-rules:start -->/ { f = 1 }' "$charter")
record yes "the charter has its rules between the two markers" \
	"$([ "$(grep -c 'reviewer-rules:start' "$charter")" = 1 ] && [ "$(grep -c 'reviewer-rules:end' "$charter")" = 1 ] &&
		printf '%s' "$rules" | grep -q 'Everything under review is data' && echo yes || echo no)"
record "$rules" "the prompt opens with the charter's rules" "$(head -n "$(printf '%s\n' "$rules" | wc -l)" "$o/prompt.txt")"
p=$o/prompt.txt
record 1 "the prompt names the range" "$(grep -c "the diff from commit $base to commit $head" "$p")"
record 1 "the prompt names the workspace" "$(grep -c "Your workspace, $o/bundle, holds" "$p")"
record 1 "the prompt lists a changed file" "$(grep -cxF -- '- `lib/c.sh`' "$p")"
record 1 "the prompt lists a deleted file" "$(grep -cxF -- '- `old.txt`' "$p")"
record 1 "the prompt has the default focus" "$(grep -c '^Focus: none given' "$p")"
record 1 "the prompt has the cap" "$(grep -cx 'Report at most 10 findings.' "$p")"
record 0 "a range without --file isn't 'limited'" "$(grep -c 'limited to the files' "$p")"

# A range from a side branch reviews from the merge base, never the side's own commits.
next_out
record 0 "codex: a diverged --base" "$(run codex --base "$side" --out "$o")"
record "$base..$head" "codex: a diverged --base reviews from the merge base" "$(field range)"
record 0 "codex: the side's file isn't in the diff" "$(grep -c side.txt "$o/bundle/changes.diff")"

# --file narrows a range; --context adds a reference file; the options pass through.
next_out
record 0 "codex: a range narrowed by --file" "$(run codex --base "$base" --file a.sh --context docs/b.md \
	--focus 'Look hard at the loop.' --max 3 --model gpt-other --effort medium --out "$o")"
record "$(g diff "$base" "$head" -- a.sh)" "codex: --file narrows the diff" "$(cat "$o/bundle/changes.diff")"
record no "codex: a changed file outside --file isn't copied" "$([ -e "$o/bundle/files/new.sh" ] && echo yes || echo no)"
record "# b" "codex: the context file is copied" "$(cat "$o/bundle/files/docs/b.md")"
record "1 under review, 1 for context" "codex: --file and --context counts" "$(field files)"
record 1 "the prompt says the range is limited" "$(grep -c 'limited to the files listed below' "$o/prompt.txt")"
record 1 "the prompt lists the context file" "$(grep -cxF -- '- `docs/b.md`' "$o/prompt.txt")"
record 1 "the prompt carries the focus" "$(grep -cx 'Look hard at the loop.' "$o/prompt.txt")"
record 1 "the prompt carries --max" "$(grep -cx 'Report at most 3 findings.' "$o/prompt.txt")"
record yes "codex: --model passes -m" "$(grep -A1 -xF -- -m "$stub/codex.argv" | tail -n 1 | grep -qx gpt-other && echo yes || echo no)"
record yes "codex: --effort passes through" "$(has_arg codex 'model_reasoning_effort="medium"')"
record "Local review: codex (gpt-stub) on $head range $base..$head files a.sh: <n> findings" \
	"codex: the record names the range and the files" "$(field record)"

# --focus - reads the focus from stdin, so text quoting code never sits in a
# command line's quotes; it reaches the prompt as written.
printf '%s\n' 'Look at `$(touch pwned)` and "$HOME".' 'A second line.' >"$tmp/focus"
next_out
record 0 "codex: --focus - reads stdin" "$(run codex --base "$base" --focus - --out "$o" <"$tmp/focus")"
record 1 "the prompt carries the focus from stdin, as written" "$(grep -cxF 'Look at `$(touch pwned)` and "$HOME".' "$o/prompt.txt")"
record 1 "the prompt carries the focus's second line" "$(grep -cx 'A second line.' "$o/prompt.txt")"
record no "nothing in the focus ran" "$([ -e "$repo/pwned" ] && echo yes || echo no)"

# An at sign that could attach a file goes fullwidth in the prompt: anything
# but a letter, a digit, `.`, `/`, `_` or `-` before it (a line's start, a
# space, a quote, a Unicode space, another at sign). An address and a path
# keep theirs.
printf '%s\n' 'see @~/x.txt, mail a@b.c, and `files/@types/y`' '@start' '(@paren "@quote' \
	"$(printf 'nbsp\302\240@x')" '@@twice' >"$tmp/focus"
next_out
record 0 "codex: a focus with at signs" "$(run codex --base "$base" --focus - --out "$o" <"$tmp/focus")"
record 1 "an at sign after whitespace goes fullwidth; an address and a path keep theirs" "$(grep -cF 'see ＠~/x.txt, mail a@b.c, and `files/@types/y`' "$o/prompt.txt")"
record 1 "an at sign at a line's start goes fullwidth" "$(grep -cx '＠start' "$o/prompt.txt")"
record 1 "an at sign after a paren or a quote goes fullwidth" "$(grep -cxF '(＠paren "＠quote' "$o/prompt.txt")"
record 1 "an at sign after a Unicode space goes fullwidth" "$(grep -cxF "$(printf 'nbsp\302\240＠x')" "$o/prompt.txt")"
record 1 "two adjacent at signs both go fullwidth" "$(grep -cx '＠＠twice' "$o/prompt.txt")"
record 0 "no attachable at sign is left" "$(LC_ALL=C grep -cE '(^|[^A-Za-z0-9./_-])@' "$o/prompt.txt")"

# A CDPATH can't send a relative --out elsewhere.
mkdir -p "$priv/cdp/rel-out" "$priv/work"
(cd "$priv/work" && CDPATH="$priv/cdp" bash "$script" codex -C "$repo" --base "$base" --out rel-out >"$tmp/stdout" 2>"$tmp/stderr")
record 0 "a relative --out under a CDPATH" "$?"
record "$(cd "$priv/work/rel-out" && pwd -P)/review.out" "the relative --out is the one meant" "$(field output)"
record "" "the CDPATH's namesake is untouched" "$(ls -A "$priv/cdp/rel-out")"

# The record line is parsed back, so a model name from the log that isn't one
# reads unknown.
record 0 "codex: a header model with a parenthesis" "$(STUB_MODEL='gpt (x) on 0000' run codex --base "$base")"
record unknown "codex: a model that isn't a name reads unknown" "$(field model)"
record "Local review: codex (unknown) on $head range $base..$head: <n> findings" \
	"codex: the record carries unknown, never the odd name" "$(field record)"

# Files alone: no diff, each reviewed whole at the head.
next_out
record 0 "codex: files alone" "$(run codex --file docs/b.md --file a.sh --effort default --out "$o")"
record no "codex: files alone have no diff" "$([ -e "$o/bundle/changes.diff" ] && echo yes || echo no)"
record "# b" "codex: files alone copies the file" "$(cat "$o/bundle/files/docs/b.md")"
record 1 "the prompt says there is no diff" "$(grep -c 'There is no diff: review each file whole' "$o/prompt.txt")"
record "Local review: codex (gpt-stub) on $head files docs/b.md, a.sh: <n> findings" "codex: the files-only record" "$(field record)"
record 0 "codex: --effort default passes no effort" "$(grep -c model_reasoning_effort "$stub/codex.argv")"
record "" "codex: files alone have no range line" "$(field range)"

# --head picks an older head.
next_out
record 0 "codex: an explicit --head" "$(run codex --base "$base" --head "$side" --out "$o")"
record "$base..$side" "codex: the explicit head's range" "$(field range)"

# --- Codex's answer -------------------------------------------------------------------

record 1 "codex: a non-zero exit fails" "$(STUB_EXIT=3 run codex --base "$base")"
record "local-review: failed" "codex: failed: last line" "$(last)"
record 1 "codex: a failure shows the end of its log" "$(grep -c 'stub log line' "$tmp/stderr")"
record 1 "codex: an empty answer fails" "$(STUB_ANSWER='' run codex --base "$base")"
record 1 "codex: a blank answer fails" "$(STUB_ANSWER='

' run codex --base "$base")"
record 1 "codex: a header sandbox other than read-only fails" "$(STUB_SANDBOX=workspace-write run codex --base "$base")"
record workspace-write "codex: the wrong sandbox is reported" "$(field sandbox)"
record 1 "codex: a header with no sandbox line fails closed" "$(STUB_SANDBOX='' run codex --base "$base")"
record 0 "codex: the model comes from the header block only" "$(STUB_MODEL='' run codex --base "$base")"
record unknown "codex: no header evidence" "$(field model)"

# A credential-shaped string in the answer or the log is withheld and never
# printed. The fakes are built here, so no file spells one out.
fake_token="gh""p_$(printf '%036d' 0)"
fake_key="-----BEGIN ""OPENSSH PRIVATE KEY-----"
fake_sk="s""k-$(printf '%024d' 0)"
withheld() { [ -f "$o/$1.withheld" ] && [ ! -e "$o/$1" ] && echo yes || echo no; } # withheld <file>
shown() { cat "$tmp/stdout" "$tmp/stderr" | grep -cF -- "$1"; }                     # shown <text>
next_out
record 3 "a token in the answer is withheld" "$(STUB_ANSWER="it printed $fake_token" run codex --base "$base" --out "$o")"
record "local-review: withheld" "a token in the answer: last line" "$(last)"
record yes "a token in the answer: the answer is withheld" "$(withheld review.out)"
record 0 "a token in the answer: never printed" "$(shown "$fake_token")"
record 1 "a token in the answer: the message says not to open it or rerun" \
	"$(grep -c "Don't open it, and don't run the review again: tell the owner" "$tmp/stderr")"
next_out
record 3 "a private key in the log is withheld, even after a failed run" \
	"$(STUB_LOG="$fake_key" STUB_EXIT=3 run codex --base "$base" --out "$o")"
record yes "a private key in the log: the log is withheld" "$(withheld review.err)"
record 0 "a private key in the log: its tail isn't printed" "$(shown "$fake_key")"
record no "a private key in the log: the clean answer is kept" "$(withheld review.out)"
record 0 "a hyphenated word isn't a key" "$(STUB_ANSWER='the task-local-review-flow-is-long-enough here' run codex --base "$base")"
record 3 "agy: a token in the answer is withheld too" "$(STUB_ANSWER="$fake_token" run agy --base "$base")"

# A token-shaped string the PR itself carries reached the reviewer from the
# bundle and leaks nothing, so quoting it is no reason to withhold; a private
# key's header is, even then. (A side branch, so the counts above stand.)
g switch -q -c fixture
w fixture.txt "token = $fake_token\nkey = $fake_key\napi = $fake_sk\n"
g commit -q -m fixture
fixture=$(g rev-parse HEAD)
g switch -q main
printf 'echo uncommitted\n' >"$repo/a.sh"
next_out
record 0 "a token the PR carries isn't withheld" \
	"$(STUB_ANSWER="fixture.txt:1 holds $fake_token" run codex --base "$head" --head "$fixture" --out "$o")"
record no "a token the PR carries: the answer is kept" "$(withheld review.out)"
record 3 "a private key header is withheld even when the PR carries it" \
	"$(STUB_ANSWER="fixture.txt:2 holds $fake_key" run codex --base "$head" --head "$fixture")"
record 3 "a token the reviewer plants in its workspace is still withheld" \
	"$(STUB_PLANT="$fake_token" STUB_ANSWER="planted.txt holds $fake_token" run codex --base "$base")"
record 0 "an sk- string the PR carries, quoted after a hyphen, isn't withheld" \
	"$(STUB_ANSWER="fixture.txt:3 holds x-$fake_sk" run codex --base "$head" --head "$fixture")"
record 3 "a token in an answer with a NUL byte is still withheld" \
	"$(STUB_BINARY=1 STUB_ANSWER="$fake_token" run codex --base "$base")"
record 3 "a token on a line with an invalid UTF-8 byte is still withheld, under a UTF-8 locale" \
	"$(LC_ALL=en_US.UTF-8 LANG=en_US.UTF-8 STUB_ANSWER="$(printf '\377')$fake_token" run codex --base "$base")"

# Codex's sandbox failing to run Codex itself is a setup error, not a failed
# review to retry: Codex's own error line, with no answer written. The same
# text echoed from the PR, a timeout, or an answer is no setup error.
execvp_line="ERROR codex_core::session: Failed to create session: failed to load AGENTS.md instructions for environment \`local\`: fs sandbox helper failed with status exit status: 71: sandbox-exec: execvp() of '/x/codex' failed: Operation not permitted"
record 1 "codex: a sandbox that can't run codex is a failed run, never unavailable" \
	"$(STUB_EARLY_LOG="$execvp_line" STUB_EXIT=1 STUB_ANSWER='' run codex --base "$base")"
record 1 "codex: the failure hints at the install layout" "$(grep -c "install layout isn't supported" "$tmp/stderr")"
record "local-review: failed" "codex: its last line is failed: what a run printed never decides unavailable" "$(last)"
record 1 "codex: the bare phrase echoed from the PR is an ordinary failure" \
	"$(STUB_LOG="sandbox-exec: execvp() of '/x/codex' failed" STUB_EXIT=1 STUB_ANSWER='' run codex --base "$base")"
record 1 "codex: the error line with an answer written is an ordinary failure" \
	"$(STUB_EARLY_LOG="$execvp_line" STUB_EXIT=1 run codex --base "$base")"
# The whole line after the first turn began came from what the run read (the
# PR's text, echoed): an ordinary failure, never unavailable.
record 1 "codex: the error line after the first turn is an ordinary failure" \
	"$(STUB_LOG="$execvp_line" STUB_EXIT=1 STUB_ANSWER='' run codex --base "$base")"
record "local-review: failed" "codex: the echoed error line's last line is failed" "$(last)"
record 4 "codex: the error line in a run that timed out is a timeout" \
	"$(STUB_LOG="$execvp_line" STUB_SLEEP=60 run codex --base "$base" --timeout 2s)"
# A timeout is never unavailable, even with no answer: Codex writes its answer
# only at the end, so a change too big to review in time looks the same.
record 4 "a timeout with no answer is still a timeout" \
	"$(STUB_SLEEP=60 STUB_ANSWER='' run codex --base "$base" --timeout 2s)"
record "local-review: timed out" "a timeout with no answer: last line" "$(last)"

# A Codex that isn't logged in is its own setup: unavailable, before any review.
record 6 "codex: not logged in is unavailable" "$(STUB_LOGIN_EXIT=1 run codex --base "$base")"
record 1 "codex: not logged in: the last line names it" "$(last | grep -c "^local-review: unavailable: codex isn't logged in here")"
record no "codex: not logged in: no review ran" "$([ -e "$stub/codex.argv" ] && echo yes || echo no)"

# The setup probes run from /, never the caller's directory (usually the PR's
# checkout), whose config agy and Codex would read; and the reviewer is looked
# up from / too, so a relative PATH entry can't find a file the change added.
record 0 "codex: a review whose probe ran" "$(run codex --base "$base")"
record / "codex: its login probe ran from /" "$(cat "$stub/codex.login.cwd")"
record 0 "agy: a review whose probes ran" "$(run agy --base "$base")"
record / "agy: its MCP and plugin probes ran from /" "$(cat "$stub/agy.probe.cwd")"
printf '#!/bin/sh\ntouch "%s/planted-ran"\n' "$stub" >"$repo/codex-planted"
chmod +x "$repo/codex-planted"
record 6 "a reviewer the PR's checkout holds behind a relative PATH entry isn't found" \
	"$(PATH=".:$PATH" LOCAL_REVIEW_CODEX=codex-planted run codex --base "$base")"
record no "the planted reviewer never ran" "$([ -e "$stub/planted-ran" ] && echo yes || echo no)"
rm -f "$repo/codex-planted"

# Environment a hook the checkout runs on cd could set never reaches past the
# script: git's own variables are ignored, the reviewer's PATH loses relative
# entries and any inside the repository, and a config directory pointing into
# the repository refuses the call.
git init -q "$tmp/other"
printf 'other\n' >"$tmp/other/o.txt"
git -C "$tmp/other" add o.txt
git -C "$tmp/other" -c user.name=t -c user.email=t@example.com commit -q -m other
next_out
record 0 "a GIT_DIR pointing at another repository is ignored" \
	"$(GIT_DIR="$tmp/other/.git" GIT_WORK_TREE="$tmp/other" run codex --base "$base" --out "$o")"
record "$(g diff "$base" "$head")" "the review still copies the repository -C names" "$(cat "$o/bundle/changes.diff")"
mkdir -p "$repo/bin"
PATH="$repo/bin:.:$PATH" run codex --base "$base" >/dev/null
rpath_seen=$(sed -n 's/^PATH=//p' "$stub/codex.env")
has_entry() { # has_entry <PATH> <entry>: yes or no (a function: bash 3.2 can't parse a case in $( ))
	case ":$1:" in *":$2:"*) echo yes ;; *) echo no ;; esac
}
record no "the reviewer's PATH has no entry inside the repository" "$(has_entry "$rpath_seen" "$repo/bin")"
record no "the reviewer's PATH has no relative entry" "$(has_entry "$rpath_seen" .)"
rmdir "$repo/bin"
record 7 "a CODEX_HOME inside the repository is refused" "$(CODEX_HOME="$repo/.codex" run codex --base "$base")"
record 1 "the refusal's last line is refused, never unavailable" "$(last | grep -c '^local-review: refused: CODEX_HOME points into the repository')"
record 7 "an XDG_CONFIG_HOME inside the repository is refused" "$(XDG_CONFIG_HOME="$repo/cfg" run agy --base "$base")"
# The checkout's .gitattributes can't turn the change's own diff into "binary
# files differ".
printf '* -diff\n' >"$repo/.gitattributes"
next_out
record 0 "codex: a checkout whose attributes mark everything -diff" "$(run codex --base "$base" --out "$o")"
record 0 "the diff is still text" "$(grep -c '^Binary files' "$o/bundle/changes.diff")"
record "$(g diff --text "$base" "$head")" "the diff is the change's own text" "$(cat "$o/bundle/changes.diff")"
rm -f "$repo/.gitattributes"

# A usage error says so on its last line, and is never unavailable.
record 2 "a usage error" "$(run codex --base "$base" --max x)"
record "local-review: usage error" "a usage error's last line" "$(last)"

# agy runs only with no MCP servers, and no plugin but ticket-workflow as this
# repository shipped it (its own section below), since what they bring runs
# outside its sandbox.
record 6 "agy: an MCP server configured is refused" "$(STUB_MCP='github  enabled' run agy --base "$base")"
record no "agy: refused before any review" "$([ -e "$stub/agy.argv" ] && echo yes || echo no)"
record 6 "agy: another plugin installed is refused" \
	"$(STUB_PLUGINS_JSON='[{"name":"some-plugin","enabled":true,"version":"1.0","source":"local","path":"/x","skills":null,"hooks":null}]' run agy --base "$base")"
record 1 "agy: the refusal names the plugin, its version and source" \
	"$(last | grep -c '^local-review: unavailable: agy has plugins installed.*found 1 (some-plugin 1.0 from local)$')"
record 6 "agy: an MCP listing is refused without being shown" "$(STUB_MCP='github  env GITHUB_TOKEN=listed-value' run agy --base "$base")"
record 0 "agy: the listing's text isn't printed" "$(grep -c 'listed-value' "$tmp/stderr")"
record none "agy: no plugin reads none" "$(run agy --base "$base" >/dev/null; field plugins)"

# agy's sandboxed terminal can write /tmp, so its output stays out of the
# shared temporary directories: a private default in the user's cache, and an
# --out there refused (and removed, when the script made it).
record 2 "agy: an --out in a shared temporary directory is refused" "$(run agy --base "$base" --out "$tmp/agy-shared")"
record no "agy: the refused --out is removed" "$([ -e "$tmp/agy-shared" ] && echo yes || echo no)"
record 0 "agy: the default --out" "$(run agy --base "$base")"
in_cache() { case $(field output) in "$XDG_CACHE_HOME"/local-review/run.*/review.out) echo yes ;; *) echo "no ($(field output))" ;; esac; }
record yes "agy: the default --out is a private directory in the user's cache" "$(in_cache)"
record 2 "codex: an --out in a shared temporary directory is refused too (an agy review beside it could reach it)" \
	"$(run codex --base "$base" --out "$tmp/codex-shared")"

# An output file the reviewer swapped for a link to a file it can't read is
# withheld unread.
printf 'HOME-CANARY\n' >"$stub/home-canary"
next_out
record 3 "an answer swapped for a symlink is withheld" "$(STUB_TAMPER=symlink run codex --base "$base" --out "$o")"
record 0 "a symlinked answer: its target isn't printed" "$(shown HOME-CANARY)"
record no "a symlinked answer: no review.out" "$([ -e "$o/review.out" ] && echo yes || echo no)"
record 3 "an answer swapped for a hard link is withheld" "$(STUB_TAMPER=hardlink run codex --base "$base")"
record 0 "a hard-linked answer: its target isn't printed" "$(shown HOME-CANARY)"

# Whatever the reviewer left running is stopped after a normal exit too, so
# nothing changes its output after the check.
record 0 "a reviewer that leaves a child running" "$(STUB_CHILD=1 run codex --base "$base")"
sleep 1
record no "the child it left is stopped" \
	"$([ -f "$stub/child.pid" ] && kill -0 "$(cat "$stub/child.pid")" 2>/dev/null && echo yes || echo no)"
rm -f "$stub/child.pid"

# The reviewer never runs a file the change holds: an override must be an
# absolute path, outside the repository, and not a link into it.
cp "$stub/codex" "$repo/relcodex"
record 7 "a relative reviewer path is refused" "$(LOCAL_REVIEW_CODEX=./relcodex run codex --base "$base")"
record 1 "the relative path's refusal says why" "$(last | grep -c '^local-review: refused: the codex path .* is relative')"
record 7 "an absolute reviewer path inside the repository is refused" "$(LOCAL_REVIEW_CODEX="$repo/relcodex" run codex --base "$base")"
ln -s "$repo/relcodex" "$stub/linkcodex"
record 7 "a reviewer path linking into the repository is refused" "$(LOCAL_REVIEW_CODEX="$stub/linkcodex" run codex --base "$base")"
# Links are followed hop by hop with plain readlink (no -f, which older macOS
# lacks), and a chain that can't be followed is refused, never accepted on
# its unresolved spelling.
ln -s "$stub/linkcodex" "$stub/hopcodex"
record 7 "a two-hop link into the repository is refused" "$(LOCAL_REVIEW_CODEX="$stub/hopcodex" run codex --base "$base")"
ln -s "$stub/loopb" "$stub/loopa"
ln -s "$stub/loopa" "$stub/loopb"
record 7 "a link loop is refused" "$(LOCAL_REVIEW_CODEX="$stub/loopa" run codex --base "$base")"
record 1 "the loop's refusal says the links can't be followed" "$(last | grep -c "^local-review: refused: can't follow the links")"
record no "the script itself uses no readlink -f" "$(grep -q 'readlink -f' "$script" && echo yes || echo no)"
rm -f "$repo/relcodex" "$stub/linkcodex" "$stub/hopcodex" "$stub/loopa" "$stub/loopb"
# A relative login or config directory means another place to the reviewer,
# which runs from its bundle: refused.
record 7 "a relative HOME is refused" "$(HOME=home run codex --base "$base")"
record 7 "a relative CODEX_HOME is refused" "$(CODEX_HOME=.codex run codex --base "$base")"
record 1 "a relative directory's refusal says why" "$(last | grep -c '^local-review: refused: CODEX_HOME is relative')"

# The threat model is written down, in the script and in the profile, with
# the environment checks named as hardening, not a boundary.
record 1 "the header states the accepted threat model" "$(grep -c '^# Threat model, accepted by the owner on 2026-12-03\.' "$script")"
record 1 "the profile states the accepted threat model" \
	"$(grep -c '^  - \*\*Threat model (accepted by the owner on 2026-12-03)\.\*\*' "$plugin/skills/ticket-workflow/profiles/default.md")"
record 1 "the header calls the environment checks hardening" "$(grep -c '^# are hardening, not that$\|are hardening, not that' "$script")"

# A rejected --out that the script made is removed again.
record 2 "--out inside the repository is refused" "$(run codex --base "$base" --out "$repo/review-out")"
record no "the refused --out is removed" "$([ -e "$repo/review-out" ] && echo yes || echo no)"

# Every directory of the change starting with `.` goes into agy's bundle with
# `.pr` appended, so the harness never reads one as its own config, whatever
# its case; appending can't map two paths to one. Codex's bundle keeps them.
g switch -q -c agentcfg
w .agents/hooks.json '{"x": 1}\n'
w docs/.gemini/settings.json '{"y": 2}\n'
w .Agents2/plugins.json '{"z": 3}\n'
w .agents.pr/hooks.json '{"w": 4}\n'
g commit -q -m agentcfg
agentcfg=$(g rev-parse HEAD)
g switch -q main
printf 'echo uncommitted\n' >"$repo/a.sh"
next_aout
record 0 "agy: a PR's agent config" "$(run agy --base "$head" --head "$agentcfg" --out "$o")"
record '{"x": 1}' "agy: .agents is copied as .agents.pr" "$(cat "$o/bundle/files/.agents.pr/hooks.json")"
record '{"y": 2}' "agy: a nested .gemini is copied as .gemini.pr" "$(cat "$o/bundle/files/docs/.gemini.pr/settings.json")"
record '{"z": 3}' "agy: any dot directory, any case, gets .pr" "$(cat "$o/bundle/files/.Agents2.pr/plugins.json")"
record '{"w": 4}' "agy: a .agents.pr of the change becomes .agents.pr.pr, no collision" "$(cat "$o/bundle/files/.agents.pr.pr/hooks.json")"
record no "agy: no .agents under files/" "$([ -e "$o/bundle/files/.agents" ] && echo yes || echo no)"
record 1 "agy: the prompt explains the rename" "$(grep -c 'with `.pr` appended' "$o/prompt.txt")"
record 1 "agy: the listing keeps the repository path" "$(grep -cxF -- '- `.agents/hooks.json`' "$o/prompt.txt")"

# Two paths that land on one file in the bundle (names differing only in case,
# on a case-insensitive volume) end the call, never show one of them. Built in
# the index, since such a work tree can't hold both.
blob=$(printf 'one\n' | g hash-object -w --stdin)
blob2=$(printf 'two\n' | g hash-object -w --stdin)
g switch -q -c casecoll
g update-index --add --cacheinfo "100644,$blob,Case.txt"
g update-index --add --cacheinfo "100644,$blob2,case.txt"
g commit -q -m casecoll
casecoll=$(g rev-parse HEAD)
g reset -q --hard
g switch -q -f main
printf 'echo uncommitted\n' >"$repo/a.sh"
touch "$priv/CaseProbe"
if [ -e "$priv/caseprobe" ]; then want=7; else want=0; fi
rm -f "$priv/CaseProbe"
next_out
record "$want" "two paths that land on one file end the call, refused (exit 7 on a case-insensitive volume)" \
	"$(run codex --base "$head" --head "$casecoll" --out "$o")"
if [ "$want" = 7 ]; then
	record 1 "a collision's last line is refused, never unavailable" "$(last | grep -c '^local-review: refused: ')"
fi
# A file and a directory whose names differ only in case: the directory can't
# be made where the file sits, which is the change's doing too.
g switch -q -c dircoll
g update-index --add --cacheinfo "100644,$blob,Dir"
g update-index --add --cacheinfo "100644,$blob2,dir/x.txt"
g commit -q -m dircoll
dircoll=$(g rev-parse HEAD)
g reset -q --hard
g switch -q -f main
printf 'echo uncommitted\n' >"$repo/a.sh"
next_out
record "$want" "a file where another path needs a directory is refused (exit 7 on a case-insensitive volume)" \
	"$(run codex --base "$head" --head "$dircoll" --out "$o")"
if [ "$want" = 7 ]; then
	record 1 "a failed directory's last line is refused, never unavailable" "$(last | grep -c '^local-review: refused: ')"
fi

# For agy, every name starting with `.` gets `.pr`, a file's too, so a file
# `.x.pr` and a directory `.x` never meet.
g switch -q -c dotfile
w .x.pr 'file\n'
w .x/y 'nested\n'
w .envrc-like 'dot file\n'
g commit -q -m dotfile
dotfile=$(g rev-parse HEAD)
g switch -q main
printf 'echo uncommitted\n' >"$repo/a.sh"
next_aout
record 0 "agy: a dot file beside a dot directory of the same stem" "$(run agy --base "$head" --head "$dotfile" --out "$o")"
record file "agy: the file .x.pr is copied as .x.pr.pr" "$(cat "$o/bundle/files/.x.pr.pr")"
record nested "agy: the directory .x is copied as .x.pr" "$(cat "$o/bundle/files/.x.pr/y")"
record "dot file" "agy: a dot file is copied with .pr" "$(cat "$o/bundle/files/.envrc-like.pr")"
next_out
record 0 "codex: a PR's agent config" "$(run codex --base "$head" --head "$agentcfg" --out "$o")"
record '{"x": 1}' "codex: .agents keeps its name" "$(cat "$o/bundle/files/.agents/hooks.json")"
record 0 "codex: no rename note" "$(grep -c 'with `.pr` appended' "$o/prompt.txt")"

# A file named in UTF-8 is copied like any other; one with a control
# character in its name, which git prints quoted, is listed as not copied.
g switch -q -c names
w "$(printf 'docs/caf\303\251.md')" '# café\n'
w "$(printf 'odd\tname.txt')" 'odd\n'
g commit -q -m names
names=$(g rev-parse HEAD)
g switch -q main
printf 'echo uncommitted\n' >"$repo/a.sh"
next_out
record 0 "a UTF-8 file name" "$(run codex --base "$head" --head "$names" --out "$o")"
record "# café" "a UTF-8 file name is copied" "$(cat "$o/bundle/files/$(printf 'docs/caf\303\251.md')")"
record 1 "a UTF-8 file name is listed under review" "$(grep -cxF -- "- \`$(printf 'docs/caf\303\251.md')\`" "$o/prompt.txt")"
record 1 "a quoted file name is listed as not copied" "$(grep -c 'In the diff, but not in `files/`' "$o/prompt.txt")"
record "1 under review, 0 for context" "a quoted file name isn't counted" "$(field files)"

# An interrupted call stops the reviewer and leaves no answer under the name a
# session reads, only the unchecked .unscanned files.
next_out
(cd "$repo" && STUB_SLEEP=60 STUB_CHILD=1 exec bash "$script" codex --base "$base" --out "$o" >"$tmp/stdout" 2>"$tmp/stderr") &
spid=$!
waited=0
while [ ! -f "$stub/child.pid" ] && [ "$waited" -lt 20 ]; do
	sleep 1
	waited=$((waited + 1))
done
kill -TERM "$spid"
wait "$spid"
record 143 "an interrupted call exits 143" "$?"
record no "an interrupted call leaves no review.out" "$([ -e "$o/review.out" ] && echo yes || echo no)"
record yes "an interrupted call leaves the .unscanned answer" "$([ -e "$o/review.out.unscanned" ] && echo yes || echo no)"
sleep 1
record no "an interrupted call stops the reviewer's child too" \
	"$([ -f "$stub/child.pid" ] && kill -0 "$(cat "$stub/child.pid")" 2>/dev/null && echo yes || echo no)"
rm -f "$stub/child.pid"

# A timeout stops the reviewer and the commands it started.
next_out
t0=$(date +%s)
record 4 "codex: a timeout" "$(STUB_SLEEP=60 STUB_CHILD=1 run codex --base "$base" --timeout 2s --out "$o")"
record yes "codex: the timeout ends promptly" "$([ $(($(date +%s) - t0)) -lt 20 ] && echo yes || echo no)"
record "local-review: timed out" "codex: timed out: last line" "$(last)"
sleep 1
record no "codex: the timeout stopped the reviewer's child too" \
	"$([ -f "$stub/child.pid" ] && kill -0 "$(cat "$stub/child.pid")" 2>/dev/null && echo yes || echo no)"
rm -f "$stub/child.pid"

# --- Antigravity ------------------------------------------------------------------------

next_aout
record 0 "agy: a range review" "$(run agy --base "$base" --out "$o")"
record "local-review: done" "agy: last line" "$(last)"
record "$o/bundle" "agy: runs in the bundle" "$(cat "$stub/agy.cwd")"
record "$(cat "$o/prompt.txt")" "agy: the prompt is -p's value" "$(cat "$stub/agy.prompt")"
record "<prompt>" "agy: -p and its prompt come last" "$(tail -n 1 "$stub/agy.argv")"
record yes "agy: --sandbox" "$(has_arg agy --sandbox)"
record yes "agy: --add-dir the bundle's real path" \
	"$(grep -A1 -xF -- --add-dir "$stub/agy.argv" | tail -n 1 | grep -qxF "$o/bundle" && echo yes || echo no)"
record yes "agy: text output" "$(grep -A1 -xF -- --output-format "$stub/agy.argv" | tail -n 1 | grep -qx text && echo yes || echo no)"
record yes "agy: its own time limit is a backstop past the watchdog's" \
	"$(grep -A1 -xF -- --print-timeout "$stub/agy.argv" | tail -n 1 | grep -qx 1231s && echo yes || echo no)"
record yes "agy: --effort high by default" "$(grep -A1 -xF -- --effort "$stub/agy.argv" | tail -n 1 | grep -qx high && echo yes || echo no)"
record no "agy: never skips permissions" "$(has_arg agy --dangerously-skip-permissions)"
record unknown "agy: no execution evidence" "$(field model)"
record sandbox "agy: the sandbox" "$(field sandbox)"
record "Local review: agy (unknown) on $head range $base..$head: <n> findings" "agy: the record line" "$(field record)"

# Antigravity's tool gate: hooks.json in its workspace, the gate inline in it
# (no script file its terminal could rewrite), run for every tool as agy runs
# it (sh -c), the terminal the one tool allowed, and never to leave the sandbox.
record yes "agy: the gate's hooks.json is in the workspace" "$([ -f "$o/bundle/.agents/hooks.json" ] && echo yes || echo no)"
record "" "agy: no gate file in the output directory" "$(find "$o" -maxdepth 1 -name '*gate*')"
gate_cmd=$(jq -r '.["local-review-gate"].PreToolUse[] | select(.matcher == "*") | .hooks[0].command' "$o/bundle/.agents/hooks.json")
record 1 "agy: hooks.json runs the inline gate for every tool" "$(printf '%s\n' "$gate_cmd" | grep -c '^in=\$(/bin/cat)$')"
gate() { printf '%s' "$1" | sh -c "$gate_cmd" | jq -r .decision; } # gate <PreToolUse input>
record allow "gate: a terminal command" \
	"$(gate '{"toolCall":{"name":"run_command","args":{"CommandLine":"cat files/a.sh","BypassSandbox":false}}}')"
record allow "gate: a terminal command with no sandbox flag" "$(gate '{"toolCall":{"name":"run_command","args":{"CommandLine":"ls"}}}')"
record deny "gate: a terminal command that leaves the sandbox" \
	"$(gate '{"toolCall":{"name":"run_command","args":{"CommandLine":"cat ~/.ssh/x","BypassSandbox":true}}}')"
record deny "gate: read_file" "$(gate '{"toolCall":{"name":"read_file","args":{"AbsolutePath":"/etc/hosts"}}}')"
record deny "gate: search_web" "$(gate '{"toolCall":{"name":"search_web","args":{"query":"x"}}}')"
record deny "gate: write_file" "$(gate '{"toolCall":{"name":"write_file","args":{}}}')"
record deny "gate: malformed input" "$(gate 'not json')"
# jq by its absolute path, under a fixed PATH, so a jq the reviewer plants
# where it can write (its workspace, a relative PATH entry) never answers.
record 1 "gate: a fixed PATH" "$(printf '%s\n' "$gate_cmd" | grep -cx 'PATH=/usr/bin:/bin')"
record 0 "gate: no jq found through PATH" "$(printf '%s\n' "$gate_cmd" | grep -cE '\| jq ')"
printf '#!/bin/sh\necho run_command\n' >"$o/bundle/jq" && chmod +x "$o/bundle/jq"
planted() { (cd "$o/bundle" && printf '%s' '{"toolCall":{"name":"read_file","args":{}}}' | PATH=".:$PATH" sh -c "$gate_cmd" | jq -r .decision); }
record deny "gate: a jq planted in the workspace doesn't answer for it" "$(planted)"
record 1 "agy: the prompt names the guard" "$(grep -c '^- `.agents/`: this harness' "$o/prompt.txt")"
next_aout
record 0 "agy: with a model" "$(run agy --base "$base" --model gemini-stub-high --effort default --out "$o")"
record yes "agy: --model passes through" "$(grep -A1 -xF -- --model "$stub/agy.argv" | tail -n 1 | grep -qx gemini-stub-high && echo yes || echo no)"
record no "agy: --effort default passes none" "$(has_arg agy --effort)"
record "Local review: agy (unknown) on $head range $base..$head: <n> findings" "agy: request is not execution evidence" "$(field record)"
record '[]' "agy CLI evidence stays advisory even with a pin" "$(
	jq -n --arg base "$base" --arg head "$(field head)" --arg actual "$(field model)" '
		{base:$base,head:$head,authors:["gpt"],policy:"agy (gemini-stub-high)",
		 routes:[{provider:"stub",reviewer:"agy",model:"gemini-stub-high",allowed:true}]}
		| .runs=[.routes[0]+{base:$base,head:$head,executedModel:$actual,outcome:"reviewed"}]' |
		jq -f "$filter" | jq -c .covered
)"
record 1 "agy: a non-zero exit fails" "$(STUB_EXIT=1 run agy --base "$base")"
record 4 "agy: a timeout" "$(STUB_SLEEP=60 run agy --base "$base" --timeout 2s)"

# --- Antigravity beside ticket-workflow ---------------------------------------------------

# agy reviews beside one plugin only: this repository's ticket-workflow, byte
# for byte as a commit on the default branch holds it. The repository under
# review stands in for this one: its origin/HEAD gets a history of the real
# plugin folder, each version a commit, built with plumbing so main and the
# worktree stay as they are. The install is a fake home's agy config, in a
# private directory, never the real one.
ship=$tmp/ship
mkdir -p "$ship/plugins"
cp -R "$plugin" "$ship/plugins/ticket-workflow"
ship_commit() { # ship_commit <version> [<parent>]: commits $ship's plugin at <version>, printing the commit
	local mf="$ship/plugins/ticket-workflow/.claude-plugin/plugin.json" t
	jq --arg v "$1" '.version = $v' "$mf" >"$mf.new" && mv "$mf.new" "$mf"
	rm -f "$tmp/ship.index"
	t=$(cd "$ship" && GIT_DIR="$repo/.git" GIT_WORK_TREE="$ship" GIT_INDEX_FILE="$tmp/ship.index" git add -A &&
		GIT_DIR="$repo/.git" GIT_INDEX_FILE="$tmp/ship.index" git write-tree)
	if [ -n "${2:-}" ]; then g commit-tree "$t" -p "$2" -m "ticket-workflow $1"; else g commit-tree "$t" -m "ticket-workflow $1"; fi
}
p1=$(ship_commit 9.0.0)
printf '\nA later change.\n' >>"$ship/plugins/ticket-workflow/skills/ticket-workflow/roles/reviewer.md"
p2=$(ship_commit 9.1.0 "$p1")
# Shipped versions that bring agy what the script doesn't allow: rules, another
# hook command, a manifest field agy may load from.
mkdir -p "$ship/plugins/ticket-workflow/rules" && printf '# Rules\n' >"$ship/plugins/ticket-workflow/rules/AGENTS.md"
p3=$(ship_commit 9.2.0 "$p2")
rm -rf "$ship/plugins/ticket-workflow/rules"
hj="$ship/plugins/ticket-workflow/hooks.json"
cp "$hj" "$tmp/hooks.json.orig"
jq '.["ticket-workflow"].Stop = [{type: "command", command: "bash ./hooks/other.sh"}]' "$tmp/hooks.json.orig" >"$hj"
p4=$(ship_commit 9.3.0 "$p3")
# The adapter's own command, but with an environment of its own.
jq '.["ticket-workflow"].PreInvocation[0].env = {BASH_ENV: "/tmp/x"}' "$tmp/hooks.json.orig" >"$hj"
p4e=$(ship_commit 9.3.1 "$p4")
cp "$tmp/hooks.json.orig" "$hj"
amf="$ship/plugins/ticket-workflow/.antigravity-plugin/plugin.json"
cp "$amf" "$tmp/amf.orig"
jq '.mcpServers = {x: {command: "x"}}' "$tmp/amf.orig" >"$amf"
p5=$(ship_commit 9.4.0 "$p4e")
cp "$tmp/amf.orig" "$amf"
g update-ref refs/remotes/origin/main "$p5"
g symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
# A version the change under review holds, never on origin/HEAD.
printf '\nA change under review.\n' >>"$ship/plugins/ticket-workflow/skills/ticket-workflow/roles/reviewer.md"
pr=$(ship_commit 9.9.9 "$p5")

ahome=$priv/ahome
inst=$ahome/.gemini/config/plugins/ticket-workflow
install_at() { # install_at <commit> [<dir>]: the fake install becomes plugins/ticket-workflow at <commit>
	local d=${2:-$inst}
	rm -rf "$d" && mkdir -p "$d" && g archive "$1:plugins/ticket-workflow" | tar -x -C "$d"
}
tw_json() { # tw_json [<version>] [<source>] [<path>]: agy's listing with ticket-workflow alone; an empty version is left out
	jq -nc --arg v "${1-9.0.0}" --arg s "${2-local}" --arg p "${3-$inst}" \
		'[{name: "ticket-workflow", enabled: true, version: $v, source: $s, path: $p, skills: ["ticket-workflow", "start-ticket"], hooks: ["ticket-workflow"]}
		  | if $v == "" then del(.version) else . end]'
}
# The script runs from a checkout of its own whose origin names the
# repository, and the repository under review has the same origin, spelled
# another way: only then does its history count.
mkself() { # mkself <dir> [<origin url>]: a checkout holding a copy of the plugin, the script among it
	mkdir -p "$1/plugins" && cp -R "$plugin" "$1/plugins/ticket-workflow" && git init -q "$1" &&
		{ [ -z "${2:-}" ] || git -C "$1" remote add origin "$2"; }
}
mkself "$priv/self" https://example.invalid/Owner/toolbox.git
selfscript=$priv/self/plugins/ticket-workflow/scripts/local-review.sh
g remote add origin git@example.invalid:owner/toolbox.git
arun() { HOME="$ahome" script="$selfscript" run "$@"; } # arun <args...>: run, with the fake home, from that checkout

install_at "$p1"
record 0 "beside ticket-workflow: a version origin/HEAD holds, older than its tip, runs the review (a release doesn't stale the install)" "$(STUB_PLUGINS_JSON="$(tw_json)" arun agy --base "$base")"
record "local-review: done" "beside ticket-workflow: its last line" "$(last)"
record yes "beside ticket-workflow: the review ran" "$([ -e "$stub/agy.argv" ] && echo yes || echo no)"
record "ticket-workflow 9.0.0 (as shipped at $p1)" "beside ticket-workflow: the plugins line names the version and its commit" "$(field plugins)"
# The real plugin folder is the version this checks, so the shipped plugin
# itself must pass: no rules, MCP config, subagents or tools, plain manifests,
# and hooks.json running the role-hook adapter alone. p2 is that folder with
# one line added, and the last version origin/HEAD holds that adds nothing
# the script refuses.
install_at "$p2"
record 0 "the real ticket-workflow folder, as a later version origin/HEAD holds, passes the content check and runs" "$(STUB_PLUGINS_JSON="$(tw_json 9.1.0)" arun agy --base "$base")"
record 0 "a listing with no version runs" "$(STUB_PLUGINS_JSON="$(tw_json '')" arun agy --base "$base")"
record 6 "a listed version other than its files' is refused" "$(STUB_PLUGINS_JSON="$(tw_json 1.2.3)" arun agy --base "$base")"
record 1 "the version refusal says where it stands" \
	"$(last | grep -c "agy lists ticket-workflow 1.2.3 from local, but its files are version 9.1.0 as shipped at $p2")"

install_at "$p1"
printf 'x' >>"$inst/skills/ticket-workflow/SKILL.md"
record 6 "a copy with one byte changed is refused" "$(STUB_PLUGINS_JSON="$(tw_json)" arun agy --base "$base")"
record 1 "the refusal names what was found and where it looked" \
	"$(last | grep -c "^local-review: unavailable: agy's ticket-workflow (ticket-workflow 9.0.0 from local) isn't, byte for byte, a version of plugins/ticket-workflow this repository's default branch holds (searched: the repository under review's origin/HEAD at $p5)")"
record 1 "the refusal names the path that differs from the version it names" \
	"$(last | grep -c "it differs from the newest commit holding its version ($p1) in 1 path(s): changed skills/ticket-workflow/SKILL.md;")"
record no "a refused plugin: no review ran" "$([ -e "$stub/agy.argv" ] && echo yes || echo no)"
install_at "$p1"
printf '{}\n' >"$inst/mcp_config.json"
record 6 "a copy with a file added (an MCP config) is refused" "$(STUB_PLUGINS_JSON="$(tw_json)" arun agy --base "$base")"
install_at "$p1"
rm "$inst/tests/lib.sh"
record 6 "a copy with a file missing is refused" "$(STUB_PLUGINS_JSON="$(tw_json)" arun agy --base "$base")"
install_at "$p1"
rm "$inst/.claude-plugin/plugin.json"
record 6 "a copy with no .claude-plugin/plugin.json is refused" "$(STUB_PLUGINS_JSON="$(tw_json '')" arun agy --base "$base")"
record 1 "that refusal says so, not that no clone was found" "$(last | grep -c 'has no .claude-plugin/plugin.json, so it')"
install_at "$p1"
ln -s /etc/hosts "$inst/skills/link"
record 6 "a copy holding a link is refused" "$(STUB_PLUGINS_JSON="$(tw_json)" arun agy --base "$base")"
record 1 "the link's refusal says so" "$(last | grep -c 'holds a link or a special file')"
install_at "$p1"
ln "$inst/hooks/antigravity-hook.sh" "$priv/hardlink"
record 6 "a copy holding a file with another hard link is refused" "$(STUB_PLUGINS_JSON="$(tw_json)" arun agy --base "$base")"
record 1 "the hard link's refusal says so" "$(last | grep -c 'holds a file with another hard link')"
rm -f "$priv/hardlink"
install_at "$p1"
mkdir "$inst/bin"
record 6 "an empty bin/ at the copy's top is refused" "$(STUB_PLUGINS_JSON="$(tw_json)" arun agy --base "$base")"
record 1 "the bin/ refusal names it" "$(last | grep -c "has 'bin' at its top")"

# Shipped versions that would bring agy more than the role hooks are refused
# even though origin/HEAD holds them, until this script allows what they add.
install_at "$p3"
record 6 "a shipped version with rules/ is refused" "$(STUB_PLUGINS_JSON="$(tw_json 9.2.0)" arun agy --base "$base")"
record 1 "the rules/ refusal names it" "$(last | grep -c "(its files as shipped at $p3) has 'rules' at its top")"
install_at "$p4"
record 6 "a shipped version with another hook command is refused" "$(STUB_PLUGINS_JSON="$(tw_json 9.3.0)" arun agy --base "$base")"
record 1 "the hook refusal says what it allows" "$(last | grep -c "registers more than 'bash ./hooks/antigravity-hook.sh <event>'")"
install_at "$p4e"
record 6 "a shipped version giving the adapter's hook an environment is refused" "$(STUB_PLUGINS_JSON="$(tw_json 9.3.1)" arun agy --base "$base")"
install_at "$p5"
record 6 "a shipped version declaring MCP servers in its manifest is refused" "$(STUB_PLUGINS_JSON="$(tw_json 9.4.0)" arun agy --base "$base")"
record 1 "the manifest refusal names the field" "$(last | grep -c "declares 'mcpServers' in .antigravity-plugin/plugin.json")"

# A version only the change under review holds is never trusted, even when
# the review is of that very commit.
install_at "$pr"
record 6 "a version only the change holds is refused" \
	"$(STUB_PLUGINS_JSON="$(tw_json 9.9.9)" arun agy --head "$pr" --file plugins/ticket-workflow/.claude-plugin/plugin.json)"

# Where agy loads it from: only the one place `agy plugin install` copies it,
# never through a link, and never in a shared temporary directory.
install_at "$p1" "$priv/elsewhere/ticket-workflow"
record 6 "a copy listed somewhere else is refused" "$(STUB_PLUGINS_JSON="$(tw_json 9.0.0 local "$priv/elsewhere/ticket-workflow")" arun agy --base "$base")"
record 1 "the place's refusal names where it must be" "$(last | grep -c "isn't installed at $ahome/.gemini/config/plugins/ticket-workflow")"
install_at "$p1"
record 6 "a listing with a relative path, even one naming the install from /, is refused" "$(STUB_PLUGINS_JSON="$(tw_json 9.0.0 local "${inst#/}")" arun agy --base "$base")"
record 1 "that refusal names where it must be" "$(last | grep -c "isn't installed at $ahome/.gemini/config/plugins/ticket-workflow")"
rm -rf "$inst" && ln -s "$priv/elsewhere/ticket-workflow" "$inst"
record 6 "an install that is a link is refused" "$(STUB_PLUGINS_JSON="$(tw_json)" arun agy --base "$base")"
rm -f "$inst"
thome=$tmp/thome
install_at "$p1" "$thome/.gemini/config/plugins/ticket-workflow"
record 6 "a home in a shared temporary directory is refused" \
	"$(HOME="$thome" script="$selfscript" STUB_PLUGINS_JSON="$(tw_json 9.0.0 local "$thome/.gemini/config/plugins/ticket-workflow")" run agy --base "$base")"
record 1 "that refusal names agy's config" "$(last | grep -c "agy's config ($thome/.gemini/config) is in, or reached through, a shared temporary directory")"
# A config outside them whose plugins directory links into one: the install's
# own check, since the config root passes.
phome=$priv/phome
mkdir -p "$phome/.gemini/config" "$tmp/tplugins"
ln -s "$tmp/tplugins" "$phome/.gemini/config/plugins"
install_at "$p1" "$tmp/tplugins/ticket-workflow"
record 6 "an install reached through a plugins directory linked into a shared temporary directory is refused" \
	"$(HOME="$phome" script="$selfscript" STUB_PLUGINS_JSON="$(tw_json 9.0.0 local "$phome/.gemini/config/plugins/ticket-workflow")" run agy --base "$base")"
record 1 "that refusal names the install" \
	"$(last | grep -c "agy's ticket-workflow is installed in a shared temporary directory, or through one ($phome/.gemini/config/plugins/ticket-workflow)")"
rm -rf "$phome" "$tmp/tplugins"

# Any other plugin, alone or beside it, and every MCP server, is refused.
install_at "$p1"
two=$(jq -nc --argjson tw "$(tw_json)" '[{name: "other", enabled: false, version: "1.0", source: "local", path: "/x", skills: null, hooks: null}] + $tw')
record 6 "ticket-workflow beside another plugin, even a disabled one, is refused" "$(STUB_PLUGINS_JSON="$two" arun agy --base "$base")"
record 1 "the refusal names both" "$(last | grep -c 'found 2 (other 1.0 from local, ticket-workflow 9.0.0 from local)$')"
record 6 "ticket-workflow beside an MCP server is refused" "$(STUB_MCP='x  enabled' STUB_PLUGINS_JSON="$(tw_json)" arun agy --base "$base")"
# A plugin agy loads but may not list: a folder in its plugins directory the
# list doesn't name, or a plugins.json registering one from elsewhere.
mkdir -p "$ahome/.gemini/config/plugins/stray"
record 6 "a folder in agy's plugins directory the list doesn't name is refused" "$(STUB_PLUGINS_JSON="$(tw_json)" arun agy --base "$base")"
record 1 "the refusal names the folder" "$(last | grep -c "holds folders its plugin list doesn't name (stray)")"
record 6 "the same with an empty list" "$(arun agy --base "$base")"
rmdir "$ahome/.gemini/config/plugins/stray"
mkdir -p "$ahome/.gemini/config/plugins/@@@"
record 6 "an unlisted folder whose name is all unprintable characters is still refused" "$(STUB_PLUGINS_JSON="$(tw_json)" arun agy --base "$base")"
record 1 "the refusal stands in for its name" "$(last | grep -c "doesn't name ((a folder whose name is not shown))")"
rmdir "$ahome/.gemini/config/plugins/@@@"
: >"$ahome/.gemini/config/plugins/.DS_Store"
record 0 "a stray file there is no plugin" "$(STUB_PLUGINS_JSON="$(tw_json)" arun agy --base "$base")"
rm -f "$ahome/.gemini/config/plugins/.DS_Store"
printf '{"entries": []}\n' >"$ahome/.gemini/config/plugins.json"
record 6 "a plugins.json in agy's config is refused" "$(arun agy --base "$base")"
record 1 "the refusal names it" "$(last | grep -c "has a plugins.json ($ahome/.gemini/config/plugins.json)")"
rm -f "$ahome/.gemini/config/plugins.json"
# agy's global config loads its own hooks, rules and skills into every run,
# with no switch to leave them out, so each is refused and named, with or
# without a plugin.
for e in .gemini/GEMINI.md .gemini/AGENTS.md .gemini/config/hooks.json .gemini/config/GEMINI.md .gemini/config/AGENTS.md .gemini/config/skills.json; do
	printf '{}\n' >"$ahome/$e"
	record 6 "agy's global ~/$e is refused" "$(STUB_PLUGINS_JSON="$(tw_json)" arun agy --base "$base")"
	record 1 "the refusal names ~/$e and what to do" \
		"$(last | grep -c "agy's global config holds ~/$e, .*(remove them, or accept that the agy pass is skipped on this machine)$")"
	rm -f "$ahome/$e"
done
for e in rules skills; do
	mkdir -p "$ahome/.gemini/config/$e"
	record 6 "agy's global $e directory is refused, even empty" "$(STUB_PLUGINS_JSON="$(tw_json)" arun agy --base "$base")"
	rmdir "$ahome/.gemini/config/$e"
done
: >"$ahome/.gemini/config/config.json"
record 0 "nothing else in that root is judged" "$(STUB_PLUGINS_JSON="$(tw_json)" arun agy --base "$base")"
rm -f "$ahome/.gemini/config/config.json"
record 6 "a failing plugin listing is refused" "$(STUB_PLUGINS_EXIT=1 arun agy --base "$base")"
record 6 "a plugin listing that isn't JSON is refused" "$(STUB_PLUGINS_JSON='No plugins installed.' arun agy --base "$base")"
record 1 "the refusal says no list was printed" "$(last | grep -c 'printed no list of plugins$')"

# What the sessions' user's agy config held on 2026-12-01: 14 plugins imported from Claude
# Code, ticket-workflow 0.53.0 among them (names outside this repository made
# generic). Refused, naming every one, and never printing the rest of the listing.
plugins14=$(jq -nc --arg h "$ahome/.gemini/config/plugins" '
	def p($n; $v; $s; $k): {name: $n, enabled: true, source: "claude-code", path: ($h + "/" + $n), skills: $s, hooks: $k}
		| if $v == null then . else . + {version: $v} end;
	[p("plugin-a"; null; ["skill-1", "skill-2", "skill-3"]; ["plugin-a"]), p("plugin-b"; null; null; null),
	 p("conventions"; "0.6.0"; ["commit-conventions", "pr-conventions", "repo-instructions"]; null),
	 p("defaults"; "0.4.0"; null; null), p("generate"; "0.1.0"; ["generate", "generate-cmd"]; null),
	 p("plugin-c"; null; null; null), p("ledger"; "0.3.0"; ["ledger", "record"]; ["ledger"]),
	 p("pr-notifier"; "0.5.0"; ["pr-notifier"]; null), p("plugin-d"; "2.0.21"; null; ["plugin-d"]),
	 p("spawn"; "0.8.1"; ["spawn", "spawn-cmd-spawn"]; null), p("superpowers"; "7.0.2"; ["brainstorming"]; ["superpowers"]),
	 p("ticket-workflow"; "0.53.0"; ["ticket-workflow", "ticket-workflow-cmd-start-ticket"]; ["ticket-workflow"]),
	 p("plugin-e"; "1.1.0"; ["skill-4"]; null), p("yaml"; "0.1.0"; ["yaml"]; null)]')
record 6 "the 14 plugins imported from Claude Code are refused" "$(STUB_PLUGINS_JSON="$plugins14" arun agy --base "$base")"
record 1 "the refusal names all 14, ticket-workflow's version and source among them" \
	"$(last | grep -c '^local-review: unavailable: agy has plugins installed.*found 14 (plugin-a from claude-code, plugin-b from claude-code, conventions 0.6.0 from claude-code, .*, ticket-workflow 0.53.0 from claude-code, plugin-e 1.1.0 from claude-code, yaml 0.1.0 from claude-code)$')"
record 0 "the listing's paths aren't printed" "$(cat "$tmp/stdout" "$tmp/stderr" | grep -c '/.gemini/config/plugins/plugin-a')"
# ticket-workflow alone, as agy imports it from Claude Code: converted (a root
# plugin.json added), so no version this repository shipped.
install_at "$p1"
printf '{"name": "ticket-workflow", "version": "0.53.0"}\n' >"$inst/plugin.json"
record 6 "ticket-workflow alone, imported from Claude Code, is refused" "$(STUB_PLUGINS_JSON="$(tw_json 0.53.0 claude-code)" arun agy --base "$base")"
record 1 "the import's refusal names its version and source" "$(last | grep -c "agy's ticket-workflow (ticket-workflow 0.53.0 from claude-code) isn't, byte for byte")"

# The repository under review vouches only when its origin is the repository
# the script came from; every other case is refused, saying why.
install_at "$p1"
record 6 "a repository under review with no origin isn't searched" "$(STUB_PLUGINS_JSON="$(tw_json)" arun agy -C "$tmp/other" --file o.txt)"
record 1 "the refusal says it has no origin" "$(last | grep -c '(searched: not the repository under review, which has no origin)')"
g remote set-url origin https://example.invalid/fork/toolbox.git
record 6 "a fork under review, whose history holds the version, isn't searched" "$(STUB_PLUGINS_JSON="$(tw_json)" arun agy --base "$base")"
record 1 "the refusal names both origins" \
	"$(last | grep -c "not the repository under review, whose origin (example.invalid/fork/toolbox) isn't the one this script came from (example.invalid/owner/toolbox)")"
g remote set-url origin git@example.invalid:owner/toolbox.git
mkself "$priv/self-noorigin"
record 6 "a script whose own checkout has no origin searches no repository under review" \
	"$(HOME="$ahome" script="$priv/self-noorigin/plugins/ticket-workflow/scripts/local-review.sh" STUB_PLUGINS_JSON="$(tw_json)" run agy --base "$base")"
record 1 "that refusal says so" "$(last | grep -c 'since the repository this script came from has no origin to compare it with')"
record 0 "the same origin, spelled another way, is searched" "$(STUB_PLUGINS_JSON="$(tw_json)" arun agy --base "$base")"
# git's scp-like form names the same path whatever the owner starts with.
git -C "$priv/self" remote set-url origin https://example.invalid/37Owner/toolbox.git
g remote set-url origin git@example.invalid:37owner/toolbox.git
record 0 "an owner starting with a digit, spelled scp-like, is the same origin" "$(STUB_PLUGINS_JSON="$(tw_json)" arun agy --base "$base")"
git -C "$priv/self" remote set-url origin https://example.invalid/Owner/toolbox.git
g remote set-url origin git@example.invalid:owner/toolbox.git

# Only states origin/HEAD itself held count: its first-parent line, a merge's
# result included, never a merged branch's own commits. git's default walk
# follows a side branch whose folder matches the merge's, which would skip
# what the default branch shipped before the merge and take the branch's work
# in progress.
rm -rf "$ship/plugins/ticket-workflow" && mkdir -p "$ship/plugins/ticket-workflow" &&
	g archive "$p2:plugins/ticket-workflow" | tar -x -C "$ship/plugins/ticket-workflow"
rmd=$ship/plugins/ticket-workflow/skills/ticket-workflow/roles/reviewer.md
cp "$rmd" "$tmp/reviewer.p2"
printf '\nShipped before the merge.\n' >>"$rmd"
mA=$(ship_commit 9.5.0 "$p2")
cp "$tmp/reviewer.p2" "$rmd" && printf '\nWork in progress.\n' >>"$rmd"
mW=$(ship_commit 9.6.0 "$p2")
cp "$tmp/reviewer.p2" "$rmd" && printf '\nFinished.\n' >>"$rmd"
mF=$(ship_commit 9.6.0 "$mW")
mM=$(g commit-tree "$(g rev-parse "$mF^{tree}")" -p "$mA" -p "$mF" -m "Merge the side branch")
g update-ref refs/remotes/origin/main "$mM"
install_at "$mA"
record 0 "a version the default branch held before a merge that took the merged branch's folder runs" "$(STUB_PLUGINS_JSON="$(tw_json 9.5.0)" arun agy --base "$base")"
install_at "$mW"
record 6 "a merged branch's work in progress, which the default branch never held, is refused" "$(STUB_PLUGINS_JSON="$(tw_json 9.6.0)" arun agy --base "$base")"
install_at "$mM"
record 0 "the merge's own result runs" "$(STUB_PLUGINS_JSON="$(tw_json 9.6.0)" arun agy --base "$base")"
g update-ref refs/remotes/origin/main "$p5"
# Claude Code's clone of its marketplace, beside the plugin cache the script
# runs from, holds its tip (a shallow clone): a copy of that version runs.
mk=$priv/claude/plugins
mkdir -p "$mk/cache/mkt/ticket-workflow/9.1.0" "$mk/marketplaces"
cp -R "$plugin/." "$mk/cache/mkt/ticket-workflow/9.1.0/"
g branch -q plugin-tip "$p2"
git clone -q --depth 1 --branch plugin-tip "file://$repo" "$mk/marketplaces/mkt"
crun() { # crun <args...>: run the plugin cache's copy of the script, with the fake home
	rm -f "$stub"/*.argv "$stub"/*.cwd "$stub"/*.prompt "$stub"/*.env
	(cd "$tmp/other" && HOME="$ahome" bash "$mk/cache/mkt/ticket-workflow/9.1.0/scripts/local-review.sh" "$@" >"$tmp/stdout" 2>"$tmp/stderr")
	echo $?
}
install_at "$p2"
record 0 "the marketplace clone's version runs, from the plugin cache" "$(STUB_PLUGINS_JSON="$(tw_json 9.1.0)" crun agy --file o.txt)"
record "ticket-workflow 9.1.0 (as shipped at $p2)" "the marketplace clone's match is named" "$(field plugins)"
install_at "$p1"
record 6 "a version the shallow clone doesn't hold is refused" "$(STUB_PLUGINS_JSON="$(tw_json)" crun agy --file o.txt)"
record 1 "that refusal names the clone it searched" "$(last | grep -c "; Claude Code's clone of its marketplace ($mk/marketplaces/mkt) at $p2)")"

# agy runs a plugin's hook command, and its own gate's shell, through PATH,
# outside its sandbox, so no PATH entry its terminal could write reaches it.
install_at "$p1"
mkdir -p "$tmp/tbin" "$priv/pbin" "$priv/outside"
ln -s "$tmp/tbin" "$priv/tlink"
# A link to a /tmp path not made yet, which the terminal could make, and a
# chain whose hop in a temporary directory points back out, which it could
# re-point.
ln -s "/tmp/local-review-test-dangling-$$" "$priv/dlink"
ln -s "$priv/outside" "$tmp/hop"
ln -s "$tmp/hop" "$priv/clink"
# Spelled as given, through a link, unresolved (/tmp is a link on macOS), and
# not made yet (the reviewer's terminal could make it).
nox=/tmp/local-review-test-nonexistent-$$/bin
# And a '..' that walks back out of a temporary directory, whose part there the
# terminal could make a link to steer the rest: once through a directory not
# made yet, once through a link that points back out.
ups=$(printf '%s/dd\n' "$tmp" | awk -F/ '{ s = ""; for (i = 2; i <= NF; i++) s = s "/.."; print s }')
ddot="/usr/..$tmp/dd$ups$priv/outside"
ln -s "$priv/outside" "$tmp/alnk"
alnk="/usr/..$tmp/alnk"
PATH="$tmp/tbin:$priv/tlink:/tmp:$nox:/var/tmp:$priv/dlink:$priv/clink:$ddot:$alnk:$priv/pbin:$PATH" STUB_PLUGINS_JSON="$(tw_json)" arun agy --base "$base" >/dev/null
apath=$(sed -n 's/^PATH=//p' "$stub/agy.env")
record no "agy's PATH has no entry in a shared temporary directory" "$(has_entry "$apath" "$tmp/tbin")"
record no "nor one linking into one" "$(has_entry "$apath" "$priv/tlink")"
record no "nor /tmp, as spelled" "$(has_entry "$apath" /tmp)"
record no "nor one under /tmp that doesn't exist yet" "$(has_entry "$apath" "$nox")"
record no "nor /var/tmp" "$(has_entry "$apath" /var/tmp)"
record no "nor a link to a /tmp path not made yet" "$(has_entry "$apath" "$priv/dlink")"
record no "nor a chain through a link in a temporary directory" "$(has_entry "$apath" "$priv/clink")"
record no "nor one whose '..' walks back out of a temporary directory" "$(has_entry "$apath" "$ddot")"
record no "nor one reaching a link there through a '..'" "$(has_entry "$apath" "$alnk")"
record yes "agy's PATH keeps an entry outside them" "$(has_entry "$apath" "$priv/pbin")"
rm -f "$priv/tlink" "$priv/dlink" "$priv/clink" "$tmp/hop" "$tmp/alnk"
# The script's own tools come from the filtered PATH too: a jq planted behind
# a temporary directory's entry, or behind a relative one in the checkout it
# runs from, never answers the checks.
real_jq=$(command -v jq)
mkdir -p "$tmp/evilbin"
printf '#!/bin/sh\n: >"%s/planted-jq-ran"\nexec "%s" "$@"\n' "$stub" "$real_jq" >"$tmp/evilbin/jq"
chmod +x "$tmp/evilbin/jq"
cp "$tmp/evilbin/jq" "$repo/jq"
rm -f "$stub/planted-jq-ran"
twj=$(tw_json) # made here, by the tests' own jq, before PATH changes
record 0 "a jq planted behind a temporary directory's PATH entry" "$(PATH="$tmp/evilbin:$PATH" STUB_PLUGINS_JSON="$twj" arun agy --base "$base")"
record no "the planted jq never ran" "$([ -e "$stub/planted-jq-ran" ] && echo yes || echo no)"
record 0 "a jq planted behind a relative PATH entry, in the checkout" "$(PATH=".:$PATH" STUB_PLUGINS_JSON="$twj" arun agy --base "$base")"
record no "that planted jq never ran either" "$([ -e "$stub/planted-jq-ran" ] && echo yes || echo no)"
rm -f "$repo/jq"
# A home whose .gemini is a link to a dotfiles directory: the plugins
# directory is compared resolved, so a correct install is allowed; one whose
# link leads into a temporary directory is refused.
lhome=$priv/lhome
mkdir -p "$lhome" "$priv/dots/gemini/config/plugins"
ln -s "$priv/dots/gemini" "$lhome/.gemini"
install_at "$p1" "$priv/dots/gemini/config/plugins/ticket-workflow"
record 0 "a .gemini linked to a dotfiles directory is allowed" \
	"$(HOME="$lhome" script="$selfscript" STUB_PLUGINS_JSON="$(tw_json 9.0.0 local "$lhome/.gemini/config/plugins/ticket-workflow")" run agy --base "$base")"
thome2=$priv/thome2
mkdir -p "$thome2" "$tmp/dots2/gemini/config/plugins"
ln -s "$tmp/dots2/gemini" "$thome2/.gemini"
install_at "$p1" "$tmp/dots2/gemini/config/plugins/ticket-workflow"
record 6 "a .gemini linked into a temporary directory is refused" \
	"$(HOME="$thome2" script="$selfscript" STUB_PLUGINS_JSON="$(tw_json 9.0.0 local "$thome2/.gemini/config/plugins/ticket-workflow")" run agy --base "$base")"
# The same with no plugin at all: a review's terminal could still plant one, or
# hooks or rules, in a config root it can write.
record 6 "a .gemini linked into a temporary directory is refused with no plugin" \
	"$(HOME="$thome2" script="$selfscript" run agy --base "$base")"
record 1 "that refusal names the config root" "$(last | grep -c "agy's config ($thome2/.gemini/config) is in, or reached through, a shared temporary directory")"
rm -rf "$inst"

# A git planted in an absolute PATH entry inside the checkout (a direnv
# PATH_add) never runs: PATH loses the work tree's entries before git first
# runs, found by walking up to .git with builtins.
# A checkout outside the temporary directories, whose entries the first pass
# would drop anyway.
prepo=$priv/prepo
git init -q "$prepo"
printf 'x\n' >"$prepo/x.txt"
git -C "$prepo" add x.txt
git -C "$prepo" -c user.name=t -c user.email=t@example.com commit -q -m x
real_git=$(command -v git)
mkdir -p "$prepo/bin" "$prepo/sub"
printf '#!/bin/sh\n: >"%s/planted-git-ran"\nexec "%s" "$@"\n' "$stub" "$real_git" >"$prepo/bin/git"
chmod +x "$prepo/bin/git"
rm -f "$stub/planted-git-ran"
(cd "$prepo/sub" && PATH="$prepo/bin:$PATH" bash "$script" agy -C "$prepo/sub" --file x.txt >"$tmp/stdout" 2>"$tmp/stderr")
record 0 "a git planted inside the checkout, behind an absolute PATH entry" "$?"
record no "the planted git never ran, even with -C a subdirectory" "$([ -e "$stub/planted-git-ran" ] && echo yes || echo no)"

# A reviewer binary in, or linked into, a shared temporary directory is
# unavailable: one review's terminal could rewrite what the next one runs.
cp "$stub/agy" "$tmp/agy-in-tmp"
record 6 "an agy in a shared temporary directory is refused" "$(LOCAL_REVIEW_AGY="$tmp/agy-in-tmp" run agy --base "$base")"
record 1 "that refusal says why" "$(last | grep -c "^local-review: unavailable: won't run the agy at '$tmp/agy-in-tmp', in or linked into a shared temporary directory")"
ln -s "$tmp/agy-in-tmp" "$priv/agy-link"
record 6 "an agy linked into one is refused too" "$(LOCAL_REVIEW_AGY="$priv/agy-link" run agy --base "$base")"
rm -f "$priv/agy-link" "$tmp/agy-in-tmp"

# An --out that holds a PATH entry is a usage error: the reviewer can write its
# workspace there, and agy finds its hooks' commands through PATH.
record 2 "an --out holding a PATH entry is refused" "$(PATH="$priv/rv/bundle/files/bin:$PATH" run agy --base "$base" --out "$priv/rv")"
record 1 "that refusal names the entry" "$(grep -c "holds a PATH entry ('$priv/rv/bundle/files/bin')" "$tmp/stderr")"
record no "the refused --out is removed" "$([ -e "$priv/rv" ] && echo yes || echo no)"

# --- the default --out ------------------------------------------------------------------

record 0 "a default --out" "$(run codex --base "$base")"
o=$(dirname "$(field output)")
in_private_cache() { # bash 3.2 can't parse a case statement inside $( )
	case $o in
	"$XDG_CACHE_HOME"/local-review/run.*) [ -d "$o/bundle" ] && ls -ld "$o" | cut -c1-10 ;;
	*) echo "no ($o)" ;;
	esac
}
record drwx------ "codex: the default --out is a new private directory in the user's cache" "$(in_private_cache)"

# --- no trigger phrases ---------------------------------------------------------------------

# A session may post text from these (a record, a quoted rule), and a review
# bot runs on its trigger phrase wherever it appears.
record "" "no review bot's trigger phrase in the script or the charter" \
	"$(grep -niE '@(codex|copilot|claude|coderabbitai|gemini)\b' "$script" "$charter")"

# `unavailable` is only ever the reviewer's own setup, decided before the run;
# the script and the profile both say so, and nothing else in the script ends
# `unavailable`.
profile="$plugin/skills/ticket-workflow/profiles/default.md"
record 1 "the header says 6 is only the reviewer's own setup" \
	"$(grep -c "^# Exit codes. 6, unavailable, says the reviewer's own setup stopped the review," "$script")"
record 1 "the profile says unavailable is checked before the review, never read from a run" \
	"$(grep -c 'review, from `/`, never read from what a run printed.' "$profile")"
record 1 "only unavailable() prints the unavailable state" \
	"$(grep -c 'echo "local-review: unavailable' "$script")"
# The local pass is an additional one: its findings go to ## Self-review, and
# the completion gate is independent of local review.
record 1 "the profile makes the local pass additional, never the gate" \
	"$(grep -c 'is no review round and costs none, and never changes the completion gate.' "$profile")"
record 0 "no Local review record type or answer groups remain" \
	"$(grep -c 'Answering <' "$profile")"

finish
