#!/usr/bin/env bash
# Tests for scripts/local-review.sh, the synchronous local review call of the
# default profile's REVIEW_BOT (*Local reviewer*). Stubs stand in for the two
# reviewer CLIs, codex and agy, recording how they were called, so the tests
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
tmp=$(mktemp -d)
tmp=$(cd "$tmp" && pwd -P)
cleanup() {
	[ -f "$tmp/stub/child.pid" ] && kill "$(cat "$tmp/stub/child.pid")" 2>/dev/null
	rm -rf "$tmp"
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

stub=$tmp/stub
mkdir -p "$stub"
export STUB_DIR=$stub
cat >"$stub/codex" <<'STUB_EOF'
#!/usr/bin/env bash
d=$STUB_DIR
printf '%s\n' "$@" >"$d/codex.argv"
pwd -P >"$d/codex.cwd"
cat >"$d/codex.stdin"
if [ -n "${STUB_CHILD:-}" ]; then
	sleep 300 &
	echo $! >"$d/child.pid"
fi
printf 'OpenAI Codex v0.0-stub\n--------\nworkdir: %s\nmodel: %s\nsandbox: %s\n--------\nuser\nmodel: not-from-the-header\n' \
	"$(pwd)" "${STUB_MODEL-gpt-stub}" "${STUB_SANDBOX:-read-only}" >&2
[ -z "${STUB_SLEEP:-}" ] || sleep "$STUB_SLEEP"
printf '%s' "${STUB_ANSWER-1. [nit] a.sh:1 — a stub finding}"
echo 'stub log line' >&2
[ -z "${STUB_LOG:-}" ] || echo "$STUB_LOG" >&2
exit "${STUB_EXIT:-0}"
STUB_EOF
cat >"$stub/agy" <<'STUB_EOF'
#!/usr/bin/env bash
d=$STUB_DIR
: >"$d/agy.argv"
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
chmod +x "$stub/codex" "$stub/agy"
export LOCAL_REVIEW_CODEX="$stub/codex" LOCAL_REVIEW_AGY="$stub/agy" LOCAL_REVIEW_GRACE=1

run() { # run <args...>: runs the script from the repo; prints its exit code
	rm -f "$stub"/*.argv "$stub"/*.cwd "$stub"/*.stdin "$stub"/*.prompt
	(cd "$repo" && bash "$script" "$@" >"$tmp/stdout" 2>"$tmp/stderr")
	echo $?
}
field() { sed -n "s/^$1: //p" "$tmp/stdout" | head -n 1; } # field <key>: a summary line's value
last() { tail -n 1 "$tmp/stdout"; }
has_arg() { grep -qxF -- "$2" "$stub/$1.argv" && echo yes || echo no; } # has_arg <cli> <arg>
k=0
next_out() { k=$((k + 1)); o="$tmp/out$k"; } # sets o to a fresh --out for the next run

# --- usage and setup errors -------------------------------------------------------

record 2 "no arguments" "$(run)"
record 2 "an unknown reviewer" "$(run claude --base main)"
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
record 2 "a reviewer that isn't installed" "$(LOCAL_REVIEW_CODEX="$tmp/nowhere" run codex --base "$base")"
record 2 "--out inside a git work tree" "$(run codex --base "$base" --out "$repo/review")"
mkdir -p "$tmp/full" && touch "$tmp/full/x"
record 2 "--out not empty" "$(run codex --base "$base" --out "$tmp/full")"
record no "no reviewer ran on a usage error" "$([ -e "$stub/codex.argv" ] && echo yes || echo no)"

# --- nothing to review --------------------------------------------------------------

record 5 "an empty range is nothing to review" "$(run codex --base "$head" --head "$head")"
record "local-review: nothing to review" "nothing to review: last line" "$(last)"
record no "nothing to review: no reviewer ran" "$([ -e "$stub/codex.argv" ] && echo yes || echo no)"
record 5 "a --file the range doesn't touch is nothing to review" "$(run codex --base "$base" --file docs/b.md)"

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
for a in exec review 'sandbox_mode="read-only"' 'approval_policy="never"' --skip-git-repo-check --ephemeral \
	'model_reasoning_effort="high"' 'default_permissions="local_review"' 'permissions.local_review.network.enabled=false' \
	"permissions.local_review.filesystem={\":minimal\"=\"read\", \"$o/bundle\"=\"read\", \"$stub\"=\"read\", \"$stub\"=\"read\"}"; do
	record yes "codex: passes $a" "$(has_arg codex "$a")"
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
record 0 "codex: the model comes from the header block only" "$(STUB_MODEL='' run codex --base "$base")"
record default "codex: no model in the header and none asked reads default" "$(field model)"

# A credential-shaped string in the answer or the log is withheld and never
# printed. The fakes are built here, so no file spells one out.
fake_token="gh""p_$(printf '%036d' 0)"
fake_key="-----BEGIN ""OPENSSH PRIVATE KEY-----"
withheld() { [ -f "$o/$1.withheld" ] && [ ! -e "$o/$1" ] && echo yes || echo no; } # withheld <file>
shown() { cat "$tmp/stdout" "$tmp/stderr" | grep -cF -- "$1"; }                     # shown <text>
next_out
record 1 "a token in the answer fails" "$(STUB_ANSWER="it printed $fake_token" run codex --base "$base" --out "$o")"
record "local-review: failed" "a token in the answer: last line" "$(last)"
record yes "a token in the answer: the answer is withheld" "$(withheld review.out)"
record 0 "a token in the answer: never printed" "$(shown "$fake_token")"
record 1 "a token in the answer: the message says not to open it" "$(grep -c "Don't open it: tell the owner" "$tmp/stderr")"
next_out
record 1 "a private key in the log fails, even after a failed run" \
	"$(STUB_LOG="$fake_key" STUB_EXIT=3 run codex --base "$base" --out "$o")"
record yes "a private key in the log: the log is withheld" "$(withheld review.err)"
record 0 "a private key in the log: its tail isn't printed" "$(shown "$fake_key")"
record no "a private key in the log: the clean answer is kept" "$(withheld review.out)"
record 0 "a hyphenated word isn't a key" "$(STUB_ANSWER='the task-local-review-flow-is-long-enough here' run codex --base "$base")"
record 1 "agy: a token in the answer fails too" "$(STUB_ANSWER="$fake_token" run agy --base "$base")"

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

next_out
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
record default "agy: no model asked reads default" "$(field model)"
record sandbox "agy: the sandbox" "$(field sandbox)"
record "Local review: agy (default) on $head range $base..$head: <n> findings" "agy: the record line" "$(field record)"
next_out
record 0 "agy: with a model" "$(run agy --base "$base" --model gemini-stub-high --effort default --out "$o")"
record yes "agy: --model passes through" "$(grep -A1 -xF -- --model "$stub/agy.argv" | tail -n 1 | grep -qx gemini-stub-high && echo yes || echo no)"
record no "agy: --effort default passes none" "$(has_arg agy --effort)"
record "Local review: agy (gemini-stub-high) on $head range $base..$head: <n> findings" "agy: the record names the model" "$(field record)"
record 1 "agy: a non-zero exit fails" "$(STUB_EXIT=1 run agy --base "$base")"
record 4 "agy: a timeout" "$(STUB_SLEEP=60 run agy --base "$base" --timeout 2s)"

# --- the default --out ------------------------------------------------------------------

record 0 "a default --out" "$(TMPDIR="$tmp" run codex --base "$base")"
o=$(dirname "$(field output)")
under_tmpdir() { # bash 3.2 can't parse a case statement inside $( )
	case $o in
	"$tmp"/local-review.*) [ -d "$o/bundle" ] && echo yes || echo no ;;
	*) echo "no ($o)" ;;
	esac
}
record yes "the default --out is a new directory under TMPDIR" "$(under_tmpdir)"

# --- no trigger phrases ---------------------------------------------------------------------

# A session may post text from these (a record, a quoted rule), and a review
# bot runs on its trigger phrase wherever it appears.
record "" "no review bot's trigger phrase in the script or the charter" \
	"$(grep -niE '@(codex|copilot|claude|coderabbitai|gemini)\b' "$script" "$charter")"

finish
