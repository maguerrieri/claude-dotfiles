#!/usr/bin/env bash
# Tests for scripts/launch-harness.sh, which resolves the `Session harness:`
# lines (launch-model.md, *The harness*) for a launch, and for the jq filter
# SPAWN Step 3 runs over the Antigravity runner's launch records to find a
# foreign session by its issue ID. Runs the docs' own snippet for the filter.
# Needs jq. Also runs under macOS's /bin/bash 3.2.
#
#   bash plugins/ticket-workflow/tests/test-launch-harness.sh
set -u

here=$(cd "$(dirname "$0")" && pwd)
plugin=$(cd "$here/.." && pwd)
skill="$plugin/skills/ticket-workflow"
script="$plugin/scripts/launch-harness.sh"
tmp=$(mktemp -d)
trap 'chmod -R u+rwx "$tmp" 2>/dev/null; rm -rf "$tmp"' EXIT
. "$here/lib.sh"

# A config root and a main checkout. The memory directory is the one Claude
# Code keys on the checkout's path: every character but a letter or a digit
# becomes a dash.
export CLAUDE_CONFIG_DIR="$tmp/config"
repo="$tmp/my.repo"
mkdir -p "$CLAUDE_CONFIG_DIR" "$repo/.claude"
# The physical path, as Claude Code keys memory on it (macOS's temp dir sits
# behind a symlink).
repo=$(cd "$repo" && pwd -P)
slug=$(printf '%s' "$repo" | sed 's/[^A-Za-z0-9]/-/g')
mem="$CLAUDE_CONFIG_DIR/projects/$slug/memory"
mkdir -p "$mem"

reset() { # empties every source
	rm -f "$mem"/*.md "$repo/AGENTS.md" "$repo/CLAUDE.md" "$repo/.claude/CLAUDE.md" "$CLAUDE_CONFIG_DIR/CLAUDE.md"
}
resolve() { # resolve <role> [args...]: the harness the script prints; its stderr in $tmp/err
	bash "$script" "$@" --checkout "$repo" 2>"$tmp/err"
}
err_has() { # err_has <fixed text>: 1 when the script's stderr holds it
	if grep -qF -- "$1" "$tmp/err"; then echo 1; else echo 0; fi
}

# --- no line --------------------------------------------------------------------

reset
record claude 'no line anywhere: claude' "$(resolve implementer)"
record "" 'no line: nothing on stderr' "$(cat "$tmp/err")"

# --- one line in each source -------------------------------------------------------

reset
printf 'Session harness (implementer): antigravity\n' >"$mem/MEMORY.md"
record antigravity 'a role line in the memory index' "$(resolve implementer)"
record 1 'names the line that decided' "$(err_has 'antigravity from project memory (MEMORY.md): Session harness (implementer): antigravity')"

reset
printf -- '---\nname: harness\n---\n\nSession harness (implementer): antigravity\n' >"$mem/harness.md"
printf -- '- [Harness](harness.md) — launch implementers elsewhere\n' >"$mem/MEMORY.md"
record antigravity 'a role line in a memory file the index links' "$(resolve implementer)"

reset
printf -- '---\nname: harness\n---\n\nSession harness (implementer): antigravity\n' >"$mem/harness.md"
printf -- '- [Other](other.md) — something else\n' >"$mem/MEMORY.md"
record claude "a memory file the index doesn't link is retired, and not read" "$(resolve implementer)"

reset
printf 'Session harness (implementer): antigravity\n' >"$tmp/outside.md"
printf -- '- [Up](../outside.md) — a path out of the directory\n- [Abs](%s) — an absolute one\n' "$tmp/outside.md" >"$mem/MEMORY.md"
record claude 'the index links only files in the memory directory' "$(resolve implementer)"
record 1 'and names a link it skips' "$(err_has 'skipped a link in project memory (MEMORY.md): ../outside.md')"

for link in './a.md' 'a.md#section' 'a.md "A title"' './a.md#x "T"'; do
	reset
	printf 'Session harness (implementer): codex\n' >"$mem/a.md"
	printf 'Session harness: antigravity\n' >"$repo/AGENTS.md"
	printf -- '- [a](%s) — a link\n' "$link" >"$mem/MEMORY.md"
	record codex "a memory file linked as $link is read" "$(resolve implementer)"
done

reset
printf '# Repo\n\nTracker: github\nSession harness: antigravity\n' >"$repo/AGENTS.md"
record antigravity 'a plain line in AGENTS.md' "$(resolve implementer)"

reset
printf 'Session harness (implementer): antigravity\n' >"$repo/CLAUDE.md"
record antigravity 'a role line in the CLAUDE.md fallback' "$(resolve implementer)"

reset
printf 'Session harness (implementer): antigravity\n' >"$repo/.claude/CLAUDE.md"
record antigravity 'a role line in .claude/CLAUDE.md' "$(resolve implementer)"

reset
printf 'Session harness (implementer): antigravity\n' >"$CLAUDE_CONFIG_DIR/CLAUDE.md"
record antigravity 'a role line in the user-level CLAUDE.md' "$(resolve implementer)"

# --- the role line wins, wherever it sits ---------------------------------------------

reset
printf 'Session harness: claude\n' >"$mem/MEMORY.md"
printf 'Session harness (implementer): antigravity\n' >"$CLAUDE_CONFIG_DIR/CLAUDE.md"
record antigravity "a plain line in memory doesn't displace a role line in the user file" "$(resolve implementer)"

reset
printf 'Session harness (implementer): claude\n' >"$CLAUDE_CONFIG_DIR/CLAUDE.md"
printf 'Session harness: antigravity\n' >"$repo/AGENTS.md"
record claude "a repo's plain line doesn't displace a role line in the user file" "$(resolve implementer)"

# --- source order between lines of one kind ---------------------------------------------

reset
printf 'Session harness (implementer): claude\n' >"$mem/MEMORY.md"
printf 'Session harness (implementer): antigravity\n' >"$repo/AGENTS.md"
record claude 'project memory beats AGENTS.md' "$(resolve implementer)"

reset
printf 'Session harness: antigravity\n' >"$repo/AGENTS.md"
printf 'Session harness: claude\n' >"$repo/CLAUDE.md"
record antigravity 'AGENTS.md beats the CLAUDE.md fallback' "$(resolve implementer)"

reset
printf 'Session harness (implementer): antigravity\n' >"$repo/.claude/CLAUDE.md"
printf 'Session harness (implementer): claude\n' >"$CLAUDE_CONFIG_DIR/CLAUDE.md"
record antigravity 'the repo beats the user-level file' "$(resolve implementer)"

reset
printf 'Session harness (implementer): antigravity\nSession harness (implementer): claude\n' >"$repo/AGENTS.md"
record antigravity 'within a file, the first valid line' "$(resolve implementer)"

reset
printf 'Session harness (implementer): claude\n- [A](a-harness.md) — a\n' >"$mem/MEMORY.md"
printf 'Session harness (implementer): antigravity\n' >"$mem/a-harness.md"
record claude 'the memory index before the files it links' "$(resolve implementer)"

reset
printf -- '- [B](b.md) — b\n- [A](a.md) — a\n' >"$mem/MEMORY.md"
printf 'Session harness (implementer): claude\n' >"$mem/b.md"
printf 'Session harness (implementer): antigravity\n' >"$mem/a.md"
record claude 'linked memory files in the order the index lists them' "$(resolve implementer)"

# --- a line that doesn't parse is named, not silently dropped -------------------------------

reset
printf 'Session harness (implementer) : antigravity\nSession harness(implementer): antigravity\n' >"$repo/AGENTS.md"
record claude 'a near-miss line sets nothing' "$(resolve implementer)"
record 1 'a stray space before the colon is named' "$(err_has 'unreadable line in AGENTS.md: Session harness (implementer) : antigravity')"
record 1 'a missing space before the role is named' "$(err_has 'unreadable line in AGENTS.md: Session harness(implementer): antigravity')"

# --- default ends its pass ------------------------------------------------------------

reset
printf 'Session harness (implementer): default\n' >"$mem/MEMORY.md"
printf 'Session harness (implementer): antigravity\nSession harness: antigravity\n' >"$repo/AGENTS.md"
record claude 'default on a role line is final: no lower role line, no plain line' "$(resolve implementer)"

reset
printf 'Session harness: default\n' >"$mem/MEMORY.md"
printf 'Session harness: antigravity\n' >"$repo/AGENTS.md"
record claude 'default on a plain line ends the plain pass' "$(resolve implementer)"

reset
printf 'Session harness: default\n' >"$mem/MEMORY.md"
printf 'Session harness (implementer): antigravity\n' >"$repo/AGENTS.md"
record antigravity 'a plain default never outranks a role line' "$(resolve implementer)"

# --- validation --------------------------------------------------------------------------

reset
printf 'Session harness (implementer): gemini\n' >"$mem/MEMORY.md"
printf 'Session harness (implementer): antigravity\n' >"$repo/AGENTS.md"
record antigravity 'an invalid value counts as absent' "$(resolve implementer)"
record 1 'and is named' "$(err_has 'skipped project memory (MEMORY.md): Session harness (implementer): gemini')"

reset
printf 'Session harness (implementer): Antigravity\n' >"$repo/AGENTS.md"
record claude 'values are lowercase' "$(resolve implementer)"

reset
printf 'Session harness (implementer): antigravity  # try it\n' >"$repo/AGENTS.md"
record claude 'a trailing comment makes the value invalid' "$(resolve implementer)"

reset
printf 'Session harness (implementer): antigravity; rm -rf x\n' >"$repo/AGENTS.md"
record claude 'shell text is never a value' "$(resolve implementer)"

reset
printf 'Session harness (implementer):    antigravity   \r\n' >"$repo/AGENTS.md"
record antigravity 'surrounding whitespace and a CR are trimmed' "$(resolve implementer)"

reset
printf 'Session harness (implementer): codex\n' >"$repo/AGENTS.md"
record codex 'codex is a value, resolved' "$(resolve implementer)"
record 1 'and the note says it has no backend yet' "$(err_has 'codex has no launch backend yet')"

# --- only line starts are lines ----------------------------------------------------------

reset
printf 'Set `Session harness (implementer): antigravity` in memory to try it.\n' >"$repo/AGENTS.md"
record claude 'a mention inside prose is not a line' "$(resolve implementer)"

reset
printf '  Session harness (implementer): antigravity\n' >"$repo/AGENTS.md"
record antigravity 'leading whitespace is allowed' "$(resolve implementer)"

reset
printf 'Session model (implementer): opus\n' >"$repo/AGENTS.md"
record claude 'a Session model line is not a harness line' "$(resolve implementer)"

# --- roles ---------------------------------------------------------------------------------

reset
printf 'Session harness (epic-coordinator): antigravity\n' >"$repo/AGENTS.md"
record claude 'a coordinator line never sets an implementer harness' "$(resolve implementer)"
record 1 'and is named as applying to nothing' "$(err_has 'applies to nothing: AGENTS.md: Session harness (epic-coordinator): antigravity')"

reset
printf 'Session harness (epic-coordinator): antigravity\nSession harness: antigravity\n' >"$repo/AGENTS.md"
record claude 'a coordinator stays on Claude Code, whatever the lines say' "$(resolve epic-coordinator)"
record 1 'its own line is named as applying to nothing' "$(err_has 'applies to nothing: AGENTS.md: Session harness (epic-coordinator): antigravity')"
record 0 "the plain line isn't named: it applies to the coordinator's children" "$(err_has 'AGENTS.md: Session harness: antigravity')"

reset
printf 'Session harness: Antigravity\n' >"$repo/AGENTS.md"
resolve epic-coordinator >/dev/null
record 0 "nor an invalid plain line: the implementer's resolution names it" "$(err_has 'Session harness: Antigravity')"
resolve implementer >/dev/null
record 1 "which it does" "$(err_has 'skipped AGENTS.md: Session harness: Antigravity')"

reset
printf 'Session harness (implementer): Antigravity\n' >"$repo/AGENTS.md"
resolve epic-coordinator >/dev/null
record 0 "nor an invalid implementer line, which /spawn-epic's implementer run names" "$(err_has 'Session harness (implementer): Antigravity')"
resolve implementer >/dev/null
record 1 "which it does" "$(err_has 'skipped AGENTS.md: Session harness (implementer): Antigravity')"

reset
printf 'Session harness (): antigravity\n' >"$repo/AGENTS.md"
record claude 'empty parentheses are no plain line' "$(resolve implementer)"
record 1 'and are named as applying to nothing' "$(err_has 'applies to nothing: AGENTS.md: Session harness (): antigravity')"

reset
printf 'Session harness (implementer): claude\n' >"$mem/MEMORY.md"
printf 'Session harness: antigravity\n' >"$repo/AGENTS.md"
got=$(cd "$repo" && bash "$script" implementer --checkout . 2>"$tmp/err")
record claude 'a relative --checkout still finds project memory' "$got"
got=$(cd "$tmp" && CDPATH="$tmp" bash "$script" implementer --checkout my.repo 2>"$tmp/err")
record claude 'an exported CDPATH changes nothing' "$got"
ln -s "$repo" "$tmp/link.repo"
got=$(bash "$script" implementer --checkout "$tmp/link.repo" 2>"$tmp/err")
record claude 'a checkout reached through a symlink keys memory on its physical path' "$got"

reset
printf 'Session harness (planner): antigravity\nSession harness (implementor): antigravity\n' >"$repo/AGENTS.md"
record claude 'planner and misspelled roles set nothing' "$(resolve implementer)"
record 1 'a planner line is named' "$(err_has 'applies to nothing: AGENTS.md: Session harness (planner): antigravity')"
record 1 'a misspelled role is named' "$(err_has 'applies to nothing: AGENTS.md: Session harness (implementor): antigravity')"

# --- sources the script reads, and those it doesn't --------------------------------------------

reset
mkdir -p "$tmp/elsewhere"
printf 'Session harness (implementer): antigravity\n' >"$tmp/elsewhere/CLAUDE.md"
record claude "another config root's CLAUDE.md isn't read" "$(resolve implementer)"

reset
mkdir -p "$tmp/mem2"
printf 'Session harness (implementer): antigravity\n' >"$tmp/mem2/MEMORY.md"
record antigravity '--memory names the memory directory' "$(resolve implementer --memory "$tmp/mem2")"

reset
printf 'Session harness (implementer): antigravity\n' >"$repo/AGENTS.md"
chmod 000 "$repo/AGENTS.md"
if [ -r "$repo/AGENTS.md" ]; then
	echo "skip: running as a user who can read a mode-000 file"
else
	record claude "an unreadable source has no line" "$(resolve implementer)"
	record 1 'and is named' "$(err_has "can't read AGENTS.md")"
fi
chmod 644 "$repo/AGENTS.md"

# The checkout defaults to the main one: a worktree's own AGENTS.md isn't read.
reset
git -C "$repo" init -q -b main 2>/dev/null || git -C "$repo" init -q
git -C "$repo" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m init
git -C "$repo" worktree add -q "$tmp/wt" -b other 2>/dev/null
printf 'Session harness (implementer): antigravity\n' >"$tmp/wt/AGENTS.md"
printf 'Session harness (implementer): claude\n' >"$repo/AGENTS.md"
got=$(cd "$tmp/wt" && bash "$script" implementer 2>"$tmp/err")
record claude 'run from a worktree, it reads the main checkout' "$got"

# --- usage --------------------------------------------------------------------------------------

bash "$script" >/dev/null 2>&1
record 2 'no role is a usage error' "$?"
bash "$script" planner >/dev/null 2>&1
record 2 'a role nobody launches is a usage error' "$?"
bash "$script" implementer --bogus x >/dev/null 2>&1
record 2 'an unknown flag is a usage error' "$?"

# --- the runner-record filter SPAWN Step 3 shows ----------------------------------------------

# The Antigravity runner's `status` prints every launch record as a JSON
# array (pr-notifier, #392): handle, name, dir, running, and the rest.
cat >"$tmp/records.json" <<'JSON'
[
  {"handle": "agy-00000001", "name": "toolbox #42: retry backoff", "dir": "/w/toolbox", "running": false, "pending": false, "launched_at": "2026-11-30T10:00:00Z"},
  {"handle": "agy-00000002", "name": "toolbox #420: other", "dir": "/w/toolbox", "running": true, "pending": false, "launched_at": "2026-11-30T10:01:00Z"},
  {"handle": "agy-00000003", "name": "voter-guide #42: retry", "dir": "/w/toolbox", "running": true, "pending": false, "launched_at": "2026-11-30T10:02:00Z"},
  {"handle": "agy-00000004", "name": "toolbox #42: retry backoff", "dir": "/w/elsewhere", "running": false, "pending": false, "launched_at": "2026-11-30T10:03:00Z"},
  {"handle": "agy-00000005", "name": "toolbox PR #42: notes", "dir": "/w/toolbox", "running": false, "pending": false, "launched_at": "2026-11-30T10:04:00Z"},
  {"handle": "agy-00000006", "name": "toolbox 42: retry backoff", "dir": "/w/toolbox", "running": false, "pending": true, "launched_at": "2026-11-30T10:05:00Z"},
  {"handle": "agy-00000007", "name": "toolbox #42: retry backoff", "dir": "/w/toolbox", "launched_at": "2026-11-30T10:06:00Z"},
  {"handle": "agy-00000008", "name": "toolbox #42: retry backoff", "dir": "/w/toolbox", "running": false, "pending": false, "launch_failed": "the first turn showed no conversation id", "launched_at": "2026-11-30T10:07:00Z"}
]
JSON
# A pr-notifier at the stable path that prints the fixture for `antigravity
# status`, under a HOME of the test's own.
mkdir -p "$tmp/home/.local/bin"
cat >"$tmp/home/.local/bin/pr-notifier" <<'STUB_EOF'
#!/usr/bin/env bash
[ "$*" = "antigravity status" ] || { echo "unexpected pr-notifier call: $*" >&2; exit 1; }
case ${STATUS_RC:-0} in
0) cat "$RECORDS" ;;
2) echo "usage: pr-notifier subscribe <owner>/<repo>#<n> ..." >&2; exit 2 ;;
nojq) echo "agy-runner: jq not found on PATH" >&2; exit 2 ;;
1) jq '. + [{"handle": "agy-0000000f", "unreadable": true}]' "$RECORDS"; exit 1 ;;
*) echo "failed: can't read the state" ; exit "$STATUS_RC" ;;
esac
STUB_EOF
chmod +x "$tmp/home/.local/bin/pr-notifier"
block=$(extract_block "$skill/phases/spawn.md" 'antigravity status >' | sed 's|"<repo>"|"toolbox"|')
record 1 'phases/spawn.md shows the runner-record lookup' "$([ -n "$block" ] && echo 1 || echo 0)"
shells=(bash)
command -v zsh >/dev/null 2>&1 && shells+=(zsh)
lookup() { # lookup <shell> [VAR=value...]: the block's output, its matches as <handle>=<class> on the last line
	local sh=$1
	shift
	env -u PR_NOTIFIER_HOME -u PR_NOTIFIER_AGY_HOME HOME="$tmp/home" TMPDIR="$tmp" RECORDS="$tmp/records.json" launch_dir=/w/toolbox \
		"$@" "$sh" -c "$block" 2>"$tmp/err"
}
for sh in "${shells[@]}"; do
	out=$(lookup "$sh")
	record 'antigravity status: exit 0; unreadable records: 0, listed here: 7; on disk here: 0, unreadable: 0; stderr: ' "$sh: the lookup prints status's exit" "$(printf '%s\n' "$out" | head -n 1)"
	record 'agy-00000001=resumable,agy-00000003=running,agy-00000006=resumable,agy-00000007=unplaced,agy-00000008=failed' \
		"$sh: the runner-record lookup matches #42 by ID and launch dir, and classes each (a stale pending flag stays resumable, a failed launch is failed)" \
		"$(printf '%s\n' "$out" | sed 1d | jq -r 'map("\(.handle)=\(.class)") | join(",")')"
	record 'antigravity status: exit 2; unreadable records: 0, listed here: 0; on disk here: 0, unreadable: 0; stderr: usage: pr-notifier subscribe <owner>/<repo>#<n> ...' \
		"$sh: a notifier without the runner exits 2 with its usage text" "$(lookup "$sh" STATUS_RC=2 | head -n 1)"
	record 'antigravity status: exit 2; unreadable records: 0, listed here: 0; on disk here: 0, unreadable: 0; stderr: agy-runner: jq not found on PATH' \
		"$sh: the runner's own exit 2 shows its complaint, not the usage text" "$(lookup "$sh" STATUS_RC=nojq | head -n 1)"
	# Exit 1: the listed records' files are on disk as well, beside the one the
	# runner couldn't read. The docs go on only when that file names another
	# directory: no `unreadable` on disk, and `on disk here` equal to `listed here`.
	st="$tmp/home/.local/state/pr-notifier/antigravity"
	jq -c '.[]' "$tmp/records.json" | while IFS= read -r rec; do
		h=$(printf '%s\n' "$rec" | jq -r .handle)
		mkdir -p "$st/$h" && printf '%s\n' "$rec" >"$st/$h/record.json"
	done
	mkdir -p "$st/agy-0000000f"
	printf '{"handle": "agy-0000000f", "dir": "/w/elsewhere", "launched_at": 3}\n' >"$st/agy-0000000f/record.json"
	out=$(lookup "$sh" STATUS_RC=1)
	record 'antigravity status: exit 1; unreadable records: 1, listed here: 7; on disk here: 7, unreadable: 0; stderr: ' "$sh: an unreadable record whose file names another directory leaves the counts equal, so the run goes on" \
		"$(printf '%s\n' "$out" | head -n 1)"
	record 'agy-00000001=resumable,agy-00000003=running,agy-00000006=resumable,agy-00000007=unplaced,agy-00000008=failed' \
		"$sh: an unreadable record matches no issue" \
		"$(printf '%s\n' "$out" | sed 1d | jq -r 'map("\(.handle)=\(.class)") | join(",")')"
	printf '{"handle": "agy-0000000f", "dir": "/w/toolbox", "launched_at": 3}\n' >"$st/agy-0000000f/record.json"
	record 'antigravity status: exit 1; unreadable records: 1, listed here: 7; on disk here: 8, unreadable: 0; stderr: ' "$sh: an unreadable record whose file names this directory shows as one more on disk, so the run stops" \
		"$(lookup "$sh" STATUS_RC=1 | head -n 1)"
	printf '{not json\n' >"$st/agy-0000000f/record.json"
	record 'antigravity status: exit 1; unreadable records: 1, listed here: 7; on disk here: 7, unreadable: 1; stderr: ' "$sh: an unreadable record nothing can read on disk either stops the run" \
		"$(lookup "$sh" STATUS_RC=1 | head -n 1)"
	rm -rf "$tmp/home/.local/state"
	record "antigravity status: exit 3; unreadable records: ?, listed here: ?; on disk here: 0, unreadable: 0; stderr: " "$sh: a runner that can't run counts no records" \
		"$(lookup "$sh" STATUS_RC=3 | head -n 1)"
	# A runner that can't answer: the line counts the launch records on disk
	# that this launch directory owns, apart from another repo's, and the ones
	# nothing can place (unparseable, empty, or without a string `dir`) apart
	# again. The docs go on only with both at 0.
	st="$tmp/home/.local/state/pr-notifier/antigravity"
	mkdir -p "$st/agy-0000000a" "$st/agy-0000000e" "$st/agy-0000000f"
	printf '{"handle": "agy-0000000a", "dir": "/w/toolbox"}\n' >"$st/agy-0000000a/record.json"
	printf '{"handle": "agy-0000000e", "dir": "/w/elsewhere"}\n' >"$st/agy-0000000e/record.json"
	printf '{not json\n' >"$st/agy-0000000f/record.json"
	record "antigravity status: exit 3; unreadable records: ?, listed here: ?; on disk here: 1, unreadable: 1; stderr: " "$sh: a runner that can't answer counts this directory's state on disk" \
		"$(lookup "$sh" STATUS_RC=3 | head -n 1)"
	rm -rf "$st/agy-0000000a"
	record "antigravity status: exit 3; unreadable records: ?, listed here: ?; on disk here: 0, unreadable: 1; stderr: " "$sh: another repo's state isn't here, and an unparseable record is unreadable" \
		"$(lookup "$sh" STATUS_RC=3 | head -n 1)"
	mkdir -p "$st/agy-00000010" "$st/agy-00000011" "$st/agy-00000012"
	: >"$st/agy-00000010/record.json"
	printf '{"handle": "agy-00000011"}\n' >"$st/agy-00000011/record.json"
	printf '{"handle": "agy-00000012", "dir": null}\n' >"$st/agy-00000012/record.json"
	record "antigravity status: exit 3; unreadable records: ?, listed here: ?; on disk here: 0, unreadable: 4; stderr: " "$sh: an empty record and one without a string dir are unreadable too, not another repo's" \
		"$(lookup "$sh" STATUS_RC=3 | head -n 1)"
	rm -rf "$st/agy-00000010" "$st/agy-00000011" "$st/agy-00000012"
	mkdir -p "$tmp/agyhome/agy-0000000b"
	printf '{"handle": "agy-0000000b", "dir": "/w/toolbox"}\n' >"$tmp/agyhome/agy-0000000b/record.json"
	record "antigravity status: exit 3; unreadable records: ?, listed here: ?; on disk here: 1, unreadable: 0; stderr: " "$sh: PR_NOTIFIER_AGY_HOME moves that state" \
		"$(lookup "$sh" STATUS_RC=3 PR_NOTIFIER_AGY_HOME="$tmp/agyhome" | head -n 1)"
	rm -rf "$tmp/home/.local/state" "$tmp/agyhome"
	rm -rf "$tmp/nohome" && mkdir -p "$tmp/nohome"
	out=$(lookup "$sh" HOME="$tmp/nohome")
	record 'antigravity status: exit 127; unreadable records: 0, listed here: 0; on disk here: 0, unreadable: 0; stderr: |' "$sh: no pr-notifier at all reads as one that can't answer, with an empty list" \
		"$(printf '%s\n' "$out" | head -n 1)|$(printf '%s\n' "$out" | sed 1d | jq -r 'map(.handle) | join(",")')"
	# With no notifier but runner state left on disk, the line shows it, so
	# the docs' state rule stops the run rather than reading it as listed.
	mkdir -p "$tmp/nohome/.local/state/pr-notifier/antigravity/agy-0000000d"
	printf '{"handle": "agy-0000000d", "dir": "/w/toolbox"}\n' >"$tmp/nohome/.local/state/pr-notifier/antigravity/agy-0000000d/record.json"
	record 'antigravity status: exit 127; unreadable records: 0, listed here: 0; on disk here: 1, unreadable: 0; stderr: ' "$sh: no pr-notifier, but this directory's runner state on disk" \
		"$(lookup "$sh" HOME="$tmp/nohome" | head -n 1)"
	leftover=$(find "$tmp" -mindepth 1 -maxdepth 1 -name 'tmp.*' | wc -l | tr -d ' ')
	record 0 "$sh: the lookup removes its temp files" "$leftover"
done

# --- taking a foreign session over ---------------------------------------------------------------

# A resumed foreign session's pings and turns' ends go to the spawner its
# launch record names, and a line from anyone else reaches it as from=other,
# so SPAWN and EPIC adopt it before they wake it. What changed goes as the
# wake's text, never as a record on its PR (the owner's call on #374), and
# they go by the wake's exit code: 69 is a session the notifier dropped, gone
# for good, and SPAWN, which states the codes, takes 1 as a wake the notifier
# holds and retries, and 73 as one to send again (pr-notifier, #392). The
# printed line is only for the report.
for doc in "$skill/phases/spawn.md" "$skill/phases/epic.md"; do
	name=$(basename "$doc")
	record 1 "$name: adopt comes before the first wake" \
		"$(tr '\n' ' ' <"$doc" | awk '{ a = index($0, "antigravity adopt <handle>"); w = index($0, "wake antigravity <handle>"); print (a && w > a) ? 1 : 0 }')"
	record 1 "$name: exit 69 is the dropped session, gone and re-spawned" \
		"$(grep -cE '[Ee]xit(s)? 69 \(`failed: dropped' "$doc" | awk '{ print ($1 > 0) ? 1 : 0 }')"
	record 1 "$name: what changed goes as the wake's text" \
		"$(grep -c "as the wake's text" "$doc" | awk '{ print ($1 > 0) ? 1 : 0 }')"
	record 0 "$name: nothing is put on a foreign child's PR as records" "$(grep -c 'on its PR as records\|on its PR as the records' "$doc")"
done
record 1 "spawn.md: exit 1 is a held wake, the resume, not sent again" \
	"$(grep -cF 'or 1 (`failed: <why>`, held and retried) is the resume' "$skill/phases/spawn.md")"
record 1 "spawn.md: exit 73 wasn't queued, so it goes once more" \
	"$(grep -cF 'Exit 73 (`failed: not queued: <why>`) wasn'"'"'t queued: send it once more' "$skill/phases/spawn.md")"

# --- the foreign launch prompt ------------------------------------------------------------------

# messaging.md (*A child on another harness*) names the skill's path in
# Antigravity's install, and a foreign launch's prompt opens by telling the
# child to read that file whole. SPAWN Step 3's block and launch-model.md
# must name the same path.
skill_path=$(grep -oE '~/\.gemini/config/plugins/ticket-workflow/skills/foreign-implementer/SKILL\.md' "$skill/messaging.md" | head -n 1)
record 1 "messaging.md names the skill's Antigravity path" "$([ -n "$skill_path" ] && echo 1 || echo 0)"
launch_block=$(extract_block "$skill/phases/spawn.md" 'antigravity launch')
first_prompt_line=$(printf '%s\n' "$launch_block" | awk '/<<.LAUNCH_PROMPT_EOF_<suffix>.$/ { getline; print; exit }')
record 1 "SPAWN's foreign block passes the name through a variable, not the command line" \
	"$(printf '%s\n' "$launch_block" | grep -c -- '--name "\$name"')"
record 0 "and no briefing or name placeholder sits on its command line" \
	"$(printf '%s\n' "$launch_block" | grep 'antigravity launch' | grep -c '<briefing\|<desc>')"
# A case statement inside $(...) is a syntax error in macOS's bash 3.2, so it
# lives in a function body.
starts_with() { # starts_with <string> <text>
	case "$1" in "$2"*) echo yes ;; *) echo no ;; esac
}
record yes "SPAWN's foreign block opens its prompt by sending the child to that file" \
	"$(starts_with "$first_prompt_line" "Read $skill_path whole, ")"
record 0 "the foreign prompt carries no Notify:" "$(printf '%s\n' "$launch_block" | grep -c 'Notify:')"
record 0 "the foreign prompt doesn't lead with /start-ticket" "$(printf '%s\n' "$launch_block" | grep -c '/start-ticket')"
record 1 "launch-model.md gives the same opening" \
	"$(grep -cF "\`Read $skill_path whole, and follow it to work issue <ID> as a ticket-workflow implementer.\`" "$skill/launch-model.md")"

# The foreign block run as written, with a hostile name and briefing and lines
# planted to close the prompt's heredoc early: the name and the prompt reach
# the runner as text, byte for byte, and nothing in them runs. A pr-notifier
# stub at the stable path prints its arguments, then its stdin.
mkdir -p "$tmp/launchhome/.local/bin" "$tmp/launchcwd"
cat >"$tmp/launchhome/.local/bin/pr-notifier" <<'STUB_EOF'
#!/bin/sh
for a in "$@"; do printf '<%s>\n' "$a"; done
sed 's/^/stdin: /'
STUB_EOF
chmod +x "$tmp/launchhome/.local/bin/pr-notifier"
hostile_title='repo #7: a "title" with $(touch pwned) and `touch pwned`'
hostile_briefing='do the thing; $(touch pwned) `touch pwned` "quoted" \ and $HOME'
planted=$'LAUNCH_PROMPT_EOF\ntouch pwned\nLAUNCH_PROMPT_EOF_<suffix>\ntouch pwned'
snippet=$(printf '%s\n' "$launch_block" | TITLE=$hostile_title BRIEFING=$hostile_briefing PLANTED=$planted awk '
	{ gsub(/LAUNCH_PROMPT_EOF_<suffix>/, "LAUNCH_PROMPT_EOF_q7z") }
	$0 == "<prefix> <ID>: <desc>" { print ENVIRON["TITLE"]; next }
	(i = index($0, "<briefing + SPAWN_CAP>")) {
		line = substr($0, 1, i - 1)
		sub(/<ID>/, "7", line)
		print line ENVIRON["BRIEFING"]
		print ENVIRON["PLANTED"]
		next
	}
	{ print }')
for sh in "${shells[@]}"; do
	rm -f "$tmp/launchcwd/pwned"
	out=$(cd "$tmp/launchcwd" && HOME="$tmp/launchhome" "$sh" -c "$snippet" 2>/dev/null)
	record no "$sh: nothing in a hostile name, briefing or planted delimiter runs at a foreign launch" \
		"$([ -e "$tmp/launchcwd/pwned" ] && echo yes || echo no)"
	record '<antigravity>,<launch>,<--dir>' "$sh: the foreign launch runs the runner's launch" \
		"$(printf '%s\n' "$out" | head -n 3 | paste -sd, -)"
	record 1 "$sh: the name reaches the runner as written" "$(printf '%s\n' "$out" | grep -cxF "<$hostile_title>")"
	record 1 "$sh: the prompt's first line reaches the runner's stdin as written" \
		"$(printf '%s\n' "$out" | grep -cxF "stdin: Read $skill_path whole, and follow it to work issue 7 as a ticket-workflow implementer. $hostile_briefing")"
	record 1 "$sh: a planted delimiter line stays inside the prompt" \
		"$(printf '%s\n' "$out" | grep -cxF 'stdin: LAUNCH_PROMPT_EOF_<suffix>')"
	record 'stdin: Role: implementer' "$sh: the prompt ends with its Role: line" "$(printf '%s\n' "$out" | tail -n 1)"
done

finish
